// ignore_for_file: avoid_print
// Costo por tick del motor de inteligencia (tarea 1.18): 1800 ticks sintéticos (1 h a 2 s) con 40 apps, después de
// 25 h de calentamiento sin medir (para que la base termine de aprender y corran todos los detectores), por el mismo
// camino que en vivo (el motor arma la vista de apps que guarda el historial). Imprime p50, p99 y máximo de
// `ultimoTick`.
//
// Con proyecciones: una carpeta de datos temporal con 30 días de historia horaria (uso del disco con escalones
// diarios, desgaste del SSD y batería) que lee la `FuenteProyecciones` real en otro isolate, y una app que pierde
// memoria (+2 MB/min con ruido) además de las que suben y bajan en ondas (algunas pasan el prefiltro de fugas a veces).
// La carpeta se borra al final.
//
// Medir en release: dart compile exe tool/medir_motor.dart -o build/medir_motor.exe && build/medir_motor.exe
// (con `dart run` mide JIT, más lento). Argumento opcional: apps por tick (40).
import 'dart:io';
import 'dart:math' as math;

import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/historial/rollups.dart';
import 'package:monitor_sistema/historial/segmentos.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/replay.dart';
import 'package:monitor_sistema/modelo.dart';

/// 30 días de cubetas horarias hasta [fin] en `<datos>/hora/AAAA-MM.seg`, con las columnas que usan las proyecciones.
void _historiaHoraria(Directory datos, DateTime fin) {
  final dir = Directory('${datos.path}${Platform.pathSeparator}hora')..createSync(recursive: true);
  final r = math.Random(5);
  const horas = 30 * 24;
  const escalas = {'usado:C': 0.01, 'totalGB:C': 0.01, 'usadoPct:0': 1.0, 'escritoTB:0': 0.01, 'batLlenaWh': 0.1};
  final escritores = <String, EscritorSegmento>{};
  var usado = 250.0;
  for (var h = horas; h >= 1; h--) {
    final ini = fin.subtract(Duration(hours: h));
    // Uso: crece de día (descargas, cachés) con un escalón de 3–8 GB cada tanto (una instalación) y baja algo de noche.
    final dia = ini.hour >= 9 && ini.hour < 19;
    usado += dia ? 0.08 + r.nextDouble() * 0.06 : -0.02;
    if (r.nextDouble() < 1 / 120) usado += 3 + r.nextDouble() * 5;
    Cubeta c(double v, double ruido) {
      final b = Cubeta();
      for (var k = 0; k < 60; k++) {
        b.agregar(v + (r.nextDouble() - 0.5) * ruido);
      }
      return b;
    }

    final cubetas = {
      'usado:C': c(usado, 0.05),
      'totalGB:C': c(512, 0),
      'usadoPct:0': c(3 + (horas - h) / horas, 0),
      'escritoTB:0': c(11.7 + 0.3 * (horas - h) / horas, 0),
      'batLlenaWh': c(47 - 0.2 * (horas - h) / horas, 0.1),
    };
    final mes = '${ini.year.toString().padLeft(4, '0')}-${ini.month.toString().padLeft(2, '0')}';
    final e = escritores[mes] ??= EscritorSegmento(File('${dir.path}${Platform.pathSeparator}$mes.seg'), nivel: Niveles.hora);
    e.agregar(TipoRegistro.rollup, codificarRollup(ini, const Duration(hours: 1), cubetas, escalas: escalas));
  }
  for (final e in escritores.values) {
    e.cerrar();
  }
}

Future<void> main(List<String> args) async {
  final apps = args.isNotEmpty ? int.parse(args.first) : 40;
  final inicio = DateTime(2026, 12, 7, 23); // domingo 23 h → lunes
  const calentar = Duration(hours: 25), medir = Duration(hours: 1);
  final datos = Directory.systemTemp.createTempSync('medir_motor_');
  try {
    _historiaHoraria(datos, inicio);
    var ahora = inicio;
    final motor = MotorInteligente(reloj: () => ahora, datos: datos, guardarEvaluacion: false);
    await motor.cargar();
    final us = <int>[];
    var k = 0;
    final ticksCalentar = calentar.inSeconds ~/ 2;
    final r = math.Random(9);
    var fuga = 300.0;
    final sw = Stopwatch()..start();
    for (final mapa in diasSinteticos(inicio, calentar + medir, semilla: 11, apps: apps)) {
      // La app 5 pierde memoria: +2 MB/min con ruido (la detecta el test de fugas cada 5 min).
      fuga += 2 / 30 + (r.nextDouble() - 0.5) * 0.2;
      final lista = mapa['apps']! as List<List<Object?>>;
      if (lista.length > 5) lista[5][4] = (fuga * 1024 * 1024).round();
      final m = Muestra.desde(mapa);
      ahora = m.hora;
      motor.actualizar(m);
      if (k++ >= ticksCalentar) us.add(motor.ultimoTick.inMicroseconds);
      // Lecturas horarias y autoevaluación en otro isolate (como en vivo): se esperan fuera de lo medido.
      await motor.esperarAnalisis();
    }
    us.sort();
    int p(double q) => us[((us.length - 1) * q).round()];
    print('apps por tick         $apps');
    print('base aprendida        ${motor.aprendiendo == null ? 'sí' : 'no ${motor.aprendiendo}'}');
    print('proyecciones          ${[for (final x in motor.proyecciones) x.id].join(', ')}');
    print('ticks medidos         ${us.length}');
    print('p50                   ${p(0.5)} µs');
    print('p99                   ${p(0.99)} µs');
    print('máximo                ${us.last} µs');
    print('total (con lectura)   ${sw.elapsed.inSeconds} s');
  } finally {
    datos.deleteSync(recursive: true);
  }
}
