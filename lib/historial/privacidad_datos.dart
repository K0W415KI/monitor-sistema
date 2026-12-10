// Privacidad del historial (investigación 10 §7): exportar a CSV y borrar todo. Sólo lo que ya está guardado: nombres de
// programas y métricas (nunca líneas de comando ni títulos de ventana). Sólo dart:io: lo usa el lector (y los scripts de
// tool/), sin Flutter; el control de Ajustes está en exportar.dart.
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../inteligencia/autoevaluacion.dart' show archivoEvaluacion;
import '../inteligencia/motor.dart' show archivoEstadoMotor, archivoLineasBase;
import '../registro_local.dart' show archivosRegistro;
import 'almacen.dart' show decodificarDiccionario, decodificarRollup;
import 'codec.dart';
import 'rollups.dart';
import 'segmentos.dart';

/// Encabezado del CSV (separador `;`, como el resto de la app en español).
const encabezadoCsv = 'nivel;inicio;columna;n;media;min;max;ultimo';

String _dos(int n) => n.toString().padLeft(2, '0');
String _numero(double v) => v.isFinite ? v.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '') : '';
String _limpio(String s) {
  final t = s.replaceAll(RegExp(r'[;\r\n"]'), ' ').trim();
  // Una celda de texto que empieza con = + - @ o tabulación la tomaría una planilla como fórmula: se antepone '.
  final peligrosa = (t.isNotEmpty && '=+-@\t'.contains(t[0])) || s.startsWith('\r');
  return peligrosa ? "'$t" : t;
}

/// `monitor-historial-AAAAMMDD-HHMM.csv`.
String nombreExportacion(DateTime t) =>
    'monitor-historial-${t.year.toString().padLeft(4, '0')}${_dos(t.month)}${_dos(t.day)}-${_dos(t.hour)}${_dos(t.minute)}.csv';

/// Registros de un segmento; si el archivo desapareció o no se puede leer (la retención lo borró), ninguno.
/// Un error que no sea «no existe» (permisos, archivo bloqueado) hace fallar la exportación.
List<(int, Uint8List)> _leer(File f, void Function(String segmento)? alLeer) {
  try {
    alLeer?.call(f.path);
    return leerSegmento(f).toList();
  } on PathNotFoundException {
    return const [];
  }
}

List<File> _segs(Directory d) {
  try {
    return [for (final f in d.listSync().whereType<File>()) if (f.path.endsWith('.seg')) f]..sort((a, b) => a.path.compareTo(b.path));
  } on PathNotFoundException {
    return const []; // la carpeta no está (o desapareció durante la exportación); un error de permisos sí se informa
  }
}

/// Escribe en [destino] el CSV con las cubetas de 1 min y de 1 h (`nivel;inicio;columna;n;media;min;max;ultimo`) y, al
/// final, una fila por app con su nombre visible (`app`: CPU % de lo que sigue en el historial crudo). Corre en otro
/// isolate: no bloquea la interfaz. Lanza si no se puede escribir.
///
/// [alEscribir] (sólo pruebas; función de nivel superior) se llama con la carpeta de datos y el temporal ya abierto, para simular un fallo.
/// [alLeer] (sólo pruebas; ídem) se llama con la ruta de cada segmento, ya listado y justo antes de leerlo.
Future<File> exportarCsv(Directory datos, Directory destino,
    {DateTime? ahora, void Function(String datos)? alEscribir, void Function(String segmento)? alLeer}) {
  final dd = datos.path, dest = destino.path, t = ahora ?? DateTime.now();
  return Isolate.run(() => _exportar(dd, dest, t, alEscribir, alLeer));
}

File _exportar(String datos, String destino, DateTime ahora, void Function(String datos)? alEscribir, void Function(String segmento)? alLeer) {
  final sep = Platform.pathSeparator;
  Directory(destino).createSync(recursive: true);
  final base = nombreExportacion(ahora).replaceFirst(RegExp(r'\.csv$'), '');
  var salida = File('$destino$sep$base.csv');
  for (var i = 2; salida.existsSync(); i++) {
    salida = File('$destino$sep$base-$i.csv');
  }
  final tmp = File('${salida.path}.tmp');
  final o = tmp.openSync(mode: FileMode.write);
  var bien = false, cerrado = false;
  try {
    alEscribir?.call(datos);
    final b = StringBuffer('$encabezadoCsv\r\n');
    void vaciar() {
      o.writeStringSync(b.toString());
      b.clear();
    }

    String iso(DateTime t) => t.toIso8601String();
    for (final (nivel, nombre) in [('1min', 'minuto'), ('1h', 'hora')]) {
      for (final f in _segs(Directory('$datos$sep$nombre'))) {
        for (final (tipo, pl) in _leer(f, alLeer)) {
          if (tipo != TipoRegistro.rollup) continue;
          final DateTime inicio;
          final Map<String, Cubeta> cubetas;
          try {
            (inicio, _, cubetas) = decodificarRollup(pl);
          } on FormatException {
            continue;
          } on RangeError {
            continue;
          }
          for (final MapEntry(key: col, value: c) in cubetas.entries) {
            if (c.n == 0) continue;
            b.write('$nivel;${iso(inicio)};${_limpio(col)};${c.n};${_numero(c.media)};${_numero(c.min)};${_numero(c.max)};${_numero(c.ultimo)}\r\n');
          }
          if (b.length > 1 << 16) vaciar();
        }
      }
    }
    // Apps por nombre visible (el diccionario guarda imagen y huella de ruta; aquí sólo sale el nombre).
    final apps = <String, Cubeta>{};
    final primera = <String, int>{};
    for (final f in _segs(Directory('$datos${sep}crudo'))) {
      final nombres = <int, String>{};
      for (final (tipo, pl) in _leer(f, alLeer)) {
        try {
          if (tipo == TipoRegistro.diccionario) {
            final (id, _, nombre, _) = decodificarDiccionario(pl);
            nombres[id] = nombre;
          } else if (tipo == TipoRegistro.crudo) {
            final bl = decodificarBloque(pl);
            for (var k = 0; k < bl.apps.length; k++) {
              for (final fila in bl.apps[k]) {
                final cpu = fila[1].toDouble();
                final nom = nombres[fila[0].toInt()];
                if (nom == null || cpu < 0) continue; // instantánea (-1) y «terminada»
                apps.putIfAbsent(nom, Cubeta.new).agregar(cpu);
                primera.putIfAbsent(nom, () => bl.tiemposMs[k]);
              }
            }
          }
        } on FormatException {
          continue;
        } on RangeError {
          continue;
        }
      }
    }
    final orden = apps.keys.toList()..sort();
    for (final n in orden) {
      final c = apps[n]!;
      b.write('app;${iso(DateTime.fromMillisecondsSinceEpoch(primera[n]!))};${_limpio(n)};${c.n};${_numero(c.media)};${_numero(c.min)};${_numero(c.max)};${_numero(c.ultimo)}\r\n');
    }
    vaciar();
    o.flushSync();
    cerrado = true; // si el cierre falla, no se intenta de nuevo (queda el error original)
    o.closeSync();
    tmp.renameSync(salida.path);
    bien = true;
  } finally {
    if (!cerrado) o.closeSync();
    if (!bien) {
      try {
        tmp.deleteSync();
      } on FileSystemException {
        // queda el .tmp; no hay más que hacer
      }
    }
  }
  return salida;
}

/// Borra `crudo/`, `minuto/`, `hora/`, las líneas base, el estado del motor, la evaluación y el registro de errores. Quien llama se encarga de que
/// nadie tenga abierto lo que se borra (el lector cierra su escritor antes). Sigue con el resto si algo falla y lanza al
/// final con lo que no pudo borrar.
///
/// Un archivo ocupado (el antivirus o el indexador lo tienen abierto un instante) se reintenta dos veces, con
/// [reintentoBorrado] de por medio. [borrar] sólo se reemplaza en pruebas.
Future<void> borrarHistorial(Directory datos, {Future<void> Function(FileSystemEntity e)? borrar}) async {
  final sep = Platform.pathSeparator;
  final fallos = <String>[];
  final quitar = borrar ?? (FileSystemEntity e) => e.delete(recursive: true);
  Future<void> intentar(FileSystemEntity e, String que) async {
    for (var vez = 0;; vez++) {
      try {
        await quitar(e);
        return;
      } on PathNotFoundException {
        return; // ya no estaba
      } on FileSystemException catch (x) {
        if (vez < 2) {
          await Future<void>.delayed(reintentoBorrado);
          continue;
        }
        fallos.add('$que: ${x.osError?.message ?? x.message}');
        return;
      }
    }
  }

  for (final d in const ['crudo', 'minuto', 'hora']) {
    final dir = Directory('${datos.path}$sep$d');
    if (await dir.exists()) await intentar(dir, d);
  }
  for (final n in [archivoLineasBase, archivoEstadoMotor, archivoEvaluacion, ...archivosRegistro]) {
    for (final sufijo in const ['', '.tmp']) {
      final f = File('${datos.path}$sep$n$sufijo');
      if (await f.exists()) await intentar(f, n);
    }
  }
  if (fallos.isNotEmpty) throw FileSystemException('No se pudo borrar todo el historial: ${fallos.join('; ')}', datos.path);
}

/// Espera entre los reintentos de [borrarHistorial] ante un archivo ocupado.
const reintentoBorrado = Duration(milliseconds: 200);
