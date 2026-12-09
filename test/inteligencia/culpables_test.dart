import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/formato.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/cargas_conocidas.dart';
import 'package:monitor_sistema/inteligencia/culpables.dart';
import 'package:monitor_sistema/inteligencia/lineas_base.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/senales.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/textos.dart';

import '../ayudas.dart';

const _mb = 1 << 20;
const _gb = 1 << 30;
const _paso = Duration(seconds: 2);

App _app(String n, {double cpu = 0, int mb = 200, double duros = 0, bool pp = false, String? padre, int procesos = 1}) => App(
      clave: '${n.toLowerCase()}|00000000',
      nombre: n,
      padre: padre,
      procesos: procesos,
      privBytes: mb * _mb,
      wsPrivBytes: mb * _mb,
      cpuPct: cpu,
      fallosDurosSeg: duros,
      fallosBlandosSeg: 0,
      ioBytesSeg: 0,
      cpuSeg: cpu / 100 * 2 * 4,
      primerPlano: pp,
    );

Muestra _m(DateTime t, List<App> apps, {double? cpu, double ramPct = 60}) {
  final m = mapaMuestra(cpu: cpu ?? apps.fold<double>(0, (s, a) => s + a.cpuPct), hora: t, ramPct: ramPct);
  m['apps'] = [for (final a in apps) a.toList()];
  m['ctx'] = {'activo': true, 'pantallaCompleta': false};
  return Muestra.desde(m);
}

/// Detector, líneas base y señales alimentados con la misma muestra, como en el motor.
class _Escena {
  final d = DetectorCulpables();
  late final lb = LineasBase(reloj: () => t);
  final calc = CalculadorSenales(nucleos: 4);
  DateTime t = DateTime(2026, 12, 10, 10);
  Muestra? ultima;

  void tick(List<App> apps, {double? cpu, double ramPct = 60, Duration paso = _paso}) {
    t = t.add(paso);
    final m = ultima = _m(t, apps, cpu: cpu, ramPct: ramPct);
    final s = calc.calcular(m);
    d.agregar(m, s, lb);
    lb.agregar(m, s);
  }

  List<String> nombres(TipoIncidente tipo) => [for (final i in d.atribuir(tipo, t).involucrados) i.app];
}

/// Otras apps con 28 % de la CPU entre todas.
List<App> _resto() => [_app('Teams', cpu: 10), _app('Code', cpu: 8), _app('explorer', cpu: 5), _app('System', cpu: 3), _app('dwm', cpu: 2)];

/// 40 min de base a 1 muestra por minuto: Chrome 5 ± 1 %, el resto fijo; CPU total ≈ 33 %.
_Escena _conBase() {
  final e = _Escena();
  final r = math.Random(5);
  for (var i = 0; i < 40; i++) {
    final c = 5 + r.nextDouble() * 2 - 1;
    e.tick([_app('chrome', cpu: c, procesos: 12), ..._resto()], cpu: 28 + c + r.nextDouble() * 2 - 1, paso: const Duration(minutes: 1));
  }
  return e;
}

void main() {
  group('cargas conocidas', () {
    test('firmas de la tabla y compiladores por padre', () {
      expect(cargaConocida(_app('MsMpEng')), Tx.cargaDefender);
      expect(cargaConocida(_app('TiWorker')), Tx.cargaUpdate);
      expect(cargaConocida(_app('MoUsoCoreWorker')), Tx.cargaUpdate);
      expect(cargaConocida(_app('SearchIndexer')), Tx.cargaIndexacion);
      expect(cargaConocida(_app('msbuild')), Tx.cargaCompilacion);
      expect(cargaConocida(_app('node', padre: 'msbuild')), Tx.cargaCompilacion);
      expect(cargaConocida(_app('node')), isNull);
      expect(cargaConocida(_app('chrome')), isNull);
      expect(nuncaCulpable(_app('Memory Compression')), isTrue);
      expect(nuncaCulpable(_app('System')), isTrue);
      expect(nuncaCulpable(_app('monitor_sistema')), isTrue);
      expect(nuncaCulpable(_app('chrome')), isFalse);
      expect(nombreVisible('chrome'), 'Chrome');
      expect(nombreVisible('msedge'), 'Microsoft Edge');
      expect(nombreVisible('Code'), 'Visual Studio Code');
      expect(nombreVisible('rara'), 'rara');
    });
  });

  group('CPU', () {
    test('Chrome con el 72 % de la CPU y 10 s de adelanto: causa, confianza alta y contrafactual', () {
      final e = _conBase();
      // Chrome sube primero; la CPU total recién pasa su base 5 ticks (10 s) después.
      for (var i = 0; i < 5; i++) {
        e.tick([_app('chrome', cpu: 72, procesos: 12), ..._resto()], cpu: 33);
      }
      for (var i = 0; i < 15; i++) {
        e.tick([_app('chrome', cpu: 72, procesos: 12), ..._resto()], cpu: 100);
      }
      final a = e.d.atribuir(TipoIncidente.cpu, e.t.subtract(const Duration(seconds: 20)));
      expect(a.app, 'Chrome');
      expect(a.repartida, isFalse);
      expect(a.confianza, Confianza.alta);
      expect(a.cuota, closeTo(0.72, 0.01));
      expect(a.contrafactual, closeTo(28, 0.5));
      expect(a.adelanto, const Duration(seconds: 10));
      final c = a.causa(TipoIncidente.cpu)!;
      expect(c.app, 'Chrome');
      expect(c.procesos, 12);
      expect(c.consumo, pct(72));
      expect(c.explicacion, contains((Tx.sinAppCpu('Chrome'), Tx.aproximado(pct(28)))));
      expect(c.explicacion, contains((Tx.empezo, Tx.antesQueElResto(segundos(10)))));
      expect(c.explicacion, contains((Tx.parteDeLaCpu, pct(72))));
      expect(a.involucrados.first.app, 'Chrome');
      expect(a.involucrados.first.papel, Papel.causa);
      // Chrome está en aumento sobre su propia base; Teams no.
      expect(e.d.enAumento, contains('chrome|00000000'));
      expect(e.d.enAumento, isNot(contains('teams|00000000')));
    });

    test('un adelanto de 30 s (15 ticks) queda fuera de 2–6 ticks: sin fila de adelanto, alta por la cuota', () {
      final e = _conBase();
      for (var i = 0; i < 15; i++) {
        e.tick([_app('chrome', cpu: 72), ..._resto()], cpu: 33);
      }
      for (var i = 0; i < 10; i++) {
        e.tick([_app('chrome', cpu: 72), ..._resto()], cpu: 100);
      }
      final a = e.d.atribuir(TipoIncidente.cpu, e.t);
      expect(a.app, 'Chrome');
      expect(a.adelanto, isNull);
      expect(a.confianza, Confianza.alta);
      expect(a.causa(TipoIncidente.cpu)!.explicacion.map((x) => x.$1), isNot(contains(Tx.empezo)));
    });

    test('cinco apps con el 20 % cada una: carga repartida, sin causa', () {
      final e = _Escena();
      final apps = [for (final n in ['chrome', 'Teams', 'Code', 'Zoom', 'Spotify']) _app(n, cpu: 18)];
      for (var i = 0; i < 20; i++) {
        e.tick(apps, cpu: 90);
      }
      final a = e.d.atribuir(TipoIncidente.cpu, e.t);
      expect(a.repartida, isTrue);
      expect(a.app, isNull);
      expect(a.causa(TipoIncidente.cpu), isNull);
      expect(a.confianza, Confianza.baja);
      expect(a.involucrados.every((i) => i.papel != Papel.causa), isTrue);
    });

    test('MsMpEng arriba: esperado (Análisis de Windows Defender), papel esperado y sin causa', () {
      final e = _Escena();
      for (var i = 0; i < 20; i++) {
        e.tick([_app('MsMpEng', cpu: 70), ..._resto()]);
      }
      final a = e.d.atribuir(TipoIncidente.cpu, e.t);
      expect(a.esperado, Tx.cargaDefender);
      expect(a.app, isNull);
      expect(a.repartida, isFalse);
      expect(a.causa(TipoIncidente.cpu), isNull);
      expect(a.involucrados.first.papel, Papel.esperado);
      expect(a.involucrados.first.app, nombreVisible('MsMpEng'));
    });

    test('el top-k no cambia por una oscilación de un tick, pero sí por un cambio sostenido', () {
      final e = _Escena();
      List<App> apps(double d) => [_app('A', cpu: 30), _app('B', cpu: 25), _app('C', cpu: 20), _app('D', cpu: d), _app('E', cpu: 10)];
      for (var i = 0; i < 20; i++) {
        e.tick(apps(15));
      }
      expect(e.nombres(TipoIncidente.cpu), ['A', 'B', 'C']);
      e.tick(apps(45)); // un tick
      expect(e.nombres(TipoIncidente.cpu), ['A', 'B', 'C']);
      for (var i = 0; i < 5; i++) {
        e.tick(apps(15));
        expect(e.nombres(TipoIncidente.cpu), ['A', 'B', 'C']);
      }
      for (var i = 0; i < 10; i++) {
        e.tick(apps(60));
      }
      expect(e.nombres(TipoIncidente.cpu).first, 'D');
      expect(e.nombres(TipoIncidente.cpu), hasLength(3));
    });

    test('la app en primer plano con cuota 0,4 no es causa; la misma en segundo plano sí (media)', () {
      for (final pp in [true, false]) {
        final e = _Escena();
        for (var i = 0; i < 20; i++) {
          e.tick([_app('juego', cpu: 40, pp: pp), for (final n in ['a', 'b', 'c', 'd', 'e', 'f']) _app(n, cpu: 10)]);
        }
        final a = e.d.atribuir(TipoIncidente.cpu, e.t);
        expect(a.cuota, closeTo(0.4, 0.01));
        if (pp) {
          expect(a.app, isNull, reason: 'primer plano');
          expect(a.repartida, isTrue);
        } else {
          expect(a.app, 'juego');
          expect(a.confianza, Confianza.media);
        }
      }
    });

    test('sin apps no hay atribución (ni repartida)', () {
      final e = _Escena();
      e.tick(const []);
      final a = e.d.atribuir(TipoIncidente.cpu, e.t);
      expect(a.repartida, isFalse);
      expect(a.app, isNull);
      expect(a.involucrados, isEmpty);
      expect(a.confianza, Confianza.baja);
    });
  });

  group('memoria', () {
    test('Chrome +2,1 GB en 20 min mientras Teams sufre fallos duros: Chrome causa, Teams afectado', () {
      final e = _Escena();
      final inicio = e.t;
      // 20 min a 2 s: Chrome crece de 4,1 a 6,2 GB; Teams quieto con 800 fallos duros/s.
      for (var i = 0; i <= 600; i++) {
        final chrome = ((4.1 + 2.1 * i / 600) * 1024).round();
        e.tick([
          _app('chrome', cpu: 8, mb: chrome, procesos: 12),
          _app('ms-teams', cpu: 1, mb: 1126, duros: 800, procesos: 6),
          _app('Code', cpu: 2, mb: 1843, procesos: 9),
          _app('TiWorker', cpu: 5, mb: 410),
        ], ramPct: 85);
      }
      final desde = inicio.add(const Duration(minutes: 5)); // el aumento se mide desde desde − 5 min = inicio
      final a = e.d.atribuir(TipoIncidente.memoria, desde);
      expect(a.app, 'Chrome');
      expect(a.repartida, isFalse);
      expect(a.confianza, Confianza.media); // 65 % de los privados, sin adelanto
      expect(a.aumento, closeTo(2.1 * _gb, 0.02 * _gb));
      final ram = 16 * _gb;
      expect(a.contrafactual, closeTo((0.85 * ram - 6.2 * _gb) / ram * 100, 0.5));
      final c = a.causa(TipoIncidente.memoria)!;
      expect(c.consumo, gb(6.2 * _gb));
      expect(c.explicacion, contains((Tx.aumento, Tx.aumentoEn(gb(2.1 * _gb), Tx.enMinutos(20)))));
      expect(c.explicacion, contains((Tx.parteDelAumento, pct(100))));
      expect(c.explicacion.map((x) => x.$1), contains(Tx.sinApp('Chrome')));
      final teams = a.involucrados.firstWhere((i) => i.app == 'Microsoft Teams');
      expect(teams.papel, Papel.afectado);
      expect(a.involucrados.first.papel, Papel.causa);
    });

    test('Memory Compression con la mayor memoria y en aumento nunca es causa', () {
      final e = _Escena();
      for (var i = 0; i <= 300; i++) {
        e.tick([
          _app('Memory Compression', mb: 2048 + 2048 * i ~/ 300),
          _app('chrome', cpu: 5, mb: 1024),
          _app('Code', cpu: 2, mb: 800),
        ], ramPct: 90);
      }
      final a = e.d.atribuir(TipoIncidente.memoria, e.t);
      expect(a.app, isNull);
      expect(a.causa(TipoIncidente.memoria), isNull);
      expect(a.repartida, isTrue);
      expect(a.involucrados.where((i) => i.papel == Papel.causa), isEmpty);
    });

    test('muchos fallos duros con privados estables: afectado, no causa', () {
      final e = _Escena();
      for (var i = 0; i <= 200; i++) {
        e.tick([
          _app('ms-teams', cpu: 1, mb: 3000, duros: 900),
          _app('chrome', cpu: 5, mb: 1024),
        ], ramPct: 90);
      }
      final a = e.d.atribuir(TipoIncidente.memoria, e.t);
      expect(a.app, isNull);
      final teams = a.involucrados.firstWhere((i) => i.app == 'Microsoft Teams');
      expect(teams.papel, Papel.afectado);
    });
  });

  group('motor', () {
    Muestra muestraMotor(DateTime t, List<App> apps) => _m(t, apps, cpu: 97);

    test('aprendiendo: el incidente de CPU sostenida trae causa Chrome con confianza alta; MsMpEng es esperado', () {
      for (final (app, esperaCausa) in [('chrome', true), ('MsMpEng', false)]) {
        var t = DateTime(2026, 12, 10, 10);
        final mo = MotorInteligente(reloj: () => t);
        var ult = const <Incidente>[];
        for (var i = 0; i < 90; i++) {
          t = t.add(_paso);
          ult = mo.actualizar(muestraMotor(t, [_app(app, cpu: 72, procesos: 12), ..._resto()]));
        }
        expect(mo.aprendiendo, isNotNull);
        expect(mo.enAumento, isEmpty); // aprendiendo: sin «en aumento»
        final i = ult.firstWhere((x) => x.id == 'cpu:');
        if (esperaCausa) {
          expect(i.causa?.app, 'Chrome');
          expect(i.confianza, Confianza.alta);
          expect(i.cargaRepartida, isFalse);
          expect(i.involucrados.first.papel, Papel.causa);
        } else {
          expect(i.causa, isNull);
          expect(i.dato, contains(Tx.esperado(Tx.cargaDefender)));
          expect(i.involucrados.first.papel, Papel.esperado);
        }
      }
    });

    // Parte de los culpables en el presupuesto del motor (< 1 ms por tick en release): agregar y atribuir CPU y memoria
    // en cada tick con 40 apps. En depuración (JIT) mide ~100–250 µs; se toma la mejor de 3 medianas para no depender de
    // la carga del equipo mientras corre la suite.
    test('costo: agregar + atribuir con 40 apps, mediana bajo 400 µs en depuración', () {
      final medianas = <int>[];
      for (var ronda = 0; ronda < 3; ronda++) {
        final e = _Escena();
        final r = math.Random(1);
        final tiempos = <int>[];
        for (var i = 0; i < 400; i++) {
          final apps = [for (var k = 0; k < 40; k++) _app('app$k', cpu: r.nextDouble() * 5, mb: 100 + k * 20 + r.nextInt(30))];
          e.t = e.t.add(_paso);
          final m = _m(e.t, apps);
          final s = e.calc.calcular(m);
          final sw = Stopwatch()..start();
          e.d.agregar(m, s, e.lb);
          e.d.atribuir(TipoIncidente.cpu, e.t);
          e.d.atribuir(TipoIncidente.memoria, e.t);
          sw.stop();
          if (i >= 100) tiempos.add(sw.elapsedMicroseconds);
          e.lb.agregar(m, s);
        }
        tiempos.sort();
        medianas.add(tiempos[tiempos.length ~/ 2]);
      }
      expect(medianas.reduce(math.min), lessThan(400));
    });
  });
}
