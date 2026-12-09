// ignore_for_file: avoid_print
// Costo por tick del motor de inteligencia (tarea 1.18): 1800 ticks sintéticos (1 h a 2 s) con 40 apps, después de
// 25 h de calentamiento sin medir (para que la base termine de aprender y corran todos los detectores), por el mismo
// camino que en vivo (el motor arma la vista de apps que guarda el historial). Imprime p50 y p99 de `ultimoTick`.
//
// Medir en release: dart compile exe tool/medir_motor.dart -o build/medir_motor.exe && build/medir_motor.exe
// (con `dart run` mide JIT, más lento).
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/replay.dart';
import 'package:monitor_sistema/modelo.dart';

void main(List<String> args) {
  final apps = args.isNotEmpty ? int.parse(args.first) : 40;
  final inicio = DateTime(2026, 12, 7, 23); // domingo 23 h → lunes
  const calentar = Duration(hours: 25), medir = Duration(hours: 1);
  var ahora = inicio;
  final motor = MotorInteligente(reloj: () => ahora);
  final us = <int>[];
  var k = 0;
  final ticksCalentar = calentar.inSeconds ~/ 2;
  final sw = Stopwatch()..start();
  for (final mapa in diasSinteticos(inicio, calentar + medir, semilla: 11, apps: apps)) {
    final m = Muestra.desde(mapa);
    ahora = m.hora;
    motor.actualizar(m);
    if (k++ >= ticksCalentar) us.add(motor.ultimoTick.inMicroseconds);
  }
  us.sort();
  int p(double q) => us[((us.length - 1) * q).round()];
  print('apps por tick         $apps');
  print('base aprendida        ${motor.aprendiendo == null ? 'sí' : 'no ${motor.aprendiendo}'}');
  print('ticks medidos         ${us.length}');
  print('p50                   ${p(0.5)} µs');
  print('p99                   ${p(0.99)} µs');
  print('máximo                ${us.last} µs');
  print('total (con lectura)   ${sw.elapsed.inSeconds} s');
}
