import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../registro_local.dart';
import 'codec.dart';

abstract final class TipoRegistro {
  static const encabezado = 0, crudo = 1, rollup = 2, hueco = 3, diccionario = 4;
}

const int esquemaActual = 1;

/// Tope del payload de un registro: acota el escaneo sobre una zona dañada.
const int maxRegistro = 8 * 1024 * 1024;
const List<int> _magia = [0x4D, 0x44, 0x53, 0x48]; // MDSH

/// Registro `[u32 len LE][u8 tipo][payload][u32 crc32(tipo + payload)]`.
Uint8List registroBytes(int tipo, List<int> payload) {
  final cuerpo = Uint8List(1 + payload.length)
    ..[0] = tipo
    ..setRange(1, 1 + payload.length, payload);
  final o = ByteData(4 + cuerpo.length + 4);
  o.setUint32(0, payload.length, Endian.little);
  final r = o.buffer.asUint8List();
  r.setRange(4, 4 + cuerpo.length, cuerpo);
  o.setUint32(4 + cuerpo.length, crc32(cuerpo), Endian.little);
  return r;
}

/// Payload del encabezado: MDSH, u16 esquema, u8 nivel, fecha AAAA-MM-DD.
Uint8List payloadEncabezado(int nivel, DateTime fecha, {int esquema = esquemaActual}) {
  final o = BytesBuilder()..add(_magia);
  o.add((ByteData(2)..setUint16(0, esquema, Endian.little)).buffer.asUint8List());
  o.addByte(nivel);
  final f = '${fecha.year.toString().padLeft(4, '0')}-'
      '${fecha.month.toString().padLeft(2, '0')}-'
      '${fecha.day.toString().padLeft(2, '0')}';
  o.add(utf8.encode(f));
  return o.toBytes();
}

/// Fin del registro que empieza en [p] si tiene longitud y CRC válidos; si no, -1.
int _finRegistro(Uint8List d, int p) {
  if (p + 9 > d.length) return -1;
  final len = ByteData.sublistView(d, p, p + 4).getUint32(0, Endian.little);
  if (len > maxRegistro || d[p + 4] > TipoRegistro.diccionario) return -1;
  final fin = p + 4 + 1 + len + 4;
  if (fin > d.length) return -1;
  final cuerpo = Uint8List.sublistView(d, p + 4, fin - 4);
  final crc = ByteData.sublistView(d, fin - 4, fin).getUint32(0, Endian.little);
  return crc == crc32(cuerpo) ? fin : -1;
}

/// Registros válidos y el fin del último. Un tramo dañado en medio se salta
/// (se resincroniza en el siguiente registro válido); lo que queda después de
/// [finValido] no contiene ningún registro válido (cola rota).
(List<(int, Uint8List)>, int) _escanear(Uint8List d) {
  final res = <(int, Uint8List)>[];
  var p = 0, finValido = 0;
  while (p < d.length) {
    var fin = _finRegistro(d, p);
    if (fin < 0) {
      var q = p + 1;
      while (q < d.length && (fin = _finRegistro(d, q)) < 0) {
        q++;
      }
      if (q >= d.length) break;
      p = q;
    }
    final cuerpo = Uint8List.sublistView(d, p + 4, fin - 4);
    res.add((cuerpo[0], Uint8List.sublistView(cuerpo, 1)));
    p = finValido = fin;
  }
  return (res, finValido);
}

/// Registros válidos del archivo (encabezado incluido); salta tramos dañados.
Iterable<(int, Uint8List)> leerSegmento(File f) {
  if (!f.existsSync()) return const [];
  return _escanear(f.readAsBytesSync()).$1;
}

/// Quita una cola rota (bytes tras el último registro válido, sin ningún
/// registro válido detrás) y devuelve los bytes descartados. El daño en medio
/// del archivo no se toca. Los bytes quitados se copian a `<archivo>.corrupto`.
///
/// Sólo el escritor del segmento puede llamarla: otro proceso que esté
/// escribiendo vería su registro a medias como cola rota.
int recortarSegmento(File f) {
  if (!f.existsSync()) return 0;
  final d = f.readAsBytesSync();
  return _recortar(f, d, _escanear(d).$2);
}

/// Recorta la cola de [d] (contenido de [f]) más allá de [validos]. Si no se
/// puede copiar a `.corrupto`, no trunca (los lectores saltan la cola).
int _recortar(File f, Uint8List d, int validos) {
  final sobran = d.length - validos;
  if (sobran > 0) {
    try {
      File('${f.path}.corrupto').writeAsBytesSync(
          Uint8List.sublistView(d, validos),
          mode: FileMode.append);
    } on FileSystemException catch (e) {
      anotar('no se pudo copiar la cola rota, no se trunca: ${describir(e)}',
          name: 'historial');
      return 0;
    }
    try {
      final r = f.openSync(mode: FileMode.append);
      try {
        r.truncateSync(validos);
      } finally {
        r.closeSync();
      }
    } on FileSystemException catch (e) {
      anotar('no se pudo truncar la cola rota: ${describir(e)}', name: 'historial');
      return 0;
    }
  }
  return sobran;
}

/// Esquema del encabezado válido, o null si no hay ninguno.
int? _esquemaDe(Iterable<(int, Uint8List)> regs) {
  for (final (tipo, pl) in regs) {
    if (tipo != TipoRegistro.encabezado || pl.length < 7) continue;
    var ok = true;
    for (var i = 0; i < 4; i++) {
      if (pl[i] != _magia[i]) ok = false;
    }
    if (ok) return ByteData.sublistView(pl).getUint16(4, Endian.little);
  }
  return null;
}

class EscritorSegmento {
  EscritorSegmento(File f, {required this.nivel}) : archivo = f {
    archivo.parent.createSync(recursive: true);
    var falta = true; // falta escribir encabezado
    if (archivo.existsSync() && archivo.lengthSync() > 0) {
      final d = archivo.readAsBytesSync();
      final (regs, validos) = _escanear(d);
      final esquema = _esquemaDe(regs);
      if (regs.isEmpty) {
        // Ningún registro válido (encabezado cortado): se reinicia el archivo,
        // pero sólo si se pudo guardar una copia.
        if (_guardarCorrupto(d)) archivo.writeAsBytesSync(const []);
      } else if (esquema != null && esquema != esquemaActual) {
        _apartar(esquema);
        falta = !archivo.existsSync() || archivo.lengthSync() == 0;
      } else {
        _recortar(archivo, d, validos);
        falta = false;
      }
    }
    _bueno = archivo.existsSync() ? archivo.lengthSync() : 0;
    if (falta || _bueno == 0) {
      agregar(TipoRegistro.encabezado, payloadEncabezado(nivel, DateTime.now()));
      volcar();
    }
  }

  /// Archivo donde se escribe (cambia si no se pudo apartar el anterior).
  File archivo;
  final int nivel;
  final List<Uint8List> _pendiente = [];

  /// Tipo de cada registro pendiente (los de diccionario nunca se descartan: sin ellos las filas de apps no se leen).
  final List<int> _tiposPendientes = [];
  int _bytesPendientes = 0;
  int _bueno = 0;
  RandomAccessFile? _raf;

  /// Tope de bytes pendientes: pasado esto se descartan los registros más viejos.
  static const int maxPendiente = 10 * 1024 * 1024;

  bool _guardarCorrupto(Uint8List d) {
    try {
      File('${archivo.path}.corrupto').writeAsBytesSync(d, mode: FileMode.append);
      return true;
    } on FileSystemException catch (e) {
      anotar('no se pudo copiar el archivo dañado, no se reinicia: ${describir(e)}',
          name: 'historial');
      return false;
    }
  }

  File _libre(String base) {
    var destino = File(base);
    for (var i = 1; destino.existsSync(); i++) {
      destino = File('$base.$i');
    }
    return destino;
  }

  void _apartar(int esquema) {
    final destino = _libre('${archivo.path}.esquema$esquema');
    try {
      archivo.renameSync(destino.path);
    } on FileSystemException catch (e) {
      anotar('no se pudo apartar ${archivo.path}: ${describir(e)}', name: 'historial');
      archivo = _libre('${archivo.path}.nuevo');
    }
  }

  void agregar(int tipo, List<int> payload) {
    if (payload.length > maxRegistro) {
      anotar('registro de ${payload.length} bytes descartado (tope $maxRegistro)',
          name: 'historial');
      return;
    }
    final r = registroBytes(tipo, payload);
    _pendiente.add(r);
    _tiposPendientes.add(tipo);
    _bytesPendientes += r.length;
    while (_bytesPendientes > maxPendiente) {
      // El más viejo que no sea de diccionario ni el recién agregado.
      final i = _tiposPendientes.indexWhere((t) => t != TipoRegistro.diccionario);
      if (i < 0 || i == _pendiente.length - 1) break;
      _tiposPendientes.removeAt(i);
      _bytesPendientes -= _pendiente.removeAt(i).length;
      anotar('pendiente sobre $maxPendiente bytes: registro viejo descartado',
          name: 'historial');
    }
  }

  /// Escribe lo pendiente al final del archivo (flush, sin fsync). Si falla, deja
  /// el archivo en el último punto bueno, conserva los registros pendientes y
  /// devuelve false (se reintenta en el próximo volcado).
  bool volcar() {
    if (_pendiente.isEmpty) return true;
    final lote = BytesBuilder(copy: false);
    for (final r in _pendiente) {
      lote.add(r);
    }
    final bytes = lote.takeBytes();
    try {
      final r = _raf ??= archivo.openSync(mode: FileMode.append);
      // Posición real: si quedó basura tras el último punto bueno se quita; si
      // el archivo es más corto, el punto bueno se corrige.
      final real = r.lengthSync();
      if (real > _bueno) {
        r.truncateSync(_bueno);
      } else if (real < _bueno) {
        _bueno = real;
      }
      r.setPositionSync(_bueno);
      r.writeFromSync(bytes);
      r.flushSync();
      _bueno = r.lengthSync();
      _pendiente.clear();
      _tiposPendientes.clear();
      _bytesPendientes = 0;
      return true;
    } on FileSystemException catch (e) {
      anotar('fallo al volcar el historial: ${describir(e)}', name: 'historial');
      _deshacer();
      return false;
    }
  }

  void _deshacer() {
    try {
      _raf?.closeSync();
    } on FileSystemException {
      // ya inutilizable
    }
    _raf = null;
    try {
      final r = archivo.openSync(mode: FileMode.append);
      try {
        if (r.lengthSync() > _bueno) r.truncateSync(_bueno);
      } finally {
        r.closeSync();
      }
    } on FileSystemException {
      // se intentará de nuevo en el próximo volcado
    }
  }

  void cerrar() {
    volcar();
    try {
      _raf?.closeSync();
    } on FileSystemException {
      // nada más que hacer
    }
    _raf = null;
  }
}
