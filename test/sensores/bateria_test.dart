import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/sensores/bateria.dart';
import 'package:monitor_sistema/sensores/dispositivos.dart';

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

  test('capacidad desconocida (0xFFFFFFFF) es null', () {
    final b = parsearBateria(_info(diseno: 0xFFFFFFFF, llena: 0xFFFFFFFF), _estado(capacidad: 0xFFFFFFFF));
    expect(b.disenoWh, isNull);
    expect(b.llenaWh, isNull);
    expect(b.restanteWh, isNull);
    expect(b.desgastePct, isNull);
  });

  test('no enumera en cada lectura y re-enumera tras un fallo o a los 5 minutos', () {
    final io = _FalsoIoBateria();
    var enumeraciones = 0;
    var ahora = DateTime(2026, 12, 8, 10);
    final l = LectorBateria(io: io, interfaces: (_) {
      enumeraciones++;
      return ['ruta1'];
    }, reloj: () => ahora);
    expect(l.leer(), isNotNull);
    expect(l.leer(), isNotNull);
    expect(l.leer(), isNotNull);
    expect(enumeraciones, 1);
    io.falla = true;
    expect(l.leer(), isNull); // falla la ruta guardada y la re-enumerada
    expect(enumeraciones, 2);
    io.falla = false;
    expect(l.leer(), isNotNull);
    expect(enumeraciones, 3);
    ahora = ahora.add(const Duration(minutes: 5));
    expect(l.leer(), isNotNull);
    expect(enumeraciones, 4);
    expect(io.abiertos, 0);
  });

  test('sin batería: no vuelve a enumerar en cada lectura; revisa cada 5 minutos', () {
    final io = _FalsoIoBateria();
    var enumeraciones = 0;
    var rutas = <String>[];
    var ahora = DateTime(2026, 12, 8, 10);
    final l = LectorBateria(io: io, interfaces: (_) {
      enumeraciones++;
      return rutas;
    }, reloj: () => ahora);
    expect(l.leer(), isNull);
    for (var i = 0; i < 10; i++) {
      ahora = ahora.add(const Duration(seconds: 2));
      expect(l.leer(), isNull);
    }
    expect(enumeraciones, 1);
    rutas = ['ruta1']; // se conecta una batería (p. ej. una base con batería)
    ahora = DateTime(2026, 12, 8, 10, 5);
    expect(l.leer(), isNotNull);
    expect(enumeraciones, 2);
    expect(io.abiertos, 0);
  });

  test('lector real de batería no revienta', () {
    leerBateria(); // null en un equipo sin batería
  }, tags: ['nativo']);
}

class _FalsoIoBateria implements Dispositivos {
  bool falla = false;
  int abiertos = 0;
  @override
  int abrir(String ruta, {int acceso = 0}) {
    if (falla) return -1;
    abiertos++;
    return 7;
  }

  @override
  void cerrar(int h) => abiertos--;

  @override
  Uint8List? ioctl(int h, int codigo, Uint8List entrada, int largoSalida) {
    switch (codigo) {
      case 0x294040:
        return Uint8List.fromList([1, 0, 0, 0]);
      case 0x294044:
        return _info(diseno: 50000, llena: 45000);
      case 0x29404C:
        return _estado(capacidad: 20000, tasa: 5000);
    }
    return null;
  }
}
