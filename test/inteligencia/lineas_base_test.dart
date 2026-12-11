import 'dart:io';
import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/inteligencia/lineas_base.dart';
import 'package:monitor_sistema/inteligencia/senales.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/modelo.dart';

import '../ayudas.dart';

const _mb = 1 << 20;

Muestra _m(DateTime hora, {double cpu = 20, bool activo = true, bool pantallaCompleta = false, List<List<Object?>> apps = const []}) {
  final m = mapaMuestra(cpu: cpu, hora: hora);
  m['ctx'] = {'activo': activo, 'pantallaCompleta': pantallaCompleta};
  m['apps'] = apps;
  return Muestra.desde(m);
}

Senales _s({double? commit = 0.4, double hard = 10, double memStall = 0.01}) => Senales(
      commitRatio: commit,
      availRatio: 0.5,
      hardRate: hard,
      softRate: 0,
      compGrowth: 0,
      memStall: memStall,
      colaPorCpu: 0,
      cpuP90: 0,
      saturacionCpu: false,
      nucleosSaturados: 0,
      presion: Presion.normal,
    );

List<Object?> _app(String clave, {double cpu = 0, int privMb = 100}) =>
    [clave, clave, null, 1, privMb * _mb, privMb * _mb, cpu, 0.0, 0.0, 0.0, 0.0, false];

/// Lunes 7/12/2026 (día laborable).
final _lunes = DateTime(2026, 12, 7);

/// Una muestra por minuto durante [minutos] desde [desde].
void _alimentar(LineasBase b, DateTime desde, int minutos, {double cpu = 20, Senales? s}) {
  for (var i = 0; i <= minutos; i++) {
    b.agregar(_m(desde.add(Duration(minutes: i)), cpu: cpu), s ?? _s());
  }
}

const _ctx = ContextoBase(activo: true, bateria: false, pantallaCompleta: false);

void main() {
  test('franja: hora × 2 + fin de semana', () {
    expect(franja(DateTime(2026, 12, 7, 9)), 18);
    expect(franja(DateTime(2026, 12, 12, 9)), 19); // sábado
    expect(franja(DateTime(2026, 12, 13, 23, 59)), 47); // domingo
  });

  test('aprendiendo: (1, 3) al empezar y a las 2 h', () {
    final b = LineasBase();
    expect(b.aprendiendo, (1, 3));
    _alimentar(b, _lunes, 120);
    expect(b.aprendiendo, (1, 3));
  });

  test('aprendiendo: (2, 3) a las 30 h con pocas franjas y null a las 72 h', () {
    final b = LineasBase();
    // Una hora por día, siempre de 9 a 10: 30 h observadas pero sólo 2 franjas cubiertas.
    for (var d = 0; d < 30; d++) {
      _alimentar(b, _lunes.add(Duration(days: d, hours: 9)), 60);
    }
    expect(b.aprendiendo, (2, 3));
    for (var d = 30; d < 71; d++) {
      _alimentar(b, _lunes.add(Duration(days: d, hours: 9)), 60);
    }
    expect(b.aprendiendo, (3, 3)); // ~71 h: todavía aprende (sólo 2 franjas)
    for (var d = 71; d < 73; d++) {
      _alimentar(b, _lunes.add(Duration(days: d, hours: 9)), 60);
    }
    expect(b.aprendiendo, isNull); // ~73 h: pasa el máximo aunque haya pocas franjas
  });

  test('nacioTarde: la serie que aparece con el aprendizaje terminado queda marcada, también al guardar y cargar', () {
    final b = LineasBase();
    _alimentar(b, _lunes, 73 * 60, s: _s(commit: null));
    expect(b.aprendiendo, isNull);
    expect(b.horasObservadas, closeTo(73, 0.1));
    b.agregar(_m(_lunes.add(const Duration(hours: 74))), _s(commit: 0.5));
    expect(b.nacioTarde('commit'), isTrue);
    expect(b.nacioTarde('cpu'), isFalse);
    final c = LineasBase()..cargar(b.guardar());
    expect(c.nacioTarde('commit'), isTrue);
    expect(c.nacioTarde('cpu'), isFalse);
  });

  test('cargar: una horaMax guardada en el futuro se limita a la hora actual + 1', () {
    final futuro = _lunes.add(const Duration(days: 30));
    final b = LineasBase(reloj: () => futuro);
    _alimentar(b, futuro, 10);
    final c = LineasBase(reloj: () => _lunes)..cargar(b.guardar());
    final j = jsonDecode(utf8.decode(ZLibCodec().decode(c.guardar().sublist(1)))) as Map;
    expect(j['horaMax'], _lunes.millisecondsSinceEpoch ~/ 3600000 + 1);
  });

  test('aprendiendo: null a las 24 h si se cubren 24 franjas', () {
    final b = LineasBase();
    _alimentar(b, _lunes, 24 * 60);
    expect(b.aprendiendo, isNull);
  });

  test('shrinkage: n = 0 devuelve la media global; n = 300 se acerca a la del bin', () {
    final b = LineasBase();
    // 300 min de CPU 50 en la franja de las 9 (laborable), en 5 días.
    for (var d = 0; d < 5; d++) {
      _alimentar(b, _lunes.add(Duration(days: d, hours: 9)), 59, cpu: 50);
    }
    // Después, 600 min de CPU 10 en la franja de las 15.
    for (var d = 5; d < 15; d++) {
      _alimentar(b, _lunes.add(Duration(days: d, hours: 15)), 59, cpu: 10);
    }
    final global = b.media('cpu')!;
    expect(global, lessThan(20));
    const otro = ContextoBase(activo: true, bateria: false, pantallaCompleta: true);
    expect(b.esperado('cpu', otro, 18), global);
    final e = b.esperado('cpu', _ctx, 18)!;
    expect(e, greaterThan(45));
    expect(e, closeTo(50 * 300 / 330 + global * 30 / 330, 0.5));
    expect(b.esperado('nada', _ctx, 18), isNull);
  });

  test('el bin recibe el valor crudo: un contexto raro con valores altos se refleja enseguida', () {
    final b = LineasBase();
    _alimentar(b, _lunes.add(const Duration(hours: 9)), 59, cpu: 10);
    const juego = ContextoBase(activo: true, bateria: false, pantallaCompleta: true);
    for (var i = 1; i <= 5; i++) {
      final m = mapaMuestra(cpu: 80, hora: _lunes.add(Duration(hours: 10, minutes: i)));
      m['ctx'] = {'activo': true, 'pantallaCompleta': true};
      b.agregar(Muestra.desde(m), _s());
    }
    expect(b.mediaBin('cpu', juego, 20), 80);
    expect(b.media('cpu'), lessThan(20)); // La EWMA global sí recorta.
  });

  test('minutos: cuántos datos tiene la serie', () {
    final b = LineasBase();
    expect(b.minutos('cpu'), isNull);
    _alimentar(b, _lunes, 10);
    expect(b.minutos('cpu'), closeTo(10 + 2 / 60, 1e-9));
  });

  test('valor: unidades únicas por serie', () {
    final m = _m(_lunes, cpu: 33, apps: [_app('x', cpu: 12, privMb: 256), _app('q', cpu: 0.2)]);
    final s = _s(commit: 0.4, memStall: 0.02, hard: 70);
    expect(LineasBase.valor('cpu', m, s), 33);
    expect(LineasBase.valor('commit', m, s), closeTo(40, 1e-9));
    expect(LineasBase.valor('memStall', m, s), closeTo(2, 1e-9));
    expect(LineasBase.valor('hardRate', m, s), 70);
    expect(LineasBase.valor('temp', m, s), 61);
    expect(LineasBase.valor('commit', m, _s(commit: null)), isNull);
    expect(LineasBase.valor('app:x:cpu', m, s), 12);
    expect(LineasBase.valor('app:x:priv', m, s), 256);
    expect(LineasBase.valor('app:q:cpu', m, s), isNull); // quieta: no comparable
    expect(LineasBase.valor('app:z:cpu', m, s), isNull);
    expect(LineasBase.valor('otra', m, s), isNull);
  });

  test('commitRatio null se salta, nunca es 0', () {
    final b = LineasBase();
    _alimentar(b, _lunes, 10, s: _s(commit: null));
    expect(b.esperado('commit', _ctx, 0), isNull);
    expect(b.media('cpu'), 20);
  });

  test('z usa la EWMA de la serie y el piso de σ', () {
    final b = LineasBase();
    _alimentar(b, _lunes, 10);
    expect(b.z('cpu', 21), closeTo(2, 1e-9)); // σ = piso de CPU (0,5 pts)
    expect(b.z('nada', 21), 0);
    expect(b.z('cpu', double.nan), 0);
  });

  test('congelar detiene la serie', () {
    final b = LineasBase();
    _alimentar(b, _lunes, 10);
    b.congelar('cpu', true);
    _alimentar(b, _lunes.add(const Duration(hours: 1)), 30, cpu: 80);
    expect(b.media('cpu'), 20);
    b.congelar('cpu', false);
    _alimentar(b, _lunes.add(const Duration(hours: 2)), 30, cpu: 80);
    expect(b.media('cpu'), greaterThan(20));
  });

  test('apps: sólo las 30 de más consumo y CPU sólo con la app activa', () {
    final b = LineasBase();
    final apps = [
      for (var i = 0; i < 40; i++) _app('a$i', cpu: i.toDouble(), privMb: 10),
    ];
    b.agregar(_m(_lunes, apps: apps), _s());
    final conBase = b.series.where((x) => x.startsWith('app:') && x.endsWith(':cpu')).length;
    expect(conBase, U.appsConBase);
    expect(b.series, contains('app:a39:cpu'));
    expect(b.series, contains('app:a39:priv'));

    final c = LineasBase();
    for (var i = 0; i < 6000; i++) {
      final activa = i.isEven;
      c.agregar(_m(_lunes.add(Duration(seconds: 2 * i)), apps: [_app('x', cpu: activa ? 10 : 0, privMb: 200)]), _s());
    }
    expect(c.media('app:x:cpu'), closeTo(10, 1e-9));
    expect(c.fraccionActiva('x'), closeTo(0.5, 0.05));
    expect(c.media('app:x:priv'), closeTo(200, 1e-9));
  });

  group('programas con una acción en curso', () {
    var t = _lunes;
    void minutos(LineasBase b, int n, {double cpu = 20, int priv = 100, bool conX = true}) {
      for (var i = 0; i < n; i++) {
        t = t.add(const Duration(minutes: 1));
        b.agregar(_m(t, cpu: cpu, apps: [if (conX) _app('x|1', cpu: cpu, privMb: priv), _app('y|1', cpu: cpu, privMb: priv)]), _s());
      }
    }

    LineasBase aprendida() {
      t = _lunes;
      final b = LineasBase(reloj: () => t);
      minutos(b, 40);
      return b;
    }

    (double?, double?, double?) de(LineasBase b, String c) => (b.media('app:$c:cpu'), b.media('app:$c:priv'), b.fraccionActiva(c));

    test('no aprenden, los demás sí, y al soltarlos vuelven', () {
      final b = aprendida()..congelarApps({'x|1'});
      final x = de(b, 'x|1'), y = de(b, 'y|1');
      minutos(b, 60, cpu: 2, priv: 900);
      expect(de(b, 'x|1'), x);
      expect(de(b, 'y|1'), isNot(y));
      b.congelarApps(const {});
      minutos(b, 60, cpu: 2, priv: 900);
      expect(de(b, 'x|1').$1, lessThan(x.$1!));
      expect(de(b, 'x|1').$2, greaterThan(x.$2!));
    });

    test('siguen así al recargar la base, pero no quedan guardados', () {
      final b = aprendida()..congelarApps({'x|1'});
      final bytes = b.guardar();
      b.cargar(bytes);
      final x = de(b, 'x|1');
      minutos(b, 30, cpu: 2);
      expect(de(b, 'x|1'), x);
      final otra = LineasBase(reloj: () => t)..cargar(bytes);
      minutos(otra, 30, cpu: 2);
      expect(de(otra, 'x|1'), isNot(x));
    });

    test('no sueltan lo congelado por un incidente, ni al revés', () {
      final b = aprendida()
        ..congelar('cpu', true)
        ..congelar('app:x|1:cpu', true)
        ..congelarApps({'x|1'})
        ..congelarApps(const {});
      final cpu = b.media('cpu'), x = de(b, 'x|1');
      minutos(b, 30, cpu: 2, priv: 900);
      expect(b.media('cpu'), cpu);
      expect(de(b, 'x|1').$1, x.$1);
      expect(de(b, 'x|1').$2, greaterThan(x.$2!));
      b
        ..congelarApps({'x|1'})
        ..congelar('app:x|1:cpu', false);
      final y = de(b, 'x|1');
      minutos(b, 30, cpu: 50);
      expect(de(b, 'x|1'), y);
    });

    test('su base no se pierde por consumir menos mientras dura', () {
      t = _lunes;
      final b = LineasBase(reloj: () => t);
      List<List<Object?>> apps(double cpuX, {bool nueva = false}) => [
            _app('x|1', cpu: cpuX, privMb: cpuX > 1 ? 900 : 1),
            for (var i = 0; i < U.appsConBase - 1; i++) _app('a$i', cpu: 5, privMb: 100),
            if (nueva) _app('nueva', cpu: 50, privMb: 900),
          ];
      void ticks(int n, List<List<Object?>> a) {
        for (var i = 0; i < n; i++) {
          t = t.add(const Duration(seconds: 2));
          b.agregar(_m(t, apps: a), _s());
        }
      }

      ticks(30, apps(60));
      b.congelarApps({'x|1'});
      ticks(1500, apps(0, nueva: true));
      expect(b.apps, contains('x|1'));
    });
  });

  test('sketch por hora: guarda las últimas 168 h; una hora futura no poda', () {
    final b = LineasBase(reloj: () => _lunes.add(const Duration(hours: 199)));
    for (var h = 0; h < 200; h++) {
      b.agregar(_m(_lunes.add(Duration(hours: h))), _s());
    }
    expect(b.historia('cpu')!.n, U.horasSketch);
    expect(b.historia('cpu')!.cuantil(0.5), closeTo(20, 0.4));
    b.agregar(_m(_lunes.add(const Duration(days: 400))), _s());
    expect(b.historia('cpu')!.n, U.horasSketch);
  });

  test('apps: una nueva entra tras 3 min en el top y desplaza a una que no está', () {
    final b = LineasBase();
    var t = _lunes;
    List<List<Object?>> base() => [for (var i = 0; i < 30; i++) _app('a$i', cpu: 5, privMb: 100)];
    for (var i = 0; i < 30; i++) {
      t = t.add(const Duration(seconds: 2));
      b.agregar(_m(t, apps: base()), _s());
    }
    expect(b.apps.length, 30);
    // a0 se va; llega una pesada.
    for (var i = 0; i < 60; i++) {
      t = t.add(const Duration(seconds: 2));
      b.agregar(_m(t, apps: [...base().skip(1), _app('nueva', cpu: 50, privMb: 900)]), _s());
    }
    expect(b.apps, isNot(contains('nueva'))); // 2 min: todavía no
    for (var i = 0; i < 40; i++) {
      t = t.add(const Duration(seconds: 2));
      b.agregar(_m(t, apps: [...base().skip(1), _app('nueva', cpu: 50, privMb: 900)]), _s());
    }
    expect(b.apps, contains('nueva'));
    expect(b.apps, isNot(contains('a0')));
    expect(b.apps.length, 30);
  });

  test('apps: sin recambio con procesos quietos ruidosos', () {
    final r = math.Random(3);
    final b = LineasBase();
    var t = _lunes;
    List<List<Object?>> apps() => [
          for (var i = 0; i < 25; i++) _app('p$i', cpu: 20 + r.nextDouble() * 5, privMb: 500 + r.nextInt(50)),
          for (var i = 0; i < 15; i++) _app('q$i', cpu: r.nextDouble(), privMb: 40 + r.nextInt(20)),
        ];
    b.agregar(_m(t, apps: apps()), _s());
    final inicial = b.apps.toSet();
    expect(inicial.length, 30);
    var cambios = 0;
    var antes = inicial;
    for (var i = 0; i < 3600; i++) {
      t = t.add(const Duration(seconds: 2));
      b.agregar(_m(t, apps: apps()), _s());
      final ahora = b.apps.toSet();
      if (!ahora.containsAll(antes)) cambios++;
      antes = ahora;
    }
    expect(cambios, 0);
    expect(b.apps.toSet(), inicial);
  });

  test('guardar → cargar conserva esperado, aprendiendo y lo congelado', () {
    final b = LineasBase(reloj: () => _lunes.add(const Duration(days: 5)));
    b.congelar('temp', true);
    for (var d = 0; d < 3; d++) {
      _alimentar(b, _lunes.add(Duration(days: d, hours: 9)), 59, cpu: 50);
    }
    _alimentar(b, _lunes.add(const Duration(days: 4, hours: 15)), 59, cpu: 10);
    final bytes = b.guardar();
    expect(bytes.first, LineasBase.version);
    final c = LineasBase(reloj: () => _lunes.add(const Duration(days: 5)))..cargar(bytes);
    expect(c.esperado('cpu', _ctx, 18), b.esperado('cpu', _ctx, 18));
    expect(c.esperado('cpu', _ctx, 30), b.esperado('cpu', _ctx, 30));
    expect(c.z('cpu', 30), b.z('cpu', 30));
    expect(c.aprendiendo, b.aprendiendo);
    expect(c.historia('cpu')!.n, b.historia('cpu')!.n);
    expect(c.minutos('cpu'), b.minutos('cpu'));
    final antes = c.media('temp');
    _alimentar(c, _lunes.add(const Duration(days: 5)), 10, s: _s());
    expect(c.media('temp'), antes); // sigue congelada
  });

  test('versión desconocida o bytes rotos: vuelve a aprender', () {
    final b = LineasBase();
    _alimentar(b, _lunes, 120);
    final bytes = b.guardar();
    final c = LineasBase()..cargar(Uint8List.fromList([99, ...bytes.skip(1)]));
    expect(c.media('cpu'), isNull);
    expect(c.aprendiendo, (1, 3));
    final d = LineasBase()..cargar(Uint8List.fromList([LineasBase.version, 1, 2, 3]));
    expect(d.media('cpu'), isNull);
    // JSON válido con un bin fuera de rango: se descarta todo.
    final malo = {
      'seg': 10, 'franjas': List.filled(48, 0), 'ultima': null, 'horaMax': null, 'cong': [], 'apps': {},
      'series': {
        'cpu': {'e': {'m': 1, 'v': 0, 'n': 1, 's': 2}, 'b': {'9999': [1, 1]}, 'h': {}},
      },
    };
    final e = LineasBase()..cargar(Uint8List.fromList([LineasBase.version, ...ZLibCodec().encode(utf8.encode(jsonEncode(malo)))]));
    expect(e.media('cpu'), isNull);
  });
}
