// Acceso a dispositivos de Windows (CreateFileW + DeviceIoControl) y enumeración de interfaces (SetupDi).
// Sólo lectura: los discos se abren con acceso 0 (sin lectura ni escritura de datos) y nunca se escribe en ellos.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

abstract interface class Dispositivos {
  /// Abre `ruta` con el acceso dado; devuelve -1 si falla.
  int abrir(String ruta, {int acceso = 0});

  /// Devuelve los bytes que escribió el controlador, o null si el IOCTL falla.
  Uint8List? ioctl(int h, int codigo, Uint8List entrada, int largoSalida);
  void cerrar(int h);
}

final _k32 = DynamicLibrary.open('kernel32.dll');
final _setupapi = DynamicLibrary.open('setupapi.dll');

final _createFile = _k32.lookupFunction<IntPtr Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>, Uint32, Uint32, IntPtr),
    int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)>('CreateFileW');
final _deviceIoControl = _k32.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Uint8>, Uint32, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>),
    int Function(int, int, Pointer<Uint8>, int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>('DeviceIoControl');
final _closeHandle = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

final _getClassDevs = _setupapi.lookupFunction<IntPtr Function(Pointer<Uint8>, Pointer<Utf16>, IntPtr, Uint32),
    int Function(Pointer<Uint8>, Pointer<Utf16>, int, int)>('SetupDiGetClassDevsW');
final _enumInterfaces = _setupapi.lookupFunction<Int32 Function(IntPtr, Pointer<Void>, Pointer<Uint8>, Uint32, Pointer<Uint8>),
    int Function(int, Pointer<Void>, Pointer<Uint8>, int, Pointer<Uint8>)>('SetupDiEnumDeviceInterfaces');
final _getInterfaceDetail = _setupapi.lookupFunction<Int32 Function(IntPtr, Pointer<Uint8>, Pointer<Uint8>, Uint32, Pointer<Uint32>, Pointer<Void>),
    int Function(int, Pointer<Uint8>, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Void>)>('SetupDiGetDeviceInterfaceDetailW');
final _destroyList = _setupapi.lookupFunction<Int32 Function(IntPtr), int Function(int)>('SetupDiDestroyDeviceInfoList');

const _compartirLecturaEscritura = 3, _openExisting = 3;

class DispositivosWin implements Dispositivos {
  const DispositivosWin();

  @override
  int abrir(String ruta, {int acceso = 0}) {
    final p = ruta.toNativeUtf16();
    try {
      return _createFile(p, acceso, _compartirLecturaEscritura, nullptr, _openExisting, 0, 0);
    } finally {
      calloc.free(p);
    }
  }

  @override
  Uint8List? ioctl(int h, int codigo, Uint8List entrada, int largoSalida) {
    final ent = calloc<Uint8>(entrada.isEmpty ? 1 : entrada.length);
    final sal = calloc<Uint8>(largoSalida < 1 ? 1 : largoSalida);
    final devuelto = calloc<Uint32>();
    try {
      ent.asTypedList(entrada.length).setAll(0, entrada);
      final ok = _deviceIoControl(h, codigo, ent, entrada.length, sal, largoSalida, devuelto, nullptr);
      if (ok == 0) return null;
      final n = devuelto.value > largoSalida ? largoSalida : devuelto.value;
      return Uint8List.fromList(sal.asTypedList(n));
    } finally {
      calloc.free(ent);
      calloc.free(sal);
      calloc.free(devuelto);
    }
  }

  @override
  void cerrar(int h) {
    if (h != -1 && h != 0) _closeHandle(h);
  }
}

/// Escribe un GUID `{xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx}` en los 16 bytes de la estructura GUID.
void _escribirGuid(Pointer<Uint8> dst, String guid) {
  final h = guid.replaceAll(RegExp(r'[{}-]'), '');
  final d = dst.asTypedList(16);
  int b(int i) => int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
  // Data1 (4, little endian), Data2 (2), Data3 (2), Data4 (8, tal cual).
  for (var i = 0; i < 4; i++) {
    d[i] = b(3 - i);
  }
  d[4] = b(5);
  d[5] = b(4);
  d[6] = b(7);
  d[7] = b(6);
  for (var i = 8; i < 16; i++) {
    d[i] = b(i);
  }
}

/// Rutas de las interfaces de dispositivo presentes de la clase `guid`. Vacío si no hay ninguna o si falla.
List<String> interfacesDe(String guid) {
  const digcfPresentInterface = 0x02 | 0x10; // DIGCF_PRESENT | DIGCF_DEVICEINTERFACE
  final g = calloc<Uint8>(16);
  final datos = calloc<Uint8>(32); // SP_DEVICE_INTERFACE_DATA: cbSize 0, InterfaceClassGuid 4, Flags 20 (sizeof 32)
  final requerido = calloc<Uint32>();
  final out = <String>[];
  _escribirGuid(g, guid);
  final set = _getClassDevs(g, nullptr, 0, digcfPresentInterface);
  try {
    if (set == -1 || set == 0) return out;
    for (var i = 0;; i++) {
      datos.cast<Uint32>().value = 32;
      if (_enumInterfaces(set, nullptr, g, i, datos) == 0) break;
      requerido.value = 0;
      _getInterfaceDetail(set, datos, nullptr, 0, requerido, nullptr); // falla a propósito: sólo pide el tamaño
      final n = requerido.value;
      if (n < 8) continue;
      final detalle = calloc<Uint8>(n);
      try {
        detalle.cast<Uint32>().value = 8; // cbSize de SP_DEVICE_INTERFACE_DETAIL_DATA_W en x64
        if (_getInterfaceDetail(set, datos, detalle, n, nullptr, nullptr) != 0) {
          out.add((detalle + 4).cast<Utf16>().toDartString());
        }
      } finally {
        calloc.free(detalle);
      }
    }
  } finally {
    if (set != -1 && set != 0) _destroyList(set);
    calloc.free(g);
    calloc.free(datos);
    calloc.free(requerido);
  }
  return out;
}
