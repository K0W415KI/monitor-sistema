import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/historial/rollups.dart';
import 'package:monitor_sistema/historial/segmentos.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/autoevaluacion.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/proyecciones.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/textos.dart';

import '../ayudas.dart';

/// Sin autoevaluación nocturna (tarea 16): estas pruebas borran su carpeta temporal al terminar.
Future<Map<String, ResultadoEvaluacion>?> _sinEvaluar(String _, DateTime _, Map<String, double> _) async => null;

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

/// 30 días de uso a escalones ruidosos (≈ 10,8 GB/día: 0,05 GB/h más un escalón de 2 a 6 GB el 10 % de las horas).
List<PuntoHistorico> _conEscalones() {
  final r = math.Random(11);
  var v = 300.0;
  return [
    for (var h = 0; h < 30 * 24; h++)
      () {
        v += 0.05 + (r.nextDouble() < 0.1 ? 2 + 4 * r.nextDouble() : 0);
        final x = v + 0.3 * _normal(r);
        return PuntoHistorico(_fin.subtract(Duration(hours: 30 * 24 - 1 - h)), x, x, x);
      }(),
  ];
}

Muestra _conDisco({required int libre, int total = 1000 * _gb, DateTime? hora}) =>
    Muestra.desde(mapaMuestra(hora: hora ?? _fin, discos: [discoMap(libre: libre, total: total)]));

Proyeccion _id(List<Proyeccion> l, String id) => l.firstWhere((p) => p.id == id);

void main() {
  group('disco', () {
    test('10 días a +2 GB/día y 30 GB libres: mediana ≈ 15 días, banda nunca más angosta que la mínima, 20 cuantiles', () {
      final l = proyectar(DatosProyeccion(horarias: {'usado:C': _usoHorario(10)}, recientes: [_conDisco(libre: 30 * _gb)]), const {});
      final c = _id(l, 'espacio:C');
      expect(c.titulo, Tx.discoSeLlena('C'));
      expect(c.medianaDias, closeTo(15, 0.75));
      // Sin calibrar a ese horizonte: ancho mínimo p10 ≤ 0,7·mediana y p90 ≥ 1,5·mediana, confianza baja, nunca «≈».
      expect(c.p10Dias, lessThanOrEqualTo(0.7 * c.medianaDias! + 1e-9));
      expect(c.p90Dias, greaterThanOrEqualTo(1.5 * c.medianaDias! - 1e-9));
      expect(c.confianza, Confianza.baja);
      expect(c.valor, Tx.entreDias(c.p10Dias!.round(), c.p90Dias!.round()));
      expect(c.cuantilesDias!.toSet().length, greaterThan(10)); // no son 20 puntos en un mismo valor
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

    test('+2 GB una vez por día durante 10 días: no son escalones, ≈ 15 días', () {
      final pts = [
        for (var h = 0; h < 240; h++)
          () {
            final v = 400 + 2.0 * (h ~/ 24);
            return PuntoHistorico(_fin.subtract(Duration(hours: 239 - h)), v, v, v);
          }(),
      ];
      final c = _id(proyectar(DatosProyeccion(horarias: {'usado:C': pts}, recientes: [_conDisco(libre: 30 * _gb)]), const {}), 'espacio:C');
      expect(c.medianaDias, closeTo(15, 1));
    });

    test('calibrada con escalones ruidosos: banda del backtest, nunca más angosta que la mínima', () {
      final a = analizar({'usado:C': _conEscalones()});
      expect(a.discos['C']!.calibrados, contains(7.0));
      // ≈ 10,8 GB/día y 60 GB libres: ≈ 5,5 días, dentro de los horizontes calibrados.
      final c = _id(proyectar(DatosProyeccion(analisis: a, recientes: [_conDisco(libre: 60 * _gb)]), const {}), 'espacio:C');
      expect(c.medianaDias, inInclusiveRange(4, 10));
      expect(c.confianza, isNot(Confianza.baja));
      expect(c.p10Dias, lessThanOrEqualTo(0.7 * c.medianaDias! + 1e-9));
      expect(c.p90Dias, greaterThanOrEqualTo(1.5 * c.medianaDias! - 1e-9));
      expect(c.cuantilesDias, hasLength(20));
    });

    test('más allá de un año: «más de un año», sin días ni destacada', () {
      final l = proyectar(DatosProyeccion(horarias: {'usado:C': _usoHorario(10, porDia: 0.5)}, recientes: [_conDisco(libre: 900 * _gb)]), const {});
      final c = _id(l, 'espacio:C');
      expect(c.valor, Tx.masDeUnAnio);
      expect(c.medianaDias, isNull);
      expect(c.destacada, isFalse);
    });

    test('con p90 más allá del tope: sin p90 ni cuantiles y no es la destacada', () {
      // 2 GB/día y 600 GB libres: mediana 300 días, p90 ≥ 450 > 365.
      final l = proyectar(DatosProyeccion(horarias: {'usado:C': _usoHorario(10)}, recientes: [_conDisco(libre: 600 * _gb)]), const {});
      final c = _id(l, 'espacio:C');
      expect(c.medianaDias, closeTo(300, 20));
      expect(c.p90Dias, isNull);
      expect(c.cuantilesDias, isNull);
      expect(c.destacada, isFalse);
      expect(c.valor, Tx.enMasDeDias(c.p10Dias!.round()));
    });

    test('0,1 GB/día y dos saltos reales de 40 GB en 30 días con 60 GB libres: p10 ≈ 22 días, no «más de un año»', () {
      final r = math.Random(8);
      final pts = [
        for (var h = 0; h < 30 * 24; h++)
          () {
            final v = 300 + 0.1 * h / 24 + (h >= 9 * 24 ? 40 : 0) + (h >= 21 * 24 ? 40 : 0) + 0.05 * _normal(r);
            return PuntoHistorico(_fin.subtract(Duration(hours: 30 * 24 - 1 - h)), v, v, v);
          }(),
      ];
      final c = _id(proyectar(DatosProyeccion(horarias: {'usado:C': pts}, recientes: [_conDisco(libre: 60 * _gb)]), const {}), 'espacio:C');
      expect(c.valor, isNot(Tx.masDeUnAnio));
      expect(c.valor, isNot(Tx.sinTendencia));
      // Pesimista sin calibrar ≈ 60 / (0,1 + 80/30) ≈ 22 días; el backtest (los saltos están en sus errores) lo adelanta.
      expect(c.p10Dias, inInclusiveRange(5, 22.5));
    });

    test('una instalación de 80 GB hace 29 días y plano desde entonces, con 8 GB libres: sin advertencia ni incidente', () {
      final r = math.Random(12);
      final pts = [
        for (var h = 0; h < 30 * 24; h++)
          () {
            final v = 300 + (h >= 24 ? 80 : 0) + 0.05 * _normal(r);
            return PuntoHistorico(_fin.subtract(Duration(hours: 30 * 24 - 1 - h)), v, v, v);
          }(),
      ];
      final a = analizar({'usado:C': pts});
      expect(a.discos['C']!.escalones, 1);
      final recientes = [_conDisco(libre: 8 * _gb)];
      final l = proyectar(DatosProyeccion(analisis: a, recientes: recientes), const {});
      final c = _id(l, 'espacio:C');
      expect(c.nivel, isNull);
      expect(incidentesDe(l, _fin, recientes), isEmpty);
    });

    test('dos instalaciones de 40 GB sin tendencia propia y 4 GB libres: «podría llenarse en ≈ N días», advertencia e incidente', () {
      final r = math.Random(13);
      final pts = [
        for (var h = 0; h < 30 * 24; h++)
          () {
            final v = 300 + (h >= 5 * 24 ? 40 : 0) + (h >= 20 * 24 ? 40 : 0) + 0.05 * _normal(r);
            return PuntoHistorico(_fin.subtract(Duration(hours: 30 * 24 - 1 - h)), v, v, v);
          }(),
      ];
      final recientes = [_conDisco(libre: 4 * _gb)];
      final l = proyectar(DatosProyeccion(horarias: {'usado:C': pts}, recientes: recientes), const {});
      final c = _id(l, 'espacio:C');
      expect(c.medianaDias, isNull);
      expect(c.p10Dias, lessThanOrEqualTo(3));
      expect(c.valor, Tx.podriaLlenarseEn(c.p10Dias!.round()));
      expect(c.nivel, Nivel.advertencia);
      final inc = incidentesDe(l, _fin, recientes).single;
      expect(inc.id, 'espacio:C');
      // «Disco C: se llena · posible en ≈ N días», sin repetir «se llena».
      expect(inc.dato, Tx.posibleEnDias(c.p10Dias!.round()));
    });

    List<PuntoHistorico> saltos(List<(int, double)> s, {int semilla = 14}) {
      final r = math.Random(semilla);
      return [
        for (var h = 0; h < 30 * 24; h++)
          () {
            var v = 300.0 + 0.05 * _normal(r);
            for (final (dia, gb) in s) {
              if (h >= dia * 24) v += gb;
            }
            return PuntoHistorico(_fin.subtract(Duration(hours: 30 * 24 - 1 - h)), v, v, v);
          }(),
      ];
    }

    test('1 TB con dos saltos de 100 GB en 30 días y 90 GB libres: advertencia', () {
      final recientes = [_conDisco(libre: 90 * _gb, total: 1000 * _gb)];
      final l = proyectar(DatosProyeccion(horarias: {'usado:C': saltos([(8, 100), (22, 100)])}, recientes: recientes), const {});
      expect(_id(l, 'espacio:C').nivel, Nivel.advertencia);
      expect(incidentesDe(l, _fin, recientes).map((i) => i.id), ['espacio:C']);
    });

    test('con tendencia, p90 más allá del tope y p10 de aviso ≤ 3: «podría llenarse en ≈ N días», nunca «en más de»', () {
      // 0,1 GB/día y dos instalaciones de 150 GB; 25 GB libres: mediana ≈ 250 d, p90 > 365, p10 ≈ 2,5 d.
      final r = math.Random(16);
      final pts = [
        for (var h = 0; h < 30 * 24; h++)
          () {
            final v = 300 + 0.1 * h / 24 + (h >= 8 * 24 ? 150 : 0) + (h >= 22 * 24 ? 150 : 0) + 0.05 * _normal(r);
            return PuntoHistorico(_fin.subtract(Duration(hours: 30 * 24 - 1 - h)), v, v, v);
          }(),
      ];
      final recientes = [_conDisco(libre: 25 * _gb)];
      final c = _id(proyectar(DatosProyeccion(horarias: {'usado:C': pts}, recientes: recientes), const {}), 'espacio:C');
      expect(c.medianaDias, isNotNull);
      expect(c.p90Dias, isNull);
      expect(c.nivel, Nivel.advertencia);
      expect(c.valor, Tx.podriaLlenarseEn(c.p10Dias!.round()));
    });

    test('un borrado y una instalación no son dos escalones positivos: sin advertencia', () {
      final a = analizar({'usado:C': saltos([(8, -40), (22, 40)])});
      expect(a.discos['C']!.escalones, 1);
      final recientes = [_conDisco(libre: 4 * _gb)];
      final l = proyectar(DatosProyeccion(analisis: a, recientes: recientes), const {});
      expect(_id(l, 'espacio:C').nivel, isNull);
      expect(incidentesDe(l, _fin, recientes), isEmpty);
    });

    test('calibrado con una sola instalación: el p10 de los errores con el salto no da advertencia', () {
      // Tendencia real (2 GB/día, calibrada) y una instalación de 60 GB hace 10 días; 20 GB libres: sin el salto, ≈ 10 d.
      final r = math.Random(15);
      final pts = [
        for (var h = 0; h < 30 * 24; h++)
          () {
            final v = 300 + 2.0 * h / 24 + (h >= 20 * 24 ? 60 : 0) + 0.3 * _normal(r);
            return PuntoHistorico(_fin.subtract(Duration(hours: 30 * 24 - 1 - h)), v, v, v);
          }(),
      ];
      final a = analizar({'usado:C': pts});
      expect(a.discos['C']!.escalones, 1);
      expect(a.discos['C']!.calibrados, isNotEmpty);
      final recientes = [_conDisco(libre: 20 * _gb)];
      final l = proyectar(DatosProyeccion(analisis: a, recientes: recientes), const {});
      expect(_id(l, 'espacio:C').p10Dias, lessThanOrEqualTo(3)); // la banda sí muestra el riesgo del salto
      expect(_id(l, 'espacio:C').nivel, isNull);
      expect(incidentesDe(l, _fin, recientes), isEmpty);
    });

    test('disco lleno: «sin espacio libre», no «entre 0 y 0 días»', () {
      final c = _id(proyectar(DatosProyeccion(horarias: {'usado:C': _usoHorario(10)}, recientes: [_conDisco(libre: 0)]), const {}), 'espacio:C');
      expect(c.valor, Tx.sinEspacio);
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

    test('la escala de ACI (por horizonte) ensancha la banda calibrada', () {
      final an = analizar({'usado:C': _conEscalones()});
      final a = _id(proyectar(DatosProyeccion(analisis: an, recientes: [_conDisco(libre: 60 * _gb)]), const {}), 'espacio:C');
      final b = _id(
          proyectar(
              DatosProyeccion(
                  analisis: an, recientes: [_conDisco(libre: 60 * _gb)], escalas: {for (final h in an.discos['C']!.calibrados) 'espacio:C@${h.round()}': 3}),
              const {}),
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
    final f = _id(l, 'fuga:teams');
    expect(f.titulo, Tx.posibleFuga('Teams'));
    expect(f.valor, '+40 MB/h');
    expect(f.nivel, Nivel.advertencia);
    expect(l.where((p) => p.id == 'fuga:code'), isEmpty);
    // El incidente de una fuga lleva la serie en MB.
    const pf = Proyeccion(id: 'fuga:teams', titulo: 'Posible fuga', valor: '+40 MB/h', nivel: Nivel.advertencia, p10Dias: 1);
    final inc = incidentesDe(const [pf], _fin, recientes).single;
    expect(inc.medida, MedidaSerie.megabytes);
    expect(inc.serie.last, closeTo(540, 2));
  });

  List<Muestra> unaApp(List<double> mb, {int desde = 0}) => [
        for (var i = 0; i < mb.length; i++)
          Muestra.desde({
            ...mapaMuestra(hora: _fin.add(Duration(minutes: i))),
            'apps': [
              if (i >= desde) ['x', 'X', null, 1, (mb[i] * _mb).round(), 0, 1.0, 0.0, 0.0, 0.0, 1.0, false],
            ],
          }),
      ];

  test('una app que se vuelve a abrir dentro de la ventana empieza de nuevo su arranque', () {
    // Crece 40 MB/h los 120 min, pero falta en el minuto 70: tras reabrirse quedan 49 puntos (< 60) → no se confirma.
    final mb = [for (var i = 0; i < 120; i++) 500 + 40 * i / 60];
    final recientes = [
      for (var i = 0; i < mb.length; i++)
        Muestra.desde({
          ...mapaMuestra(hora: _fin.add(Duration(minutes: i))),
          'apps': [
            if (i != 70) ['x', 'X', null, 1, (mb[i] * _mb).round(), 0, 1.0, 0.0, 0.0, 0.0, 1.0, false],
          ],
        }),
    ];
    expect(proyectar(DatosProyeccion(recientes: recientes), const {}).where((p) => p.id == 'fuga:x'), isEmpty);
    expect(proyectar(DatosProyeccion(recientes: unaApp(mb)), const {}).where((p) => p.id == 'fuga:x'), hasLength(1));
  });

  test('un paseo al azar no es una fuga (20 semillas)', () {
    for (var semilla = 1; semilla <= 20; semilla++) {
      final r = math.Random(semilla);
      var v = 800.0;
      final mb = [for (var i = 0; i < 120; i++) v += 3 * _normal(r)];
      final l = proyectar(DatosProyeccion(recientes: unaApp(mb)), const {});
      expect(l.where((p) => p.id.startsWith('fuga:')), isEmpty, reason: 'semilla $semilla');
    }
  });

  test('una escalera de navegador (saltos de 60 MB cada 10 min) no es una fuga', () {
    final mb = [for (var i = 0; i < 120; i++) 900.0 + 60 * (i ~/ 10)];
    expect(proyectar(DatosProyeccion(recientes: unaApp(mb)), const {}).where((p) => p.id.startsWith('fuga:')), isEmpty);
  });

  test('una app recién abierta: sus primeros 20 min no cuentan', () {
    // Aparece en el minuto 30 y crece 40 MB/h: con 90 min de vida le quedan 70 puntos (≥ 60) → fuga.
    final mb = [for (var i = 0; i < 120; i++) 500 + 40 * i / 60];
    final l = proyectar(DatosProyeccion(recientes: unaApp(mb, desde: 30)), const {});
    expect(l.where((p) => p.id == 'fuga:x'), hasLength(1));
    // Aparece en el minuto 50: sólo 50 puntos útiles → todavía no.
    expect(proyectar(DatosProyeccion(recientes: unaApp(mb, desde: 50)), const {}).where((p) => p.id == 'fuga:x'), isEmpty);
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

  test('commit que sólo alcanza el límite por el borde alto de la banda: «posible en…», confianza baja, sin incidente', () {
    final r = math.Random(5);
    final recientes = [
      for (var i = 0; i < 30; i++)
        Muestra.desde({
          ...mapaMuestra(hora: _fin.add(Duration(minutes: i))),
          'com': [((0.80 + 0.002 * i + 0.02 * _normal(r)) * 24 * _gb).round(), 24 * _gb],
        }),
    ];
    final c = _id(proyectar(DatosProyeccion(recientes: recientes), const {}), 'commit');
    expect(c.valor, startsWith(Tx.posibleEn('').trim()));
    expect(c.confianza, Confianza.baja);
    expect(c.pideIncidente, isFalse);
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

    test('con el TjMax del helper (110 °C) los mismos grados no piden incidente: el límite es TjMax − margen', () {
      var t = 70.0;
      final recientes = <Muestra>[];
      for (var k = 0; k < 50; k++) {
        final p = k < 40 ? 10.0 : 25.0;
        final mapa = mapaMuestra(hora: _fin.add(Duration(seconds: 2 * k)), temp: t, potencia: p);
        (mapa['sen'] as Map)['tjMax'] = 110.0;
        recientes.add(Muestra.desde(mapa));
        t = 0.95 * t + 0.1 * p + 2.5;
      }
      final f = proyectar(DatosProyeccion(horarias: const {}, recientes: recientes), const {}).where((p) => p.id == 'freno');
      expect(f.where((p) => p.pideIncidente), isEmpty);
      expect(medidasProyeccion(recientes.last)['tjMax'], 110);
    });

    test('grados enteros con ruido a potencia constante cerca del freno: ajuste rechazado, no se muestra nada', () {
      final r = math.Random(21);
      final recientes = [
        for (var k = 0; k < 150; k++)
          Muestra.desde(mapaMuestra(hora: _fin.add(Duration(seconds: 2 * k)), temp: (86 + 1.5 * _normal(r)).roundToDouble(), potencia: 30)),
      ];
      expect(proyectar(DatosProyeccion(recientes: recientes), const {}).where((p) => p.id == 'freno'), isEmpty);
    });

    test('un ajuste con a ≥ 1 (inestable) no pide incidente', () {
      final r = math.Random(4);
      var t = 70.0;
      final recientes = <Muestra>[];
      for (var k = 0; k < 50; k++) {
        final p = 10 + 20 * r.nextDouble();
        recientes.add(Muestra.desde(mapaMuestra(hora: _fin.add(Duration(seconds: 2 * k)), temp: t, potencia: p)));
        t = 1.01 * t - 0.5;
      }
      final f = proyectar(DatosProyeccion(recientes: recientes), const {}).where((p) => p.id == 'freno');
      expect(f.where((p) => p.pideIncidente || p.valor == Tx.sinRiesgo), isEmpty);
    });

    test('sin ninguna señal térmica: no hay proyección de freno', () {
      final recientes = [for (var k = 0; k < 20; k++) Muestra.desde(mapaMuestra(hora: _fin.add(Duration(seconds: 2 * k)), temp: null, hwOk: false))];
      expect(proyectar(DatosProyeccion(recientes: recientes), const {}).where((p) => p.id == 'freno'), isEmpty);
    });

    test('con grados estables: sin riesgo', () {
      final recientes = [
        for (var k = 0; k < 50; k++) Muestra.desde(mapaMuestra(hora: _fin.add(Duration(seconds: 2 * k)), temp: 60, potencia: 10))
      ];
      final f = _id(proyectar(DatosProyeccion(horarias: const {}, recientes: recientes), const {}), 'freno');
      expect(f.valor, Tx.sinRiesgo);
      expect(f.pideIncidente, isFalse);
    });

    test('sin grados y sin frenos: nunca «sin riesgo» (no hay con qué afirmarlo)', () {
      final recientes = [
        for (var k = 0; k < 20; k++)
          Muestra.desde(mapaMuestra(hora: _fin.add(Duration(seconds: 2 * k)), temp: null, hwOk: false)
            ..['sen'] = {...(mapaMuestra(hora: _fin)['sen'] as Map), 'presion': 'elevada'}),
      ];
      expect(recientes.last.presion, Presion.elevada);
      expect(proyectar(DatosProyeccion(horarias: const {}, recientes: recientes), const {}).where((p) => p.id == 'freno'), isEmpty);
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

  test('ACI: con 3 discos y un reinicio en el medio, el horizonte de 30 días se sigue verificando', () async {
    final dir = Directory.systemTemp.createTempSync('aci');
    addTearDown(() => dir.deleteSync(recursive: true));
    final an = AnalisisHorario(discos: {'C': _modeloCalibrado(), 'D': _modeloCalibrado(), 'E': _modeloCalibrado()});
    FuenteProyecciones fuente() => FuenteProyecciones(leer: (_, _) async => an);
    final discos = [for (final l in ['C', 'D', 'E']) discoMap(letras: [l], libre: 500 * _gb, total: 1000 * _gb)];
    var mo = MotorInteligente(evaluador: _sinEvaluar, datos: dir, fuente: fuente(), reloj: () => _fin);
    await mo.cargar();
    for (var k = 0; k <= 32 * 48; k++) {
      final t = _fin.add(Duration(minutes: 30 * k));
      if (k == 15 * 48) {
        await mo.guardar();
        mo = MotorInteligente(evaluador: _sinEvaluar, datos: dir, fuente: fuente(), reloj: () => t);
        await mo.cargar();
      }
      mo.actualizar(Muestra.desde(mapaMuestra(hora: t, discos: discos)));
    }
    for (final l in ['C', 'D', 'E']) {
      expect(mo.aci['espacio:$l@30']?.cobertura, isNotNull, reason: l);
    }
  });

  test('ACI: las bandas vencidas hace más de la tolerancia (reinicio de 3 días) se descartan sin puntuar', () async {
    final dir = Directory.systemTemp.createTempSync('vencidas');
    addTearDown(() => dir.deleteSync(recursive: true));
    final an = AnalisisHorario(discos: {'C': _modeloCalibrado()});
    final discos = [discoMap(libre: 20 * _gb, total: 1000 * _gb)];
    var mo = MotorInteligente(evaluador: _sinEvaluar, datos: dir, fuente: FuenteProyecciones(leer: (_, _) async => an), reloj: () => _fin);
    await mo.cargar();
    mo.actualizar(Muestra.desde(mapaMuestra(hora: _fin, discos: discos)));
    await mo.guardar();
    final t = _fin.add(const Duration(days: 3));
    mo = MotorInteligente(evaluador: _sinEvaluar, datos: dir, fuente: FuenteProyecciones(leer: (_, _) async => an), reloj: () => t);
    await mo.cargar();
    mo.actualizar(Muestra.desde(mapaMuestra(hora: t, discos: discos)));
    expect(mo.aci['espacio:C@1'], isNull); // venció hace 2 días: no se puntúa
    expect(mo.aci['espacio:C@3']?.cobertura, isNotNull); // vence justo ahora: sí
  });

  test('ACI: un reinicio al rato no vuelve a emitir las bandas del disco del mismo análisis', () async {
    final dir = Directory.systemTemp.createTempSync('reemision');
    addTearDown(() => dir.deleteSync(recursive: true));
    final an = AnalisisHorario(discos: {'C': _modeloCalibrado()});
    final discos = [discoMap(libre: 20 * _gb, total: 1000 * _gb)];
    var mo = MotorInteligente(evaluador: _sinEvaluar, datos: dir, fuente: FuenteProyecciones(leer: (_, _) async => an), reloj: () => _fin);
    await mo.cargar();
    mo.actualizar(Muestra.desde(mapaMuestra(hora: _fin, discos: discos)));
    expect(mo.pendientesAci('espacio:C@7'), 1);
    await mo.guardar();
    final t = _fin.add(const Duration(minutes: 10));
    mo = MotorInteligente(evaluador: _sinEvaluar, datos: dir, fuente: FuenteProyecciones(leer: (_, _) async => an), reloj: () => t);
    await mo.cargar();
    mo.actualizar(Muestra.desde(mapaMuestra(hora: t, discos: discos)));
    expect(mo.pendientesAci('espacio:C@7'), 1);
    // Una hora después (análisis nuevo) sí.
    final t2 = t.add(const Duration(hours: 1, minutes: 2));
    mo.actualizar(Muestra.desde(mapaMuestra(hora: t2, discos: discos)));
    await mo.esperarAnalisis();
    mo.actualizar(Muestra.desde(mapaMuestra(hora: t2.add(const Duration(minutes: 1)), discos: discos)));
    expect(mo.pendientesAci('espacio:C@7'), 2);
  });

  test('replay: con una lectura horaria lenta en curso no se avanza la recarga y se puede esperar', () async {
    final dir = Directory.systemTemp.createTempSync('lenta');
    addTearDown(() => dir.deleteSync(recursive: true));
    final llamadas = <DateTime>[];
    final lista = Completer<AnalisisHorario>();
    final an = AnalisisHorario(discos: {'C': _modeloCalibrado()});
    final f = FuenteProyecciones(leer: (_, ahora) {
      llamadas.add(ahora);
      return lista.future;
    });
    final mo = MotorInteligente(evaluador: _sinEvaluar, datos: dir, fuente: f, reloj: () => _fin);
    Muestra m(int min) => Muestra.desde(mapaMuestra(hora: _fin.add(Duration(minutes: min)), discos: [discoMap(libre: 20 * _gb, total: 1000 * _gb)]));
    mo.actualizar(m(0));
    mo.actualizar(m(61)); // la primera lectura sigue en curso: no se pide otra
    expect(llamadas, [_fin]);
    lista.complete(an);
    await mo.esperarAnalisis();
    mo.actualizar(m(62)); // reintento al minuto; el análisis leído para _fin ya se aplica
    expect(llamadas, [_fin, _fin.add(const Duration(minutes: 62))]);
    expect(identical(f.analisis, an), isTrue);
    expect(mo.proyecciones.firstWhere((p) => p.id == 'espacio:C').medianaDias, isNotNull);
  });

  test('FuenteProyecciones lee las series horarias de una carpeta (vacía: sin series)', () async {
    final dir = Directory.systemTemp.createTempSync('proy');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = FuenteProyecciones();
    await f.recargar(dir, ahora: _fin);
    // Se aplica en el primer tick con hora >= la de lectura + U.aplicarAnalisisTras (determinista).
    expect(f.tomar(_fin), isNull);
    final a = f.tomar(_fin.add(const Duration(minutes: 1)));
    expect(a, isNotNull);
    expect(a!.series, isEmpty);
    expect(a.discos, isEmpty);
  });

  test('las entradas en vivo son las columnas del crudo con su cuantización (vivo == replay)', () {
    final mapa = mapaMuestra(hora: _fin, discos: [
      discoMap(libre: 123456789012, total: 512 * _gb),
      discoMap(letras: ['D', 'E'], libre: 7 * _gb + 12345, total: 931 * _gb + 999),
    ]);
    ((mapa['sen'] as Map)['bat'] as Map)
      ..['disenoWh'] = 52.37
      ..['tasaDescarga'] = 8.44;
    mapa['energia'] = [false, 63, 3600];
    final crudo = {for (final (c, v) in medidasDe(mapa)) if (v != null) c.nombre: (v / c.escala).round() * c.escala};
    final vivo = medidasProyeccion(Muestra.desde(mapa));
    for (final e in vivo.entries) {
      expect(crudo.containsKey(e.key), isTrue, reason: '${e.key} no se guarda en el crudo');
      expect(e.value, crudo[e.key], reason: e.key);
    }
    for (final k in ['usado:C', 'totalGB:C', 'usado:DE', 'totalGB:DE', 'commit', 'comTotalMB', 'batLlenaWh', 'batDisenoWh', 'batW', 'bat']) {
      expect(vivo.containsKey(k), isTrue, reason: k);
    }
  });

  test('leerHorarias toma las columnas de los archivos horarios hasta «ahora», no de los posteriores', () async {
    final dir = Directory.systemTemp.createTempSync('horarias');
    addTearDown(() => dir.deleteSync(recursive: true));
    final hora = Directory('${dir.path}${Platform.pathSeparator}hora')..createSync();
    // Octubre con el disco C; noviembre y diciembre (después de «ahora») sólo con D y F.
    void mes(String nombre, DateTime desde, String columna) {
      final e = EscritorSegmento(File('${hora.path}${Platform.pathSeparator}$nombre.seg'), nivel: Niveles.hora);
      for (var h = 0; h < 72; h++) {
        final c = Cubeta()..agregar(300 + h / 24);
        e.agregar(TipoRegistro.rollup, codificarRollup(desde.add(Duration(hours: h)), const Duration(hours: 1), {columna: c}));
      }
      e.cerrar();
    }

    mes('2026-10', DateTime(2026, 10, 17), 'usado:C');
    mes('2026-11', DateTime(2026, 11, 3), 'usado:D');
    mes('2026-12', DateTime(2026, 12, 3), 'usado:F');
    final h = await leerHorarias(dir, ahora: DateTime(2026, 10, 21));
    expect(h.keys, contains('usado:C'));
    expect(h['usado:C'], hasLength(72));
    expect(h.keys, isNot(contains('usado:D')));
    expect(h.keys, isNot(contains('usado:F')));
  });
}

/// Modelo de disco calibrado a mano en todos los horizontes (30 errores por horizonte, ±0,5 GB por día de horizonte).
ModeloDisco _modeloCalibrado() {
  final x = [for (var i = 0; i < 240; i++) i / 24];
  final y = [for (var i = 0; i < 240; i++) 400 + x[i] + 0.1 * math.sin(i.toDouble())];
  return ModeloDisco(
    tendencia: tendencia(x, y)!,
    pendiente: 1,
    ritmoEscalones: 0,
    errores: {
      for (final h in U.horizontesDisco) h: [for (var i = 0; i < 30; i++) (i - 14.5) / 14.5 * 0.5 * h]
    },
  );
}
