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
      rPorApp: const {},
      churn: const {},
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
    for (var d = 30; d < 72; d++) {
      _alimentar(b, _lunes.add(Duration(days: d, hours: 9)), 60);
    }
    expect(b.aprendiendo, isNull);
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

  test('sketch por hora: guarda las últimas 168 h', () {
    final b = LineasBase();
    for (var h = 0; h < 200; h++) {
      b.agregar(_m(_lunes.add(Duration(hours: h))), _s());
    }
    expect(b.historia('cpu')!.n, U.horasSketch);
    expect(b.historia('cpu')!.cuantil(0.5), closeTo(20, 0.4));
  });

  test('guardar → cargar conserva esperado y aprendiendo', () {
    final b = LineasBase();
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
  });
}
