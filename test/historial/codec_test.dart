import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/codec.dart';

BloqueCrudo _bloque({required int ticks, bool conNulos = false, int cols = 3}) {
  final r = Random(7);
  final columnas = [for (var c = 0; c < cols; c++) Columna('c$c', 0.1)];
  final valores = [
    for (var c = 0; c < cols; c++)
      () {
        var v = 20.0 + c;
        return <double?>[
          for (var i = 0; i < ticks; i++)
            (conNulos && (i + c) % 7 == 0)
                ? null
                : (v = (v + (r.nextInt(5) - 2) * 0.1).clamp(0, 100).toDouble()),
        ];
      }()
  ];
  var t = 1700000000000;
  final tiempos = [for (var i = 0; i < ticks; i++) t += (i % 5 == 0 ? 1001 : 999)];
  final apps = <List<List<num>>>[
    for (var i = 0; i < ticks; i++)
      [
        for (var a = 0; a < 3; a++) <num>[a + 1, 12.5 + i, 100.25, 0.5, 1024]
      ]
  ];
  return BloqueCrudo(
      tiemposMs: tiempos, columnas: columnas, valores: valores, apps: apps);
}

List<List<double?>> _cuantizado(BloqueCrudo b) => [
      for (var c = 0; c < b.columnas.length; c++)
        [
          for (final v in b.valores[c])
            v == null
                ? null
                : (v / b.columnas[c].escala).round() * b.columnas[c].escala
        ]
    ];

void main() {
  test('varint y zigzag ida y vuelta', () {
    for (final v in [0, 1, -1, 63, -64, 1 << 40, -(1 << 40)]) {
      expect(deszigzag(zigzag(v)), v);
      final b = BytesBuilder();
      escribirVarint(b, zigzag(v));
      final (r, p) = leerVarint(b.toBytes(), 0);
      expect(deszigzag(r), v);
      expect(p, b.length);
    }
  });

  test('crc32 de "123456789"',
      () => expect(crc32('123456789'.codeUnits), 0xCBF43926));

  test('bloque de 30 ticks con huecos y apps ida y vuelta', () {
    final b = _bloque(ticks: 30, conNulos: true);
    final d = decodificarBloque(codificarBloque(b));
    expect(d.tiemposMs, b.tiemposMs);
    expect(d.valores, _cuantizado(b));
    expect(d.apps, b.apps);
    expect(d.columnas.map((c) => c.nombre), ['c0', 'c1', 'c2']);
  });

  test('una hora de CPU realista ocupa menos de 2 B por punto', () {
    final b = _bloque(ticks: 1800, cols: 20);
    final z = codificarBloque(BloqueCrudo(
        tiemposMs: b.tiemposMs,
        columnas: b.columnas,
        valores: b.valores,
        apps: [for (final _ in b.tiemposMs) const <List<num>>[]]));
    expect(z.length / (1800 * 20), lessThan(2));
  });
}
