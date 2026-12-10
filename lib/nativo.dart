// Llamadas directas a la API de Windows con dart:ffi (sin dependencias de terceros).
// Todo lo de este archivo corre en el isolate del lector, nunca en el de la interfaz.
import 'dart:ffi';
import 'dart:io' show Directory, Platform;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final _k32 = DynamicLibrary.open('kernel32.dll');
final _ntdll = DynamicLibrary.open('ntdll.dll');
final _shell32 = DynamicLibrary.open('shell32.dll');
final _advapi = DynamicLibrary.open('advapi32.dll');
final _user32 = DynamicLibrary.open('user32.dll');
final _powrprof = DynamicLibrary.open('powrprof.dll');

final _getSystemTimes = _k32.lookupFunction<Int32 Function(Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
    int Function(Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>('GetSystemTimes');
final _globalMemoryStatusEx = _k32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('GlobalMemoryStatusEx');
final _getSystemPowerStatus = _k32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('GetSystemPowerStatus');
final _getDiskFreeSpaceEx = _k32.lookupFunction<Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
    int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>('GetDiskFreeSpaceExW');
final _openFileMapping = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Pointer<Utf16>), int Function(int, int, Pointer<Utf16>)>('OpenFileMappingW');
final _mapViewOfFile = _k32.lookupFunction<Pointer<Uint8> Function(IntPtr, Uint32, Uint32, Uint32, IntPtr),
    Pointer<Uint8> Function(int, int, int, int, int)>('MapViewOfFile');
final _unmapViewOfFile = _k32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('UnmapViewOfFile');
final _closeHandle = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _ntQuerySystemInformation = _ntdll.lookupFunction<Int32 Function(Int32, Pointer<Uint8>, Uint32, Pointer<Uint32>),
    int Function(int, Pointer<Uint8>, int, Pointer<Uint32>)>('NtQuerySystemInformation');
final _shellExecute = _shell32.lookupFunction<IntPtr Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Int32),
    int Function(int, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, int)>('ShellExecuteW');
final _regSetKeyValue = _advapi.lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Void>, Uint32),
    int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Void>, int)>('RegSetKeyValueW');
final _regDeleteKeyValue = _advapi.lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>), int Function(int, Pointer<Utf16>, Pointer<Utf16>)>('RegDeleteKeyValueW');
final _regGetValue = _advapi.lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32, Pointer<Uint32>, Pointer<Uint8>, Pointer<Uint32>),
    int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Uint8>, Pointer<Uint32>)>('RegGetValueW');

final _getSystemMetrics = _user32.lookupFunction<Int32 Function(Int32), int Function(int)>('GetSystemMetrics');

/// true si la sesión es de Escritorio remoto: ahí Windows dibuja por software y conviene no animar.
bool sesionRemota() => _getSystemMetrics(0x1000) != 0; // SM_REMOTESESSION

// Buffers reutilizados: se reservan una vez y viven lo que vive el isolate.
final _t3 = calloc<Uint64>(3);
final _mem = calloc<Uint8>(64);
final _pwr = calloc<Uint8>(12);
final _disk = calloc<Uint64>(3);
final _retLen = calloc<Uint32>();

class Tiempos {
  final int idle, total;
  const Tiempos(this.idle, this.total);
}

/// Tiempos acumulados del sistema (idle y kernel+user) en unidades de 100 ns.
Tiempos tiemposSistema() {
  _getSystemTimes(_t3, _t3 + 1, _t3 + 2);
  return Tiempos(_t3[0], _t3[1] + _t3[2]);
}

class Memoria {
  final int total, libre, comTotal, comLibre;
  const Memoria(this.total, this.libre, this.comTotal, this.comLibre);
}

Memoria memoria() {
  _mem.cast<Uint32>()[0] = 64;
  _globalMemoryStatusEx(_mem);
  final q = _mem.cast<Uint64>();
  return Memoria(q[1], q[2], q[3], q[4]);
}

class Energia {
  final bool enchufada;
  final int porcentaje; // 255 = desconocido
  final int segundosRestantes; // -1 = desconocido
  const Energia(this.enchufada, this.porcentaje, this.segundosRestantes);
}

Energia energia() {
  _getSystemPowerStatus(_pwr);
  final rest = _pwr.cast<Uint32>()[1];
  return Energia(_pwr[0] == 1, _pwr[2], rest == 0xFFFFFFFF ? -1 : rest);
}

/// (libres, total) en bytes de una unidad, por ejemplo r'C:\'.
(int, int) espacio(String raiz) {
  final p = raiz.toNativeUtf16();
  try {
    _getDiskFreeSpaceEx(p, _disk, _disk + 1, _disk + 2);
    return (_disk[0], _disk[1]);
  } finally {
    calloc.free(p);
  }
}

final _getLogicalDrives = _k32.lookupFunction<Uint32 Function(), int Function()>('GetLogicalDrives');
final _getDriveType = _k32.lookupFunction<Uint32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('GetDriveTypeW');

/// Letras de las unidades fijas (discos internos), por ejemplo ['C', 'D'].
List<String> unidadesFijas() {
  final mascara = _getLogicalDrives();
  final out = <String>[];
  for (var i = 0; i < 26; i++) {
    if (mascara & (1 << i) == 0) continue;
    final letra = String.fromCharCode(65 + i);
    final p = '$letra:\\'.toNativeUtf16();
    try {
      if (_getDriveType(p) == 3) out.add(letra); // DRIVE_FIXED
    } finally {
      calloc.free(p);
    }
  }
  return out;
}

const hklm = 0x80000002, hkcu = 0x80000001;

String? registro(String clave, String valor, {int raiz = hklm}) {
  final k = clave.toNativeUtf16(), v = valor.toNativeUtf16(), buf = calloc<Uint8>(512), len = calloc<Uint32>()..value = 512;
  try {
    const rrfRtRegSz = 0x00000002;
    final r = _regGetValue(raiz, k, v, rrfRtRegSz, nullptr, buf, len);
    return r == 0 ? buf.cast<Utf16>().toDartString().trim() : null;
  } finally {
    calloc.free(k);
    calloc.free(v);
    calloc.free(buf);
    calloc.free(len);
  }
}

final _getSystemFirmwareTable = _k32.lookupFunction<Uint32 Function(Uint32, Uint32, Pointer<Uint8>, Uint32), int Function(int, int, Pointer<Uint8>, int)>('GetSystemFirmwareTable');

/// Estructuras SMBIOS del firmware, sin el encabezado de 8 bytes que agrega Windows; null si no hay.
Uint8List? tablaSmbios() {
  const rsmb = 0x52534D42; // 'RSMB'
  final n = _getSystemFirmwareTable(rsmb, 0, nullptr, 0);
  if (n <= 8) return null;
  final buf = calloc<Uint8>(n);
  try {
    final leidos = _getSystemFirmwareTable(rsmb, 0, buf, n);
    if (leidos <= 8 || leidos > n) return null;
    final largo = (buf + 4).cast<Uint32>().value; // RawSMBIOSData.Length
    return Uint8List.fromList(buf.asTypedList(leidos).sublist(8, largo < leidos - 8 ? 8 + largo : leidos));
  } finally {
    calloc.free(buf);
  }
}

int? registroDword(String clave, String valor) {
  final k = clave.toNativeUtf16(), v = valor.toNativeUtf16(), buf = calloc<Uint32>(), len = calloc<Uint32>()..value = 4;
  try {
    const hklm = 0x80000002, rrfRtDword = 0x00000018;
    return _regGetValue(hklm, k, v, rrfRtDword, nullptr, buf.cast(), len) == 0 ? buf.value : null;
  } finally {
    calloc.free(k);
    calloc.free(v);
    calloc.free(buf);
    calloc.free(len);
  }
}

final _callNtPowerInformation = _powrprof.lookupFunction<Int32 Function(Int32, Pointer<Void>, Uint32, Pointer<Uint32>, Uint32),
    int Function(int, Pointer<Void>, int, Pointer<Uint32>, int)>('CallNtPowerInformation');

/// Frecuencia nominal (base) del procesador en MHz: el mayor MaxMhz de PROCESSOR_POWER_INFORMATION.
int? mhzBase() {
  final n = Platform.numberOfProcessors, buf = calloc<Uint32>(6 * n);
  try {
    if (_callNtPowerInformation(11, nullptr, 0, buf, 24 * n) != 0) return null; // ProcessorInformation
    var m = 0;
    for (var i = 0; i < n; i++) {
      if (buf[i * 6 + 1] > m) m = buf[i * 6 + 1];
    }
    return m == 0 ? null : m;
  } finally {
    calloc.free(buf);
  }
}

/// Escribe un texto (REG_SZ) en HKCU.
bool escribirRegistro(String clave, String valor, String dato) {
  final k = clave.toNativeUtf16(), v = valor.toNativeUtf16(), d = dato.toNativeUtf16();
  try {
    return _regSetKeyValue(hkcu, k, v, 1, d.cast(), (dato.length + 1) * 2) == 0;
  } finally {
    calloc.free(k);
    calloc.free(v);
    calloc.free(d);
  }
}

bool borrarRegistro(String clave, String valor) {
  final k = clave.toNativeUtf16(), v = valor.toNativeUtf16();
  try {
    final r = _regDeleteKeyValue(hkcu, k, v);
    return r == 0 || r == 2; // 2 = no existía
  } finally {
    calloc.free(k);
    calloc.free(v);
  }
}

/// Abre un archivo o URI con el shell (p. ej. `ms-settings:storagesense`).
bool abrir(String archivo, {String? parametros, int mostrar = 7}) {
  final op = 'open'.toNativeUtf16(), f = archivo.toNativeUtf16(), p = (parametros ?? '').toNativeUtf16();
  try {
    return _shellExecute(0, op, f, p, nullptr, mostrar) > 32;
  } finally {
    calloc.free(op);
    calloc.free(f);
    calloc.free(p);
  }
}

final _shGetKnownFolderPath = _shell32.lookupFunction<Int32 Function(Pointer<Uint8>, Uint32, IntPtr, Pointer<Pointer<Utf16>>),
    int Function(Pointer<Uint8>, int, int, Pointer<Pointer<Utf16>>)>('SHGetKnownFolderPath');
final _coTaskMemFree = DynamicLibrary.open('ole32.dll').lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('CoTaskMemFree');

/// `FOLDERID_Downloads` {374DE290-123F-4565-9164-39C4925E467B} como GUID en memoria (campos little-endian).
const _folderIdDownloads = [0x90, 0xE2, 0x4D, 0x37, 0x3F, 0x12, 0x65, 0x45, 0x91, 0x64, 0x39, 0xC4, 0x92, 0x5E, 0x46, 0x7B];

/// Carpeta Descargas del usuario (`SHGetKnownFolderPath`); si Windows no la da, `%USERPROFILE%\Downloads`.
String carpetaDescargas() {
  final guid = calloc<Uint8>(16), salida = calloc<Pointer<Utf16>>();
  try {
    for (var i = 0; i < 16; i++) {
      guid[i] = _folderIdDownloads[i];
    }
    final hr = _shGetKnownFolderPath(guid, 0, 0, salida);
    final p = salida.value;
    String? ruta;
    if (hr == 0 && p != nullptr) ruta = p.toDartString();
    if (p != nullptr) _coTaskMemFree(p.cast());
    if (ruta != null && ruta.isNotEmpty) return ruta;
  } finally {
    calloc.free(guid);
    calloc.free(salida);
  }
  return '${Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path}${Platform.pathSeparator}Downloads';
}

// ---------- Procesos y núcleos con NtQuerySystemInformation ----------
class Proc {
  final int pid, ppid, creado, cpu100ns, workingSet, wsPrivado, fallosDuros, fallos, privados, ioLeido, ioEscrito, ioOtro, sesion;
  final String nombre;
  const Proc({
    required this.pid,
    required this.nombre,
    required this.cpu100ns,
    required this.workingSet,
    this.ppid = 0,
    this.creado = 0,
    this.wsPrivado = 0,
    this.fallosDuros = 0,
    this.fallos = 0,
    this.privados = 0,
    this.ioLeido = 0,
    this.ioEscrito = 0,
    this.ioOtro = 0,
    this.sesion = 0,
  });
}

int _cap = 1 << 20;
Pointer<Uint8> _buf = calloc<Uint8>(_cap);

int _query(int clase, {int? largo}) {
  // Tope de crecimiento: si Windows sigue rechazando el tamaño, se abandona la lectura en vez de crecer sin fin.
  for (var intento = 0; intento < 6; intento++) {
    final n = largo ?? _cap;
    final st = _ntQuerySystemInformation(clase, _buf, n, _retLen);
    if (st == 0) return _retLen.value;
    if (largo != null || st != -0x3FFFFFFC || _cap >= 64 << 20) return -1; // 0xC0000004 STATUS_INFO_LENGTH_MISMATCH
    final pedido = _retLen.value + (64 << 10);
    _cap = pedido > _cap * 2 ? pedido : _cap * 2;
    calloc.free(_buf);
    _buf = calloc<Uint8>(_cap);
  }
  return -1;
}

/// Una sola llamada devuelve todos los procesos con su tiempo de CPU y memoria.
List<Proc> procesos() {
  if (_query(5) < 0) return const [];
  final out = <Proc>[];
  var off = 0;
  while (true) {
    final e = _buf + off;
    final next = e.cast<Uint32>()[0];
    final user = (e + 0x28).cast<Int64>().value, kernel = (e + 0x30).cast<Int64>().value;
    final nameLen = (e + 0x38).cast<Uint16>().value;
    final namePtr = (e + 0x40).cast<Pointer<Uint16>>().value;
    final pid = (e + 0x50).cast<IntPtr>().value;
    final ws = (e + 0x90).cast<IntPtr>().value;
    int i64(int o) => (e + o).cast<Int64>().value;
    int u32(int o) => (e + o).cast<Uint32>().value;
    final nombre = pid == 0 ? 'Inactivo' : (nameLen == 0 || namePtr == nullptr ? 'System' : String.fromCharCodes(namePtr.asTypedList(nameLen ~/ 2)));
    out.add(Proc(
      pid: pid,
      nombre: nombre.toLowerCase().endsWith('.exe') ? nombre.substring(0, nombre.length - 4) : nombre,
      cpu100ns: user + kernel,
      workingSet: ws,
      ppid: (e + 0x58).cast<IntPtr>().value,
      creado: i64(0x20),
      wsPrivado: (e + 0x08).cast<IntPtr>().value,
      fallosDuros: u32(0x10),
      fallos: u32(0x80),
      privados: (e + 0xC8).cast<IntPtr>().value,
      ioLeido: i64(0xE8),
      ioEscrito: i64(0xF0),
      ioOtro: i64(0xF8),
      sesion: u32(0x64),
    ));
    if (next == 0) break;
    off += next;
  }
  return out;
}

final _openProcess = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
final _queryFullName = _k32.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
    int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)>('QueryFullProcessImageNameW');
final _getLastInputInfo = _user32.lookupFunction<Int32 Function(Pointer<Uint32>), int Function(Pointer<Uint32>)>('GetLastInputInfo');
final _getTickCount = _k32.lookupFunction<Uint32 Function(), int Function()>('GetTickCount');
final _getForegroundWindow = _user32.lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
final _getWindowThreadProcessId = _user32.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
final _shQueryUserNotificationState = _shell32.lookupFunction<Int32 Function(Pointer<Int32>), int Function(Pointer<Int32>)>('SHQueryUserNotificationState');

/// Ruta completa del ejecutable de un proceso, o null si no se puede abrir (protegido o ya terminó).
String? rutaImagen(int pid) {
  final h = _openProcess(0x1000, 0, pid); // PROCESS_QUERY_LIMITED_INFORMATION
  if (h == 0) return null;
  final buf = calloc<Uint16>(1024).cast<Utf16>(), len = calloc<Uint32>()..value = 1024;
  try {
    return _queryFullName(h, 0, buf, len) == 0 ? null : buf.toDartString(length: len.value);
  } finally {
    _closeHandle(h);
    calloc.free(buf);
    calloc.free(len);
  }
}

/// PID del proceso dueño de la ventana en primer plano (sólo el PID: nunca el título).
int? pidPrimerPlano() {
  final w = _getForegroundWindow();
  if (w == 0) return null;
  final p = calloc<Uint32>();
  try {
    _getWindowThreadProcessId(w, p);
    return p.value == 0 ? null : p.value;
  } finally {
    calloc.free(p);
  }
}

/// Segundos desde la última entrada de teclado o ratón del usuario.
int segundosSinEntrada() {
  final p = calloc<Uint32>(2);
  try {
    p[0] = 8; // cbSize
    if (_getLastInputInfo(p) == 0) return 0;
    final ms = (_getTickCount() - p[1]) & 0xFFFFFFFF;
    return ms ~/ 1000;
  } finally {
    calloc.free(p);
  }
}

/// true si hay una aplicación a pantalla completa, presentación o juego Direct3D en primer plano.
bool pantallaCompletaActiva() {
  final p = calloc<Int32>();
  try {
    if (_shQueryUserNotificationState(p) != 0) return false;
    return p.value == 2 || p.value == 3 || p.value == 4; // BUSY, D3D FULL SCREEN, PRESENTATION MODE
  } finally {
    calloc.free(p);
  }
}

/// Tiempos por procesador lógico: lista de (idle, total).
List<Tiempos> tiemposNucleos() {
  // El largo debe ser múltiplo exacto de la estructura (48 bytes por procesador lógico).
  final n = _query(8, largo: Platform.numberOfProcessors * 48);
  if (n < 0) return const [];
  final out = <Tiempos>[];
  for (var i = 0; i < n ~/ 48; i++) {
    final q = (_buf + i * 48).cast<Int64>();
    out.add(Tiempos(q[0], q[1] + q[2])); // kernel ya incluye idle
  }
  return out;
}

// ---------- Topología de núcleos físicos ----------

/// Un núcleo físico: su clase de eficiencia (en Intel híbridos, la mayor es la de los P-cores) y los índices de sus
/// procesadores lógicos, en el mismo orden que [tiemposNucleos].
class NucleoFisico {
  const NucleoFisico(this.eficiencia, this.logicos);
  final int eficiencia;
  final List<int> logicos;
}

final _getLogicalProcessorInformationEx = _k32.lookupFunction<Int32 Function(Int32, Pointer<Uint8>, Pointer<Uint32>),
    int Function(int, Pointer<Uint8>, Pointer<Uint32>)>('GetLogicalProcessorInformationEx');
final _getActiveProcessorCount = _k32.lookupFunction<Uint32 Function(Uint16), int Function(int)>('GetActiveProcessorCount');

/// Núcleos físicos con `GetLogicalProcessorInformationEx(RelationProcessorCore)`: la misma API y el mismo orden que usa
/// el helper de sensores para publicar los grados por núcleo (registros con máscara vacía se saltean; tope de 64).
List<NucleoFisico> topologiaNucleos() {
  final tam = calloc<Uint32>();
  Pointer<Uint8> buf = nullptr;
  try {
    _getLogicalProcessorInformationEx(0, nullptr, tam); // RelationProcessorCore = 0
    if (tam.value == 0) return const [];
    buf = calloc<Uint8>(tam.value);
    if (_getLogicalProcessorInformationEx(0, buf, tam) == 0) return const [];
    final bases = <int>[0];
    for (var g = 0; g < 16; g++) {
        bases.add(bases.last + _getActiveProcessorCount(g));
    }
    return parsearTopologia(Uint8List.fromList(buf.asTypedList(tam.value)), bases: bases);
  } finally {
    calloc.free(tam);
    if (buf != nullptr) calloc.free(buf);
  }
}

/// Interpreta los registros `SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX` (offsets de tool/offsets.ps1: Relationship 0,
/// Size 4, Processor 8; en PROCESSOR_RELATIONSHIP, EfficiencyClass 1, GroupCount 22, GroupMask 24; GROUP_AFFINITY de
/// 16 bytes con Mask 0 y Group 8). [bases]: índice del primer procesador lógico de cada grupo.
List<NucleoFisico> parsearTopologia(Uint8List b, {List<int> bases = const [0]}) {
  final d = ByteData.sublistView(b);
  final out = <NucleoFisico>[];
  for (var off = 0; off + 8 <= b.length;) {
    final rel = d.getUint32(off, Endian.little), tam = d.getUint32(off + 4, Endian.little);
    if (tam == 0 || off + tam > b.length) break;
    if (rel == 0 && tam >= 48 && out.length < 64) {
      final eficiencia = d.getUint8(off + 9), grupos = d.getUint16(off + 30, Endian.little);
      if (grupos > 0) {
        final mascara = d.getUint64(off + 32, Endian.little), grupo = d.getUint16(off + 40, Endian.little);
        final base = grupo < bases.length ? bases[grupo] : grupo * 64;
        if (mascara != 0) out.add(NucleoFisico(eficiencia, [for (var i = 0; i < 64; i++) if ((mascara >>> i) & 1 == 1) base + i]));
      }
    }
    off += tam;
  }
  return out;
}

// ---------- Memoria compartida de HWiNFO ----------
class HwLectura {
  final String sensor, etiqueta, unidad;
  final int offValor;
  const HwLectura(this.sensor, this.etiqueta, this.unidad, this.offValor);
}

class HwInfo {
  int _h = 0;
  Pointer<Uint8> _v = nullptr;
  int _ultimoPoll = 0, _quietoDesde = 0;

  bool get abierto => _v != nullptr;

  bool abrir() {
    if (abierto) return true;
    final nombre = r'Global\HWiNFO_SENS_SM2'.toNativeUtf16();
    try {
      _h = _openFileMapping(4, 0, nombre);
      if (_h == 0) return false;
      _v = _mapViewOfFile(_h, 4, 0, 0, 0);
      if (_v == nullptr) {
        _closeHandle(_h);
        _h = 0;
        return false;
      }
      return true;
    } finally {
      calloc.free(nombre);
    }
  }

  void cerrar() {
    if (_v != nullptr) _unmapViewOfFile(_v);
    if (_h != 0) _closeHandle(_h);
    _v = nullptr;
    _h = 0;
  }

  /// true si HWiNFO dejó de actualizar (se cerró o venció la memoria compartida).
  bool get congelado {
    final poll = (_v + 12).cast<Int64>().value;
    final ahora = DateTime.now().millisecondsSinceEpoch;
    if (poll != _ultimoPoll) {
      _ultimoPoll = poll;
      _quietoDesde = ahora;
      return false;
    }
    return ahora - _quietoDesde > 12000;
  }

  int get _offS => _v.cast<Uint32>()[5];
  int get _tamS => _v.cast<Uint32>()[6];
  int get _nS => _v.cast<Uint32>()[7];
  int get offR => _v.cast<Uint32>()[8];
  int get tamR => _v.cast<Uint32>()[9];
  int get nR => _v.cast<Uint32>()[10];

  String _texto(int off, [int largo = 128]) {
    final b = (_v + off).asTypedList(largo);
    final fin = b.indexOf(0);
    return String.fromCharCodes(Uint8List.sublistView(b, 0, fin < 0 ? largo : fin)); // Latin-1
  }

  /// Nombres de todos los sensores: costoso, se llama sólo cuando cambia la cantidad.
  List<HwLectura> indice() {
    final sens = [for (var i = 0; i < _nS; i++) _texto(_offS + i * _tamS + 8 + 128)];
    return [
      for (var i = 0; i < nR; i++)
        HwLectura(sens[(_v + offR + i * tamR + 4).cast<Uint32>().value], _texto(offR + i * tamR + 140), _texto(offR + i * tamR + 268, 16), offR + i * tamR + 284),
    ];
  }

  double valor(int off) => (_v + off).cast<Double>().value;
}

// ---------- SHA-256, archivos bloqueados y ejecución elevada (PawnIO) ----------
final _bcrypt = DynamicLibrary.open('bcrypt.dll');

final _bcryptOpen = _bcrypt.lookupFunction<Int32 Function(Pointer<IntPtr>, Pointer<Utf16>, Pointer<Utf16>, Uint32),
    int Function(Pointer<IntPtr>, Pointer<Utf16>, Pointer<Utf16>, int)>('BCryptOpenAlgorithmProvider');
final _bcryptHash = _bcrypt.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint8>, Uint32, Pointer<Uint8>, Uint32),
    int Function(int, Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Uint8>, int)>('BCryptHash');
final _bcryptClose = _bcrypt.lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>('BCryptCloseAlgorithmProvider');

/// SHA-256 de [datos] con CNG (`BCryptHash`, Windows 10 o posterior).
Uint8List sha256(Uint8List datos) {
  final alg = calloc<IntPtr>(), nombre = 'SHA256'.toNativeUtf16(), entrada = calloc<Uint8>(datos.isEmpty ? 1 : datos.length), salida = calloc<Uint8>(32);
  try {
    if (_bcryptOpen(alg, nombre, nullptr, 0) != 0) throw StateError('BCryptOpenAlgorithmProvider falló');
    try {
      entrada.asTypedList(datos.length).setAll(0, datos);
      final st = _bcryptHash(alg.value, nullptr, 0, entrada, datos.length, salida, 32);
      if (st != 0) throw StateError('BCryptHash falló (0x${(st & 0xFFFFFFFF).toRadixString(16)})');
      return Uint8List.fromList(salida.asTypedList(32));
    } finally {
      _bcryptClose(alg.value, 0);
    }
  } finally {
    calloc.free(alg);
    calloc.free(nombre);
    calloc.free(entrada);
    calloc.free(salida);
  }
}

/// Bytes en hexadecimal, en minúsculas.
String hex(List<int> b) => [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();

final _createFile = _k32.lookupFunction<IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr),
    int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)>('CreateFileW');
final _getFileSizeEx = _k32.lookupFunction<Int32 Function(IntPtr, Pointer<Int64>), int Function(int, Pointer<Int64>)>('GetFileSizeEx');
final _readFile = _k32.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>),
    int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>('ReadFile');
final _getFinalPath = _k32.lookupFunction<Uint32 Function(IntPtr, Pointer<Utf16>, Uint32, Uint32), int Function(int, Pointer<Utf16>, int, int)>(
    'GetFinalPathNameByHandleW');

/// Un archivo abierto para leer que, mientras siga abierto, nadie puede escribir, renombrar ni borrar
/// (`FILE_SHARE_READ` solamente).
class ArchivoBloqueado {
  ArchivoBloqueado._(this._h);
  int _h;

  static ArchivoBloqueado? abrir(String ruta) {
    final r = ruta.toNativeUtf16();
    try {
      const genericRead = 0x80000000, fileShareRead = 1, openExisting = 3, normal = 0x80;
      final h = _createFile(r, genericRead, fileShareRead, nullptr, openExisting, normal, 0);
      return h == -1 || h == 0 ? null : ArchivoBloqueado._(h);
    } finally {
      calloc.free(r);
    }
  }

  /// Todo el contenido, leído por este mismo handle (lo que se hashea es lo que queda bloqueado). Tope: 64 MB.
  Uint8List? leer() {
    final tam = calloc<Int64>(), leidos = calloc<Uint32>();
    Pointer<Uint8> buf = nullptr;
    try {
      if (_getFileSizeEx(_h, tam) == 0 || tam.value > 64 << 20) return null;
      final n = tam.value;
      buf = calloc<Uint8>(n == 0 ? 1 : n);
      var total = 0;
      while (total < n) {
        if (_readFile(_h, buf + total, n - total, leidos, nullptr) == 0 || leidos.value == 0) return null;
        total += leidos.value;
      }
      return Uint8List.fromList(buf.asTypedList(n));
    } finally {
      calloc.free(tam);
      calloc.free(leidos);
      if (buf != nullptr) calloc.free(buf);
    }
  }

  /// Ruta actual del archivo abierto (sin el prefijo `\\?\`), o null.
  String? ruta() {
    final buf = calloc<Uint16>(1024).cast<Utf16>();
    try {
      final n = _getFinalPath(_h, buf, 1024, 0); // FILE_NAME_NORMALIZED | VOLUME_NAME_DOS
      if (n == 0 || n >= 1024) return null;
      final r = buf.toDartString(length: n);
      if (r.startsWith(r'\\?\UNC\')) return '\\\\${r.substring(8)}';
      return r.startsWith(r'\\?\') ? r.substring(4) : r;
    } finally {
      calloc.free(buf);
    }
  }

  void cerrar() {
    if (_h != 0) _closeHandle(_h);
    _h = 0;
  }
}

final _getCurrentProcessId = _k32.lookupFunction<Uint32 Function(), int Function()>('GetCurrentProcessId');

/// La ventana en primer plano si es de este proceso (para que el UAC salga adelante), o 0.
int ventanaPropiaAdelante() {
  final w = _getForegroundWindow();
  if (w == 0) return 0;
  final p = calloc<Uint32>();
  try {
    _getWindowThreadProcessId(w, p);
    return p.value == _getCurrentProcessId() ? w : 0;
  } finally {
    calloc.free(p);
  }
}

/// Ejecuta [exe] con [parametros] pidiendo elevación, espera a que termine y devuelve su código de salida. −1 si el
/// usuario canceló el UAC (error 1223); −4 si no se pudo lanzar o si el ejecutable no trae la exportación (pruebas).
///
/// Lo hace `MonitorAbrirElevado`, exportada por `monitor_sistema.exe` (windows/runner/sha256_sensores.cpp):
/// `ShellExecuteExW` (verbo `runas`) y `GetLastError` se llaman en C++, y la llamada FFI **no** es hoja, así que la
/// espera del UAC no frena el recolector de los otros isolates. Bloquea hasta que el proceso termina: llamarla en un
/// isolate aparte.
int abrirElevado(String exe, String parametros, {int ventana = 0}) {
  final f = _abrirElevadoNativo;
  if (f == null) return -4;
  final e = exe.toNativeUtf16(), p = parametros.toNativeUtf16();
  try {
    return f(e, p, ventana);
  } finally {
    calloc.free(e);
    calloc.free(p);
  }
}

final int Function(Pointer<Utf16>, Pointer<Utf16>, int)? _abrirElevadoNativo = () {
  try {
    final exe = DynamicLibrary.executable();
    if (!exe.providesSymbol('MonitorAbrirElevado')) return null;
    return exe.lookupFunction<Int32 Function(Pointer<Utf16>, Pointer<Utf16>, IntPtr), int Function(Pointer<Utf16>, Pointer<Utf16>, int)>(
        'MonitorAbrirElevado');
  } catch (_) {
    return null;
  }
}();

/// La app trae la exportación `MonitorAbrirElevado` (false en las pruebas).
bool get hayAbrirElevado => _abrirElevadoNativo != null;

/// SHA-256 esperado de `monitor_sensores.exe`, en hexadecimal: lo incrusta en `monitor_sistema.exe` el paso de CMake
/// que compila el helper (función exportada `MonitorSha256Sensores`). null si el ejecutable no la trae (pruebas).
String? sha256EsperadoHelper() {
  try {
    final exe = DynamicLibrary.executable();
    if (!exe.providesSymbol('MonitorSha256Sensores')) return null;
    final f = exe.lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>('MonitorSha256Sensores');
    final h = f().toDartString().toLowerCase();
    return RegExp(r'^[0-9a-f]{64}$').hasMatch(h) ? h : null;
  } catch (_) {
    return null;
  }
}
