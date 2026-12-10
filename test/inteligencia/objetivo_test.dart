// Sobre qué programa actúan las acciones (§3 del diseño de acciones): una prueba por fila de la tabla. Ante la duda, null.
import 'dart:io';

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

Muestra _m(DateTime t, List<App> apps, {double? cpu, double ramPct = 60}) {
  final m = mapaMuestra(cpu: cpu ?? apps.fold<double>(0, (s, a) => s + a.cpuPct), hora: t, ramPct: ramPct);
  m['com'] = [8 * _gb, 24 * _gb];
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
    Incidente fuga(String id, List<App> Function(int i) apps) {
      var t = t0;
      final piso = _Piso();
      final mo = MotorInteligente(piso: piso, reloj: () => t);
      var ult = const <Incidente>[];
      for (var i = 0; i < 60; i++) {
        t = t.add(_paso);
        piso.dan = [_inc(id, TipoIncidente.fuga, t0)];
        ult = mo.actualizar(_m(t, apps(i)));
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
