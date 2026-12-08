import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Escribe un entero no negativo como varint (7 bits por byte, LSB primero).
void escribirVarint(BytesBuilder b, int v) {
  var x = v;
  while (x >= 0x80 || x < 0) {
    b.addByte((x & 0x7F) | 0x80);
    x >>>= 7;
  }
  b.addByte(x);
}

/// Lee un varint en [pos]. Devuelve (valor, nueva posición).
(int, int) leerVarint(Uint8List b, int pos) {
  var r = 0;
  var shift = 0;
  var p = pos;
  while (true) {
    if (p >= b.length || shift > 63) {
      throw const FormatException('varint truncado');
    }
    final byte = b[p++];
    r |= (byte & 0x7F) << shift;
    if (byte < 0x80) return (r, p);
    shift += 7;
  }
}

int zigzag(int n) => (n << 1) ^ (n >> 63);
int deszigzag(int n) => (n >>> 1) ^ -(n & 1);

final List<int> _tablaCrc = () {
  final t = List<int>.filled(256, 0);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    t[i] = c;
  }
  return t;
}();

/// CRC32 IEEE (polinomio 0xEDB88320).
int crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final x in bytes) {
    c = _tablaCrc[(c ^ x) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

class Columna {
  const Columna(this.nombre, this.escala);
  final String nombre;

  /// Valor guardado = (v / escala).round().
  final double escala;
}

class BloqueCrudo {
  const BloqueCrudo({
    required this.tiemposMs,
    required this.columnas,
    required this.valores,
    required this.apps,
  });

  final List<int> tiemposMs;
  final List<Columna> columnas;

  /// valores[columna][tick]; null = sin dato.
  final List<List<double?>> valores;

  /// apps[tick] = filas [appId, cpuPct, privMB, durosSeg, ioKBs].
  final List<List<List<num>>> apps;
}

const double _escalaApps = 100;

Uint8List codificarBloque(BloqueCrudo b) {
  final n = b.tiemposMs.length;
  final o = BytesBuilder();
  escribirVarint(o, n);
  escribirVarint(o, b.columnas.length);
  for (final c in b.columnas) {
    final nombre = utf8.encode(c.nombre);
    escribirVarint(o, nombre.length);
    o.add(nombre);
    o.add((ByteData(8)..setFloat64(0, c.escala, Endian.little))
        .buffer
        .asUint8List());
  }
  // Tiempos: delta-of-delta.
  var prev = 0, prevDelta = 0;
  for (var i = 0; i < n; i++) {
    final t = b.tiemposMs[i];
    if (i == 0) {
      escribirVarint(o, zigzag(t));
    } else {
      final d = t - prev;
      escribirVarint(o, zigzag(i == 1 ? d : d - prevDelta));
      prevDelta = d;
    }
    prev = t;
  }
  // Columnas: presencia + delta/zigzag/varint de los presentes.
  for (var c = 0; c < b.columnas.length; c++) {
    final col = b.valores[c];
    final mapa = Uint8List((n + 7) >> 3);
    for (var i = 0; i < n; i++) {
      if (col[i] != null) mapa[i >> 3] |= 1 << (i & 7);
    }
    o.add(mapa);
    var ant = 0;
    for (var i = 0; i < n; i++) {
      final v = col[i];
      if (v == null) continue;
      final q = (v / b.columnas[c].escala).round();
      escribirVarint(o, zigzag(q - ant));
      ant = q;
    }
  }
  // Apps, cuantizadas a centésimas.
  for (var i = 0; i < n; i++) {
    final filas = b.apps[i];
    escribirVarint(o, filas.length);
    for (final f in filas) {
      escribirVarint(o, f[0].toInt());
      for (var k = 1; k < 5; k++) {
        escribirVarint(o, zigzag((f[k] * _escalaApps).round()));
      }
    }
  }
  return Uint8List.fromList(ZLibCodec(level: 6).encode(o.toBytes()));
}

BloqueCrudo decodificarBloque(Uint8List z) {
  final d = Uint8List.fromList(ZLibCodec().decode(z));
  var p = 0;
  int rv() {
    final (v, np) = leerVarint(d, p);
    p = np;
    return v;
  }

  final n = rv();
  final nc = rv();
  final columnas = <Columna>[];
  for (var c = 0; c < nc; c++) {
    final len = rv();
    final nombre = utf8.decode(d.sublist(p, p + len));
    p += len;
    final escala =
        ByteData.sublistView(d, p, p + 8).getFloat64(0, Endian.little);
    p += 8;
    columnas.add(Columna(nombre, escala));
  }
  final tiempos = <int>[];
  var prev = 0, prevDelta = 0;
  for (var i = 0; i < n; i++) {
    final v = deszigzag(rv());
    if (i == 0) {
      prev = v;
    } else {
      prevDelta = i == 1 ? v : prevDelta + v;
      prev += prevDelta;
    }
    tiempos.add(prev);
  }
  final valores = <List<double?>>[];
  for (var c = 0; c < nc; c++) {
    final mapaPos = p;
    p += (n + 7) >> 3;
    var ant = 0;
    final col = List<double?>.filled(n, null);
    for (var i = 0; i < n; i++) {
      if ((d[mapaPos + (i >> 3)] >> (i & 7)) & 1 == 0) continue;
      ant += deszigzag(rv());
      col[i] = ant * columnas[c].escala;
    }
    valores.add(col);
  }
  final apps = <List<List<num>>>[];
  for (var i = 0; i < n; i++) {
    final nf = rv();
    final filas = <List<num>>[];
    for (var f = 0; f < nf; f++) {
      final fila = <num>[rv()];
      for (var k = 1; k < 5; k++) {
        fila.add(deszigzag(rv()) / _escalaApps);
      }
      filas.add(fila);
    }
    apps.add(filas);
  }
  return BloqueCrudo(
      tiemposMs: tiempos, columnas: columnas, valores: valores, apps: apps);
}
