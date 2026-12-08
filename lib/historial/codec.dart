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
  Columna(this.nombre, this.escala) {
    if (!(escala > 0) || !escala.isFinite) {
      throw ArgumentError.value(escala, 'escala', 'debe ser finita y > 0');
    }
  }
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

/// Divisores de cuantización de las apps (valor guardado = (v * divisor).round()):
/// CPU 0,1 %, memoria en páginas de 4 KB (256 por MB), duros 0,01 /s, E/S 0,1 KB/s.
const List<int> _divApps = [10, 256, 100, 10];

/// Cuantiza [v] con [escala]; null si no es representable (NaN, infinito o fuera de rango).
int? _cuantizar(double? v, double escala) {
  if (v == null || !v.isFinite) return null;
  final d = v / escala;
  if (!d.isFinite || d.abs() > 9e15) return null;
  return d.round();
}

/// Cuantiza un campo de app; null si no es representable (la fila se descarta).
int? _campoApp(num v, int div) {
  final x = v.toDouble() * div;
  if (!x.isFinite || x.abs() > 9e15) return null;
  return x.round();
}

/// Fila de app cuantizada [id, cpu, mem, duros, io], o null si algún valor no es finito.
List<int>? _filaApp(List<num> f) {
  final id = f[0].toDouble();
  if (!id.isFinite || id.abs() > 9e15) return null;
  final q = <int>[id.toInt()];
  for (var k = 0; k < 4; k++) {
    final v = _campoApp(f[k + 1], _divApps[k]);
    if (v == null) return null;
    q.add(v);
  }
  return q;
}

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
    final qs = <int?>[
      for (var i = 0; i < n; i++) _cuantizar(col[i], b.columnas[c].escala)
    ];
    for (var i = 0; i < n; i++) {
      if (qs[i] != null) mapa[i >> 3] |= 1 << (i & 7);
    }
    o.add(mapa);
    var ant = 0;
    for (final q in qs) {
      if (q == null) continue;
      escribirVarint(o, zigzag(q - ant));
      ant = q;
    }
  }
  // Apps: cuantización propia por campo; la memoria va como diferencia
  // respecto de la última vez que apareció la misma app.
  final memAnt = <int, int>{};
  for (var i = 0; i < n; i++) {
    final filas = <List<int>>[
      for (final f in b.apps[i])
        if (_filaApp(f) case final q?) q
    ];
    escribirVarint(o, filas.length);
    for (final q in filas) {
      final id = q[0];
      escribirVarint(o, zigzag(id));
      for (var k = 0; k < 4; k++) {
        var v = q[k + 1];
        if (k == 1) {
          final a = memAnt[id] ?? 0;
          memAnt[id] = v;
          v -= a;
        }
        escribirVarint(o, zigzag(v));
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
    try {
      columnas.add(Columna(nombre, escala));
    } on ArgumentError {
      throw const FormatException('escala inválida en el bloque');
    }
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
  final memAntD = <int, int>{};
  for (var i = 0; i < n; i++) {
    final nf = rv();
    final filas = <List<num>>[];
    for (var f = 0; f < nf; f++) {
      final id = deszigzag(rv());
      final fila = <num>[id];
      for (var k = 0; k < 4; k++) {
        var q = deszigzag(rv());
        if (k == 1) {
          q += memAntD[id] ?? 0;
          memAntD[id] = q;
        }
        fila.add(q / _divApps[k]);
      }
      filas.add(fila);
    }
    apps.add(filas);
  }
  return BloqueCrudo(
      tiemposMs: tiempos, columnas: columnas, valores: valores, apps: apps);
}
