// Sobre qué programa actúan las acciones (§3 del diseño de acciones): una prueba por fila de la tabla. Ante la duda, null.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/procesos.dart' show claveIntocable;
import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/cargas_conocidas.dart';
import 'package:monitor_sistema/inteligencia/culpables.dart';
import 'package:monitor_sistema/inteligencia/lineas_base.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/replay.dart';
import 'package:monitor_sistema/inteligencia/senales.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/reglas.dart';
import 'package:monitor_sistema/simulacion.dart';
import 'package:monitor_sistema/textos.dart';

import '../ayudas.dart';

const _mb = 1 << 20;
const _gb = 1 << 30;
const _paso = Duration(seconds: 2);

String _clave(String n) => '${n.toLowerCase()}|00000000';

App _app(String n, {double cpu = 0, int mb = 200, bool pp = false, String? padre}) => App(
      clave: _clave(n),
      nombre: n,
      padre: padre,
      procesos: 1,
      privBytes: mb * _mb,
      wsPrivBytes: mb * _mb,
      cpuPct: cpu,
      fallosDurosSeg: 0,
      fallosBlandosSeg: 0,
      ioBytesSeg: 0,
      cpuSeg: cpu / 100 * 2 * 4,
      primerPlano: pp,
    );

Muestra _m(DateTime t, List<App> apps, {double? cpu, double ramPct = 60, double commit = 1 / 3, double hard = 0, double potencia = 10, List<String> fin = const []}) {
  final m = mapaMuestra(cpu: cpu ?? apps.fold<double>(0, (s, a) => s + a.cpuPct), hora: t, ramPct: ramPct, potencia: potencia);
  m['com'] = [(24 * _gb * commit).round(), 24 * _gb];
  (m['sen'] as Map)['hardRate'] = hard;
  m['appsFin'] = fin;
  m['apps'] = [for (final a in apps) a.toList()];
  return Muestra.desde(m);
}

/// Atribución tras [n] muestras iguales cada 2 s.
Atribucion _atribuir(List<App> apps, {TipoIncidente tipo = TipoIncidente.cpu, double? cpu, int n = 30}) {
  var t = DateTime(2026, 12, 10, 10);
  final d = DetectorCulpables(), lb = LineasBase(reloj: () => t), calc = CalculadorSenales(nucleos: 4);
  for (var i = 0; i < n; i++) {
    t = t.add(_paso);
    final m = _m(t, apps, cpu: cpu);
    d.agregar(m, calc.calcular(m), lb);
  }
  return d.atribuir(tipo, t);
}

void _es(Objetivo? o, String imagen, String nombre, {required bool enAviso, required bool automatico}) {
  expect(o, isNotNull);
  expect((o!.clave, o.nombre, o.enAviso, o.automatico), (_clave(imagen), nombre, enAviso, automatico));
}

/// Reglas de piso que dan lo que se les pida.
class _Piso extends ReglasDePiso {
  List<Incidente> dan = const [];
  @override
  List<Incidente> actualizar(Muestra m) => dan;
}

/// Motor y reglas de piso reales, con una muestra cada 2 s.
class _Vivo {
  final MotorInteligente mo;
  DateTime t;
  _Vivo([DateTime? desde]) : this._(desde ?? DateTime(2026, 12, 10, 10));
  _Vivo._(this.t) : mo = MotorInteligente(reloj: () => DateTime(2026, 12, 10, 10));

  /// El incidente [id] tras la muestra, si sigue abierto.
  Incidente? tick(String id, List<App> apps,
      {double? cpu, double ramPct = 60, double commit = 1 / 3, double hard = 0, double potencia = 10, List<String> fin = const []}) {
    t = t.add(_paso);
    return mo.actualizar(_m(t, apps, cpu: cpu, ramPct: ramPct, commit: commit, hard: hard, potencia: potencia, fin: fin)).where((x) => x.id == id).firstOrNull;
  }
}

/// Atribución de memoria de la app en primer plano: termina con [mb] de [total] MB y con [suba] de los 1000 MB que crecen.
Atribucion _memoriaAdelante({required int mb, required int total, int suba = 1000}) {
  var t = DateTime(2026, 12, 10, 10);
  final d = DetectorCulpables(), lb = LineasBase(reloj: () => t), calc = CalculadorSenales(nucleos: 4);
  for (var i = 0; i <= 100; i++) {
    t = t.add(_paso);
    final falta = 100 - i;
    final m = _m(t, [
      _app('juego', mb: mb - suba * falta ~/ 100, pp: true),
      _app('otra', mb: total - mb - (1000 - suba) * falta ~/ 100),
    ], ramPct: 92);
    d.agregar(m, calc.calcular(m), lb);
  }
  return d.atribuir(TipoIncidente.memoria, t);
}

Incidente _inc(String id, TipoIncidente tipo, DateTime desde, {Objetivo? objetivo, Nivel nivel = Nivel.critico}) =>
    Incidente(id: id, tipo: tipo, nivel: nivel, desde: desde, titulo: 'x', dato: '', objetivo: objetivo);

void main() {
  final t0 = DateTime(2026, 12, 10, 10);

  group('causa clara', () {
    test('la causa: en el aviso y en automático', () {
      final a = _atribuir([_app('chrome', cpu: 72), _app('Code', cpu: 20)]);
      expect(a.app, 'Chrome');
      _es(a.objetivo, 'chrome', 'Chrome', enAviso: true, automatico: true);
    });

    test('la propia app instalada puede verse como causa, pero no es objetivo', () {
      final a = _atribuir([_app('MonitorDelSistema', cpu: 72), _app('Code', cpu: 20)]);
      expect(a.app, 'MonitorDelSistema'); // lo que se muestra no cambia
      expect(a.objetivo, isNull);
    });
  });

  group('en primer plano y sin causa', () {
    for (final (cuota, hay) in [(51.0, true), (50.1, true), (49.0, false)]) {
      test('con el $cuota % del consumo: ${hay ? 'ella' : 'nadie'}', () {
        final resto = (100 - cuota) / 4;
        final a = _atribuir([_app('juego', cpu: cuota, pp: true), for (final n in ['a', 'b', 'c', 'd']) _app(n, cpu: resto)], cpu: 100);
        expect(a.app, isNull);
        expect(a.repartida, isFalse);
        expect(a.involucrados.first.app, 'juego');
        hay ? _es(a.objetivo, 'juego', 'juego', enAviso: false, automatico: false) : expect(a.objetivo, isNull);
      });
    }

    test('la mitad justa cuenta', () {
      final a = _atribuir([_app('juego', cpu: 50, pp: true), _app('a', cpu: 25), _app('b', cpu: 25)], n: 200);
      _es(a.objetivo, 'juego', 'juego', enAviso: false, automatico: false);
    });

    for (final (mb, hay) in [(5000, true), (4990, false)]) {
      test('memoria: con $mb de 10000 MB, ${hay ? 'ella' : 'nadie'}', () {
        final a = _memoriaAdelante(mb: mb, total: 10000);
        expect(a.app, isNull);
        expect(a.repartida, isFalse);
        hay ? _es(a.objetivo, 'juego', 'juego', enAviso: false, automatico: false) : expect(a.objetivo, isNull);
      });
    }

    test('memoria: cuenta su parte de la memoria, no su parte del crecimiento', () {
      // Tiene el 60 % de la memoria y el 60 % de lo que creció: la cuota ponderada es 0,36.
      final a = _memoriaAdelante(mb: 6000, total: 10000, suba: 600);
      expect(a.cuota, closeTo(0.36, 0.01));
      expect(a.app, isNull);
      _es(a.objetivo, 'juego', 'juego', enAviso: false, automatico: false);
    });

    test('otra consume más: no se ofrece la que se está usando', () {
      final a = _atribuir([_app('juego', cpu: 30, pp: true), _app('chrome', cpu: 60)]);
      _es(a.objetivo, 'chrome', 'Chrome', enAviso: true, automatico: true);
    });
  });

  group('cargas conocidas', () {
    for (final (app, hijo) in [
      (_app('cl', cpu: 70), 'cl'),
      (_app('node', cpu: 70, padre: 'msbuild'), 'node'),
      (_app('java', cpu: 70, padre: 'gradle'), 'java'),
      (_app('dart', cpu: 70, padre: 'flutter'), 'dart'),
    ]) {
      test('compilación ($hijo): el compilador, sólo desde la ventana', () {
        expect(esCompilacion(app), isTrue);
        final a = _atribuir([app, _app('Code', cpu: 20)]);
        expect(a.esperado, Tx.cargaCompilacion);
        _es(a.objetivo, hijo, hijo, enAviso: false, automatico: false);
      });
    }

    test('esCompilacion no confunde una carga del sistema ni un node suelto', () {
      for (final a in [_app('MsMpEng'), _app('TiWorker'), _app('node'), _app('java', padre: 'explorer'), _app('chrome')]) {
        expect(esCompilacion(a), isFalse, reason: a.nombre);
      }
    });

    for (final n in ['MsMpEng', 'TiWorker', 'TrustedInstaller', 'MoUsoCoreWorker', 'SearchIndexer', 'SearchProtocolHost']) {
      test('$n: nadie, tampoco si está en primer plano', () {
        for (final pp in [false, true]) {
          final a = _atribuir([_app(n, cpu: 80, pp: pp), _app('Code', cpu: 10)]);
          expect(a.esperado, isNotNull);
          expect(a.objetivo, isNull);
        }
      });
    }
  });

  group('CPU: hace falta consumo de ahora, del equipo y del programa', () {
    for (final (nombre, app, visto) in [
      ('causa', _app('chrome'), 'Chrome'),
      ('primer plano', _app('juego', pp: true), null),
      ('compilador', _app('cl'), null),
    ]) {
      App con(double cpu) => _app(app.nombre, cpu: cpu, pp: app.primerPlano);
      test('$nombre: con el equipo por debajo del 50 %, nadie; desde ahí, sí', () {
        final poca = _atribuir([con(49)]);
        expect(poca.app, visto); // lo que se muestra no cambia
        expect(poca.objetivo, isNull);
        expect(_atribuir([con(50)]).objetivo?.clave, app.clave);
      });

      test('$nombre: si el programa bajó del 15 %, nadie, aunque su cuota todavía sea alta', () {
        for (final (cpu, hay) in [(15.0, true), (14.9, false)]) {
          var t = t0;
          final d = DetectorCulpables(), lb = LineasBase(reloj: () => t), calc = CalculadorSenales(nucleos: 4);
          for (var i = 0; i <= 30; i++) {
            t = t.add(_paso);
            final m = _m(t, [con(i < 30 ? 90 : cpu)], cpu: 90);
            d.agregar(m, calc.calcular(m), lb);
          }
          final a = d.atribuir(TipoIncidente.cpu, t);
          expect(a.cuota, greaterThan(0.7));
          expect(a.app, visto);
          expect(a.objetivo != null, hay, reason: '$cpu %');
        }
      });
    }
  });

  group('la causa terminó y el incidente sigue abierto', () {
    for (final avisa in [true, false]) {
      test('CPU: nunca pasa a otro programa (${avisa ? 'el lector avisa que terminó' : 'sólo deja de venir'})', () {
        final v = _Vivo();
        Incidente? i;
        for (var k = 0; k < 90; k++) {
          i = v.tick('cpu:', [_app('render', cpu: 85), _app('chrome', cpu: 5), _app('Code', cpu: 1)], cpu: 92);
        }
        expect(i!.nivel, Nivel.critico);
        _es(i.objetivo, 'render', 'render', enAviso: true, automatico: true);
        var abiertos = 0, mostroChrome = false;
        for (var k = 0; k < 120; k++) {
          i = v.tick('cpu:', [_app('chrome', cpu: 5), _app('Code', cpu: 1)], cpu: 7, fin: [if (avisa && k == 0) _clave('render')]);
          if (i == null) break;
          abiertos++;
          mostroChrome |= i.causa?.app == 'Chrome';
          expect(i.objetivo?.clave, anyOf(isNull, _clave('render')), reason: 'tick $k');
        }
        expect(i, isNull); // se cerró
        expect(abiertos, greaterThan(20));
        // La prueba pasa por el caso: lo que se muestra sí cambia (sin aviso, recién en la instantánea del minuto).
        if (avisa) expect(mostroChrome, isTrue);
      });
    }

    test('potencia alta con la CPU baja: nadie', () {
      final v = _Vivo(t0);
      // 73 h de base: CPU 20 %, 10 W.
      final lb = LineasBase(reloj: () => t0), calc = CalculadorSenales(nucleos: 4);
      for (var t = t0.subtract(const Duration(hours: 73)); t.isBefore(t0); t = t.add(const Duration(minutes: 1))) {
        final m = _m(t, const [], cpu: 20 + t.minute % 5 - 2, potencia: 10 + t.minute % 3 - 1);
        lb.agregar(m, calc.calcular(m));
      }
      v.mo.lineasBase.cargar(lb.guardar());
      expect(v.mo.aprendiendo, isNull);
      var vistos = 0;
      for (var k = 0; k < 150; k++) {
        final i = v.tick('cpu:', [_app('chrome', cpu: 18), _app('Code', cpu: 2)], cpu: 20, potencia: 45);
        if (i == null) continue;
        vistos++;
        expect(i.titulo, Tx.potenciaAlta);
        expect(i.causa?.app, 'Chrome');
        expect(i.objetivo, isNull);
      }
      expect(vistos, greaterThan(30));
    });

    /// `render` crece hasta abrir el incidente y se cierra; Chrome crece 200 MB después. [alto] y [bajo]: RAM (%), commit
    /// y fallos duros antes y después del cierre.
    void memoria(String titulo, (double, double, double) alto, (double, double, double) bajo) {
      final v = _Vivo();
      Incidente? i;
      for (var k = 0; k < 90; k++) {
        i = v.tick('memoria:', [_app('render', mb: 3000 + k * 60), _app('chrome', mb: 2000), _app('Code', mb: 500)],
            ramPct: alto.$1, commit: alto.$2, hard: alto.$3);
      }
      expect(i!.titulo, titulo);
      _es(i.objetivo, 'render', 'render', enAviso: true, automatico: true);
      var mostroChrome = false;
      for (var k = 0; k < 60; k++) {
        i = v.tick('memoria:', [_app('chrome', mb: 2000 + math.min(k * 10, 200)), _app('Code', mb: 500)],
            ramPct: bajo.$1, commit: bajo.$2, hard: bajo.$3, fin: [if (k == 0) _clave('render')]);
        expect(i, isNotNull, reason: 'sigue abierto en el tick $k');
        mostroChrome |= i!.causa?.app == 'Chrome';
        expect(i.objetivo?.clave, anyOf(isNull, _clave('render')), reason: 'tick $k');
      }
      expect(mostroChrome, isTrue);
    }

    for (final (suba, hay) in [(20, false), (100, false), (255, false), (256, true), (500, true)]) {
      test('memoria que sigue alta (99 → 92 %) y otro que crece $suba MB: ${hay ? 'pasa a ser él' : 'nadie'}', () {
        final v = _Vivo();
        Incidente? i;
        for (var k = 0; k < 90; k++) {
          i = v.tick('memoria:', [_app('render', mb: 3000 + k * 60), _app('chrome', mb: 2000), _app('Code', mb: 500)], ramPct: 99);
        }
        _es(i!.objetivo, 'render', 'render', enAviso: true, automatico: true);
        // Un minuto a 92 %, con el otro creciendo, y después baja hasta que el incidente cierra.
        var abiertos = 0, causaChrome = 0;
        Objetivo? ultimo;
        for (var k = 0; k < 120; k++) {
          i = v.tick('memoria:', [_app('chrome', mb: 2000 + math.min((k + 1) * 20, suba)), _app('Code', mb: 500)],
              ramPct: k < 60 ? 92 : 70, fin: [if (k == 0) _clave('render')]);
          if (i == null) break;
          abiertos++;
          if (i.causa?.app == 'Chrome') causaChrome++;
          if (!hay || k >= 60) expect(i.objetivo, isNull, reason: 'tick $k');
          if (k == 59) ultimo = i.objetivo;
        }
        expect(i, isNull); // se cerró
        expect(abiertos, greaterThan(60));
        expect(causaChrome, greaterThan(30)); // lo que se muestra sí pasa a Chrome
        if (hay) _es(ultimo, 'chrome', 'Chrome', enAviso: true, automatico: true);
      });
    }

    test('la memoria se va a agotar (proyección): sólo con el commit ya alto, y nadie al cerrarse el que crecía', () {
      var t = t0;
      final mo = MotorInteligente(reloj: () => t);
      Incidente? tick(List<App> apps, double commit, {List<String> fin = const []}) {
        t = t.add(const Duration(minutes: 1));
        return mo.actualizar(_m(t, apps, commit: commit, fin: fin)).where((x) => x.id == 'memoria:').firstOrNull;
      }

      var bajos = 0, altos = 0;
      for (var k = 0; k < 52; k++) {
        final commit = 0.16 + k * 0.015;
        final i = tick([_app('render', mb: 3000 + k * 368), _app('chrome', mb: 2000)], commit);
        if (i == null) continue;
        expect(i.titulo, Tx.memoriaSeAgota);
        expect(i.causa?.app, 'render');
        commit >= 0.85 ? altos++ : bajos++;
        expect(i.objetivo?.clave, commit >= 0.85 ? _clave('render') : isNull, reason: 'commit $commit');
      }
      expect((bajos > 0, altos > 0), (true, true));
      // La proyección se recalcula cada 5 min: el incidente sigue un rato.
      final i = tick([_app('chrome', mb: 2100)], 0.4, fin: [_clave('render')]);
      expect(i?.causa?.app, 'Chrome');
      expect(i!.objetivo, isNull);
    });

    // El piso abre con 90 % y no cierra hasta bajar de 75 %.
    test('memoria en uso (regla de piso): nunca pasa a otro programa', () => memoria(Tx.memoriaAlta, (93, 0.5, 0), (80, 0.4, 0)));
    // La presión abre con 85 % de commit y no cierra hasta bajar de 80 %.
    test('memoria comprometida (presión): nunca pasa a otro programa', () => memoria(Tx.presionMemoria, (60, 0.9, 800), (50, 0.82, 0)));
    // Por RAM disponible (con el piso, que gana el título): los fallos duros la mantienen abierta al cerrar el piso.
    test('poca RAM disponible (presión): nunca pasa a otro programa', () => memoria(Tx.memoriaAlta, (96, 0.5, 800), (70, 0.4, 800)));
  });

  group('sin nadie a quien señalar', () {
    test('carga repartida', () {
      final a = _atribuir([for (final n in ['chrome', 'Teams', 'Code', 'Zoom', 'cl']) _app(n, cpu: 18, pp: n == 'chrome')]);
      expect(a.repartida, isTrue);
      expect(a.objetivo, isNull);
    });

    test('calor que es del sistema', () {
      final a = _atribuir([_app('chrome', cpu: 25), _app('Code', cpu: 5)], tipo: TipoIncidente.temperatura);
      expect(a.repartida, isTrue);
      expect(a.objetivo, isNull);
    });

    test('procesos que nunca son culpables, incidentes de disco y sin apps', () {
      expect(_atribuir([_app('System', cpu: 90, pp: true)]).objetivo, isNull);
      expect(_atribuir([_app('monitor_sistema', cpu: 90, pp: true)]).objetivo, isNull);
      for (final tipo in [TipoIncidente.espacio, TipoIncidente.saludDisco]) {
        expect(_atribuir([_app('chrome', cpu: 90)], tipo: tipo).objetivo, isNull);
      }
      expect(_atribuir(const [], cpu: 90).objetivo, isNull);
    });

    test('todo lo que queda excluido acá también lo es para el ejecutor', () {
      for (final n in ['system', 'memory compression', 'monitor_sistema', 'monitordelsistema', 'monitor_sensores', 'msmpeng', 'tiworker']) {
        expect(nuncaObjetivo(_clave(n)), isTrue, reason: n);
        expect(claveIntocable(_clave(n)), isTrue, reason: n);
      }
      expect(nuncaObjetivo(_clave('chrome')), isFalse);
      expect(nuncaObjetivo(_clave('cl')), isFalse);
    });
  });

  group('fuga de memoria', () {
    /// Incidente del motor para un `fuga:…` con esas apps.
    Incidente fuga(String id, List<App> Function(int i) apps, {(int, String)? fin}) {
      var t = t0;
      final piso = _Piso();
      final mo = MotorInteligente(piso: piso, reloj: () => t);
      var ult = const <Incidente>[];
      for (var i = 0; i < 60; i++) {
        t = t.add(_paso);
        piso.dan = [_inc(id, TipoIncidente.fuga, t0)];
        ult = mo.actualizar(_m(t, apps(i), fin: [if (fin?.$1 == i) fin!.$2]));
      }
      return ult.singleWhere((x) => x.id == id);
    }

    test('el de la fuga aunque otra app domine el crecimiento', () {
      final i = fuga('fuga:${_clave('ms-teams')}', (i) => [_app('ms-teams', mb: 900 + i ~/ 10), _app('chrome', mb: 4000 + i * 40)]);
      expect(i.causa?.app, 'Chrome'); // lo que se muestra no cambia
      _es(i.objetivo, 'ms-teams', 'Microsoft Teams', enAviso: false, automatico: false);
    });

    test('también con la atribución vacía, y con los dos indicadores apagados si además es la causa', () {
      _es(fuga('fuga:${_clave('ms-teams')}', (_) => const []).objetivo, 'ms-teams', 'Microsoft Teams', enAviso: false, automatico: false);
      final i = fuga('fuga:${_clave('chrome')}', (i) => [_app('chrome', mb: 4000 + i * 40), _app('Code', mb: 500)]);
      expect(i.causa?.app, 'Chrome');
      _es(i.objetivo, 'chrome', 'Chrome', enAviso: false, automatico: false);
    });

    test('si el programa de la fuga ya no está abierto, nadie', () {
      final i = fuga('fuga:${_clave('ms-teams')}', (i) => [if (i < 30) _app('ms-teams', mb: 900), _app('chrome', mb: 4000 + i * 40)], fin: (30, _clave('ms-teams')));
      expect(i.causa?.app, 'Chrome');
      expect(i.objetivo, isNull);
    });

    test('nunca uno del sistema ni algo que no es una clave', () {
      for (final id in ['fuga:${_clave('MsMpEng')}', 'fuga:${_clave('Memory Compression')}', 'fuga:Teams', 'fuga:', 'fuga:|00000000']) {
        // Chrome es la causa clara: no tiene que colarse en su lugar.
        final i = fuga(id, (i) => [_app('chrome', mb: 4000 + i * 40), _app('Code', mb: 500)]);
        expect(i.causa?.app, 'Chrome');
        expect(i.objetivo, isNull, reason: id);
      }
    });

    test('abierto por la proyección: el de la fuga, con Chrome encabezando el crecimiento', () {
      var t = t0;
      final mo = MotorInteligente(reloj: () => t);
      Incidente? i;
      for (var k = 0; k <= 90; k++) {
        t = t.add(const Duration(minutes: 1));
        // Teams sube 600 MB/h sin parar; Chrome salta 3 GB en los últimos minutos (un escalón: no es una fuga).
        final l = mo.actualizar(_m(t, [_app('ms-teams', mb: 900 + k * 10), _app('chrome', mb: k < 80 ? 4000 : 7000)]));
        i = l.where((x) => x.tipo == TipoIncidente.fuga).firstOrNull ?? i;
      }
      expect(i, isNotNull);
      expect(i!.id, 'fuga:${_clave('ms-teams')}');
      _es(i.objetivo, 'ms-teams', 'Microsoft Teams', enAviso: false, automatico: false);
    });
  });

  group('el motor', () {
    test('el incidente de CPU sostenida lleva el objetivo de su causa; el de disco, ninguno', () {
      var t = t0;
      final piso = _Piso();
      final mo = MotorInteligente(piso: piso, reloj: () => t);
      var ult = const <Incidente>[];
      for (var i = 0; i < 90; i++) {
        t = t.add(_paso);
        piso.dan = [_inc('espacio:C', TipoIncidente.espacio, t0)];
        ult = mo.actualizar(_m(t, [_app('chrome', cpu: 72), _app('Code', cpu: 20)], cpu: 97));
      }
      _es(ult.singleWhere((x) => x.id == 'cpu:').objetivo, 'chrome', 'Chrome', enAviso: true, automatico: true);
      expect(ult.singleWhere((x) => x.id == 'espacio:C').objetivo, isNull);
    });

    test('las copias (reabierto, y mezclado con el piso) conservan el objetivo', () {
      // Sin apps no hay atribución: sale lo que traía el incidente.
      const o = Objetivo('chrome|00000000', 'Chrome', enAviso: true);
      var t = t0;
      final piso = _Piso();
      final mo = MotorInteligente(piso: piso, reloj: () => t);
      List<Incidente> tick(List<Incidente> dan, {double cpu = 20}) {
        t = t.add(_paso);
        piso.dan = dan;
        return mo.actualizar(_m(t, const [], cpu: cpu));
      }

      tick([_inc('memoria:', TipoIncidente.memoria, t0, objetivo: o)]);
      tick(const []);
      final reabierto = tick([_inc('memoria:', TipoIncidente.memoria, t0.add(const Duration(hours: 1)), objetivo: o)]).single;
      expect(reabierto.desde, t0); // pasó por la copia
      expect(reabierto.objetivo, same(o));

      var ult = const <Incidente>[];
      for (var i = 0; i < 90; i++) {
        ult = tick([_inc('cpu:', TipoIncidente.cpu, t0, objetivo: o, nivel: Nivel.info)], cpu: 97);
      }
      final mezclado = ult.singleWhere((x) => x.id == 'cpu:');
      expect(mezclado.titulo, Tx.cpuAlta); // ganó el del motor
      expect(mezclado.objetivo, same(o));
    });

    test('el replay conserva el objetivo en sus ticks', () async {
      final dir = Directory.systemTemp.createTempSync('objetivo_replay_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final ticks = await reproducir([for (var i = 0; i < 90; i++) _m(t0.add(_paso * i), [_app('chrome', cpu: 72), _app('Code', cpu: 20)], cpu: 97)], datos: dir);
      _es(ticks.last.incidentes.singleWhere((x) => x.id == 'cpu:').objetivo, 'chrome', 'Chrome', enAviso: true, automatico: true);
    });

    test('la simulación trae un objetivo que no puede ser un programa real', () {
      final o = ProveedorSimulado().actualizar(muestra()).single.objetivo!;
      expect(o.nombre, 'Chrome');
      expect(RegExp(r'\|[0-9a-f]{8}$').hasMatch(o.clave), isFalse);
    });
  });

  test('Contexto.claveAdelante: de la muestra; sin ella, null; no se guarda en el historial', () {
    expect(muestra().ctx.claveAdelante, isNull);
    const secreta = 'adelante|1234abcd';
    final bytes = <List<int>>[];
    for (final con in [false, true]) {
      final dir = Directory.systemTemp.createTempSync('objetivo_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final a = Almacen(dir, reloj: () => t0.add(const Duration(minutes: 5)));
      for (var i = 0; i < 60; i++) {
        final m = mapaMuestra(hora: t0.add(_paso * i));
        m['apps'] = [_app('chrome', cpu: 10).toList()];
        m['ctx'] = {'activo': true, 'pantallaCompleta': false, 'app': 'adelante', if (con) 'clave': secreta};
        if (con) expect(Muestra.desde(m).ctx.claveAdelante, secreta);
        a.agregar(m);
      }
      a.cerrar();
      final fs = dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.seg')).toList()..sort((x, y) => x.path.compareTo(y.path));
      expect(fs, isNotEmpty);
      bytes.add([for (final f in fs) ...f.readAsBytesSync()]);
    }
    expect(bytes[1], bytes[0]);
  });
}
