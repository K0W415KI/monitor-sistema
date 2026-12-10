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
const _capacidadDesconocida = 0xFFFFFFFF; // BATTERY_UNKNOWN_CAPACITY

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
  double? wh(ByteData d, int off) {
    final v = d.getUint32(off, Endian.little);
    return relativa || v == _capacidadDesconocida ? null : v / 1000;
  }

  final tasaCruda = e.getUint32(12, Endian.little);
  // Rate en mW con signo (positivo cargando, negativo descargando).
  final tasa = tasaCruda == _tasaDesconocida ? null : e.getInt32(12, Endian.little) / 1000;
  return BateriaLeida(
    disenoWh: wh(i, 12),
    llenaWh: wh(i, 16),
    restanteWh: wh(e, 4),
    tasaW: tasa,
    ciclos: ciclos == 0 || ciclos == _capacidadDesconocida ? null : ciclos,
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

/// Lee la primera batería presente. Guarda la ruta de la interfaz que funcionó y sólo vuelve a enumerar con SetupDi
/// cuando falla abrirla o consultarla, o cada [reenumerarCada]. Si la enumeración no encuentra ninguna batería (un
/// equipo de escritorio), recuerda «sin batería» y no vuelve a enumerar hasta que pase [reenumerarCada].
class LectorBateria {
  static const reenumerarCada = Duration(minutes: 5);
  final Dispositivos io;
  final List<String> Function(String) interfaces;
  final DateTime Function() reloj;
  String? _ruta;
  DateTime? _enumeradoEn;
  bool _sinBateria = false;

  LectorBateria({this.io = const DispositivosWin(), this.interfaces = interfacesDe, this.reloj = DateTime.now});

  BateriaLeida? leer() {
    final ahora = reloj();
    if (_sinBateria && _enumeradoEn != null && ahora.difference(_enumeradoEn!) < reenumerarCada) return null;
    final ruta = _ruta;
    if (ruta != null && _enumeradoEn != null && ahora.difference(_enumeradoEn!) < reenumerarCada) {
      final b = _consultar(ruta);
      if (b != null) return b;
      _ruta = null; // falló: se vuelve a enumerar
    }
    final rutas = interfaces(guidBateria);
    _enumeradoEn = ahora;
    _sinBateria = rutas.isEmpty;
    for (final r in rutas) {
      final b = _consultar(r);
      if (b != null) {
        _ruta = r;
        return b;
      }
    }
    return null;
  }

  BateriaLeida? _consultar(String ruta) {
    final h = io.abrir(ruta, acceso: _genericRead);
    if (h == -1) return null;
    try {
      final tag = io.ioctl(h, _ioctlTag, _u32([0]), 4);
      if (tag == null || tag.length < 4) return null;
      final t = ByteData.sublistView(tag).getUint32(0, Endian.little);
      if (t == 0) return null;
      final info = io.ioctl(h, _ioctlInfo, _u32([t, 0, 0]), 36); // nivel BatteryInformation = 0
      final estado = io.ioctl(h, _ioctlEstado, _u32([t, 0, 0, 0, 0]), 16); // BATTERY_WAIT_STATUS, 20 bytes
      if (info == null || info.length < 36 || estado == null || estado.length < 16) return null;
      return parsearBateria(info, estado);
    } finally {
      io.cerrar(h);
    }
  }
}

final _compartido = LectorBateria();

/// Primera batería presente; null si no hay o si algún IOCTL falla.
BateriaLeida? leerBateria() => _compartido.leer();
