// Batería por IOCTL (sin admin, abierta con GENERIC_READ). Desplazamientos verificados con tool/offsets.ps1:
// BATTERY_INFORMATION sizeof 36: Capabilities 0, DesignedCapacity 12, FullChargedCapacity 16, CycleCount 32.
// BATTERY_STATUS sizeof 16: Capacity 4, Rate 12. BATTERY_QUERY_INFORMATION sizeof 12: Tag 0, Level 4, AtRate 8.
// BATTERY_WAIT_STATUS sizeof 20.
import 'dart:typed_data';

import 'dispositivos.dart';

const guidBateria = '{72631e54-78a4-11d0-bcf7-00aa00b7b32a}';
const _ioctlTag = 0x294040, _ioctlInfo = 0x294044, _ioctlEstado = 0x29404C;
const _genericRead = 0x80000000;
const _capacidadRelativa = 0x40000000;
const _tasaDesconocida = 0x80000000;

class BateriaLeida {
  final double? disenoWh, llenaWh, restanteWh, tasaW;
  final int? ciclos;
  final bool relativa;
  const BateriaLeida({this.disenoWh, this.llenaWh, this.restanteWh, this.tasaW, this.ciclos, this.relativa = false});

  /// Porcentaje de capacidad de diseño perdido; null si no hay Wh o la capacidad de diseño es 0.
  double? get desgastePct {
    final d = disenoWh, l = llenaWh;
    if (d == null || l == null || d <= 0) return null;
    return (1 - l / d) * 100;
  }
}

BateriaLeida parsearBateria(Uint8List info36, Uint8List estado16) {
  final i = ByteData.sublistView(info36), e = ByteData.sublistView(estado16);
  final relativa = i.getUint32(0, Endian.little) & _capacidadRelativa != 0;
  final ciclos = i.getUint32(32, Endian.little);
  final tasaCruda = e.getUint32(12, Endian.little);
  // Rate en mW con signo (positivo cargando, negativo descargando).
  final tasa = tasaCruda == _tasaDesconocida ? null : e.getInt32(12, Endian.little) / 1000;
  return BateriaLeida(
    disenoWh: relativa ? null : i.getUint32(12, Endian.little) / 1000,
    llenaWh: relativa ? null : i.getUint32(16, Endian.little) / 1000,
    restanteWh: relativa ? null : e.getUint32(4, Endian.little) / 1000,
    tasaW: tasa,
    ciclos: ciclos == 0 ? null : ciclos,
    relativa: relativa,
  );
}

Uint8List _u32(List<int> v) {
  final b = ByteData(v.length * 4);
  for (var k = 0; k < v.length; k++) {
    b.setUint32(k * 4, v[k], Endian.little);
  }
  return b.buffer.asUint8List();
}

/// Primera batería presente; null si no hay o si algún IOCTL falla.
BateriaLeida? leerBateria({Dispositivos io = const DispositivosWin(), List<String> Function(String) interfaces = interfacesDe}) {
  for (final ruta in interfaces(guidBateria)) {
    final h = io.abrir(ruta, acceso: _genericRead);
    if (h == -1) continue;
    try {
      final tag = io.ioctl(h, _ioctlTag, _u32([0]), 4);
      if (tag == null || tag.length < 4) continue;
      final t = ByteData.sublistView(tag).getUint32(0, Endian.little);
      if (t == 0) continue;
      final info = io.ioctl(h, _ioctlInfo, _u32([t, 0, 0]), 36); // nivel BatteryInformation = 0
      final estado = io.ioctl(h, _ioctlEstado, _u32([t, 0, 0, 0, 0]), 16); // BATTERY_WAIT_STATUS, 20 bytes
      if (info == null || info.length < 36 || estado == null || estado.length < 16) continue;
      return parsearBateria(info, estado);
    } finally {
      io.cerrar(h);
    }
  }
  return null;
}
