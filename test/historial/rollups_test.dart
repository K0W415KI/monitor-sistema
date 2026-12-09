import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/rollups.dart';

void main() {
  test('Cubeta.fusionar da la misma media y varianza que agregar todo junto', () {
    final datos = [for (var i = 0; i < 50; i++) (i * 37 % 11) * 1.5 + i / 7];
    final todo = Cubeta(), a = Cubeta(), b = Cubeta();
    for (var i = 0; i < datos.length; i++) {
      todo.agregar(datos[i]);
      (i < 20 ? a : b).agregar(datos[i]);
    }
    a.fusionar(b);
    expect(a.n, todo.n);
    expect(a.media, closeTo(todo.media, 1e-9));
    expect(a.varianza, closeTo(todo.varianza, 1e-9));
    expect(a.min, todo.min);
    expect(a.max, todo.max);
    expect(a.ultimo, datos.last);
    expect(Cubeta.desdeLista(a.toList())!.varianza, closeTo(todo.varianza, 1e-9));
  });

  test('un valor no finito no cuenta', () {
    final c = Cubeta()
      ..agregar(double.nan)
      ..agregar(double.infinity)
      ..agregar(4);
    expect(c.n, 1);
    expect(c.media, 4);
  });

  test('1 min con 10 de 30 muestras queda incompleta; con 30, completa', () {
    final r = Rollup(const Duration(minutes: 1), esperadas: 30);
    final t0 = DateTime(2026, 12, 8, 10, 0);
    for (var i = 0; i < 10; i++) {
      r.agregar(t0.add(Duration(seconds: 2 * i)), {'cpu': 10});
    }
    for (var i = 0; i < 30; i++) {
      r.agregar(t0.add(Duration(minutes: 1, seconds: 2 * i)), {'cpu': 10});
    }
    final cs = r.cerrarHasta(t0.add(const Duration(minutes: 2)));
    expect(cs.length, 2);
    expect(cs[0].$2['cpu']!.incompleta, isTrue);
    expect(cs[1].$2['cpu']!.incompleta, isFalse);
  });

  test('un hueco no se rellena con ceros y la cubeta abierta no se cierra antes de tiempo', () {
    final r = Rollup(const Duration(minutes: 1));
    expect(r.esperadas, 30);
    final t0 = DateTime(2026, 12, 8, 10, 0);
    r.agregar(t0, {'cpu': 50, 'temp': null});
    r.agregar(t0.add(const Duration(minutes: 3)), {'cpu': 60});
    final cs = r.cerrarHasta(t0.add(const Duration(minutes: 3, seconds: 30)));
    expect(cs.length, 1);
    expect(cs.single.$1, t0);
    expect(cs.single.$2.containsKey('temp'), isFalse);
    expect(r.cerrarTodo().single.$1, t0.add(const Duration(minutes: 3)));
  });

  test('la cubeta de 1 h se alinea a la hora local', () {
    final r = Rollup(const Duration(hours: 1));
    final t = DateTime(2026, 12, 8, 10, 37);
    expect(DateTime.fromMillisecondsSinceEpoch(r.inicioDe(t)), DateTime(2026, 12, 8, 10));
  });
}
