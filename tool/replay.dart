// ignore_for_file: avoid_print
// Replay determinista del historial por el motor de inteligencia (tarea 1.17), para calibrar los umbrales.
//
// Uso:
//   dart run tool/replay.dart --datos <carpeta> [--desde AAAA-MM-DDTHH:MM] [--hasta …] [--inyectar escalon:cpu:+50:120s@3600s …]
//   dart run tool/replay.dart --sintetico 3 [--semilla 7] --calibracion
//
// --datos: una carpeta de historial (sólo se lee). --sintetico N: graba N días sintéticos en una carpeta temporal (se
// borra al final) y los reprocesa. --calibracion: 5 escalones de CPU de +50 puntos y 2 min, 3 rampas de commit de
// +2 puntos por minuto durante 15 min y 5 picos de CPU al 100 % de 10 s, repartidos desde --evaluar-desde (por
// omisión, 25 h: la base ya aprendió) hasta el final. Las inyecciones cuentan desde la primera muestra.
//
// Escribe la tabla de métricas (sin tiempos de reloj: dos corridas dan la misma salida).
import 'dart:io';

import 'package:monitor_sistema/inteligencia/replay.dart';
import 'package:monitor_sistema/modelo.dart';

Never _uso(String msg) {
  stderr.writeln(msg);
  stderr.writeln('uso: dart run tool/replay.dart (--datos <carpeta> | --sintetico <días>) [--semilla N] [--calibracion] [--detalle] '
      '[--inyectar tipo:columna:valor:duración@inicio]… [--desde fecha] [--hasta fecha] [--evaluar-desde duración]');
  exit(64);
}

Duration _dur(String s) {
  final m = RegExp(r'^(\d+)(s|m|h)$').firstMatch(s);
  if (m == null) _uso('duración inválida: $s');
  final x = int.parse(m[1]!);
  return switch (m[2]) { 'h' => Duration(hours: x), 'm' => Duration(minutes: x), _ => Duration(seconds: x) };
}

/// Inyecciones de calibración repartidas en [desde, fin): alternan escalón, pico y rampa.
List<Inyeccion> calibracion(Duration desde, Duration fin) {
  final tipos = [
    for (var i = 0; i < 5; i++) 'escalon',
    for (var i = 0; i < 5; i++) 'pico',
    for (var i = 0; i < 3; i++) 'rampa',
  ];
  // Orden fijo intercalado: e p r e p e p r e p e p r
  const orden = [0, 5, 10, 1, 6, 2, 7, 11, 3, 8, 4, 9, 12];
  final paso = (fin - desde - const Duration(minutes: 30)) ~/ orden.length;
  return [
    for (var k = 0; k < orden.length; k++)
      switch (tipos[orden[k]]) {
        'escalon' => Escalon('cpu', 50, desde + paso * k + const Duration(minutes: 20), const Duration(minutes: 2)),
        'pico' => Pico('cpu', 100, desde + paso * k + const Duration(minutes: 20), const Duration(seconds: 10)),
        _ => Rampa('commit', 2, desde + paso * k + const Duration(minutes: 20), const Duration(minutes: 20)),
      }
  ];
}

int _bytes(Directory d) => d.existsSync() ? d.listSync(recursive: true).whereType<File>().fold(0, (s, f) => s + f.lengthSync()) : 0;

Future<void> main(List<String> args) async {
  String? datos;
  int? dias;
  var semilla = 7;
  var calibrar = false, detalle = false;
  DateTime? desde, hasta;
  Duration? evaluarDesde;
  final inyecciones = <Inyeccion>[];
  for (var i = 0; i < args.length; i++) {
    String sig() => i + 1 < args.length ? args[++i] : _uso('falta el valor de ${args[i]}');
    switch (args[i]) {
      case '--datos':
        datos = sig();
      case '--sintetico':
        dias = int.tryParse(sig()) ?? _uso('días inválidos');
      case '--semilla':
        semilla = int.tryParse(sig()) ?? _uso('semilla inválida');
      case '--calibracion':
        calibrar = true;
      case '--detalle':
        detalle = true;
      case '--inyectar':
        try {
          inyecciones.add(parsearInyeccion(sig()));
        } on FormatException catch (e) {
          _uso('inyección inválida: ${e.message} (${e.source})');
        }
      case '--desde':
        desde = DateTime.tryParse(sig()) ?? _uso('fecha inválida');
      case '--hasta':
        hasta = DateTime.tryParse(sig()) ?? _uso('fecha inválida');
      case '--evaluar-desde':
        evaluarDesde = _dur(sig());
      default:
        _uso('argumento desconocido: ${args[i]}');
    }
  }
  if ((datos == null) == (dias == null)) _uso('hace falta --datos o --sintetico (uno solo)');

  Directory carpeta;
  Directory? temporal;
  var bytesCrudoPorMin = 0.0, bytesTotalPorMin = 0.0;
  if (dias != null) {
    temporal = carpeta = Directory.systemTemp.createTempSync('monitor_replay_');
    final inicio = DateTime(2026, 12, 7); // lunes
    grabar(carpeta, diasSinteticos(inicio, Duration(days: dias), semilla: semilla));
    final minutos = dias * 24 * 60;
    bytesCrudoPorMin = _bytes(Directory('${carpeta.path}${Platform.pathSeparator}crudo')) / minutos;
    bytesTotalPorMin = _bytes(carpeta) / minutos;
  } else {
    carpeta = Directory(datos!);
    if (!carpeta.existsSync()) _uso('no existe la carpeta $datos');
  }

  try {
    final muestras = muestrasDesde(carpeta, desde: desde, hasta: hasta);
    // Primera y última hora (una pasada liviana) para repartir las inyecciones y medir lo evaluado.
    DateTime? t0, t1;
    var n = 0;
    for (final Muestra m in muestras) {
      t0 ??= m.hora;
      t1 = m.hora;
      n++;
    }
    if (t0 == null || t1 == null) _uso('no hay muestras en ${carpeta.path}');
    final total = t1.difference(t0);
    final evalDesde = evaluarDesde ?? (dias != null ? const Duration(hours: 25) : Duration.zero);
    if (calibrar) inyecciones.addAll(calibracion(evalDesde, total));
    final soloDetector = <TickReplay>[];
    final ticks = await reproducir(muestras, datos: carpeta, inyecciones: inyecciones, inicio: t0, detector: soloDetector);
    final evaluado = total - evalDesde;
    final eventos = eventosDe(inyecciones);
    final relativos = [for (final (ini, dur, tipo) in eventos) (ini - evalDesde, dur, tipo)];
    final m = evaluarDeteccion(ticks, relativos, evaluado, inicio: t0.add(evalDesde));
    final md = evaluarDeteccion(soloDetector, relativos, evaluado, inicio: t0.add(evalDesde));
    String porTipo(MetricasEvento x) => [
          for (final tipo in {for (final e in eventos) e.$3})
            '${tipo.name} ${[for (var j = 0; j < eventos.length; j++) if (eventos[j].$3 == tipo && x.demoras[j] != null) j].length}'
                '/${eventos.where((e) => e.$3 == tipo).length}'
        ].join(', ');

    print('muestras             $n');
    print('horas grabadas       ${(total.inMinutes / 60).toStringAsFixed(1)}');
    print('horas evaluadas      ${(evaluado.inMinutes / 60).toStringAsFixed(1)}');
    print('inyecciones          ${inyecciones.length} (eventos a detectar: ${eventos.length})');
    print('verdaderos           ${m.verdaderos}');
    print('falsos               ${m.falsos}');
    print('perdidos             ${m.perdidos}');
    print('precision            ${m.precision.toStringAsFixed(2)}');
    print('recall               ${m.recall.toStringAsFixed(2)} (${porTipo(m)}; todas las fuentes)');
    print('recall solo detector ${md.recall.toStringAsFixed(2)} (${porTipo(md)}; sin reglas de piso ni proyecciones)');
    print('demora mediana       ${m.demoraMediana.inSeconds} s');
    print('falsas por dia       ${m.falsasPorDia.toStringAsFixed(2)}');
    final ids = m.falsasPorId.keys.toList()..sort();
    print('falsas por id        ${ids.isEmpty ? '-' : [for (final k in ids) '$k ${m.falsasPorId[k]}'].join(', ')}');
    if (detalle) {
      String hm(Duration d) => '${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
      for (var j = 0; j < eventos.length; j++) {
        final (ini, dur, tipo) = eventos[j];
        final d = m.demoras[j];
        print('evento  ${hm(ini)} ${tipo.name} ${dur.inSeconds} s: ${d == null ? 'perdido' : 'demora ${d.inSeconds} s'}');
      }
      for (final (id, a, b, v) in m.episodios) {
        print('episodio ${hm(a + evalDesde)}-${hm(b + evalDesde)} $id ${v ? 'verdadero' : 'falso'}');
      }
    }
    if (dias != null) {
      print('crudo bytes/min      ${bytesCrudoPorMin.round()}');
      print('historial bytes/min  ${bytesTotalPorMin.round()} (crudo + minuto + hora)');
    }
  } finally {
    temporal?.deleteSync(recursive: true);
  }
}
