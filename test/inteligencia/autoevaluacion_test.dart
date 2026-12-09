import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/inteligencia/autoevaluacion.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/pronostico.dart';
import 'package:monitor_sistema/inteligencia/proyecciones.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/modelo.dart';

import '../ayudas.dart';

const _gb = 1 << 30;

/// «Todo sigue igual», con una banda de ±1.
({double p10, double mediana, double p90}) _ingenuo(List<double> pasado, int h) =>
    (p10: pasado.last - 1, mediana: pasado.last, p90: pasado.last + 1);

List<double> _rampa(int n, {double desde = 100, double paso = 2}) => [for (var i = 0; i < n; i++) desde + paso * i];

double _normal(math.Random r) => math.sqrt(-2 * math.log(1 - r.nextDouble())) * math.cos(2 * math.pi * r.nextDouble());

/// Uso horario (GB) de [dias] días hasta [fin]: rampa de [porDia] GB/día con ruido.
List<PuntoHistorico> _usoHorario(DateTime fin, double dias, {double porDia = 2, int semilla = 3}) {
  final r = math.Random(semilla);
  final n = (dias * 24).round();
  return [
    for (var h = 0; h < n; h++)
      () {
        final v = 400 + porDia * h / 24 + 0.3 * _normal(r);
        return PuntoHistorico(fin.subtract(Duration(hours: n - 1 - h)), v, v, v);
      }(),
  ];
}

ResultadoEvaluacion _res({double mase = 0.5, double cobertura = 0.8, required DateTime fecha}) =>
    ResultadoEvaluacion(mase: mase, pinball10: 0.1, pinball90: 0.1, cobertura: cobertura, fecha: fecha);

void main() {
  group('métricas', () {
    test('MASE del pronóstico perfecto = 0 y del ingenuo = 1', () {
      final ent = [0.0, 1.0, 2.0, 3.0, 4.0], real = [5.0, 6.0, 7.0];
      expect(mase(real, real, ent), 0);
      expect(mase(real, [4.0, 5.0, 6.0], ent), closeTo(1, 1e-12));
      // A h pasos, el denominador es el ingenuo a h pasos (el ingenuo sigue dando 1).
      expect(mase(real, [2.0, 3.0, 4.0], ent, paso: 3), closeTo(1, 1e-12));
      // Sin error del ingenuo en el entrenamiento (serie plana) no hay escala: NaN.
      expect(mase(real, real, [3.0, 3.0, 3.0]).isNaN, isTrue);
    });

    test('pinball: con q = real es 0; asimétrica según τ', () {
      expect(pinball([1.0, 2.0, 3.0], [1.0, 2.0, 3.0], 0.1), 0);
      expect(pinball([10.0], [8.0], 0.9), closeTo(1.8, 1e-12));
      expect(pinball([10.0], [12.0], 0.9), closeTo(0.2, 1e-12));
    });

    test('cobertura: bandas que siempre contienen = 1; la mitad = 0,5', () {
      expect(cobertura([1.0, 2.0, 3.0, 4.0], [0.0, 0.0, 0.0, 0.0], [9.0, 9.0, 9.0, 9.0]), 1);
      expect(cobertura([1.0, 2.0, 3.0, 4.0], [0.0, 0.0, 5.0, 5.0], [9.0, 9.0, 9.0, 9.0]), 0.5);
    });
  });

  group('evaluar', () {
    test('un pronosticador que copia el ingenuo da MASE ≈ 1 → la proyección queda oculta', () {
      final r = evaluar(_rampa(30), _ingenuo, horizonte: 1);
      expect(r.suficiente, isTrue);
      expect(r.mase, closeTo(1, 1e-9));
      expect(r.oculta, isTrue);
      // proyectar no la muestra.
      final m = Muestra.desde(mapaMuestra(hora: DateTime(2026, 12, 9, 12), discos: [discoMap(libre: 30 * _gb, total: 1000 * _gb)]));
      final l = proyectar(DatosProyeccion(recientes: [m]), {'espacio:C': r});
      expect(l.firstWhere((p) => p.id == 'espacio:C').mostrar, isFalse);
    });

    test('con una rampa limpia y Theil–Sen da MASE < 1 → visible', () {
      final r = evaluar(_rampa(30), pronosticadorSen(), horizonte: 1);
      expect(r.suficiente, isTrue);
      expect(r.mase, lessThan(1));
      expect(r.oculta, isFalse);
      expect(r.cobertura, 1);
      // También a 3 pasos.
      expect(evaluar(_rampa(30), pronosticadorSen(), horizonte: 3).mase, lessThan(1));
      final m = Muestra.desde(mapaMuestra(hora: DateTime(2026, 12, 9, 12), discos: [discoMap(libre: 30 * _gb, total: 1000 * _gb)]));
      final l = proyectar(DatosProyeccion(recientes: [m]), {'espacio:C': r});
      expect(l.firstWhere((p) => p.id == 'espacio:C').mostrar, isTrue);
    });

    test('pocos datos (menos orígenes que los pedidos) o sin error del ingenuo → «sin datos suficientes», no se oculta', () {
      for (final serie in [_rampa(6), List.filled(30, 5.0)]) {
        final r = evaluar(serie, _ingenuo, horizonte: 1);
        expect(r.suficiente, isFalse);
        expect(r.oculta, isFalse);
        expect(r.toJson()['estado'], sinDatosSuficientes);
        expect(() => jsonEncode(r.toJson()), returnsNormally); // sin NaN en el JSON
      }
    });

    test('Theil–Sen con escalones: un escalón aislado no arruina el pronóstico', () {
      final s = [for (var i = 0; i < 30; i++) 100.0 + 2 * i + (i >= 10 ? 80 : 0)];
      final r = evaluar(s, pronosticadorSen(escalonMinimo: 5), horizonte: 1);
      expect(r.mase, lessThan(1));
    });

    test('toJson / deJson ida y vuelta', () {
      final f = DateTime(2026, 12, 9, 3, 1);
      final r = evaluar(_rampa(30), _ingenuo, horizonte: 1, fecha: f);
      final v = ResultadoEvaluacion.deJson(jsonDecode(jsonEncode(r.toJson())))!;
      expect(v.mase, r.mase);
      expect(v.cobertura, r.cobertura);
      expect(v.fecha, f);
      final s = ResultadoEvaluacion.deJson(jsonDecode(jsonEncode(evaluar(_rampa(3), _ingenuo, horizonte: 1, fecha: f).toJson())))!;
      expect(s.suficiente, isFalse);
      expect(ResultadoEvaluacion.deJson('basura'), isNull);
    });
  });

  group('debeEvaluar', () {
    final hoy301 = DateTime(2026, 12, 9, 3, 1);
    test('a las 02:59 no; a las 03:01 con la última hace 21 h sí', () {
      expect(debeEvaluar(null, DateTime(2026, 12, 9, 2, 59)), isFalse);
      expect(debeEvaluar(hoy301.subtract(const Duration(hours: 21)), DateTime(2026, 12, 9, 2, 59)), isFalse);
      expect(debeEvaluar(hoy301.subtract(const Duration(hours: 21)), hoy301), isTrue);
    });

    test('nunca → sí (después de las 03:00); hace 19 h → no', () {
      expect(debeEvaluar(null, hoy301), isTrue);
      expect(debeEvaluar(null, DateTime(2026, 12, 9, 15)), isTrue);
      expect(debeEvaluar(hoy301.subtract(const Duration(hours: 19)), hoy301), isFalse);
    });

    test('reloj hacia atrás: una última en el futuro por más de 1 h cuenta como nunca; por menos, espera', () {
      expect(debeEvaluar(hoy301.add(const Duration(hours: 2)), hoy301), isTrue);
      expect(debeEvaluar(hoy301.add(const Duration(days: 30)), hoy301), isTrue);
      expect(debeEvaluar(hoy301.add(const Duration(minutes: 30)), hoy301), isFalse);
    });
  });

  group('ACI', () {
    test('empujar: un solo paso acotado, hacia más ancho con cobertura baja y más angosto con alta', () {
      final baja = Aci(), alta = Aci(), lejos = Aci();
      final e0 = Aci().escala;
      baja.empujar(0.6);
      alta.empujar(0.95);
      lejos.empujar(0.0); // muy lejos: el mismo paso máximo que 0,6
      expect(baja.escala, greaterThan(e0));
      expect(alta.escala, lessThan(e0));
      expect(lejos.escala, closeTo(baja.escala, 1e-12));
      expect(baja.escala, lessThan(Aci.escalaMax));
    });
  });

  group('series y carpeta', () {
    final ahora = DateTime(2026, 12, 9, 3, 1);
    test('evaluarSeries: disco por id `espacio:<letra>`, determinista; SSD con pocos días: sin datos suficientes', () {
      final h = {
        'usado:CE': _usoHorario(ahora, 30),
        'totalGB:CE': [for (final p in _usoHorario(ahora, 30)) PuntoHistorico(p.t, 1000, 1000, 1000)],
        'usadoPct:0': [for (var d = 0; d < 4; d++) PuntoHistorico(ahora.subtract(Duration(days: 4 - d)), 3.0 + d, 3.0 + d, 3.0 + d)],
      };
      final a = evaluarSeries(h, ahora: ahora);
      expect(a.keys, containsAll(['espacio:C', 'ssd:0']));
      expect(a.containsKey('totalGB:CE'), isFalse);
      expect(a['espacio:C']!.suficiente, isTrue);
      expect(a['espacio:C']!.mase, lessThan(1)); // rampa diaria clara: le gana al ingenuo
      expect(a['espacio:C']!.fecha, ahora);
      expect(a['ssd:0']!.suficiente, isFalse);
      final b = evaluarSeries(h, ahora: ahora);
      expect(jsonEncode({for (final e in b.entries) e.key: e.value.toJson()}), jsonEncode({for (final e in a.entries) e.key: e.value.toJson()}));
    });

    test('evaluarCarpeta escribe evaluacion.json (sin .tmp) y se vuelve a leer; uno roto se ignora', () async {
      final dir = Directory.systemTemp.createTempSync('autoeval');
      addTearDown(() => dir.deleteSync(recursive: true));
      final r = await evaluarCarpeta(dir.path, ahora: ahora);
      expect(r, isEmpty);
      final f = File('${dir.path}${Platform.pathSeparator}$archivoAutoevaluacion');
      expect(f.existsSync(), isTrue);
      expect(File('${f.path}.tmp').existsSync(), isFalse);
      final leida = leerEvaluacion(f.readAsBytesSync())!;
      expect(leida.$1, ahora);
      expect(leida.$2, isEmpty);
      expect(leerEvaluacion(utf8.encode('{no es json')), isNull);
      expect(leerEvaluacion(utf8.encode('{"v":1,"fecha":"x"}')), isNull);
      expect(archivoAutoevaluacion, 'evaluacion.json');
    });
  });

  group('motor', () {
    final noche = DateTime(2026, 12, 9, 2, 59);
    final an = analizar({'usado:C': _usoHorario(noche, 10, porDia: 2)});
    Muestra m(DateTime t) => Muestra.desde(mapaMuestra(hora: t, discos: [discoMap(libre: 300 * _gb, total: 1000 * _gb)]));

    Directory carpeta() {
      final dir = Directory.systemTemp.createTempSync('autoeval-motor');
      addTearDown(() => dir.deleteSync(recursive: true));
      return dir;
    }

    test('corre después de las 03:00 una sola vez (en curso no se repite), oculta MASE ≥ 1 y empuja ACI fuera de 0,75–0,85',
        () async {
      final dir = carpeta();
      final llamadas = <DateTime>[];
      var lista = Completer<Map<String, ResultadoEvaluacion>?>();
      final mo = MotorInteligente(
          datos: dir,
          reloj: () => noche,
          fuente: FuenteProyecciones(leer: (_, _) async => an),
          evaluador: (ruta, ahora, escalas) {
            expect(ruta, dir.path);
            llamadas.add(ahora);
            return lista.future;
          });
      await mo.cargar();
      mo.aci['espacio:C@1'] = Aci();
      mo.aci['espacio:C@7'] = Aci();
      mo.aci['commit'] = Aci();
      final e0 = Aci().escala;
      mo.actualizar(m(noche));
      expect(llamadas, isEmpty);
      final t1 = noche.add(const Duration(minutes: 2)); // 03:01
      mo.actualizar(m(t1));
      expect(llamadas, [t1]);
      mo.actualizar(m(t1.add(const Duration(minutes: 1)))); // en curso: no se pide otra
      expect(llamadas, [t1]);
      expect(mo.proyecciones.firstWhere((p) => p.id == 'espacio:C').mostrar, isTrue);
      lista.complete({'espacio:C': _res(mase: 1.3, cobertura: 0.6, fecha: t1), 'commit': _res(cobertura: 0.8, fecha: t1)});
      await mo.esperarAnalisis();
      mo.actualizar(m(t1.add(const Duration(minutes: 2))));
      expect(mo.evaluaciones['espacio:C']!.mase, 1.3);
      expect(mo.proyecciones.firstWhere((p) => p.id == 'espacio:C').mostrar, isFalse);
      expect(mo.aci['espacio:C@1']!.escala, greaterThan(e0));
      expect(mo.aci['espacio:C@7']!.escala, greaterThan(e0));
      expect(mo.aci['commit']!.escala, e0); // dentro de 0,75–0,85: no se toca
      // Al día siguiente a las 02:59 no; a las 03:05 (> 20 h) sí, y si dice MASE < 1 se vuelve a mostrar.
      lista = Completer();
      mo.actualizar(m(noche.add(const Duration(days: 1))));
      expect(llamadas, hasLength(1));
      final t2 = t1.add(const Duration(days: 1, minutes: 4));
      mo.actualizar(m(t2));
      expect(llamadas, [t1, t2]);
      lista.complete({'espacio:C': _res(mase: 0.4, fecha: t2)});
      await mo.esperarAnalisis();
      mo.actualizar(m(t2.add(const Duration(minutes: 1))));
      expect(mo.proyecciones.firstWhere((p) => p.id == 'espacio:C').mostrar, isTrue);
    });

    test('evaluacion.json válido se carga (oculta y no reevalúa antes de 20 h); uno roto se ignora y se reevalúa', () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 3, 1);
      final f = File('${dir.path}${Platform.pathSeparator}$archivoAutoevaluacion');
      f.writeAsStringSync(jsonEncode(evaluacionJson(t1, {'espacio:C': _res(mase: 2, fecha: t1)})));
      final llamadas = <DateTime>[];
      Future<Map<String, ResultadoEvaluacion>?> ev(String _, DateTime ahora, Map<String, double> _) async {
        llamadas.add(ahora);
        return const {};
      }

      var mo = MotorInteligente(datos: dir, reloj: () => t1, fuente: FuenteProyecciones(leer: (_, _) async => an), evaluador: ev);
      await mo.cargar();
      mo.actualizar(m(t1.add(const Duration(hours: 2))));
      expect(llamadas, isEmpty);
      expect(mo.proyecciones.firstWhere((p) => p.id == 'espacio:C').mostrar, isFalse);

      f.writeAsStringSync('{roto');
      mo = MotorInteligente(datos: dir, reloj: () => t1, fuente: FuenteProyecciones(leer: (_, _) async => an), evaluador: ev);
      await mo.cargar();
      expect(mo.evaluaciones, isEmpty);
      final t = t1.add(const Duration(hours: 2));
      mo.actualizar(m(t));
      expect(llamadas, [t]);
    });

    test('el evaluador por omisión corre en otro isolate y escribe evaluacion.json en la carpeta de datos', () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 3, 1);
      final mo = MotorInteligente(datos: dir, reloj: () => t1, fuente: FuenteProyecciones(leer: (_, _) async => an));
      await mo.cargar();
      mo.actualizar(m(t1));
      await mo.esperarAnalisis();
      final f = File('${dir.path}${Platform.pathSeparator}$archivoAutoevaluacion');
      expect(f.existsSync(), isTrue);
      expect(leerEvaluacion(f.readAsBytesSync())!.$1, t1);
    });
  });

  test('umbrales de la autoevaluación', () {
    expect(U.maseMaxProyeccion, 1);
    expect(U.coberturaMin, 0.75);
    expect(U.coberturaMax, 0.85);
    expect(U.horaEvaluacion, 3);
    expect(U.entreEvaluaciones, const Duration(hours: 20));
    expect(U.origenesEvaluacion, 7);
  });
}
