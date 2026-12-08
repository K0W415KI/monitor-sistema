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
    final d = decodificarBloque(z);
    expect(d.valores, _cuantizado(b));
    expect(d.tiemposMs, b.tiemposMs);
  });

  test('NaN, infinitos y campos no finitos no lanzan: son huecos', () {
    final b = BloqueCrudo(
      tiemposMs: [1000, 2000, 3000, 4000],
      columnas: [Columna('t', 0.1)],
      valores: [
        [20.0, double.nan, double.infinity, double.negativeInfinity]
      ],
      apps: [
        [],
        [<num>[1, double.nan, 5, 0, 0]],
        [<num>[1, 1, double.infinity, 0, 0]],
        [],
      ],
    );
    final d = decodificarBloque(codificarBloque(b));
    expect(d.valores.single, [closeTo(20, 1e-9), null, null, null]);
    expect(d.apps[1], isEmpty);
    expect(d.apps[2], isEmpty);
  });

  test('fila de app no finita se descarta y la base de memoria no cambia', () {
    final b = BloqueCrudo(
      tiemposMs: [1000, 2000, 3000],
      columnas: [Columna('t', 0.1)],
      valores: [
        [1.0, 2.0, 3.0]
      ],
      apps: [
        [<num>[1, 10, 100, 0, 0]],
        [
          <num>[1, 10, double.nan, 0, 0],
          <num>[double.nan, 1, 1, 1, 1],
          <num>[2, 5, 50, 0, 0]
        ],
        [<num>[1, 10, 120, 0, 0]],
      ],
    );
    final d = decodificarBloque(codificarBloque(b));
    expect(d.apps[0].single[2], closeTo(100, 0.01));
    expect(d.apps[1].length, 1);
    expect(d.apps[1].single[0], 2);
    expect(d.apps[2].single[2], closeTo(120, 0.01));
  });

  test('escala no válida lanza ArgumentError', () {
    for (final e in [0.0, -1.0, double.nan, double.infinity]) {
      expect(() => Columna('x', e), throwsArgumentError);
    }
  });

  test('extremos de int64 y deltas negativos grandes', () {
    for (final v in [0, 1 << 62, -(1 << 62), 9223372036854775807, -9223372036854775808]) {
      final b = BytesBuilder();
      escribirVarint(b, zigzag(v));
      expect(deszigzag(leerVarint(b.toBytes(), 0).$1), v);
    }
    final bl = BloqueCrudo(
      tiemposMs: [1 << 62, -(1 << 62), 5, 9223372036854775807],
      columnas: [Columna('x', 1)],
      valores: [
        [8e15, -8e15, 0, 1e300]
      ],
      apps: [[], [], [], []],
    );
    final d = decodificarBloque(codificarBloque(bl));
    expect(d.tiemposMs, bl.tiemposMs);
    expect(d.valores.single, [8e15, -8e15, 0, null]);
  });

  test('columna toda nula y bloque vacío', () {
    final b = BloqueCrudo(
      tiemposMs: [1, 2, 3],
      columnas: [Columna('n', 1)],
      valores: [
        [null, null, null]
      ],
      apps: [[], [], []],
    );
    expect(decodificarBloque(codificarBloque(b)).valores.single, [null, null, null]);
    final v = decodificarBloque(codificarBloque(const BloqueCrudo(
        tiemposMs: [], columnas: [], valores: [], apps: [])));
    expect(v.tiemposMs, isEmpty);
    expect(v.apps, isEmpty);
  });

  test('memoria de apps en páginas de 4 KB y como diferencia entre ticks', () {
    final b = BloqueCrudo(
      tiemposMs: [1, 2],
      columnas: [],
      valores: [],
      apps: [
        [<num>[7, 12.3, 100.0, 0.25, 10.5]],
        [<num>[7, 12.3, 100.01, 0.25, 10.5]],
      ],
    );
    final d = decodificarBloque(codificarBloque(b));
    expect(d.apps[0].single, [7, 12.3, 100.0, 0.25, 10.5]);
    expect(d.apps[1].single[2], closeTo(100.01, 4 / 1024 / 2 + 1e-9));
  });
}
