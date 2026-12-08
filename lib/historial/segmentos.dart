import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'codec.dart';

abstract final class TipoRegistro {
  static const encabezado = 0, crudo = 1, rollup = 2, hueco = 3, diccionario = 4;
}

const int esquemaActual = 1;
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

/// Registros válidos y bytes que ocupan.
(List<(int, Uint8List)>, int) _escanear(Uint8List d) {
  final res = <(int, Uint8List)>[];
  var p = 0;
  while (p + 9 <= d.length) {
    final len = ByteData.sublistView(d, p, p + 4).getUint32(0, Endian.little);
    final fin = p + 4 + 1 + len + 4;
    if (fin > d.length) break;
    final cuerpo = Uint8List.sublistView(d, p + 4, fin - 4);
    final crc =
        ByteData.sublistView(d, fin - 4, fin).getUint32(0, Endian.little);
    if (crc != crc32(cuerpo)) break;
    res.add((cuerpo[0], Uint8List.sublistView(cuerpo, 1)));
    p = fin;
  }
  return (res, p);
}

/// Registros válidos del archivo (encabezado incluido) hasta el primero dañado.
Iterable<(int, Uint8List)> leerSegmento(File f) {
  if (!f.existsSync()) return const [];
  return _escanear(f.readAsBytesSync()).$1;
}

/// Trunca tras el último registro con CRC válido; devuelve los bytes descartados.
int recortarSegmento(File f) {
  if (!f.existsSync()) return 0;
  final d = f.readAsBytesSync();
  final validos = _escanear(d).$2;
  final sobran = d.length - validos;
  if (sobran > 0) {
    final r = f.openSync(mode: FileMode.append);
    try {
      r.truncateSync(validos);
    } finally {
      r.closeSync();
    }
  }
  return sobran;
}

/// Esquema del encabezado, o null si no hay encabezado legible.
int? _esquemaDe(File f) {
  final regs = leerSegmento(f);
  if (regs.isEmpty) return null;
  final (tipo, pl) = regs.first;
  if (tipo != TipoRegistro.encabezado || pl.length < 7) return null;
  for (var i = 0; i < 4; i++) {
    if (pl[i] != _magia[i]) return null;
  }
  return ByteData.sublistView(pl).getUint16(4, Endian.little);
}

class EscritorSegmento {
  EscritorSegmento(this.archivo, {required this.nivel}) {
    archivo.parent.createSync(recursive: true);
    if (archivo.existsSync() && archivo.lengthSync() > 0) {
      final esquema = _esquemaDe(archivo);
      if (esquema == esquemaActual) {
        recortarSegmento(archivo);
      } else {
        final base = '${archivo.path}.esquema${esquema ?? 0}';
        var destino = File(base);
        for (var i = 1; destino.existsSync(); i++) {
          destino = File('$base.$i');
        }
        archivo.renameSync(destino.path);
      }
    }
    if (!archivo.existsSync() || archivo.lengthSync() == 0) {
      agregar(TipoRegistro.encabezado, payloadEncabezado(nivel, DateTime.now()));
      volcar();
    }
  }

  final File archivo;
  final int nivel;
  final BytesBuilder _pendiente = BytesBuilder(copy: false);
  RandomAccessFile? _raf;

  void agregar(int tipo, List<int> payload) =>
      _pendiente.add(registroBytes(tipo, payload));

  /// Escribe lo pendiente al final del archivo (flush, sin fsync).
  void volcar() {
    if (_pendiente.isEmpty) return;
    final r = _raf ??= archivo.openSync(mode: FileMode.append);
    r.writeFromSync(_pendiente.takeBytes());
    r.flushSync();
  }

  void cerrar() {
    volcar();
    _raf?.closeSync();
    _raf = null;
  }
}
