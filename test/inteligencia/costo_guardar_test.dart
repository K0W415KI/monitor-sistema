import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/inteligencia/lineas_base.dart';
import 'package:monitor_sistema/inteligencia/senales.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/modelo.dart';

import '../ayudas.dart';

void main() {
  // `MotorInteligente.guardar` serializa las líneas base en el isolate de la interfaz (al salir y cada hora): con el
  // estado más grande posible (7 días de sketches y 30 apps con base) tiene que costar poco (medido: ~16–36 ms en JIT).
  test('serializar 7 días de líneas base con 30 apps cuesta menos de 150 ms', () {
    final t0 = DateTime(2026, 12, 10, 10);
    final lb = LineasBase(reloj: () => t0);
    final calc = CalculadorSenales(nucleos: 8);
    final r = math.Random(7);
    for (var t = t0.subtract(Duration(hours: U.horasSketch)); t.isBefore(t0); t = t.add(const Duration(minutes: 1))) {
      final m = mapaMuestra(cpu: 20 + r.nextDouble() * 60, hora: t, temp: 40 + r.nextDouble() * 40, potencia: 5 + r.nextDouble() * 50);
      m['ctx'] = {'activo': true, 'pantallaCompleta': false};
      m['apps'] = [
        for (var i = 0; i < 40; i++)
          ['a$i', 'a$i', null, 1, (100 + r.nextInt(2000)) << 20, 100 << 20, r.nextDouble() * 30, 0.0, 0.0, 0.0, 0.0, false]
      ];
      final mu = Muestra.desde(m);
      lb.agregar(mu, calc.calcular(mu));
    }
    expect(lb.apps.length, U.appsConBase);
    var mejor = 1 << 30;
    for (var i = 0; i < 3; i++) {
      final sw = Stopwatch()..start();
      lb.guardar();
      mejor = math.min(mejor, sw.elapsedMilliseconds);
    }
    expect(mejor, lessThan(150));
  }, timeout: const Timeout(Duration(minutes: 2)));
}
