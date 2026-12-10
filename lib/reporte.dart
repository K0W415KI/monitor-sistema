// «Crear reporte»: un .zip en Descargas con el registro de errores y un resumen del equipo. No envía nada. Los nombres
// de programas van sólo si se piden; usuario, equipo y rutas personales se tapan siempre.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'acciones/modelo.dart';
import 'bitacora.dart';
import 'registro_local.dart';
import 'sensores/pawnio.dart';
import 'zip.dart';

/// Lo que se sabe del equipo y de la app al pedir el reporte.
class DatosReporte {
  const DatosReporte({
    required this.version,
    required this.windows,
    required this.equipo,
    required this.ahora,
    required this.inicio,
    this.memoria,
    this.rssMB,
    this.escala,
    this.aprendiendo,
    this.muestra,
    this.pawnio,
    this.incidentes = const [],
    this.acciones = const [],
  });

  final String version, windows, equipo;
  final DateTime ahora, inicio;
  final int? rssMB;

  /// Módulos de memoria instalados.
  final String? memoria;
  final double? escala;
  final (int, int)? aprendiendo;

  /// La última muestra tal como la mandó el lector. Sólo se usan los campos que nombra [textoReporte].
  final Map<String, Object?>? muestra;
  final ({bool instalado, String? version, bool instalador, bool modulos, bool habilitado, int? codigo})? pawnio;
  final List<EntradaBitacora> incidentes;
  final List<ConteoAccion> acciones;
}

String textoReporte(DatosReporte d, {required bool nombres}) {
  final b = StringBuffer();
  void titulo(String s) => b.write('\r\n$s\r\n${'-' * s.length}\r\n');
  void fila(String k, Object? v) => b.write('$k: ${v ?? 'sin dato'}\r\n');
  String si(bool v) => v ? 'sí' : 'no';
  String? num1(Object? v, [String unidad = '']) => v is num && v.isFinite ? '${v.toStringAsFixed(1)}$unidad' : null;
  Map<String, Object?> mapa(Object? x) => x is Map ? x.cast<String, Object?>() : const {};
  List<Object?> lista(Object? x) => x is List ? x : const [];

  b.write('Reporte de Monitor del sistema\r\n');
  fila('Creado', d.ahora.toIso8601String());
  fila('Versión', d.version);
  fila('Windows', d.windows);
  fila('Equipo', d.equipo);
  fila('Módulos de memoria', d.memoria);
  fila('App abierta desde', d.inicio.toIso8601String());
  fila('Memoria de la app', d.rssMB == null ? null : '${d.rssMB} MB');
  fila('Escala de pantalla', d.escala == null ? null : '${(d.escala! * 100).round()} %');
  fila('Aprendiendo', d.aprendiendo == null ? 'no, ya tiene su referencia' : 'día ${d.aprendiendo!.$1} de ${d.aprendiendo!.$2}');
  fila('Nombres de programas', nombres ? 'incluidos' : 'no incluidos');

  final m = d.muestra;
  titulo('Última lectura');
  if (m == null) {
    b.write('Todavía no llegó ninguna.\r\n');
  } else {
    final sen = mapa(m['sen']), hw = mapa(m['hw']), bat = mapa(sen['bat']);
    final energia = lista(m['energia']), ram = lista(m['ram']), com = lista(m['com']);
    String? gb(Object? x) => x is num ? '${(x / (1 << 30)).toStringAsFixed(1)} GB' : null;
    String? de(List<Object?> l) => l.length < 2 ? null : '${gb(l[0])} de ${gb(l[1])}';
    final t = m['t'];
    fila('Hora', t is int ? DateTime.fromMillisecondsSinceEpoch(t).toIso8601String() : null);
    fila('Escritorio remoto', m['remoto'] == true ? 'sí' : 'no');
    fila('CPU', num1(m['cpu'], ' %'));
    fila('Procesadores lógicos', m['nucleosLogicos']);
    fila('Memoria', de(ram));
    fila('Memoria confirmada', de(com));
    final nucleos = lista(hw['nucleos']);
    fila('Temperatura del procesador', hw['ok'] == true ? '${num1(hw['cpuTemp'], ' °C') ?? 'sin dato'} (de ${hw['fuente']})' : null);
    fila('Núcleos con temperatura', nucleos.where((n) => n is List && n.length > 1 && n[1] != null).length);
    fila('Temperatura máxima del procesador', num1(sen['tjMax'], ' °C'));
    fila('Presión térmica', sen['presion']);
    fila('Potencia del procesador', num1(sen['potencia'], ' W'));
    fila('Límite de rendimiento', num1(sen['limiteRend'], ' %'));
    fila('Motivo del límite', sen['limiteFlags']);
    fila('Frecuencia efectiva', num1(sen['mhzEfectivo'], ' MHz'));
    fila('Zona térmica', num1(sen['zonaTermica'], ' °C'));
    fila('Cola del procesador', num1(sen['cola']));
    if (energia.length < 2 || energia[1] == 255) {
      fila('Batería', 'no hay');
    } else {
      fila('Batería', '${energia[1]} %, ${energia[0] == true ? 'enchufada' : 'sin enchufar'}, desgaste ${num1(bat['desgaste'], ' %') ?? 'sin dato'}, ciclos ${bat['ciclos'] ?? 'sin dato'}');
    }
    for (final (i, g0) in lista(m['gpus']).indexed) {
      final g = mapa(g0);
      fila('Placa de video ${i + 1}',
          '${g['nombre']}${g['integrada'] == true ? ' (integrada)' : ''}, carga ${num1(g['carga'], ' %') ?? 'sin dato'}, temperatura ${num1(g['temp'], ' °C') ?? 'sin dato'}, memoria ${num1(g['memUsadaMB'], ' MB') ?? 'sin dato'}');
    }
    for (final (i, x0) in lista(m['discos']).indexed) {
      final x = mapa(x0);
      fila('Disco ${i + 1}',
          '${x['nombre']}, conexión ${x['bus'] ?? 'sin dato'}, ${lista(x['letras']).length} unidades, ${gb(x['libre'])} libres de ${gb(x['total'])}, temperatura ${num1(x['temp'], ' °C') ?? 'sin dato'}, vida ${num1(x['vida'], ' %') ?? 'sin dato'}, latencia ${num1(x['latenciaMs'], ' ms') ?? 'sin dato'}');
    }
  }

  titulo('PawnIO');
  final p = d.pawnio;
  if (p == null) {
    b.write('La app todavía no lo revisó.\r\n');
  } else {
    fila('Instalado', p.instalado ? 'sí, versión ${p.version ?? 'desconocida'}' : 'no');
    fila('Instalador en el paquete', si(p.instalador));
    fila('Módulos', p.modulos ? 'bien' : 'faltan o no coinciden');
    fila('Lectura activada', si(p.habilitado));
    fila('Último código', p.codigo ?? 'ninguno');
    final l = LecturaPawnio.desde(m?['pawnio']);
    fila(
        'Lector',
        l == null
            ? 'no publica'
            : 'estado ${l.estado}, versión ${l.version}, fabricante ${l.fabricante}, paquete ${num1(l.paqueteC, ' °C') ?? 'sin dato'}, ${l.nucleosC.whereType<double>().length} de ${l.nucleosC.length} núcleos con dato');
  }

  titulo('Acciones sobre programas en esta sesión');
  if (d.acciones.isEmpty) b.write('Ninguna.\r\n');
  for (final a in d.acciones) {
    final total = a.resultados.values.fold(0, (x, y) => x + y);
    fila('${a.que} (${a.origen.name})', '$total (${[for (final r in a.resultados.entries) '${r.key} ${r.value}'].join(', ')})');
  }

  titulo('Incidentes de esta sesión (los últimos ${BitacoraIncidentes.maximo})');
  if (d.incidentes.isEmpty) b.write('Ninguno.\r\n');
  for (final i in d.incidentes) {
    b.write('${i.desde.toIso8601String()} a ${i.hasta?.toIso8601String() ?? 'sigue abierto'}: ${i.tipo.name}, ${i.nivel.name}, confianza ${i.ultimo.confianza.name}\r\n');
    if (nombres) {
      b.write('    ${tituloYDatoDe(i)}\r\n');
      for (final v in i.ultimo.involucrados) {
        b.write('    ${v.app} (${v.papel.name}): ${v.consumo}\r\n');
      }
    }
  }
  return b.toString();
}

/// Título y dato del incidente, con la causa: puede nombrar programas.
String tituloYDatoDe(EntradaBitacora i) => [i.ultimo.titulo, i.ultimo.dato, i.ultimo.causa?.app].whereType<String>().where((s) => s.isNotEmpty).join(' · ');

String _dos(int n) => n.toString().padLeft(2, '0');

/// Arma el .zip en [destino] (`monitor-reporte-AAAAMMDD-HHMM.zip`) en otro isolate. Lanza si no se puede escribir.
Future<File> crearReporte(Directory datos, Directory destino, String texto, {DateTime? ahora}) {
  final dd = datos.path, dest = destino.path, t = ahora ?? DateTime.now();
  return Isolate.run(() => _crear(dd, dest, texto, t));
}

File _crear(String datos, String destino, String texto, DateTime t) {
  final sep = Platform.pathSeparator;
  // El BOM es para que el Bloc de notas no confunda los acentos.
  List<int> txt(String s) => [0xEF, 0xBB, 0xBF, ...utf8.encode(taparPrivado(s))];
  final archivos = <String, List<int>>{'reporte.txt': txt(texto)};
  for (final n in archivosRegistro) {
    final f = File('$datos$sep$n');
    try {
      archivos[n] = txt(utf8.decode(f.readAsBytesSync(), allowMalformed: true));
    } on PathNotFoundException {
      continue;
    } on FileSystemException catch (e) {
      archivos['$n.txt'] = txt('No se pudo leer: ${e.osError?.message ?? e.message}');
    }
  }
  Directory(destino).createSync(recursive: true);
  final base = 'monitor-reporte-${t.year}${_dos(t.month)}${_dos(t.day)}-${_dos(t.hour)}${_dos(t.minute)}';
  var salida = File('$destino$sep$base.zip');
  for (var i = 2; salida.existsSync(); i++) {
    salida = File('$destino$sep$base-$i.zip');
  }
  final tmp = File('${salida.path}.tmp');
  try {
    tmp.writeAsBytesSync(crearZip(archivos, t), flush: true);
    return tmp.renameSync(salida.path);
  } catch (_) {
    try {
      tmp.deleteSync();
    } on FileSystemException {
      // queda el .tmp; no hay más que hacer
    }
    rethrow;
  }
}
