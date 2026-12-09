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
import 'package:monitor_sistema/textos.dart';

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

/// ACI con [aciertos] de [total] registros dentro de la banda.
Aci _aciCon(int aciertos, int total) {
  final a = Aci();
  for (var i = 0; i < total; i++) {
    a.registrar(i < aciertos ? 5 : 50, 0, 10);
  }
  return a;
}

Aci _copia(Aci a) => Aci.deJson(a.toJson())!;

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

    test('pocos datos (entrenamiento < 14 bloques o menos de 7 orígenes) o sin error del ingenuo → «sin datos suficientes»', () {
      for (final serie in [_rampa(6), _rampa(20), List.filled(30, 5.0)]) {
        final r = evaluar(serie, _ingenuo, horizonte: 1);
        expect(r.suficiente, isFalse);
        expect(r.oculta, isFalse);
        expect(r.toJson()['estado'], sinDatosSuficientes);
        expect(() => jsonEncode(r.toJson()), returnsNormally); // sin NaN en el JSON
      }
      expect(evaluar(_rampa(21), _ingenuo, horizonte: 1).suficiente, isTrue); // 14 + 7
    });

    test('Theil–Sen con escalones: un escalón aislado no arruina el pronóstico', () {
      final s = [for (var i = 0; i < 30; i++) 100.0 + 2 * i + (i >= 10 ? 80 : 0)];
      final r = evaluar(s, pronosticadorSen(escalonMinimo: 5), horizonte: 1);
      expect(r.mase, lessThan(1));
    });

    test('días sin datos (NaN) no se juntan: el tiempo es el real', () {
      final s = [for (var i = 0; i < 30; i++) i >= 18 && i < 21 ? double.nan : 100.0 + 2 * i];
      final r = evaluar(s, pronosticadorSen(), horizonte: 1);
      expect(r.suficiente, isTrue);
      expect(r.mase, closeTo(0, 1e-9)); // si se juntaran, el salto del hueco parecería error
    });

    test('orígenes cuya ventana contiene un escalón marcado no se puntúan (ni el entrenamiento)', () {
      final s = [for (var i = 0; i < 30; i++) 100.0 + 2 * i + (i >= 25 ? 80 : 0)];
      expect(evaluar(s, pronosticadorSen(escalonMinimo: 5), horizonte: 1).oculta, isTrue); // el salto cae en un origen
      final r = evaluar(s, pronosticadorSen(escalonMinimo: 5), horizonte: 1, excluir: {25});
      expect(r.mase, closeTo(0, 1e-9));
      expect(r.oculta, isFalse);
    });

    test('toJson / deJson ida y vuelta', () {
      final f = DateTime(2026, 12, 9, 3, 1);
      final r = evaluar(_rampa(30), _ingenuo, horizonte: 1, fecha: f);
      final v = ResultadoEvaluacion.deJson(jsonDecode(jsonEncode(r.toJson())))!;
      expect(v.mase, r.mase);
      expect(v.cobertura, r.cobertura);
      expect(v.fecha, f);
      expect(v.oculta, isTrue);
      final s = ResultadoEvaluacion.deJson(jsonDecode(jsonEncode(evaluar(_rampa(3), _ingenuo, horizonte: 1, fecha: f).toJson())))!;
      expect(s.suficiente, isFalse);
      expect(ResultadoEvaluacion.deJson('basura'), isNull);
    });
  });

  group('histéresis', () {
    test('se oculta con MASE ≥ 1 y vuelve sólo con ≤ 0,9: alternar 0,95 / 1,05 no parpadea', () {
      final f = DateTime(2026, 12, 9, 3);
      ResultadoEvaluacion? previa;
      final vistos = <bool>[];
      for (final m in [0.95, 1.05, 0.95, 1.05, 0.95, 0.9, 0.95, 1.0]) {
        previa = _res(mase: m, fecha: f).conHisteresis(previa);
        vistos.add(previa.oculta);
      }
      expect(vistos, [false, true, true, true, true, false, false, true]);
      // Sin datos previos ni anterior oculta: no oculta.
      expect(ResultadoEvaluacion.insuficiente(f).conHisteresis(null).oculta, isFalse);
      expect(ResultadoEvaluacion.insuficiente(f).conHisteresis(_res(mase: 0.5, fecha: f)).oculta, isFalse);
    });

    test('una noche «sin datos suficientes» conserva el oculta anterior (y la siguiente con 0,95 sigue oculta)', () {
      final f = DateTime(2026, 12, 9, 3);
      final oculta = _res(mase: 1.2, fecha: f).conHisteresis(null);
      final sinDatos = ResultadoEvaluacion.insuficiente(f).conHisteresis(oculta);
      expect(sinDatos.suficiente, isFalse);
      expect(sinDatos.oculta, isTrue);
      final ida = ResultadoEvaluacion.deJson(jsonDecode(jsonEncode(sinDatos.toJson())))!;
      expect(ida.oculta, isTrue);
      expect(ida.suficiente, isFalse);
      expect(_res(mase: 0.95, fecha: f).conHisteresis(ida).oculta, isTrue);
      expect(_res(mase: 0.85, fecha: f).conHisteresis(ida).oculta, isFalse);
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

    test('registros: cuántos hay en el buffer; nuevos desde el último empujón (se guarda en el JSON)', () {
      expect(_aciCon(8, 10).registros, 10);
      expect(_aciCon(8, 10).cobertura, closeTo(0.8, 1e-12));
      final a = _aciCon(250, 250);
      expect(a.registros, 200);
      expect(a.nuevos, 250);
      a.empujar(0.6);
      expect(a.nuevos, 0);
      a.registrar(50, 0, 10);
      a.registrar(5, 0, 10);
      expect(a.nuevos, 2);
      expect(a.coberturaUltimos(2), 0.5);
      expect(a.coberturaUltimos(1), 1);
      expect(_copia(a).nuevos, 2);
      expect(Aci.deJson({'a': 0.2, 'e': [1, 0, 0]})!.nuevos, 3); // un motor.json anterior: todo es nuevo
    });
  });

  group('series', () {
    final ahora = DateTime(2026, 12, 9, 3, 1);
    test('bloques diarios con cambio de hora: un día de 23 h y uno de 25 h son un bloque cada uno', () {
      // La máquina de pruebas no tiene horario de verano: los puntos llevan la hora local como campos (UTC), con la
      // hora 2 que falta el día que se adelanta y la hora 1 repetida el día que se atrasa.
      final pts = <PuntoHistorico>[
        for (final h in [for (var h = 0; h < 24; h++) if (h != 2) h]) PuntoHistorico(DateTime.utc(2026, 3, 29, h), 10, 10, 10),
        for (var h = 0; h < 24; h++) PuntoHistorico(DateTime.utc(2026, 3, 30, h), 20, 20, 20),
        for (final h in [0, 1, 1, for (var h = 2; h < 24; h++) h]) PuntoHistorico(DateTime.utc(2026, 10, 25, h), 30, 30, 30),
      ];
      final b = bloquesDiarios(pts);
      expect(b.first, 10);
      expect(b[1], 20);
      expect(b.last, 30);
      expect(b, hasLength(DateTime.utc(2026, 10, 25).difference(DateTime.utc(2026, 3, 29)).inDays + 1));
      expect(b.where((v) => v.isFinite), hasLength(3));
      // Las mismas horas locales con un desfase de 23 h / 25 h entre medianoches no corren el índice.
      final cerca = bloquesDiarios([
        PuntoHistorico(DateTime(2026, 3, 29, 0), 1, 1, 1),
        PuntoHistorico(DateTime(2026, 3, 29, 23, 30), 1, 1, 1),
        PuntoHistorico(DateTime(2026, 3, 30, 0, 30), 2, 2, 2),
      ]);
      expect(cerca, [1, 2]);
    });

    test('bloques diarios alineados a medianoche, con NaN en los días sin datos', () {
      final pts = [
        for (var h = 0; h < 30; h++) PuntoHistorico(DateTime(2026, 12, 1, 20).add(Duration(hours: h)), h.toDouble(), h.toDouble(), h.toDouble()),
        PuntoHistorico(DateTime(2026, 12, 4, 1), null, null, null),
        PuntoHistorico(DateTime(2026, 12, 5, 10), 100, 100, 100),
      ];
      final b = bloquesDiarios(pts);
      // 1/12 (20 a 23 h), 2/12 (0 a 23 h), 3/12 (0 y 1 h), 4/12 (hueco), 5/12.
      expect(b, hasLength(5));
      expect(b[0], closeTo(1.5, 1e-12));
      expect(b[1], closeTo(15.5, 1e-12));
      expect(b[2], closeTo(28.5, 1e-12));
      expect(b[3].isNaN, isTrue);
      expect(b[4], 100);
    });

    test('evaluarSeries: disco por id `espacio:<letra>`, determinista; SSD y batería no evaluables', () {
      final h = {
        'usado:CE': _usoHorario(ahora, 30),
        'totalGB:CE': [for (final p in _usoHorario(ahora, 30)) PuntoHistorico(p.t, 1000, 1000, 1000)],
        'usadoPct:0': [for (var d = 0; d < 40; d++) PuntoHistorico(ahora.subtract(Duration(days: 40 - d)), 3.0 + d, 3.0 + d, 3.0 + d)],
        'batLlenaWh': [for (var d = 0; d < 40; d++) PuntoHistorico(ahora.subtract(Duration(days: 40 - d)), 50.0 - d / 10, 50.0 - d / 10, 50.0 - d / 10)],
      };
      final a = evaluarSeries(h, ahora: ahora);
      expect(a.keys, containsAll(['espacio:C', 'ssd:0', 'bateria']));
      expect(a.containsKey('totalGB:CE'), isFalse);
      expect(a['espacio:C']!.suficiente, isTrue);
      expect(a['espacio:C']!.mase, lessThan(1)); // rampa diaria clara: le gana al ingenuo
      expect(a['espacio:C']!.fecha, ahora);
      for (final id in ['ssd:0', 'bateria']) {
        expect(a[id]!.suficiente, isFalse);
        expect(a[id]!.oculta, isFalse);
        expect(a[id]!.estado, noEvaluable);
      }
      final b = evaluarSeries(h, ahora: ahora);
      expect(jsonEncode({for (final e in b.entries) e.key: e.value.toJson()}), jsonEncode({for (final e in a.entries) e.key: e.value.toJson()}));
    });

    test('disco a 2 GB/día con una instalación de 80 GB dentro de la última semana → no se oculta', () {
      final base = _usoHorario(ahora, 30);
      final salto = ahora.subtract(const Duration(days: 4, hours: 5));
      final h = {
        'usado:C': [for (final p in base) p.t.isBefore(salto) ? p : PuntoHistorico(p.t, p.media! + 80, p.max! + 80, p.media! + 80)],
        'totalGB:C': [for (final p in base) PuntoHistorico(p.t, 1000, 1000, 1000)],
      };
      final r = evaluarSeries(h, ahora: ahora)['espacio:C']!;
      expect(r.suficiente, isTrue);
      expect(r.oculta, isFalse);
    });

    test('evaluarCarpeta sólo lee (no escribe); evaluacion.json se lee y uno roto se ignora', () async {
      final dir = Directory.systemTemp.createTempSync('autoeval');
      addTearDown(() => dir.deleteSync(recursive: true));
      final r = await evaluarCarpeta(dir.path, ahora: ahora);
      expect(r, isEmpty);
      expect(dir.listSync(), isEmpty);
      final leida = leerEvaluacion(utf8.encode(jsonEncode(evaluacionJson(ahora, {'espacio:C': _res(mase: 2, fecha: ahora)}))))!;
      expect(leida.$1, ahora);
      expect(leida.$2['espacio:C']!.oculta, isTrue);
      expect(leerEvaluacion(utf8.encode('{no es json')), isNull);
      expect(leerEvaluacion(utf8.encode('{"v":1,"fecha":"x"}')), isNull);
      expect(archivoEvaluacion, 'evaluacion.json');
    });
  });

  group('motor', () {
    final noche = DateTime(2026, 12, 9, 2, 59);
    final an = analizar({'usado:C': _usoHorario(noche, 10, porDia: 2)});
    Muestra m(DateTime t) => Muestra.desde(mapaMuestra(hora: t, discos: [discoMap(libre: 300 * _gb, total: 1000 * _gb)]));
    bool visible(MotorInteligente mo) => mo.proyecciones.firstWhere((p) => p.id == 'espacio:C').mostrar;
    File archivo(Directory d) => File('${d.path}${Platform.pathSeparator}$archivoEvaluacion');

    Directory carpeta() {
      final dir = Directory.systemTemp.createTempSync('autoeval-motor');
      addTearDown(() => dir.deleteSync(recursive: true));
      return dir;
    }

    test('corre después de las 03:00 una sola vez (en curso no se repite), oculta con histéresis y escribe evaluacion.json',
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
      mo.actualizar(m(noche));
      expect(llamadas, isEmpty);
      final t1 = noche.add(const Duration(minutes: 2)); // 03:01
      mo.actualizar(m(t1));
      expect(llamadas, [t1]);
      mo.actualizar(m(t1.add(const Duration(minutes: 1)))); // en curso: no se pide otra
      expect(llamadas, [t1]);
      expect(visible(mo), isTrue);
      lista.complete({'espacio:C': _res(mase: 1.3, fecha: t1)});
      await mo.esperarAnalisis();
      mo.actualizar(m(t1.add(const Duration(minutes: 2))));
      await mo.esperarAnalisis();
      expect(mo.evaluaciones['espacio:C']!.mase, 1.3);
      expect(visible(mo), isFalse);
      final escrita = leerEvaluacion(archivo(dir).readAsBytesSync())!;
      expect(escrita.$1, t1);
      expect(escrita.$2['espacio:C']!.oculta, isTrue);
      // Al día siguiente a las 02:59 no; a las 03:05 (> 20 h) sí. MASE 0,95: sigue oculta (histéresis).
      lista = Completer();
      mo.actualizar(m(noche.add(const Duration(days: 1))));
      expect(llamadas, hasLength(1));
      final t2 = t1.add(const Duration(days: 1, minutes: 4));
      mo.actualizar(m(t2));
      expect(llamadas, [t1, t2]);
      lista.complete({'espacio:C': _res(mase: 0.95, fecha: t2)});
      await mo.esperarAnalisis();
      mo.actualizar(m(t2.add(const Duration(minutes: 1))));
      expect(visible(mo), isFalse);
      // Otra noche con 0,85: vuelve.
      lista = Completer();
      final t3 = t2.add(const Duration(days: 1));
      mo.actualizar(m(t3));
      lista.complete({'espacio:C': _res(mase: 0.85, fecha: t3)});
      await mo.esperarAnalisis();
      mo.actualizar(m(t3.add(const Duration(minutes: 1))));
      expect(visible(mo), isTrue);
      await mo.esperarAnalisis();
    });

    test('ACI: cada clave se empuja según la cobertura de su propio buffer (≥ 30 registros, fuera de 0,75–0,85), una vez',
        () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 3, 1);
      final mo = MotorInteligente(
          datos: dir,
          reloj: () => t1,
          fuente: FuenteProyecciones(leer: (_, _) async => an),
          evaluador: (_, _, _) async => {'espacio:C': _res(mase: 0.5, cobertura: 0.2, fecha: t1)});
      await mo.cargar();
      mo.aci['espacio:C@1'] = _aciCon(24, 40); // 0,60 → un paso
      mo.aci['espacio:C@7'] = _aciCon(32, 40); // 0,80 → nada (aunque el evaluador midió 0,2)
      mo.aci['commit'] = _aciCon(6, 10); // 0,60 pero con 10 registros → nada
      mo.aci['espacio:D@1'] = _aciCon(38, 40); // 0,95 → un paso hacia angosto
      final antes = {for (final e in mo.aci.entries) e.key: _copia(e.value)};
      mo.actualizar(m(t1));
      await mo.esperarAnalisis();
      mo.actualizar(m(t1.add(const Duration(minutes: 1))));
      expect(mo.aci['espacio:C@1']!.escala, closeTo((antes['espacio:C@1']!..empujar(0.6)).escala, 1e-12));
      expect(mo.aci['espacio:C@1']!.escala, greaterThan(_aciCon(24, 40).escala));
      expect(mo.aci['espacio:C@7']!.escala, antes['espacio:C@7']!.escala);
      expect(mo.aci['commit']!.escala, antes['commit']!.escala);
      expect(mo.aci['espacio:D@1']!.escala, closeTo((antes['espacio:D@1']!..empujar(0.95)).escala, 1e-12));
      // Los ticks siguientes no vuelven a empujar.
      final e = mo.aci['espacio:C@1']!.escala;
      mo.actualizar(m(t1.add(const Duration(minutes: 10))));
      expect(mo.aci['espacio:C@1']!.escala, e);
      await mo.esperarAnalisis();
    });

    test('ACI: dos noches con el mismo buffer empujan una sola vez (la marca sobrevive a un reinicio)', () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 3, 1);
      Future<Map<String, ResultadoEvaluacion>?> ev(String _, DateTime ahora, Map<String, double> _) async => {'espacio:C': _res(fecha: ahora)};
      MotorInteligente nuevo() => MotorInteligente(datos: dir, reloj: () => t1, fuente: FuenteProyecciones(leer: (_, _) async => an), evaluador: ev);
      Future<void> noche(MotorInteligente mo, DateTime t) async {
        mo.actualizar(m(t));
        await mo.esperarAnalisis();
        mo.actualizar(m(t.add(const Duration(minutes: 1))));
        await mo.esperarAnalisis();
      }

      var mo = nuevo();
      await mo.cargar();
      // Una clave que el motor no emite ni verifica (sin disco Z): sólo la mueve la evaluación nocturna.
      mo.aci['espacio:Z@1'] = _aciCon(24, 40); // 0,60
      await noche(mo, t1);
      final e1 = mo.aci['espacio:Z@1']!.escala;
      expect(e1, greaterThan(_aciCon(24, 40).escala));
      await noche(mo, t1.add(const Duration(days: 1)));
      expect(mo.aci['espacio:Z@1']!.escala, e1); // mismo buffer: nada nuevo
      await mo.guardar();
      mo = nuevo();
      await mo.cargar();
      await noche(mo, t1.add(const Duration(days: 2)));
      expect(mo.aci['espacio:Z@1']!.escala, closeTo(e1, 1e-12)); // tampoco tras reiniciar
      // 30 registros nuevos, todos fuera: otro empujón (medido sólo sobre los nuevos).
      final a = mo.aci['espacio:Z@1']!;
      for (var i = 0; i < 30; i++) {
        a.registrar(50, 0, 10);
      }
      final antes = _copia(a)..empujar(0);
      await noche(mo, t1.add(const Duration(days: 3)));
      expect(mo.aci['espacio:Z@1']!.escala, closeTo(antes.escala, 1e-12));
    });

    test('la escritura de evaluacion.json no vuelve a crear una carpeta de datos borrada', () async {
      final base = carpeta();
      final dir = Directory('${base.path}${Platform.pathSeparator}datos')..createSync();
      final t1 = DateTime(2026, 12, 9, 3, 1);
      final mo = MotorInteligente(
          datos: dir,
          reloj: () => t1,
          fuente: FuenteProyecciones(leer: (_, _) async => an),
          evaluador: (_, ahora, _) async => {'espacio:C': _res(fecha: ahora)});
      await mo.cargar();
      mo.actualizar(m(t1));
      await mo.esperarAnalisis();
      dir.deleteSync(recursive: true);
      mo.actualizar(m(t1.add(const Duration(minutes: 1))));
      await mo.esperarAnalisis();
      expect(mo.evaluaciones, isNotEmpty); // se aplica igual
      expect(dir.existsSync(), isFalse);
    });

    test('evaluacion.json válido se carga (oculta y no reevalúa antes de 20 h); uno roto se ignora y se reevalúa', () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 3, 1);
      archivo(dir).writeAsStringSync(jsonEncode(evaluacionJson(t1, {'espacio:C': _res(mase: 2, fecha: t1)})));
      final llamadas = <DateTime>[];
      Future<Map<String, ResultadoEvaluacion>?> ev(String _, DateTime ahora, Map<String, double> _) async {
        llamadas.add(ahora);
        return null;
      }

      var mo = MotorInteligente(datos: dir, reloj: () => t1, fuente: FuenteProyecciones(leer: (_, _) async => an), evaluador: ev);
      await mo.cargar();
      mo.actualizar(m(t1.add(const Duration(hours: 2))));
      expect(llamadas, isEmpty);
      expect(visible(mo), isFalse);

      archivo(dir).writeAsStringSync('{roto');
      mo = MotorInteligente(datos: dir, reloj: () => t1, fuente: FuenteProyecciones(leer: (_, _) async => an), evaluador: ev);
      await mo.cargar();
      expect(mo.evaluaciones, isEmpty);
      final t = t1.add(const Duration(hours: 2));
      mo.actualizar(m(t));
      expect(llamadas, [t]);
      await mo.esperarAnalisis();
    });

    test('un fallo (null, error o excepción sincrónica) se reintenta a la hora, no a las 20 h', () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 3, 1);
      final llamadas = <DateTime>[];
      var modo = 0;
      final mo = MotorInteligente(
          datos: dir,
          reloj: () => t1,
          fuente: FuenteProyecciones(leer: (_, _) async => an),
          evaluador: (_, ahora, _) {
            llamadas.add(ahora);
            return switch (modo++) {
              0 => Future.value(null),
              1 => throw StateError('sincrónica'),
              2 => Future.error(StateError('asíncrona')),
              _ => Future.value({'espacio:C': _res(mase: 0.5, fecha: ahora)}),
            };
          });
      await mo.cargar();
      var t = t1;
      for (var k = 0; k < 4; k++) {
        mo.actualizar(m(t));
        await mo.esperarAnalisis();
        mo.actualizar(m(t.add(const Duration(minutes: 30)))); // antes de la hora: no
        await mo.esperarAnalisis();
        t = t.add(const Duration(minutes: 61));
      }
      expect(llamadas, [for (var k = 0; k < 4; k++) t1.add(Duration(minutes: 61 * k))]);
      mo.actualizar(m(t));
      expect(mo.evaluaciones['espacio:C']!.mase, 0.5);
      await mo.esperarAnalisis();
    });

    test('olvidarEvaluacion: borra lo cargado y la fecha, y el resultado en curso no se aplica ni se escribe', () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 3, 1);
      archivo(dir).writeAsStringSync(jsonEncode(evaluacionJson(t1, {'espacio:C': _res(mase: 2, fecha: t1)})));
      final llamadas = <DateTime>[];
      var lista = Completer<Map<String, ResultadoEvaluacion>?>();
      final mo = MotorInteligente(
          datos: dir,
          reloj: () => t1,
          fuente: FuenteProyecciones(leer: (_, _) async => an),
          evaluador: (_, ahora, _) {
            llamadas.add(ahora);
            return lista.future;
          });
      await mo.cargar();
      expect(mo.evaluaciones, isNotEmpty);
      final t = t1.add(const Duration(hours: 1));
      mo.actualizar(m(t));
      expect(llamadas, isEmpty); // la cargada es de hace 1 h
      await mo.olvidarEvaluacion();
      archivo(dir).deleteSync(); // «Borrar historial»
      expect(mo.evaluaciones, isEmpty);
      final t2 = t.add(const Duration(minutes: 1));
      mo.actualizar(m(t2)); // sin fecha: vuelve a evaluar
      expect(llamadas, [t2]);
      expect(visible(mo), isTrue);
      final vieja = lista;
      await mo.olvidarEvaluacion(); // otra vez, con una en curso
      lista = Completer();
      vieja.complete({'espacio:C': _res(mase: 3, fecha: t2)});
      await mo.esperarAnalisis();
      mo.actualizar(m(t2.add(const Duration(minutes: 2)))); // sin fecha: pide otra (la vieja no cuenta)
      expect(llamadas, hasLength(2));
      lista.complete(null);
      await mo.esperarAnalisis();
      expect(mo.evaluaciones, isEmpty);
      expect(visible(mo), isTrue);
      expect(archivo(dir).existsSync(), isFalse);
    });

    test('reiniciar («Borrar historial»): la evaluación en curso no se aplica ni se escribe, y se olvida lo cargado', () async {
      final dir = carpeta();
      final ayer = DateTime(2026, 12, 8, 3, 1);
      archivo(dir).writeAsStringSync(jsonEncode(evaluacionJson(ayer, {'espacio:C': _res(mase: 2, fecha: ayer)})));
      final t1 = DateTime(2026, 12, 9, 3, 1);
      final llamadas = <DateTime>[];
      var lista = Completer<Map<String, ResultadoEvaluacion>?>();
      final mo = MotorInteligente(
          datos: dir,
          reloj: () => t1,
          fuente: FuenteProyecciones(leer: (_, _) async => an),
          evaluador: (_, ahora, _) {
            llamadas.add(ahora);
            return lista.future;
          });
      await mo.cargar();
      expect(mo.evaluaciones, isNotEmpty);
      mo.actualizar(m(t1)); // la cargada es de hace 24 h: pide otra
      expect(llamadas, [t1]);

      // 1) Con la evaluación en curso.
      final fin = mo.reiniciar();
      expect(mo.evaluaciones, isEmpty, reason: 'se olvida de inmediato en memoria');
      lista.complete({'espacio:C': _res(mase: 3, fecha: t1)});
      await fin;
      await mo.esperarAnalisis();
      expect(archivo(dir).existsSync(), isFalse);
      final t2 = t1.add(const Duration(minutes: 2));
      lista = Completer();
      mo.actualizar(m(t2)); // el resultado viejo no se aplica; sin fecha, pide otra
      expect(mo.evaluaciones, isEmpty);
      expect(visible(mo), isTrue);
      expect(llamadas, [t1, t2]);

      // 2) Con la escritura de evaluacion.json en curso: reiniciar la espera y después la borra.
      lista.complete({'espacio:C': _res(mase: 3, fecha: t2)});
      await lista.future;
      await Future<void>.delayed(Duration.zero);
      mo.actualizar(m(t2.add(const Duration(minutes: 2)))); // se aplica y empieza a escribir
      expect(mo.evaluaciones['espacio:C']!.oculta, isTrue);
      await mo.reiniciar();
      expect(mo.evaluaciones, isEmpty);
      await mo.esperarAnalisis();
      expect(archivo(dir).existsSync(), isFalse);
      expect(File('${archivo(dir).path}.tmp').existsSync(), isFalse);
    });

    test('reiniciar («Borrar historial») olvida también ACI, las bandas pendientes y la marca de emisión del disco', () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 10);
      final mo = MotorInteligente(
          datos: dir, reloj: () => t1, fuente: FuenteProyecciones(leer: (_, _) async => an), evaluador: (_, _, _) async => null);
      await mo.cargar();
      // Unos minutos de muestras: emite bandas del commit y del disco y verifica algunas.
      for (var s = 0; s <= 20 * 60; s += 2) {
        mo.actualizar(m(t1.add(Duration(seconds: s))));
        await mo.esperarAnalisis();
      }
      mo.aci['espacio:Z@1'] = _aciCon(24, 40);
      expect(mo.aci, isNotEmpty);
      expect(mo.pendientesAci('espacio:C@1') + mo.pendientesAci('commit'), greaterThan(0));
      await mo.guardar();
      final estado = File('${dir.path}${Platform.pathSeparator}$archivoEstadoMotor');
      final antes = jsonDecode(estado.readAsStringSync()) as Map;
      expect(antes['aci'], isNotEmpty);
      expect(antes.containsKey('bandasDisco'), isTrue);

      await mo.reiniciar();
      expect(mo.aci, isEmpty, reason: 'la calibración en memoria no sobrevive');
      expect(mo.pendientesAci('espacio:C@1'), 0);
      expect(mo.pendientesAci('commit'), 0);
      await mo.guardar(); // el próximo guardado no escribe la calibración vieja
      final j = jsonDecode(estado.readAsStringSync()) as Map;
      expect(j['aci'], isEmpty);
      expect(j['pendientes'], isEmpty);
      expect(j.containsKey('bandasDisco'), isFalse);
    });

    test('reiniciar («Borrar historial») olvida el análisis horario y las proyecciones; una lectura en curso no aterriza',
        () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 10);
      var lecturas = 0;
      final pendiente = Completer<AnalisisHorario>();
      // 1: al cargar; 2: la que queda en curso al borrar; después, la carpeta ya vacía.
      final f = FuenteProyecciones(
          leer: (_, _) => switch (++lecturas) { 1 => Future.value(an), 2 => pendiente.future, _ => Future.value(const AnalisisHorario()) });
      final mo = MotorInteligente(datos: dir, reloj: () => t1, fuente: f, evaluador: (_, _, _) async => null);
      await mo.cargar();
      var t = t1;
      for (var s = 0; s <= 120; s += 2) {
        mo.actualizar(m(t = t1.add(Duration(seconds: s))));
      }
      String disco() => mo.proyecciones.firstWhere((p) => p.id == 'espacio:C').valor;
      expect(disco(), isNot(Tx.sinTendencia));
      // Una lectura en curso cuando se borra el historial.
      unawaited(f.recargar(dir, ahora: t));
      expect(f.leyendo, isTrue);
      await mo.reiniciar();
      expect(mo.proyecciones, isEmpty);
      expect(f.analisis, isNull);
      pendiente.complete(an);
      await f.esperarAnalisis();
      for (var s = 2; s <= 5 * 60; s += 2) {
        mo.actualizar(m(t.add(Duration(seconds: s))));
        await mo.esperarAnalisis();
      }
      expect(disco(), Tx.sinTendencia, reason: 'nada del análisis de antes de borrar');
      await mo.guardar();
      final j = jsonDecode(File('${dir.path}${Platform.pathSeparator}$archivoEstadoMotor').readAsStringSync()) as Map;
      expect((j['pendientes'] as Map).keys.where((k) => (k as String).startsWith('espacio:')), isEmpty);
    });

    test('el evaluador por omisión corre en otro isolate y el motor escribe evaluacion.json en la carpeta de datos', () async {
      final dir = carpeta();
      final t1 = DateTime(2026, 12, 9, 3, 1);
      final mo = MotorInteligente(datos: dir, reloj: () => t1, fuente: FuenteProyecciones(leer: (_, _) async => an));
      await mo.cargar();
      mo.actualizar(m(t1));
      await mo.esperarAnalisis();
      mo.actualizar(m(t1.add(const Duration(minutes: 1))));
      await mo.esperarAnalisis();
      expect(leerEvaluacion(archivo(dir).readAsBytesSync())!.$1, t1);
      expect(File('${archivo(dir).path}.tmp').existsSync(), isFalse);
    });
  });

  test('umbrales de la autoevaluación', () {
    expect(U.maseMaxProyeccion, 1);
    expect(U.maseMostrarDeNuevo, 0.9);
    expect(U.coberturaMin, 0.75);
    expect(U.coberturaMax, 0.85);
    expect(U.minCoberturaNudge, 30);
    expect(U.horaEvaluacion, 3);
    expect(U.entreEvaluaciones, const Duration(hours: 20));
    expect(U.reintentoEvaluacion, const Duration(hours: 1));
    expect(U.origenesEvaluacion, 7);
    expect(U.entrenamientoMinEvaluacion, 14);
  });
}
