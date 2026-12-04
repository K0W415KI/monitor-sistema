// ignore_for_file: avoid_print
// Prueba del lector sin interfaz: tiempos y memoria de cada paso.
import 'dart:io';

import 'package:monitor_sistema/lector.dart';
import 'package:monitor_sistema/nativo.dart';

void paso(String n, Object? Function() f) {
  final sw = Stopwatch()..start();
  final r = f();
  final rss = ProcessInfo.currentRss ~/ (1 << 20);
  final txt = r is List ? 'n=${r.length}' : '$r'.substring(0, '$r'.length.clamp(0, 140));
  stdout.writeln('${n.padRight(16)} ${sw.elapsedMicroseconds.toString().padLeft(8)} µs  rss=${rss}MB  $txt');
}

void main() {
  paso('tiemposSistema', () => tiemposSistema().total);
  paso('memoria', () => memoria().total);
  paso('energia', () => energia().porcentaje);
  paso('espacio', () => espacio(r'C:\'));
  paso('nucleos', tiemposNucleos);
  paso('procesos', procesos);
  final l = Lector(r'C:\no-existe.exe');
  for (var i = 0; i < 4; i++) {
    paso('leer #$i', () => l.leer().keys.toList());
    sleep(const Duration(milliseconds: 500));
  }
  paso('hw', () => l.leer()['hw']);
}
