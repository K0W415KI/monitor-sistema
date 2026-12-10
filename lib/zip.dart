// Un .zip mínimo (deflate, nombres en UTF-8, sin zip64): alcanza para el reporte, que son unos pocos archivos de texto.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'historial/codec.dart' show crc32;

Uint8List crearZip(Map<String, List<int>> archivos, DateTime fecha) {
  final salida = BytesBuilder(), indice = BytesBuilder();
  final hora = fecha.hour << 11 | fecha.minute << 5 | fecha.second ~/ 2;
  final dia = (fecha.year - 1980).clamp(0, 127) << 9 | fecha.month << 5 | fecha.day;
  final deflate = ZLibCodec(raw: true);
  for (final MapEntry(key: nombre, value: datos) in archivos.entries) {
    final n = utf8.encode(nombre), c = deflate.encode(datos), desde = salida.length;
    // Campos que repiten el encabezado local y el del índice: versión 2.0, UTF-8, deflate, fecha, CRC y tamaños.
    final comun = ByteData(26)
      ..setUint16(0, 20, Endian.little)
      ..setUint16(2, 0x0800, Endian.little)
      ..setUint16(4, 8, Endian.little)
      ..setUint16(6, hora, Endian.little)
      ..setUint16(8, dia, Endian.little)
      ..setUint32(10, crc32(datos), Endian.little)
      ..setUint32(14, c.length, Endian.little)
      ..setUint32(18, datos.length, Endian.little)
      ..setUint16(22, n.length, Endian.little)
      ..setUint16(24, 0, Endian.little);
    final cabeza = comun.buffer.asUint8List();
    salida
      ..add(const [0x50, 0x4B, 3, 4])
      ..add(cabeza)
      ..add(n)
      ..add(c);
    indice
      ..add(const [0x50, 0x4B, 1, 2, 20, 0])
      ..add(cabeza)
      ..add(Uint8List(10)) // comentario, disco y atributos
      ..add((ByteData(4)..setUint32(0, desde, Endian.little)).buffer.asUint8List())
      ..add(n);
  }
  final desde = salida.length, tam = indice.length;
  salida
    ..add(indice.takeBytes())
    ..add(const [0x50, 0x4B, 5, 6, 0, 0, 0, 0])
    ..add((ByteData(14)
          ..setUint16(0, archivos.length, Endian.little)
          ..setUint16(2, archivos.length, Endian.little)
          ..setUint32(4, tam, Endian.little)
          ..setUint32(8, desde, Endian.little))
        .buffer
        .asUint8List());
  return salida.takeBytes();
}
