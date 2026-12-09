// Grados del procesador con PawnIO (opcional): la app no habla con el driver. El helper `monitor_sensores.exe`
// (tarea 7) corre elevado como tarea programada y publica las lecturas en una sección de memoria dentro de un espacio de
// nombres privado; acá se la lee sin elevar. Activar o quitar el helper pide UAC, sólo tras un clic en Ajustes.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../nativo.dart';
import '../preferencias.dart';

/// Sitio de PawnIO (Ajustes lo abre cuando falta).
const urlPawnio = 'https://pawnio.eu';

/// Los módulos vienen en el paquete de la app (`<app>\pawnio-modulos\`, release 0.2.12 de PawnIO.Modules, LGPL 2.1,
/// verificados al compilar). No se descargan: con la URL vacía Ajustes no ofrece bajarlos.
const urlModulosPawnio = '';

/// SHA-256 de los módulos de PawnIO.Modules 0.2.12 (los mismos que fija el helper).
const sha256ModulosPawnio = {
  'IntelMSR.bin': '30a5a302283de1e080dfee99e686eca91d7e53e911095cb91a320fb961f1ce12',
  'AMDFamily17.bin': 'dae74615761b78bdf064dfb3e136252ddcc6fc727d88f14738d0e5800d427a91',
};

const carpetaModulosPawnio = 'pawnio-modulos';
const exeHelperSensores = 'monitor_sensores.exe';

// Códigos propios de la app (los del helper son 0 y 2–17).
/// El usuario canceló el UAC: todo queda como estaba, sin error.
const codigoCancelado = -1;

/// El helper no coincide con el SHA-256 incrustado al compilar (o la compilación no lo trae): no se ejecuta.
const codigoHelperAlterado = -2;

/// No está `monitor_sensores.exe` junto a la app.
const codigoSinHelper = -3;

/// `ShellExecuteExW` falló por otro motivo.
const codigoFalloLanzar = -4;

/// El helper publica un error de lectura (estado 4).
const codigoErrorLectura = -5;

// ---------- Memoria compartida (contrato de la tarea 7) ----------
const _magia = 0x5353444D, versionCompartida = 1, _sinDato = -32768, tamCompartida = 160;

/// Más viejo que esto, el helper dejó de publicar (publica cada 2 s).
const _vencidaMs = 10000;

enum EstadoPawnio { noInstalado, sinHabilitar, sinModulos, esperando, activo, desactualizado, error }

class LecturaPawnio {
  const LecturaPawnio({this.paqueteC, this.tjMaxC, this.nucleosC = const [], required this.estado, required this.version, this.fabricante = 0});

  /// Grados del paquete (Intel) o Tctl (AMD); null si no hay dato.
  final double? paqueteC, tjMaxC;

  /// Por núcleo físico en Intel; por CCD en AMD. Sólo los que tienen dato.
  final List<double> nucleosC;

  /// 0 bien, 1 sin PawnIO, 2 sin módulo, 3 CPU no soportada, 4 error IOCTL, 5 módulo alterado, 6 PCI ocupado.
  final int estado, version;

  /// 1 Intel, 2 AMD.
  final int fabricante;

  /// Trae grados que se pueden mostrar.
  bool get util => version == versionCompartida && (estado == 0 || estado == 6);

  Map<String, Object?> aMapa() =>
      {'paquete': paqueteC, 'tjMax': tjMaxC, 'nucleos': nucleosC, 'estado': estado, 'version': version, 'fabricante': fabricante};

  static LecturaPawnio? desde(Object? m) {
    if (m is! Map) return null;
    double? d(Object? x) => x is num ? x.toDouble() : null;
    return LecturaPawnio(
      paqueteC: d(m['paquete']),
      tjMaxC: d(m['tjMax']),
      nucleosC: [for (final x in (m['nucleos'] as List? ?? const [])) if (x is num) x.toDouble()],
      estado: m['estado'] as int? ?? 0,
      version: m['version'] as int? ?? 0,
      fabricante: m['fabricante'] as int? ?? 0,
    );
  }
}

/// Interpreta los 160 bytes copiados de la sección. null si la magia no coincide, si la `secuencia` es impar (el helper
/// estaba escribiendo: reintentar) o si la marca tiene más de 10 s. Con otra versión devuelve la lectura sin valores,
/// para marcar `desactualizado`.
LecturaPawnio? parsearCompartida(Uint8List b, int ahoraMs) {
  if (b.length < tamCompartida) return null;
  final d = ByteData.sublistView(b);
  if (d.getUint32(0, Endian.little) != _magia) return null;
  if (d.getUint32(8, Endian.little).isOdd) return null;
  final version = d.getUint16(4, Endian.little), estado = d.getUint16(6, Endian.little), fabricante = d.getUint32(12, Endian.little);
  final marca = d.getUint64(16, Endian.little);
  if ((ahoraMs - marca).abs() > _vencidaMs) return null;
  if (version != versionCompartida) return LecturaPawnio(estado: estado, version: version, fabricante: fabricante);
  double? grados(int off) {
    final v = d.getInt16(off, Endian.little);
    return v == _sinDato ? null : v / 10;
  }

  final n = d.getUint16(28, Endian.little).clamp(0, 64);
  return LecturaPawnio(
    paqueteC: grados(24),
    tjMaxC: grados(26),
    nucleosC: [for (var i = 0; i < n; i++) ?grados(30 + 2 * i)],
    estado: estado,
    version: version,
    fabricante: fabricante,
  );
}

/// Estado que muestra Ajustes. Cancelar el UAC ([codigoCancelado]) no cambia nada.
EstadoPawnio estadoPawnio({required bool instalado, required bool habilitado, required bool hayModulos, LecturaPawnio? lectura, int? ultimoCodigo}) {
  if (!instalado) return EstadoPawnio.noInstalado;
  if (lectura != null && lectura.version != versionCompartida) return EstadoPawnio.desactualizado;
  if (lectura != null && lectura.util) return EstadoPawnio.activo;
  if (ultimoCodigo == 11 || !hayModulos) return EstadoPawnio.sinModulos;
  if (lectura != null && (lectura.estado == 2 || lectura.estado == 5)) return EstadoPawnio.sinModulos;
  if (ultimoCodigo != null && ultimoCodigo != 0 && ultimoCodigo != codigoCancelado) return EstadoPawnio.error;
  if (lectura != null) return EstadoPawnio.error;
  return habilitado ? EstadoPawnio.esperando : EstadoPawnio.sinHabilitar;
}

/// Código que explica el estado `error`: el último del helper o, si no hubo, el del estado que publica.
int codigoErrorPawnio(LecturaPawnio? lectura, int? ultimoCodigo) {
  if (ultimoCodigo != null && ultimoCodigo != 0 && ultimoCodigo != codigoCancelado) return ultimoCodigo;
  return switch (lectura?.estado) { 1 => 10, 3 => 15, _ => codigoErrorLectura };
}

/// Grados del procesador para la muestra: PawnIO si publica, si no HWiNFO ([hw], el mapa de `Lector._hw`). Por núcleo,
/// lo mismo; en AMD PawnIO da CCD y no núcleos, así que quedan los de HWiNFO.
Map<String, Object?> combinarTemperaturas(LecturaPawnio? p, Map<String, Object?> hw) {
  if (p == null || !p.util) return hw;
  final hwOk = hw['ok'] == true;
  final paquete = p.paqueteC ?? (hwOk ? hw['cpuTemp'] as double? : null);
  final fuente = p.paqueteC != null || !hwOk ? 'pawnio' : hw['fuente'] ?? 'hwinfo';
  final nucleos = p.fabricante == 1 && p.nucleosC.isNotEmpty
      ? [for (var i = 0; i < p.nucleosC.length; i++) ['Core $i', p.nucleosC[i]]]
      : (hwOk ? hw['nucleos'] as List? ?? const [] : const []);
  return {'ok': paquete != null || nucleos.isNotEmpty, 'fuente': fuente, 'cpuTemp': paquete, 'nucleos': nucleos};
}

// ---------- Lectura de la sección ----------

/// Una sección abierta: devuelve una copia consistente de los 160 bytes (o null).
abstract class FuenteCompartida {
  Uint8List? leerBytes();
  void cerrar();
}

final _k32 = DynamicLibrary.open('kernel32.dll');
final _advapi = DynamicLibrary.open('advapi32.dll');
final _getTickCount64 = _k32.lookupFunction<Uint64 Function(), int Function()>('GetTickCount64');
final _getCurrentProcessId = _k32.lookupFunction<Uint32 Function(), int Function()>('GetCurrentProcessId');
final _processIdToSessionId = _k32.lookupFunction<Int32 Function(Uint32, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('ProcessIdToSessionId');
final _createBoundary = _k32.lookupFunction<IntPtr Function(Pointer<Utf16>, Uint32), int Function(Pointer<Utf16>, int)>('CreateBoundaryDescriptorW');
final _addSid = _k32.lookupFunction<Int32 Function(Pointer<IntPtr>, Pointer<Uint8>), int Function(Pointer<IntPtr>, Pointer<Uint8>)>('AddSIDToBoundaryDescriptor');
final _deleteBoundary = _k32.lookupFunction<Void Function(IntPtr), void Function(int)>('DeleteBoundaryDescriptor');
final _openNamespace = _k32.lookupFunction<IntPtr Function(IntPtr, Pointer<Utf16>), int Function(int, Pointer<Utf16>)>('OpenPrivateNamespaceW');
final _closeNamespace = _k32.lookupFunction<Uint8 Function(IntPtr, Uint32), int Function(int, int)>('ClosePrivateNamespace');
final _openFileMapping = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Pointer<Utf16>), int Function(int, int, Pointer<Utf16>)>('OpenFileMappingW');
final _mapViewOfFile = _k32.lookupFunction<Pointer<Uint8> Function(IntPtr, Uint32, Uint32, Uint32, IntPtr), Pointer<Uint8> Function(int, int, int, int, int)>(
    'MapViewOfFile');
final _unmapViewOfFile = _k32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('UnmapViewOfFile');
final _closeHandle = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _localFree = _k32.lookupFunction<IntPtr Function(Pointer<Void>), int Function(Pointer<Void>)>('LocalFree');
final _createWellKnownSid = _advapi.lookupFunction<Int32 Function(Int32, Pointer<Void>, Pointer<Uint8>, Pointer<Uint32>),
    int Function(int, Pointer<Void>, Pointer<Uint8>, Pointer<Uint32>)>('CreateWellKnownSid');
final _isWellKnownSid = _advapi.lookupFunction<Int32 Function(Pointer<Void>, Int32), int Function(Pointer<Void>, int)>('IsWellKnownSid');
final _getSecurityInfo = _advapi.lookupFunction<
    Uint32 Function(IntPtr, Int32, Uint32, Pointer<Pointer<Void>>, Pointer<Pointer<Void>>, Pointer<Pointer<Void>>, Pointer<Pointer<Void>>, Pointer<Pointer<Void>>),
    int Function(int, int, int, Pointer<Pointer<Void>>, Pointer<Pointer<Void>>, Pointer<Pointer<Void>>, Pointer<Pointer<Void>>, Pointer<Pointer<Void>>)>('GetSecurityInfo');

const _winBuiltinAdministratorsSid = 26, _winLocalSystemSid = 22;

/// El espacio privado y la sección del helper. Los nombres sólo se resuelven dentro del espacio, nunca en
/// BaseNamedObjects: si el espacio no abre, no hay helper.
class _SeccionPawnio implements FuenteCompartida {
  _SeccionPawnio(this._limite, this._espacio, this._seccion, this._vista);
  final int _limite, _espacio, _seccion;
  final Pointer<Uint8> _vista;
  bool _cerrada = false;

  static _SeccionPawnio? abrir() {
    final sesion = calloc<Uint32>(), limite = calloc<IntPtr>(), sid = calloc<Uint8>(68), tamSid = calloc<Uint32>()..value = 68;
    final dueno = calloc<Pointer<Void>>(), sd = calloc<Pointer<Void>>();
    Pointer<Utf16> nombreLimite = nullptr, alias = nullptr, nombre = nullptr;
    var espacio = 0, seccion = 0;
    try {
      if (_processIdToSessionId(_getCurrentProcessId(), sesion) == 0) return null;
      nombreLimite = 'MonitorDelSistema-${sesion.value}'.toNativeUtf16();
      limite.value = _createBoundary(nombreLimite, 0);
      if (limite.value == 0) return null;
      if (_createWellKnownSid(_winBuiltinAdministratorsSid, nullptr, sid, tamSid) == 0 || _addSid(limite, sid) == 0) {
        _deleteBoundary(limite.value);
        return null;
      }
      alias = 'MonitorDelSistema'.toNativeUtf16();
      espacio = _openNamespace(limite.value, alias);
      if (espacio == 0) {
        _deleteBoundary(limite.value);
        return null;
      }
      nombre = r'MonitorDelSistema\Sensores'.toNativeUtf16();
      seccion = _openFileMapping(0x4 | 0x20000, 0, nombre); // FILE_MAP_READ | READ_CONTROL
      if (seccion != 0) {
        // Dueño: Administradores o SYSTEM. Otro dueño = nombre ocupado por alguien más: no se lee.
        final r = _getSecurityInfo(seccion, 6, 1, dueno, nullptr, nullptr, nullptr, sd); // SE_KERNEL_OBJECT, OWNER
        final confiable = r == 0 &&
            dueno.value != nullptr &&
            (_isWellKnownSid(dueno.value, _winBuiltinAdministratorsSid) != 0 || _isWellKnownSid(dueno.value, _winLocalSystemSid) != 0);
        if (sd.value != nullptr) _localFree(sd.value);
        if (confiable) {
          final vista = _mapViewOfFile(seccion, 0x4, 0, 0, tamCompartida);
          if (vista != nullptr) return _SeccionPawnio(limite.value, espacio, seccion, vista);
        }
        _closeHandle(seccion);
      }
      _closeNamespace(espacio, 0); // nunca PRIVATE_NAMESPACE_FLAG_DESTROY
      _deleteBoundary(limite.value);
      return null;
    } finally {
      for (final p in [nombreLimite, alias, nombre]) {
        if (p != nullptr) calloc.free(p);
      }
      calloc.free(sesion);
      calloc.free(limite);
      calloc.free(sid);
      calloc.free(tamSid);
      calloc.free(dueno);
      calloc.free(sd);
    }
  }

  /// Seqlock: secuencia impar → reintentar; copiar; si la secuencia cambió → reintentar.
  @override
  Uint8List? leerBytes() {
    if (_cerrada) return null;
    final sec = (_vista + 8).cast<Uint32>();
    for (var i = 0; i < 4; i++) {
      final antes = sec.value;
      if (antes.isOdd) continue;
      final copia = Uint8List.fromList(_vista.asTypedList(tamCompartida));
      if (sec.value == antes) return copia;
    }
    return null;
  }

  @override
  void cerrar() {
    if (_cerrada) return;
    _cerrada = true;
    _unmapViewOfFile(_vista);
    _closeHandle(_seccion);
    _closeNamespace(_espacio, 0);
    _deleteBoundary(_limite);
  }
}

/// Lee la sección del helper. Si no está, reintenta abrirla cada 30 s; si los datos quedan viejos 30 s, la cierra y la
/// vuelve a abrir.
class LectorPawnio {
  LectorPawnio({FuenteCompartida? Function()? abrir, int Function()? reloj})
      : _abrir = abrir ?? _SeccionPawnio.abrir,
        _reloj = reloj ?? _getTickCount64;

  final FuenteCompartida? Function() _abrir;
  final int Function() _reloj;
  static const _reintentoMs = 30000;
  FuenteCompartida? _fuente;
  int? _ultimoIntento;
  int _ultimaBuena = 0;

  LecturaPawnio? leer() {
    final ahora = _reloj();
    if (_fuente != null && ahora - _ultimaBuena >= _reintentoMs) {
      _fuente!.cerrar();
      _fuente = null;
      _ultimoIntento = null;
    }
    if (_fuente == null) {
      if (_ultimoIntento != null && ahora - _ultimoIntento! < _reintentoMs) return null;
      _ultimoIntento = ahora;
      _fuente = _abrir();
      if (_fuente == null) return null;
      _ultimaBuena = ahora;
    }
    final b = _fuente!.leerBytes();
    final l = b == null ? null : parsearCompartida(b, ahora);
    if (l != null) _ultimaBuena = ahora;
    return l;
  }

  void cerrar() {
    _fuente?.cerrar();
    _fuente = null;
  }
}

// ---------- Instalación y módulos ----------

/// PawnIO instalado según su clave Uninstall (la misma que mira el helper).
bool pawnioInstalado() {
  const clave = r'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO';
  return registro(clave, 'DisplayName') != null || registro(clave, 'DisplayVersion') != null;
}

String get _dirApp => File(Platform.resolvedExecutable).parent.path;

/// Está el módulo que necesita este procesador en `<app>\pawnio-modulos\` y coincide su SHA-256.
bool hayModulosPawnio([String? dirApp]) {
  final vendedor = registro(r'HARDWARE\DESCRIPTION\System\CentralProcessor\0', 'VendorIdentifier') ?? '';
  final necesarios = vendedor.contains('Intel')
      ? const ['IntelMSR.bin']
      : vendedor.contains('AMD')
          ? const ['AMDFamily17.bin']
          : sha256ModulosPawnio.keys.toList();
  bool bueno(String m) {
    final f = File('${dirApp ?? _dirApp}\\$carpetaModulosPawnio\\$m');
    try {
      return f.existsSync() && f.lengthSync() < 1 << 20 && hex(sha256(f.readAsBytesSync())) == sha256ModulosPawnio[m];
    } catch (_) {
      return false;
    }
  }

  return necesarios.any(bueno);
}

/// Lanza el helper sólo si su SHA-256 coincide con [esperado]. Lo abre antes sin compartir escritura ni borrado, hashea
/// lo que leyó por ese handle y lo mantiene abierto hasta que [lanzar] vuelve: nadie lo puede cambiar en el medio.
int lanzarHelperVerificado(String exe, String parametros, {required String? esperado, required int Function(String exe, String parametros) lanzar}) {
  final a = ArchivoBloqueado.abrir(exe);
  if (a == null) return codigoSinHelper;
  try {
    if (esperado == null) return codigoHelperAlterado;
    final bytes = a.leer();
    if (bytes == null) return codigoSinHelper;
    final h = hex(sha256(bytes));
    var dif = h.length ^ esperado.length;
    for (var i = 0; i < h.length && i < esperado.length; i++) {
      dif |= h.codeUnitAt(i) ^ esperado.toLowerCase().codeUnitAt(i);
    }
    if (dif != 0) return codigoHelperAlterado;
    return lanzar(a.ruta() ?? exe, parametros);
  } finally {
    a.cerrar();
  }
}

/// `pawnio:instalar` / `pawnio:quitar` desde el isolate del lector: corre el helper de la carpeta de la app con UAC, en
/// un isolate aparte (la espera bloquea), y devuelve su código.
Future<int> ejecutarAccionPawnio(AccionPawnio accion) {
  final dir = _dirApp;
  final exe = '$dir\\$exeHelperSensores';
  final parametros = accion == AccionPawnio.instalar ? '--instalar "$dir"' : '--quitar';
  final esperado = sha256EsperadoHelper();
  final ventana = ventanaPropiaAdelante();
  return Isolate.run(() => lanzarHelperVerificado(exe, parametros, esperado: esperado, lanzar: (e, p) => abrirElevado(e, p, ventana: ventana)));
}

// ---------- Lado de la interfaz ----------

enum AccionPawnio { instalar, quitar }

/// Lo que Ajustes necesita saber de PawnIO: la última lectura (llega con cada muestra), el último código del helper y
/// si hay una activación en curso. Guarda «habilitado» al terminar bien.
class ControlPawnio extends ChangeNotifier {
  ControlPawnio({required this._enviar, this._almacen});

  final void Function(Object?) _enviar;
  final AlmacenPref? _almacen;
  LecturaPawnio? _lectura;
  int? _codigo;
  bool _ocupado = false;
  int _eventos = 0;

  LecturaPawnio? get lectura => _lectura;
  int? get ultimoCodigo => _codigo;
  bool get ocupado => _ocupado;
  bool get habilitado => leerPawnioHabilitado(_almacen);

  /// Cuenta los resultados recibidos: Ajustes vuelve a mirar si PawnIO y los módulos están.
  int get eventos => _eventos;

  void pedir(AccionPawnio a) {
    if (_ocupado) return;
    _ocupado = true;
    _enviar('pawnio:${a.name}');
    notifyListeners();
  }

  void abrirSitio() => _enviar(urlPawnio);

  /// `{'evento': 'pawnio', 'accion': 'instalar'|'quitar', 'codigo': n}` del lector.
  void recibirEvento(Map<String, Object?> m) {
    final codigo = m['codigo'] as int? ?? codigoFalloLanzar;
    final instalar = m['accion'] == AccionPawnio.instalar.name;
    _ocupado = false;
    _eventos++;
    if (codigo == codigoCancelado) {
      // Todo queda como estaba.
    } else if (codigo == 0) {
      guardarPawnioHabilitado(instalar, _almacen);
      _codigo = instalar ? 0 : null;
    } else {
      _codigo = codigo;
    }
    notifyListeners();
  }

  /// La muestra trae `'pawnio'`: la lectura o null.
  void recibirMuestra(Map<String, Object?> m) {
    final l = LecturaPawnio.desde(m['pawnio']);
    final antes = _lectura;
    _lectura = l;
    final igual = antes?.estado == l?.estado && antes?.version == l?.version && antes?.paqueteC?.round() == l?.paqueteC?.round();
    if (!igual) notifyListeners();
  }
}
