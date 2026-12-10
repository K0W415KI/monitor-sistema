// Grados del procesador con PawnIO (opcional): la app no habla con el driver. El helper `monitor_sensores.exe`
// (tarea 7) corre elevado como tarea programada y publica las lecturas en una sección de memoria dentro de un espacio de
// nombres privado; acá se la lee sin elevar. Activar o quitar el helper pide UAC, sólo tras un clic en Ajustes.
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../nativo.dart';
import '../preferencias.dart';
import '../registro_local.dart';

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

/// El instalador oficial de PawnIO 2.2.0, sin modificar (el autor permite redistribuirlo así). Lo agrega
/// tool/publicar.ps1; en una compilación sin él, Ajustes ofrece ir a pawnio.eu.
const instaladorPawnio = r'pawnio-instalador\PawnIO_setup.exe';
const sha256InstaladorPawnio = '1f519a22e47187f70a1379a48ca604981c4fcf694f4e65b734aaa74a9fba3032';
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

/// No está el instalador de PawnIO en el paquete, o no es el oficial: no se ejecuta.
const codigoSinInstalador = -6, codigoInstaladorAlterado = -7;

/// PawnIO quedó instalado, pero Windows pide reiniciar (ERROR_SUCCESS_REBOOT_REQUIRED).
const codigoReiniciar = 3010;

/// Los errores de Windows que devuelve el instalador de PawnIO van sumados a esto, para no confundirlos con los códigos
/// del helper.
const baseCodigoInstalador = 10000;

/// El código es de una instalación de PawnIO que no se hizo.
bool falloInstalador(int? c) => c != null && (c == codigoSinInstalador || c == codigoInstaladorAlterado || c > baseCodigoInstalador);

// ---------- Memoria compartida (contrato de la tarea 7) ----------
const _magia = 0x5353444D, versionCompartida = 1, _sinDato = -32768, tamCompartida = 160;

/// Más viejo que esto, el helper dejó de publicar (publica cada 2 s; contrato de la tarea 7: «unos 6 s»).
const vencidaMsPawnio = 6000;

enum EstadoPawnio { noInstalado, sinHabilitar, sinModulos, esperando, activo, desactualizado, error }

class LecturaPawnio {
  const LecturaPawnio({this.paqueteC, this.tjMaxC, this.nucleosC = const [], required this.estado, required this.version, this.fabricante = 0});

  /// Grados del paquete (Intel) o Tctl (AMD); null si no hay dato.
  final double? paqueteC, tjMaxC;

  /// Por núcleo físico en Intel (en el orden de `GetLogicalProcessorInformationEx`); por CCD en AMD. Cada posición se
  /// conserva: null = ese núcleo no tuvo dato.
  final List<double?> nucleosC;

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
      nucleosC: [for (final x in (m['nucleos'] as List? ?? const [])) x is num ? x.toDouble() : null],
      estado: m['estado'] as int? ?? 0,
      version: m['version'] as int? ?? 0,
      fabricante: m['fabricante'] as int? ?? 0,
    );
  }
}

/// Interpreta los 160 bytes copiados de la sección. null si la magia no coincide, si la `secuencia` es impar (el helper
/// estaba escribiendo: reintentar) o si la marca tiene más de [vencidaMsPawnio] (6 s). Con otra versión devuelve la lectura sin valores,
/// para marcar `desactualizado`.
LecturaPawnio? parsearCompartida(Uint8List b, int ahoraMs) {
  if (b.length < tamCompartida) return null;
  final d = ByteData.sublistView(b);
  if (d.getUint32(0, Endian.little) != _magia) return null;
  if (d.getUint32(8, Endian.little).isOdd) return null;
  final version = d.getUint16(4, Endian.little), estado = d.getUint16(6, Endian.little), fabricante = d.getUint32(12, Endian.little);
  final marca = d.getUint64(16, Endian.little);
  if ((ahoraMs - marca).abs() > vencidaMsPawnio) return null;
  if (version != versionCompartida) return LecturaPawnio(estado: estado, version: version, fabricante: fabricante);
  double? grados(int off) {
    final v = d.getInt16(off, Endian.little);
    return v == _sinDato ? null : v / 10;
  }

  final n = d.getUint16(28, Endian.little).clamp(0, 64);
  return LecturaPawnio(
    paqueteC: grados(24),
    tjMaxC: grados(26),
    nucleosC: [for (var i = 0; i < n; i++) grados(30 + 2 * i)],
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
/// lo mismo; en AMD PawnIO da CCD y no núcleos, así que quedan los de HWiNFO. [topologia]: los núcleos físicos del
/// equipo ([topologiaNucleos]), para nombrarlos y emparejar el uso (ver [nucleosPawnio]).
Map<String, Object?> combinarTemperaturas(LecturaPawnio? p, Map<String, Object?> hw, [List<NucleoFisico> topologia = const []]) {
  if (p == null || !p.util) return hw;
  final hwOk = hw['ok'] == true;
  final paquete = p.paqueteC ?? (hwOk ? hw['cpuTemp'] as double? : null);
  final fuente = p.paqueteC != null || !hwOk ? 'pawnio' : hw['fuente'] ?? 'hwinfo';
  final nucleos = p.fabricante == 1 && p.nucleosC.any((x) => x != null)
      ? nucleosPawnio(p.nucleosC, topologia)
      : (hwOk ? hw['nucleos'] as List? ?? const [] : const []);
  return {'ok': paquete != null || nucleos.isNotEmpty, 'fuente': fuente, 'cpuTemp': paquete, 'nucleos': nucleos};
}

/// Grados por núcleo del helper con nombre y procesadores lógicos: `[nombre, grados, null, [lógicos]]`. La posición i
/// del helper es el registro i de `GetLogicalProcessorInformationEx(RelationProcessorCore)` (la misma API y el mismo
/// orden), así que un núcleo sin dato queda en su lugar (grados null) y no corre a los demás. Con clases de eficiencia
/// distintas (Intel híbrido) se llaman «P-core n» (la clase mayor) y «E-core n»; si son todas iguales, «Core n». El uso
/// de cada núcleo es el promedio de sus lógicos (`Muestra.desde`), no el reparto «P primero» de HWiNFO.
List<List<Object?>> nucleosPawnio(List<double?> grados, List<NucleoFisico> topologia) {
  final clases = {for (final n in topologia) n.eficiencia};
  final hibrido = clases.length > 1;
  final claseP = clases.isEmpty ? 0 : clases.reduce((a, b) => a > b ? a : b);
  var p = 0, e = 0;
  return [
    for (var i = 0; i < grados.length; i++)
      if (i < topologia.length)
        [
          !hibrido ? 'Core $i' : (topologia[i].eficiencia == claseP ? 'P-core ${p++}' : 'E-core ${e++}'),
          grados[i],
          null,
          topologia[i].logicos,
        ]
      else
        ['Core $i', grados[i]],
  ];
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

  @override
  Uint8List? leerBytes() => _cerrada ? null : copiarConSeqlock(() => (_vista + 8).cast<Uint32>().value, () => Uint8List.fromList(_vista.asTypedList(tamCompartida)));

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

/// Seqlock (hasta 4 intentos): [secuencia] impar → reintentar; [copiar]; la copia vale si la secuencia no cambió y si
/// sus bytes 8–11 son esa misma secuencia par (así una copia hecha a medias de una escritura no pasa).
Uint8List? copiarConSeqlock(int Function() secuencia, Uint8List Function() copiar) {
  for (var i = 0; i < 4; i++) {
    final antes = secuencia();
    if (antes.isOdd) continue;
    final copia = copiar();
    if (copia.length < 12 || ByteData.sublistView(copia).getUint32(8, Endian.little) != antes) continue;
    if (secuencia() == antes) return copia;
  }
  return null;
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

  /// Lecturas seguidas con el PCI ocupado (estado 6): el helper repite los últimos grados buenos; pasadas
  /// [maxOcupadas] ya no se muestran como vivos.
  int _ocupadas = 0;
  static const maxOcupadas = 5;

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
    if (l == null) return null;
    _ultimaBuena = ahora;
    _ocupadas = l.estado == 6 ? _ocupadas + 1 : 0;
    if (_ocupadas > maxOcupadas) {
      return LecturaPawnio(tjMaxC: l.tjMaxC, estado: l.estado, version: l.version, fabricante: l.fabricante);
    }
    return l;
  }

  void cerrar() {
    _fuente?.cerrar();
    _fuente = null;
  }

  /// Tras instalar o quitar el helper: cierra la sección (la vieja deja de leerse en el acto) y vuelve a intentar
  /// abrirla en la próxima lectura, sin esperar los 30 s.
  void reintentarYa() {
    cerrar();
    _ultimoIntento = null;
  }
}

// ---------- Instalación y módulos ----------

/// PawnIO instalado según su clave Uninstall (la misma que mira el helper).
bool pawnioInstalado() {
  const clave = r'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO';
  return registro(clave, 'DisplayName') != null || registro(clave, 'DisplayVersion') != null;
}

/// Versión instalada de PawnIO según su clave Uninstall, o null.
String? versionPawnio() => registro(r'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO', 'DisplayVersion');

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
    return lanzar(sinPrefijoLargo(a.ruta() ?? exe), parametros);
  } finally {
    a.cerrar();
  }
}

/// Quita el prefijo `\\?\` (y `\\?\UNC\`) de una ruta: ShellExecuteExW no lo acepta bien.
String sinPrefijoLargo(String r) {
  if (r.startsWith(r'\\?\UNC\')) return '\\\\${r.substring(8)}';
  return r.startsWith(r'\\?\') ? r.substring(4) : r;
}

/// Argumentos del helper. En `--instalar "<dir>"` una barra final antes de la comilla la escaparía: se quita (y las
/// comillas, que no existen en rutas de Windows).
String parametrosHelper(AccionPawnio accion, String dir) {
  if (accion == AccionPawnio.driver) throw ArgumentError.value(accion, 'accion', 'no es del helper');
  if (accion == AccionPawnio.quitar) return '--quitar';
  var d = sinPrefijoLargo(dir).replaceAll('"', '');
  while (d.endsWith(r'\')) {
    d = d.substring(0, d.length - 1);
  }
  return '--instalar "$d"';
}

/// `pawnio:instalar` / `pawnio:quitar` desde el isolate del lector: corre el helper de la carpeta de la app con UAC, en
/// un isolate aparte (la espera bloquea), y devuelve su código.
Future<int> ejecutarAccionPawnio(AccionPawnio accion) {
  final dir = _dirApp;
  if (accion == AccionPawnio.driver) {
    final setup = '$dir\\$instaladorPawnio', ventana = ventanaPropiaAdelante();
    return Isolate.run(() => instalarDriverPawnio(setup, (e, p) => abrirElevado(e, p, ventana: ventana)));
  }
  final exe = '$dir\\$exeHelperSensores';
  final parametros = parametrosHelper(accion, dir);
  final esperado = sha256EsperadoHelper();
  final ventana = ventanaPropiaAdelante();
  return Isolate.run(() => lanzarHelperVerificado(exe, parametros, esperado: esperado, lanzar: (e, p) => abrirElevado(e, p, ventana: ventana)));
}

/// Corre el instalador oficial de PawnIO en silencio (lo que es y sus condiciones ya se mostraron en la confirmación),
/// con el mismo control que el helper: sólo si su SHA-256 es el esperado.
int instalarDriverPawnio(String setup, int Function(String exe, String parametros) lanzar, {String esperado = sha256InstaladorPawnio}) {
  var corrio = false;
  final c = lanzarHelperVerificado(setup, '-install -silent', esperado: esperado, lanzar: (e, p) {
    corrio = true;
    return lanzar(e, p);
  });
  if (!corrio) return c == codigoHelperAlterado ? codigoInstaladorAlterado : codigoSinInstalador;
  // 0, reiniciar y lo propio de abrirElevado (cancelado, no se pudo lanzar) pasan tal cual.
  return c == 0 || c == codigoReiniciar || c == codigoCancelado || c == codigoFalloLanzar ? c : baseCodigoInstalador + (c & 0xFFFF);
}

/// Lo que Ajustes necesita saber para elegir el estado y que la interfaz no puede mirar (registro, archivos, SHA-256).
/// Se calcula en el isolate del lector.
Map<String, Object?> disponibilidadPawnio({AlmacenPref? almacen, String? dirApp}) => {
      'evento': 'pawnioDisponible',
      'instalado': pawnioInstalado(),
      'instalador': File('${dirApp ?? _dirApp}\\$instaladorPawnio').existsSync(),
      'modulos': hayModulosPawnio(dirApp),
      'habilitado': leerPawnioHabilitado(almacen),
    };

/// `instalar` y `quitar` son del lector (el helper); `driver` instala PawnIO.
enum AccionPawnio { instalar, quitar, driver }

/// Atiende los mensajes `pawnio:*` en el isolate del lector. `pawnio:revisar` (y el arranque) manda la disponibilidad;
/// `pawnio:instalar` / `pawnio:quitar` corren el helper (una acción a la vez), guardan `Sensores` si salió bien,
/// avisan a [alTerminar] (el lector reabre la sección) y mandan el resultado y la disponibilidad nueva.
class ServicioPawnio {
  ServicioPawnio({
    required this.enviar,
    Future<int> Function(AccionPawnio)? ejecutar,
    Map<String, Object?> Function()? disponibilidad,
    this.almacen,
    this.alTerminar,
  })  : _ejecutar = ejecutar ?? ejecutarAccionPawnio,
        _disponibilidad = disponibilidad ?? (() => disponibilidadPawnio(almacen: almacen));

  final void Function(Map<String, Object?>) enviar;
  final Future<int> Function(AccionPawnio) _ejecutar;
  final Map<String, Object?> Function() _disponibilidad;
  final AlmacenPref? almacen;
  final void Function()? alTerminar;
  bool _ocupado = false;

  void anunciar() {
    try {
      enviar(_disponibilidad());
    } catch (_) {
      // Sin registro o sin carpeta: Ajustes sigue con lo último que supo.
    }
  }

  /// true si [m] era un mensaje `pawnio:` (conocido o no: nunca se abre como URI).
  bool atender(Object? m) {
    if (m is! String || !m.startsWith('pawnio:')) return false;
    final nombre = m.substring(7);
    if (nombre == 'revisar') {
      anunciar();
      return true;
    }
    final accion = AccionPawnio.values.asNameMap()[nombre];
    if (accion == null || _ocupado) return true;
    _ocupado = true;
    _correr(accion);
    return true;
  }

  /// Pase lo que pase (el helper, el guardado o el aviso lanzan), el evento sale con un código y [_ocupado] se libera:
  /// si no, los botones de Ajustes quedarían deshabilitados para siempre.
  Future<void> _correr(AccionPawnio accion) async {
    var codigo = codigoFalloLanzar;
    try {
      try {
        codigo = await _ejecutar(accion);
      } catch (e) {
        anotar('PawnIO: ${accion.name} lanzó ${describir(e)}', name: 'pawnio');
        codigo = codigoFalloLanzar;
      }
      anotar('PawnIO: ${accion.name} terminó con el código $codigo', name: 'pawnio');
      if (codigo == 0 && accion != AccionPawnio.driver) guardarPawnioHabilitado(accion == AccionPawnio.instalar, almacen);
      if (codigo != codigoCancelado) alTerminar?.call();
    } catch (_) {
      if (codigo == 0) codigo = codigoFalloLanzar;
    } finally {
      _ocupado = false;
      try {
        enviar({'evento': 'pawnio', 'accion': accion.name, 'codigo': codigo});
        anunciar();
      } catch (_) {}
    }
  }
}
