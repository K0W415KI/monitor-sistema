// MAC de cada adaptador (para encender el equipo desde el celular), con GetAdaptersAddresses. Sin administrador.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _GaaC = Uint32 Function(Uint32 familia, Uint32 opciones, Pointer<Void> reservado, Pointer<Uint8> datos, Pointer<Uint32> largo);
typedef _GaaD = int Function(int familia, int opciones, Pointer<Void> reservado, Pointer<Uint8> datos, Pointer<Uint32> largo);

const _afInet = 2;
const _sinAnycastMulticastDns = 0x2 | 0x4 | 0x8;
const _bufferChico = 111; // ERROR_BUFFER_OVERFLOW

// IP_ADAPTER_ADDRESSES_LH en 64 bits: IfIndex en 4, Next en 8, PhysicalAddress[8] en 80 y su largo en 88.
const _ofIndice = 4, _ofSiguiente = 8, _ofMac = 80, _ofLargoMac = 88;

/// Índice del adaptador (el de NetworkInterface.index) → MAC «AA:BB:CC:DD:EE:FF». Vacío fuera de Windows o si falla.
Map<int, String> macsPorIndice() {
  if (!Platform.isWindows || sizeOf<IntPtr>() != 8) return const {};
  try {
    final gaa = DynamicLibrary.open('iphlpapi.dll').lookupFunction<_GaaC, _GaaD>('GetAdaptersAddresses');
    final largo = calloc<Uint32>()..value = 16 * 1024;
    var buf = calloc<Uint8>(largo.value);
    try {
      var r = gaa(_afInet, _sinAnycastMulticastDns, nullptr, buf, largo);
      if (r == _bufferChico) {
        calloc.free(buf);
        buf = calloc<Uint8>(largo.value);
        r = gaa(_afInet, _sinAnycastMulticastDns, nullptr, buf, largo);
      }
      if (r != 0) return const {};
      final out = <int, String>{};
      var p = buf.address;
      while (p != 0) {
        final base = Pointer<Uint8>.fromAddress(p);
        final n = (base + _ofLargoMac).cast<Uint32>().value;
        if (n == 6) {
          final mac = [for (var i = 0; i < 6; i++) (base + _ofMac + i).value.toRadixString(16).padLeft(2, '0').toUpperCase()].join(':');
          if (mac != '00:00:00:00:00:00') out[(base + _ofIndice).cast<Uint32>().value] = mac;
        }
        p = (base + _ofSiguiente).cast<IntPtr>().value;
      }
      return out;
    } finally {
      calloc.free(buf);
      calloc.free(largo);
    }
  } catch (_) {
    return const {};
  }
}
