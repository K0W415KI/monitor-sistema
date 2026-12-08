import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/sensores/bateria.dart';

Uint8List _info({int caps = 0, int diseno = 0, int llena = 0, int ciclos = 0}) {
  final b = ByteData(36);
  b.setUint32(0, caps, Endian.little);
  b.setUint32(12, diseno, Endian.little);
  b.setUint32(16, llena, Endian.little);
  b.setUint32(32, ciclos, Endian.little);
  return b.buffer.asUint8List();
}

Uint8List _estado({int capacidad = 0, int tasa = 0}) {
  final b = ByteData(16);
  b.setUint32(4, capacidad, Endian.little);
  b.setUint32(12, tasa, Endian.little);
  return b.buffer.asUint8List();
}

void main() {
  test('batería con ciclos 0 y tasa desconocida', () {
    final b = parsearBateria(_info(diseno: 57000, llena: 51300, ciclos: 0), _estado(capacidad: 40000, tasa: 0x80000000));
    expect(b.disenoWh, 57);
    expect(b.desgastePct, closeTo(10, 1e-9));
    expect(b.ciclos, isNull);
    expect(b.tasaW, isNull);
    expect(b.restanteWh, 40);
    expect(b.relativa, isFalse);
  });

  test('tasa negativa al descargar y ciclos informados', () {
    final b = parsearBateria(_info(diseno: 50000, llena: 50000, ciclos: 312), _estado(capacidad: 20000, tasa: (-12500) & 0xFFFFFFFF));
    expect(b.tasaW, closeTo(-12.5, 1e-9));
    expect(b.ciclos, 312);
    expect(b.desgastePct, closeTo(0, 1e-9));
  });

  test('capacidad relativa: no hay Wh', () {
    final b = parsearBateria(_info(caps: 0x40000000, diseno: 100, llena: 100), _estado(capacidad: 50));
    expect(b.relativa, isTrue);
    expect(b.disenoWh, isNull);
    expect(b.llenaWh, isNull);
    expect(b.restanteWh, isNull);
    expect(b.desgastePct, isNull);
  });

  test('lector real de batería no revienta', () {
    leerBateria(); // null en un equipo sin batería
  }, tags: ['nativo']);
}
