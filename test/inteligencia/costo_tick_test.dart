import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/inteligencia/costo_tick.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';

import '../ayudas.dart';

void main() {
  test('CostosTick: p50, p99 y máximo de lo anotado desde la última toma; memoria acotada', () {
    final c = CostosTick(capacidad: 8);
    expect(c.tomar(), isNull);
    for (final us in [5, 1, 3, 2, 4]) {
      c.anotar(Duration(microseconds: us));
    }
    final r = c.tomar()!;
    expect((r.n, r.p50, r.p99, r.max), (5, 3, 5, 5));
    expect(c.tomar(), isNull, reason: 'la toma vacía el registro');
    // Más que la capacidad: quedan los últimos 8.
    for (var us = 1; us <= 20; us++) {
      c.anotar(Duration(microseconds: us));
    }
    final s = c.tomar()!;
    expect((s.n, s.p50, s.max), (8, 17, 20));
  });

  test('el motor anota el costo real de cada tick', () {
    final motor = MotorInteligente(reloj: () => DateTime(2026, 12, 9, 10));
    for (var i = 0; i < 3; i++) {
      motor.actualizar(muestra(cpu: 20, hora: DateTime(2026, 12, 9, 10).add(Duration(seconds: 2 * i))));
    }
    final r = motor.costos.tomar()!;
    expect(r.n, 3);
    expect(r.max, greaterThanOrEqualTo(motor.ultimoTick.inMicroseconds));
  });
}
