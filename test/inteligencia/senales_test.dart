import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/inteligencia/estadistica.dart';
import 'package:monitor_sistema/inteligencia/senales.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/modelo.dart';

import '../ayudas.dart';

DateTime _hora = DateTime(2026, 12, 8, 9);

Muestra _m({
  double cpu = 20,
  double? hard,
  double? soft,
  double? cola,
  int comprimida = 0,
  List<Map<String, Object?>>? discos,
  List<List<Object?>> apps = const [],
  List<double>? logicos,
  bool mismaHora = false,
  bool sinTotales = false,
  Duration paso = const Duration(seconds: 2),
}) {
  if (!mismaHora) _hora = _hora.add(paso);
  final m = mapaMuestra(cpu: cpu, discos: discos, hora: _hora);
  (m['sen'] as Map)
    ..['hardRate'] = hard
    ..['softRate'] = soft
    ..['cola'] = cola;
  m['memx'] = {'comprimida': comprimida};
  m['apps'] = apps;
  if (logicos != null) m['logicos'] = logicos;
  if (sinTotales) {
    m['ram'] = [0, 0];
    m['com'] = [0, 0];
  }
  return Muestra.desde(m);
}

List<Object?> _app(String clave, {double cpuSeg = 0, double duros = 0, double blandos = 0, int ws = 1000}) =>
    [clave, clave, null, 1, ws, ws, 0.0, duros, blandos, 0.0, cpuSeg, false];

void main() {
  setUp(() => _hora = DateTime(2026, 12, 8, 9));

  test('theilSen recupera y = 2x + 1 con 20 % de atípicos', () {
    final x = [for (var i = 0; i < 20; i++) i.toDouble()];
    final y = [for (var i = 0; i < 20; i++) (i % 5 == 0) ? 500.0 - i : 2.0 * i + 1];
    final r = theilSen(x, y);
    expect(r.pendiente, closeTo(2, 0.01));
    expect(r.ordenada, closeTo(1, 0.01));
  });

  test('mediana y percentil', () {
    expect(mediana([3, 1, 2]), 2);
    expect(mediana([4, 1, 2, 3]), 2.5);
    expect(percentil([for (var i = 0; i <= 10; i++) i.toDouble()], 0.9), closeTo(9, 1e-9));
    expect(mediana([]), 0);
  });

  test('memStall: tope en 1 y proporcional en el resto', () {
    final a = CalculadorSenales(nucleos: 12).calcular(_m(hard: 800, discos: [discoMap(latenciaMs: 2)]));
    expect(a.memStall, 1);
    final b = CalculadorSenales(nucleos: 12).calcular(_m(hard: 100, discos: [discoMap(latenciaMs: 0.1)]));
    expect(b.memStall, closeTo(0.01, 1e-9));
  });

  test('sin latencia usa la del bus (NVMe 0,1 ms)', () {
    final s = CalculadorSenales(nucleos: 4).calcular(_m(hard: 100, discos: [discoMap(bus: 'nvme')]));
    expect(s.memStall, closeTo(0.01, 1e-9));
    final u = CalculadorSenales(nucleos: 4).calcular(_m(hard: 10, discos: [discoMap(bus: 'usb')]));
    expect(u.memStall, closeTo(0.08, 1e-9));
  });

  test('razones de commit y memoria disponible, tasas y presión', () {
    final s = CalculadorSenales(nucleos: 4).calcular(_m(hard: 5, soft: 40));
    expect(s.commitRatio, closeTo(8 / 24, 1e-9));
    expect(s.availRatio, closeTo(0.6, 1e-9));
    expect(s.hardRate, 5);
    expect(s.softRate, 40);
    expect(s.presion, Presion.normal);
  });

  test('compGrowth: pendiente de la comprimida en bytes/s', () {
    final c = CalculadorSenales(nucleos: 4);
    late Senales s;
    for (var i = 0; i < 10; i++) {
      s = c.calcular(_m(comprimida: 1000000 + i * 2 * 5000)); // 5000 B/s con 2 s entre muestras
    }
    expect(s.compGrowth, closeTo(5000, 1));
  });

  test('saturación de CPU: cola 30 con 12 núcleos y CPU 95 % sostenida', () {
    final c = CalculadorSenales(nucleos: 12);
    late Senales s;
    for (var i = 0; i < 15; i++) {
      s = c.calcular(_m(cpu: 95, cola: 30));
    }
    expect(s.colaPorCpu, 2.5);
    expect(s.cpuP90, closeTo(95, 1e-9));
    expect(s.saturacionCpu, isTrue);
  });

  test('sin saturación con cola 30 y CPU 40 %', () {
    final c = CalculadorSenales(nucleos: 12);
    late Senales s;
    for (var i = 0; i < 15; i++) {
      s = c.calcular(_m(cpu: 40, cola: 30));
    }
    expect(s.saturacionCpu, isFalse);
  });

  test('nucleosSaturados: mediana de la ventana', () {
    final c = CalculadorSenales(nucleos: 4);
    late Senales s;
    for (var i = 0; i < 5; i++) {
      s = c.calcular(_m(cpu: 25, logicos: [100, 0, 0, 0]));
    }
    expect(s.nucleosSaturados, 1);
  });

  test('R_i > 1: 50 ms de CPU y 500 fallos duros en 2 s con S = 2 ms', () {
    final s = CalculadorSenales(nucleos: 4).calcular(_m(
      discos: [discoMap(latenciaMs: 2)],
      apps: [_app('a.exe|C:/a', cpuSeg: 0.05, duros: 250), _app('b.exe|C:/b', cpuSeg: 1.5, duros: 1)],
    ));
    expect(s.rPorApp['a.exe|C:/a']!, closeTo(20, 1e-6)); // L = 0,05 / 500 = 0,1 ms; R = 2 / 0,1
    expect(s.rPorApp['b.exe|C:/b']!, lessThan(1));
  });

  test('R_i sólo para apps con fallos duros', () {
    final s = CalculadorSenales(nucleos: 4).calcular(_m(apps: [_app('x', cpuSeg: 1)]));
    expect(s.rPorApp, isEmpty);
  });

  test('churn: working set en baja con fallos blandos sobre su mediana', () {
    final c = CalculadorSenales(nucleos: 4);
    late Senales s;
    for (var i = 0; i < 6; i++) {
      s = c.calcular(_m(apps: [
        _app('r', ws: 1000 - i * 100, blandos: i == 5 ? 900 : 100), // recortada y reintegrada
        _app('e', ws: 1000, blandos: i == 5 ? 900 : 100), // estable
        _app('b', ws: 1000 - i * 100, blandos: 100), // baja sin fallos extra
      ]));
    }
    expect(s.churn, {'r'});
  });

  test('R_i acotado: fallos duros sin CPU da U.rMax finito', () {
    final s = CalculadorSenales(nucleos: 4).calcular(_m(discos: [discoMap(latenciaMs: 2)], apps: [_app('z', cpuSeg: 0, duros: 100)]));
    expect(s.rPorApp['z'], U.rMax);
    expect(s.rPorApp['z']!.isFinite, isTrue);
  });

  test('R_i nunca supera U.rMax aunque la CPU sea mínima', () {
    final s = CalculadorSenales(nucleos: 4).calcular(_m(discos: [discoMap(latenciaMs: 50)], apps: [_app('z', cpuSeg: 1e-9, duros: 100)]));
    expect(s.rPorApp['z'], U.rMax);
  });

  test('la ventana descarta lo anterior a 15 muestras', () {
    final c = CalculadorSenales(nucleos: 1);
    for (var i = 0; i < 5; i++) {
      c.calcular(_m(cola: 100, cpu: 99));
    }
    late Senales s;
    for (var i = 0; i < U.ventanaSenales; i++) {
      s = c.calcular(_m(cola: 0, cpu: 10));
    }
    expect(s.colaPorCpu, 0);
    expect(s.cpuP90, closeTo(10, 1e-9));
    expect(s.saturacionCpu, isFalse);
  });

  test('totales en cero dan null (sin dato)', () {
    final s = CalculadorSenales(nucleos: 4).calcular(_m(sinTotales: true));
    expect(s.commitRatio, isNull);
    expect(s.availRatio, isNull);
  });

  test('bus sata sin latencia usa 0,5 ms', () {
    final s = CalculadorSenales(nucleos: 4).calcular(_m(hard: 100, discos: [discoMap(bus: 'sata')]));
    expect(s.memStall, closeTo(0.05, 1e-9));
  });

  test('latenciaMs == 0 se trata como ausente', () {
    final s = CalculadorSenales(nucleos: 4).calcular(_m(hard: 100, discos: [discoMap(bus: 'nvme', latenciaMs: 0)]));
    expect(s.memStall, closeTo(0.01, 1e-9));
  });

  test('marcas de tiempo repetidas no rompen R_i ni compGrowth', () {
    final c = CalculadorSenales(nucleos: 4);
    c.calcular(_m(comprimida: 1000, discos: [discoMap(latenciaMs: 2)], apps: [_app('a', cpuSeg: 0.05, duros: 250)]));
    final s = c.calcular(_m(mismaHora: true, comprimida: 2000, discos: [discoMap(latenciaMs: 2)], apps: [_app('a', cpuSeg: 0.05, duros: 250)]));
    expect(s.rPorApp['a']!.isFinite, isTrue);
    expect(s.compGrowth.isFinite, isTrue);
  });

  test('cola ausente en toda la ventana: colaPorCpu 0 y sin saturación', () {
    final c = CalculadorSenales(nucleos: 4);
    late Senales s;
    for (var i = 0; i < 5; i++) {
      s = c.calcular(_m(cpu: 99));
    }
    expect(s.colaPorCpu, 0);
    expect(s.saturacionCpu, isFalse);
  });

  test('una muestra duplicada (dt 0) no cambia R_i', () {
    List<List<Object?>> apps() => [_app('a', cpuSeg: 0.05, duros: 250)];
    final d = [discoMap(latenciaMs: 2)];
    final c1 = CalculadorSenales(nucleos: 4);
    final r1 = c1.calcular(_m(discos: d, apps: apps())).rPorApp['a']!;
    final c2 = CalculadorSenales(nucleos: 4);
    c2.calcular(_m(discos: d, apps: apps()));
    final r2 = c2.calcular(_m(mismaHora: true, discos: d, apps: [_app('a', cpuSeg: 0.5, duros: 10)])).rPorApp['a']!;
    expect(r2, r1);
  });

  test('S = 0: sin espera, R = 0 aun sin CPU; S > 0 sin CPU da rMax', () {
    final m = _m(apps: [_app('z', cpuSeg: 0, duros: 10)]);
    expect(CalculadorSenales.rPorAppDe([m], 0)['z'], 0);
    expect(CalculadorSenales.rPorAppDe([m], 0.002)['z'], U.rMax);
  });

  test('entradas NaN no se propagan', () {
    final m = mapaMuestra(hora: _hora = _hora.add(const Duration(seconds: 2)));
    (m['sen'] as Map)
      ..['hardRate'] = double.nan
      ..['softRate'] = double.nan
      ..['cola'] = double.nan;
    m['apps'] = [_app('n', cpuSeg: double.nan, duros: 10), _app('ok', cpuSeg: 0.05, duros: 250)];
    m['discos'] = [discoMap(latenciaMs: double.nan)];
    final s = CalculadorSenales(nucleos: 4).calcular(Muestra.desde(m));
    expect(s.hardRate, 0);
    expect(s.softRate, 0);
    expect(s.memStall, 0);
    expect(s.colaPorCpu, 0);
    expect(s.rPorApp.containsKey('n'), isFalse);
    expect(s.rPorApp['ok']!.isFinite, isTrue);
    expect(s.compGrowth.isNaN, isFalse);
  });

  test('un hueco largo topa dt en 3600 s', () {
    final d = [discoMap(latenciaMs: 2)];
    final c = CalculadorSenales(nucleos: 4);
    c.calcular(_m(discos: d));
    final s = c.calcular(_m(discos: d, paso: const Duration(days: 2), apps: [_app('a', cpuSeg: 1, duros: 1)]));
    // duros = 1 * 3600 (tope), cpu = 1: L = 1/3600; R = 0,002 * 3600 = 7,2
    expect(s.rPorApp['a'], closeTo(7.2, 1e-9));
  });

  test('cpu infinita se filtra antes del percentil', () {
    final c = CalculadorSenales(nucleos: 4);
    late Senales s;
    for (var i = 0; i < 5; i++) {
      s = c.calcular(_m(cpu: i == 2 ? double.infinity : 30));
    }
    expect(s.cpuP90, closeTo(30, 1e-9));
  });

  test('fallos blandos infinitos no entran en churn', () {
    final c = CalculadorSenales(nucleos: 4);
    late Senales s;
    for (var i = 0; i < 6; i++) {
      s = c.calcular(_m(apps: [_app('r', ws: 1000 - i * 100, blandos: i == 5 ? double.infinity : 100)]));
    }
    expect(s.churn, isEmpty);
    expect(s.compGrowth.isFinite, isTrue);
  });

  test('rPorAppDe con S no finito se trata como 0', () {
    final m = _m(apps: [_app('z', cpuSeg: 0.05, duros: 250)]);
    expect(CalculadorSenales.rPorAppDe([m], double.nan)['z'], 0);
    expect(CalculadorSenales.rPorAppDe([m], double.infinity)['z'], 0);
  });
}
