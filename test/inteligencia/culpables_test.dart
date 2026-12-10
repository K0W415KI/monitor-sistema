import 'dart:math' as math;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/formato.dart';
import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/historial/apps_guardadas.dart';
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

App _app(String n, {double cpu = 0, int mb = 200, int? wsMb, double duros = 0, bool pp = false, String? padre, int procesos = 1}) => App(
      clave: '${n.toLowerCase()}|00000000',
      nombre: n,
      padre: padre,
      procesos: procesos,
      privBytes: mb * _mb,
      wsPrivBytes: (wsMb ?? mb) * _mb,
      cpuPct: cpu,
      fallosDurosSeg: duros,
      fallosBlandosSeg: 0,
      ioBytesSeg: 0,
      cpuSeg: cpu / 100 * 2 * 4,
      primerPlano: pp,
    );

Muestra _m(DateTime t, List<App> apps, {double? cpu, double ramPct = 60, double commit = 0.33}) {
  final m = mapaMuestra(cpu: cpu ?? apps.fold<double>(0, (s, a) => s + a.cpuPct), hora: t, ramPct: ramPct);
  m['com'] = [(24 * _gb * commit).round(), 24 * _gb];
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

  void tick(List<App> apps, {double? cpu, double ramPct = 60, double commit = 0.33, Duration paso = _paso}) {
    t = t.add(paso);
    final m = ultima = _m(t, apps, cpu: cpu, ramPct: ramPct, commit: commit);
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
      expect(cargaConocida(_app('java', padre: 'gradle')), Tx.cargaCompilacion);
      expect(cargaConocida(_app('java')), isNull);
      expect(cargaConocida(_app('dart', padre: 'Code')), Tx.cargaCompilacion);
      expect(cargaConocida(_app('dartaotruntime', padre: 'dart')), Tx.cargaCompilacion);
      expect(cargaConocida(_app('dart')), isNull);
      expect(cargaConocida(_app('dart', padre: 'explorer')), isNull);
      expect(cargaConocida(_app('wuauserv')), isNull); // servicio dentro de svchost: nunca es la imagen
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
      expect(Tx.cargaDefender, contains(nombreVisible('MsMpEng'))); // «Microsoft Defender» en los dos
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

    test('MsMpEng arriba: esperado (Análisis de Microsoft Defender), papel esperado y sin causa', () {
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
          // Sin anomalía en su propia base (z = 0, como mientras aprende): no es causa ni se reparte; va primera.
          expect(a.app, isNull, reason: 'primer plano');
          expect(a.repartida, isFalse);
          expect(a.causa(TipoIncidente.cpu), isNull);
          expect(a.involucrados.first.app, 'juego');
          expect(a.involucrados.first.papel, Papel.estable);
          expect(a.confianza, Confianza.baja); // sin causa no hay atribución en la que confiar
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

  group('evidencia (ronda 1)', () {
    test('privados quietos y una app que sube 10 MB (ruido bajo el piso de σ): repartida', () {
      final e = _Escena();
      for (var i = 0; i <= 150; i++) {
        e.tick([_app('chrome', mb: 2000 + (i * 10 ~/ 150)), _app('Code', mb: 1500), _app('ms-teams', mb: 900)], ramPct: 90);
      }
      final a = e.d.atribuir(TipoIncidente.memoria, e.t);
      expect(a.app, isNull);
      expect(a.repartida, isTrue);
    });

    test('Chrome +2 GB y Memory Compression +1,5 GB: las del sistema no entran en las sumas, Chrome es causa', () {
      final e = _Escena();
      for (var i = 0; i <= 300; i++) {
        e.tick([
          _app('chrome', cpu: 5, mb: 4096 + 2048 * i ~/ 300),
          _app('Memory Compression', mb: 1024 + 1536 * i ~/ 300),
          _app('Code', cpu: 2, mb: 1200),
          _app('ms-teams', cpu: 1, mb: 800),
        ], ramPct: 92);
      }
      final a = e.d.atribuir(TipoIncidente.memoria, e.t.subtract(const Duration(minutes: 5)));
      expect(a.app, 'Chrome');
      expect(a.repartida, isFalse);
      expect(a.cuota, closeTo(6144 / (6144 + 1200 + 800), 0.01));
    });

    test('tormenta de interrupciones (CPU 95 %, apps 25 %): la cuota es contra el total y no hay causa', () {
      final e = _Escena();
      for (var i = 0; i < 20; i++) {
        e.tick([_app('chrome', cpu: 15), _app('Code', cpu: 6), _app('ms-teams', cpu: 4)], cpu: 95);
      }
      final a = e.d.atribuir(TipoIncidente.cpu, e.t);
      expect(a.cuota, closeTo(15 / 95, 0.01));
      expect(a.app, isNull);
      expect(a.repartida, isTrue);
      expect(a.confianza, isNot(Confianza.alta));
    });

    test('calor con la CPU al 30 %: no se culpa a ninguna app («base del sistema»)', () {
      final e = _Escena();
      for (var i = 0; i < 20; i++) {
        e.tick([_app('chrome', cpu: 25), _app('Code', cpu: 5)], cpu: 30);
      }
      final a = e.d.atribuir(TipoIncidente.temperatura, e.t);
      expect(a.app, isNull);
      expect(a.repartida, isTrue);
      expect(a.motivo, Tx.baseDelSistema);
      expect(e.d.atribuir(TipoIncidente.cpu, e.t).app, 'Chrome'); // la misma CPU sí explica un incidente de CPU
    });

    test('MsMpEng con el 12 % de la CPU: no alcanza para «esperado», es carga repartida', () {
      final e = _Escena();
      for (var i = 0; i < 20; i++) {
        e.tick([_app('MsMpEng', cpu: 12), for (final n in ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']) _app(n, cpu: 11)]);
      }
      final a = e.d.atribuir(TipoIncidente.cpu, e.t);
      expect(a.cuota, closeTo(0.12, 0.01));
      expect(a.esperado, isNull);
      expect(a.repartida, isTrue);
      expect(a.involucrados.where((i) => i.papel == Papel.esperado), isEmpty); // sin evidencia, tampoco el papel
    });

    test('«Parte de la CPU» es la cuota del tick, coherente con el consumo y el contrafactual', () {
      final e = _Escena();
      for (var i = 0; i < 3; i++) {
        e.tick([_app('chrome', cpu: 60), _app('Code', cpu: 20)], cpu: 80);
      }
      final a = e.d.atribuir(TipoIncidente.cpu, e.t);
      final c = a.causa(TipoIncidente.cpu)!;
      expect(c.consumo, pct(60));
      expect(c.explicacion, contains((Tx.parteDeLaCpu, pct(75)))); // 60 / 80, aunque la EWMA todavía no llegó
      expect(c.explicacion, contains((Tx.sinAppCpu('Chrome'), Tx.aproximado(pct(20)))));
    });

    test('contrafactual de memoria: commit contra el límite de commit; RAM con lo residente (mín. privados, working set)', () {
      final e = _Escena();
      for (var i = 0; i <= 300; i++) {
        e.tick([_app('chrome', mb: 4096 + 2048 * i ~/ 300, wsMb: 3072), _app('Code', mb: 1000)], ramPct: 80, commit: 0.9);
      }
      final m = e.ultima!;
      final desde = e.t.subtract(const Duration(minutes: 5));
      final commit = e.d.atribuir(TipoIncidente.memoria, desde, commit: true);
      expect(commit.contrafactual, closeTo((m.comUsada - 6144 * _mb) / m.comTotal * 100, 0.01));
      expect(commit.causa(TipoIncidente.memoria, commit: true)!.explicacion.map((x) => x.$1), contains(Tx.sinAppCommit('Chrome')));
      final ram = e.d.atribuir(TipoIncidente.memoria, desde);
      expect(ram.contrafactual, closeTo((m.ramUsada - 3072 * _mb) / m.ramTotal * 100, 0.01));
    });

    test('motor aprendiendo: la app en primer plano sin anomalía va primera, sin causa ni «carga repartida»', () {
      var t = DateTime(2026, 12, 10, 10);
      final mo = MotorInteligente(reloj: () => t);
      var ult = const <Incidente>[];
      for (var i = 0; i < 90; i++) {
        t = t.add(_paso);
        ult = mo.actualizar(_m(t, [_app('juego', cpu: 60, pp: true), _app('Code', cpu: 20), _app('ms-teams', cpu: 17)], cpu: 97));
      }
      final i = ult.firstWhere((x) => x.id == 'cpu:');
      expect(i.causa, isNull);
      expect(i.cargaRepartida, isFalse);
      expect(i.involucrados.first.app, 'juego');
      expect(i.involucrados.first.papel, Papel.estable);
      expect(i.confianza, Confianza.baja);
    });

    for (final (nombre, salto) in [('un hueco de 30 s', const Duration(seconds: 30)), ('un reloj que vuelve 1 min', const Duration(minutes: -1))]) {
      test('la ventana de R_i vuelve a empezar tras $nombre: los fallos de antes no hacen víctima a nadie', () {
        final e = _Escena();
        List<App> apps(double duros) => [_app('ms-teams', cpu: 1, mb: 3000, duros: duros), _app('chrome', cpu: 5, mb: 1024)];
        for (var i = 0; i < 10; i++) {
          e.tick(apps(900), ramPct: 90);
        }
        bool teamsAfectado() =>
            e.d.atribuir(TipoIncidente.memoria, e.t).involucrados.any((i) => i.app == 'Microsoft Teams' && i.papel == Papel.afectado);
        expect(teamsAfectado(), isTrue);
        e.tick(apps(0), ramPct: 90, paso: salto);
        expect(teamsAfectado(), isFalse);
        // Control: sin hueco, la ventana todavía recuerda los fallos y Teams sigue afectado.
        final c = _Escena();
        for (var i = 0; i < 10; i++) {
          c.tick(apps(900), ramPct: 90);
        }
        c.tick(apps(0), ramPct: 90);
        expect(c.d.atribuir(TipoIncidente.memoria, c.t).involucrados.any((i) => i.app == 'Microsoft Teams' && i.papel == Papel.afectado), isTrue);
      });
    }
  });

  group('reproducción', () {
    /// Lector simulado: 14 apps (más que las que se guardan por tick), Chrome crece, Teams termina a mitad, el juego en
    /// primer plano, un `node` hijo de `msbuild` que compila y CPU que varía.
    List<Map<String, Object?>> grabacion({String Function(int i)? padreNode}) {
      final r = math.Random(11);
      var t = DateTime(2026, 12, 10, 10, 0, 1);
      final out = <Map<String, Object?>>[];
      for (var i = 0; i < 420; i++) {
        t = t.add(_paso);
        final apps = <App>[
          _app('chrome', cpu: 30 + r.nextDouble() * 20, mb: 3000 + i * 5 + r.nextInt(3), wsMb: 2000 + i * 2, procesos: 12),
          _app('juego', cpu: 10 + r.nextDouble() * 5, mb: 1500, pp: true),
          if (i < 200) _app('ms-teams', cpu: r.nextDouble() * 2, mb: 900, duros: 600 + r.nextDouble() * 50, procesos: 6),
          _app('node', cpu: 8 + r.nextDouble() * 4, mb: 400 + r.nextInt(40), padre: padreNode == null ? 'msbuild' : padreNode(i)),
          for (var k = 0; k < 10; k++) _app('app$k', cpu: r.nextDouble() * 3, mb: 100 + 30 * k + r.nextInt(5)),
          _app('System', cpu: 1, mb: 1),
        ];
        final m = mapaMuestra(cpu: 92 + r.nextDouble() * 6, hora: t, ramPct: 91);
        m['apps'] = [for (final a in apps) a.toList()];
        if (i == 200) m['appsFin'] = ['ms-teams|00000000'];
        m['ctx'] = {'activo': true, 'pantallaCompleta': false};
        out.add(m);
      }
      return out;
    }

    String firma(List<Incidente> l) => [
          for (final i in l)
            [
              i.id, i.nivel, i.dato, i.confianza, i.cargaRepartida, i.causa?.app, i.causa?.consumo, i.causa?.explicacion, i.objetivo?.clave, i.objetivo?.enAviso, i.objetivo?.automatico,
              [for (final x in i.involucrados) (x.app, x.consumo, x.papel)],
            ].join('|'),
        ].join('\n');

    test('el motor da la misma atribución en vivo y reprocesando lo que guardó el historial', () {
      final mapas = grabacion();
      final dir = Directory.systemTemp.createTempSync('culpables_replay_');
      addTearDown(() => dir.deleteSync(recursive: true));
      var reloj = DateTime(2026, 12, 10, 10);
      final almacen = Almacen(dir, reloj: () => reloj);
      final vivo = MotorInteligente(reloj: () => reloj);
      final enVivo = <String>[];
      for (final mm in mapas) {
        final m = Muestra.desde(mm);
        reloj = m.hora;
        almacen.agregar(mm);
        enVivo.add(firma(vivo.actualizar(m)));
      }
      almacen.cerrar();

      final ticks = reproducirCrudo(File('${dir.path}${Platform.pathSeparator}crudo${Platform.pathSeparator}2026-12-10.seg'));
      expect(ticks, hasLength(mapas.length));
      final repro = MotorInteligente(reloj: () => reloj, appsReproducidas: true);
      final reproducido = <String>[];
      for (var i = 0; i < mapas.length; i++) {
        final m = Muestra.desde(mapas[i]);
        expect(ticks[i].t, m.hora);
        reloj = m.hora;
        reproducido.add(firma(repro.actualizar(m.conApps(ticks[i].apps))));
      }
      expect(enVivo.last, contains('cpu:'));
      expect(enVivo.last, contains('Chrome')); // hay atribución que comparar
      for (var i = 0; i < mapas.length; i++) {
        expect(reproducido[i], enVivo[i], reason: 'tick $i');
      }
    });

    test('la vista reproducida trae primer plano, padre, working set de la instantánea y saca a la que terminó', () {
      final mapas = grabacion();
      final dir = Directory.systemTemp.createTempSync('culpables_vista_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final almacen = Almacen(dir, reloj: () => DateTime(2026, 12, 10, 11));
      final vivo = AppsComoGuardadas();
      final enVivo = <List<App>>[];
      for (final mm in mapas) {
        almacen.agregar(mm);
        enVivo.add(vivo.aplicar(Muestra.desde(mm)).apps);
      }
      almacen.cerrar();
      final ticks = reproducirCrudo(File('${dir.path}${Platform.pathSeparator}crudo${Platform.pathSeparator}2026-12-10.seg'));
      String f(List<App> l) => [
            for (final a in l) '${a.clave} ${a.nombre} ${a.padre} ${a.cpuPct} ${a.privBytes} ${a.wsPrivBytes} ${a.fallosDurosSeg} ${a.ioBytesSeg} ${a.primerPlano}'
          ].join(';');
      for (var i = 0; i < mapas.length; i++) {
        expect(f(ticks[i].apps), f(enVivo[i]), reason: 'tick $i');
      }
      final ultimo = ticks.last.apps;
      expect(ultimo.firstWhere((a) => a.nombre == 'juego').primerPlano, isTrue);
      expect(ultimo.firstWhere((a) => a.nombre == 'node').padre, 'msbuild');
      expect(ultimo.any((a) => a.nombre == 'ms-teams'), isFalse);
      expect(ultimo.firstWhere((a) => a.nombre == 'chrome').wsPrivBytes, lessThan(ultimo.firstWhere((a) => a.nombre == 'chrome').privBytes));
    });

    test('padre actual: node bajo VS Code y después bajo msbuild a mitad del día, con un reinicio en el medio', () {
      final mapas = grabacion(padreNode: (i) => i < 150 ? 'Code' : 'msbuild');
      final dir = Directory.systemTemp.createTempSync('culpables_padre_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final enVivo = <List<App>>[];
      // Reinicio en el tick 300: Almacen relee el diccionario del archivo y la vista en vivo empieza de cero.
      for (final (desde, hasta) in const [(0, 300), (300, 420)]) {
        final almacen = Almacen(dir, reloj: () => Muestra.desde(mapas[hasta - 1]).hora);
        final vivo = AppsComoGuardadas();
        for (var i = desde; i < hasta; i++) {
          almacen.agregar(mapas[i]);
          enVivo.add(vivo.aplicar(Muestra.desde(mapas[i])).apps);
        }
        almacen.cerrar();
      }
      final ticks = reproducirCrudo(File('${dir.path}${Platform.pathSeparator}crudo${Platform.pathSeparator}2026-12-10.seg'));
      expect(ticks, hasLength(mapas.length));
      App node(List<App> l) => l.firstWhere((a) => a.nombre == 'node');
      for (var i = 0; i < mapas.length; i++) {
        expect(node(ticks[i].apps).padre, node(enVivo[i]).padre, reason: 'tick $i');
      }
      expect(node(ticks[100].apps).padre, 'Code');
      expect(cargaConocida(node(ticks[100].apps)), isNull);
      expect(node(ticks.last.apps).padre, 'msbuild');
      expect(cargaConocida(node(ticks.last.apps)), Tx.cargaCompilacion);
    });
  });
}
