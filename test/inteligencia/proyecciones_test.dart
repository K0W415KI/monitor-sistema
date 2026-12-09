import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/autoevaluacion.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/proyecciones.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/textos.dart';

import '../ayudas.dart';

const _gb = 1 << 30, _mb = 1 << 20;
final _fin = DateTime(2026, 12, 9, 12);

double _normal(math.Random r) => math.sqrt(-2 * math.log(1 - r.nextDouble())) * math.cos(2 * math.pi * r.nextDouble());

/// Uso horario (GB) de [dias] días hasta [_fin]: [base] + [porDia]·día + ruido, más [escalon] desde el día [diaEscalon].
List<PuntoHistorico> _usoHorario(double dias, {double base = 400, double porDia = 2, double escalon = 0, int diaEscalon = -1, int semilla = 5}) {
  final r = math.Random(semilla);
  final n = (dias * 24).round();
  return [
    for (var h = 0; h < n; h++)
      () {
        final d = h / 24;
        final v = base + porDia * d + 0.3 * _normal(r) + (diaEscalon >= 0 && d >= diaEscalon ? escalon : 0);
        return PuntoHistorico(_fin.subtract(Duration(hours: n - 1 - h)), v, v, v);
      }(),
  ];
}

Muestra _conDisco({required int libre, int total = 1000 * _gb, DateTime? hora}) =>
    Muestra.desde(mapaMuestra(hora: hora ?? _fin, discos: [discoMap(libre: libre, total: total)]));

Proyeccion _id(List<Proyeccion> l, String id) => l.firstWhere((p) => p.id == id);

void main() {
  group('disco', () {
    test('10 días a +2 GB/día y 30 GB libres: mediana ≈ 15 días, p10 < 15 < p90 y 20 cuantiles ordenados', () {
      final l = proyectar(DatosProyeccion(horarias: {'usado:C': _usoHorario(10)}, recientes: [_conDisco(libre: 30 * _gb)]), const {});
      final c = _id(l, 'espacio:C');
      expect(c.titulo, Tx.discoSeLlena('C'));
      expect(c.medianaDias, closeTo(15, 0.75));
      expect(c.p10Dias, lessThan(15));
      expect(c.p90Dias, greaterThan(15));
      expect(c.destacada, isTrue);
      expect(c.cuantilesDias, hasLength(20));
      final q = c.cuantilesDias!;
      for (var i = 1; i < q.length; i++) {
        expect(q[i], greaterThanOrEqualTo(q[i - 1]));
      }
      expect(c.nivel, isNull); // p10 lejos de 3 días
      expect(c.mostrar, isTrue);
    });

    test('un escalón de 80 GB el día 5 no cambia la pendiente (≈ 2 GB/día)', () {
      final l = proyectar(
          DatosProyeccion(horarias: {'usado:C': _usoHorario(10, escalon: 80, diaEscalon: 5)}, recientes: [_conDisco(libre: 30 * _gb)]), const {});
      expect(_id(l, 'espacio:C').medianaDias, closeTo(15, 0.75));
    });

    test('con 2 días de datos: sin tendencia y sin días', () {
      final l = proyectar(DatosProyeccion(horarias: {'usado:C': _usoHorario(2)}, recientes: [_conDisco(libre: 30 * _gb)]), const {});
      final c = _id(l, 'espacio:C');
      expect(c.valor, Tx.sinTendencia);
      expect(c.medianaDias, isNull);
      expect(c.p10Dias, isNull);
      expect(c.destacada, isFalse);
    });

    test('un uso plano con ruido no tiene tendencia', () {
      final l = proyectar(DatosProyeccion(horarias: {'usado:C': _usoHorario(10, porDia: 0)}, recientes: [_conDisco(libre: 30 * _gb)]), const {});
      expect(_id(l, 'espacio:C').valor, Tx.sinTendencia);
    });

    test('con MASE ≥ 1 en la autoevaluación no se muestra', () {
      final eval = {'espacio:C': ResultadoEvaluacion(mase: 1.2, pinball10: 0, pinball90: 0, cobertura: 0.8, fecha: _fin)};
      final l = proyectar(DatosProyeccion(horarias: {'usado:C': _usoHorario(10)}, recientes: [_conDisco(libre: 30 * _gb)]), eval);
      expect(_id(l, 'espacio:C').mostrar, isFalse);
    });

    test('la escala de ACI ensancha la banda', () {
      final h = {'usado:C': _usoHorario(10)};
      final a = _id(proyectar(DatosProyeccion(horarias: h, recientes: [_conDisco(libre: 30 * _gb)]), const {}), 'espacio:C');
      final b = _id(proyectar(DatosProyeccion(horarias: h, recientes: [_conDisco(libre: 30 * _gb)], escalas: {'espacio:C': 3}), const {}),
          'espacio:C');
      expect(b.p90Dias! - b.p10Dias!, greaterThan(a.p90Dias! - a.p10Dias!));
    });
  });

  test('una app con privados en rampa de 40 MB/h durante 60 min es una posible fuga de +40 MB/h', () {
    final r = math.Random(9);
    final recientes = [
      for (var i = 0; i <= 60; i++)
        Muestra.desde({
          ...mapaMuestra(hora: _fin.add(Duration(minutes: i))),
          'apps': [
            ['teams', 'Teams', null, 3, ((500 + 40 * i / 60 + 0.2 * _normal(r)) * _mb).round(), 0, 1.0, 0.0, 0.0, 0.0, 1.0, false],
            ['code', 'Code', null, 5, ((800 + 2 * _normal(r)) * _mb).round(), 0, 3.0, 0.0, 0.0, 0.0, 1.0, false],
          ],
        }),
    ];
    final l = proyectar(DatosProyeccion(horarias: const {}, recientes: recientes), const {});
    final f = _id(l, 'fuga:Teams');
    expect(f.titulo, Tx.posibleFuga('Teams'));
    expect(f.valor, '+40 MB/h');
    expect(f.nivel, Nivel.advertencia);
    expect(l.where((p) => p.id == 'fuga:Code'), isEmpty);
  });

  test('commit que llega al límite en menos de 30 min pide incidente', () {
    final recientes = [
      for (var i = 0; i < 20; i++)
        Muestra.desde({
          ...mapaMuestra(hora: _fin.add(Duration(minutes: i))),
          'com': [((0.70 + 0.01 * i) * 24 * _gb).round(), 24 * _gb],
        }),
    ];
    final c = _id(proyectar(DatosProyeccion(horarias: const {}, recientes: recientes), const {}), 'commit');
    expect(c.pideIncidente, isTrue);
    expect(c.medianaDias! * 1440, lessThan(30));
  });

  test('commit estable: sin riesgo', () {
    final recientes = [for (var i = 0; i < 20; i++) Muestra.desde(mapaMuestra(hora: _fin.add(Duration(minutes: i))))];
    final c = _id(proyectar(DatosProyeccion(horarias: const {}, recientes: recientes), const {}), 'commit');
    expect(c.valor, Tx.sinRiesgo);
    expect(c.pideIncidente, isFalse);
  });

  group('freno térmico', () {
    test('con grados que suben hacia el freno pide incidente', () {
      var t = 70.0;
      final recientes = <Muestra>[];
      for (var k = 0; k < 50; k++) {
        final p = k < 40 ? 10.0 : 25.0;
        recientes.add(Muestra.desde(mapaMuestra(hora: _fin.add(Duration(seconds: 2 * k)), temp: t, potencia: p)));
        t = 0.95 * t + 0.1 * p + 2.5;
      }
      final f = _id(proyectar(DatosProyeccion(horarias: const {}, recientes: recientes), const {}), 'freno');
      expect(f.pideIncidente, isTrue);
      expect(f.nivel, Nivel.advertencia);
      expect(f.valor, startsWith(Tx.frenoEn(0).split('0').first));
    });

    test('con grados estables: sin riesgo', () {
      final recientes = [
        for (var k = 0; k < 50; k++) Muestra.desde(mapaMuestra(hora: _fin.add(Duration(seconds: 2 * k)), temp: 60, potencia: 10))
      ];
      final f = _id(proyectar(DatosProyeccion(horarias: const {}, recientes: recientes), const {}), 'freno');
      expect(f.valor, Tx.sinRiesgo);
      expect(f.pideIncidente, isFalse);
    });

    test('sin grados: veces que frenó en las últimas 24 h', () {
      final recientes = [
        for (var k = 0; k < 20; k++)
          Muestra.desde(mapaMuestra(hora: _fin.add(Duration(seconds: 2 * k)), temp: null, hwOk: false, freno: k % 10 >= 5)),
      ];
      final f = _id(proyectar(DatosProyeccion(horarias: const {}, recientes: recientes), const {}), 'freno');
      expect(f.valor, Tx.vecesHoy(2));
    });
  });

  test('SSD: años al ritmo actual, nunca una fecha', () {
    // 10 días: el % de vida usado sube 0,05 por día desde 20 % → (100 − 20,5) / (0,05·365) ≈ 4 años.
    final pts = [
      for (var h = 0; h < 240; h++)
        PuntoHistorico(_fin.subtract(Duration(hours: 239 - h)), 20 + 0.05 * h / 24, 20 + 0.05 * h / 24, 20 + 0.05 * h / 24),
    ];
    final s = _id(proyectar(DatosProyeccion(horarias: {'usadoPct:0': pts}, recientes: const []), const {}), 'ssd:0');
    expect(s.valor, Tx.anios(4));
    expect(s.medianaDias, isNull);
  });

  test('p10 de disco a 2 días → incidente de espacio con nivel advertencia', () {
    final fuente = FuenteProyecciones()..analisis = analizar({'usado:C': _usoHorario(10, porDia: 10)});
    final mo = MotorInteligente(fuente: fuente);
    final inc = mo.actualizar(_conDisco(libre: 20 * _gb, total: 100 * _gb, hora: _fin));
    final e = inc.firstWhere((i) => i.id == 'espacio:C');
    expect(e.tipo, TipoIncidente.espacio);
    expect(e.nivel, Nivel.advertencia);
    expect(e.unidad, 'C');
    expect(mo.proyecciones.firstWhere((p) => p.id == 'espacio:C').p10Dias, lessThan(3));
  });

  test('FuenteProyecciones lee las series horarias de una carpeta (vacía: sin series)', () async {
    final dir = Directory.systemTemp.createTempSync('proy');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = FuenteProyecciones();
    await f.recargar(dir);
    expect(f.analisis, isNotNull);
    expect(f.analisis!.series, isEmpty);
  });
}
