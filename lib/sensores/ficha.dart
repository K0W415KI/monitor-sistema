// Características fijas del equipo (memoria, placa, BIOS, procesador) desde la tabla SMBIOS del firmware.
// No hace falta administrador. Los números de serie y el UUID que trae la tabla no se leen.
import 'dart:math' as math;
import 'dart:typed_data';

import '../nativo.dart';
import '../registro_local.dart';

/// Un módulo de memoria instalado. Lo que el firmware no informa queda en null.
class ModuloMemoria {
  const ModuloMemoria({required this.bytes, this.ranura, this.tipo, this.formato, this.mts, this.mtsMax, this.fabricante, this.modelo});
  final int bytes;
  final String? ranura, tipo, formato, fabricante, modelo;

  /// Velocidad a la que funciona y la que admite el módulo, en MT/s (lo que suele venderse como «MHz»).
  final int? mts, mtsMax;
}

class FichaEquipo {
  const FichaEquipo({this.modulos = const [], this.ranuras = 0, this.placa, this.bios, this.fechaBios, this.zocalo, this.nucleos, this.hilos});
  final List<ModuloMemoria> modulos;

  /// Lugares para memoria, ocupados o no. 0 si no se sabe.
  final int ranuras;
  final String? placa, bios, fechaBios, zocalo;
  final int? nucleos, hilos;

  /// El valor, si todos los módulos informan el mismo.
  T? _comun<T>(T? Function(ModuloMemoria) de) {
    final v = modulos.map(de).toSet();
    return v.length == 1 ? v.first : null;
  }

  String? get tipo => _comun((m) => m.tipo);
  String? get formato => _comun((m) => m.formato);

  /// Con módulos distintos, la memoria funciona a la velocidad del más lento.
  int? get mts {
    final v = modulos.map((m) => m.mts ?? m.mtsMax).whereType<int>();
    return v.isEmpty ? null : v.reduce(math.min);
  }

  int? get mtsMax => _comun((m) => m.mtsMax);
}

/// Lee la ficha de este equipo; vacía si el firmware no la da. Nunca lanza.
FichaEquipo leerFicha() {
  try {
    final t = tablaSmbios();
    return t == null ? const FichaEquipo() : fichaDeSmbios(t);
  } catch (e, pila) {
    anotar('no se pudieron leer las características del equipo', name: 'ficha', error: e, stackTrace: pila);
    return const FichaEquipo();
  }
}

const _tipos = {
  0x12: 'DDR', 0x13: 'DDR2', 0x14: 'DDR2 FB-DIMM', 0x18: 'DDR3', 0x1A: 'DDR4', 0x1B: 'LPDDR', 0x1C: 'LPDDR2', //
  0x1D: 'LPDDR3', 0x1E: 'LPDDR4', 0x20: 'HBM', 0x21: 'HBM2', 0x22: 'DDR5', 0x23: 'LPDDR5', 0x24: 'HBM3',
};
const _formatos = {0x03: 'SIMM', 0x09: 'DIMM', 0x0B: 'Soldada', 0x0C: 'RIMM', 0x0D: 'SODIMM', 0x0F: 'FB-DIMM', 0x11: 'CAMM'};

/// Códigos JEDEC que algunos firmwares dan en lugar del nombre del fabricante.
const _jedec = {
  '80CE': 'Samsung', '80AD': 'SK Hynix', '802C': 'Micron', '0198': 'Kingston', '029E': 'Corsair', '04CD': 'G.Skill', //
  '04CB': 'ADATA', '859B': 'Crucial', '830B': 'Nanya',
};

String? _fabricante(String? s) {
  if (s == null) return null;
  final hex = s.replaceFirst(RegExp('^0x', caseSensitive: false), '').toUpperCase();
  // Un código que no se conoce no le dice nada a nadie: mejor sin dato.
  return RegExp(r'^(?=.*\d)[0-9A-F]{4,}$').hasMatch(hex) ? _jedec[hex.substring(0, 4)] : s;
}

/// Textos de relleno que dejan los fabricantes cuando no completan un campo.
final _relleno = RegExp(
    r'^(to be filled.*|default string|not specified|not available|unknown|undefined|none|n/?a|o\.?e\.?m\.?|system (manufacturer|product name)|\[?empty\]?|\W*|0+|(manufacturer|partnum|part ?number)\W*\d*)$',
    caseSensitive: false);

/// Interpreta la tabla SMBIOS (las estructuras, sin el encabezado de Windows). Una tabla cortada da lo que se alcanzó a leer.
FichaEquipo fichaDeSmbios(Uint8List t) {
  final d = ByteData.sublistView(t);
  final modulos = <(int, ModuloMemoria)>[];
  final matrices = <int, int>{}; // matriz de memoria del sistema → lugares
  String? placa, bios, fecha, zocalo;
  var nucleos = 0, hilos = 0;

  for (var i = 0; i + 4 <= t.length;) {
    final tipo = t[i], largo = t[i + 1], base = i;
    if (largo < 4 || base + largo > t.length) break;
    // Los textos van detrás de la parte fija, separados por un 0, y terminan con dos.
    final textos = <String>[];
    var j = base + largo;
    while (j < t.length && t[j] != 0) {
      final ini = j;
      while (j < t.length && t[j] != 0) {
        j++;
      }
      textos.add(String.fromCharCodes(t.sublist(ini, j)).trim());
      j++;
    }
    i = textos.isEmpty ? j + 2 : j + 1;

    int? b(int o) => o < largo ? t[base + o] : null;
    int? w(int o) => o + 2 <= largo ? d.getUint16(base + o, Endian.little) : null;
    int? dw(int o) => o + 4 <= largo ? d.getUint32(base + o, Endian.little) : null;
    String? texto(int o) {
      final n = b(o) ?? 0;
      if (n == 0 || n > textos.length) return null;
      final s = textos[n - 1].replaceAll(RegExp(r'\s+'), ' ');
      return _relleno.hasMatch(s) ? null : s;
    }

    switch (tipo) {
      case 0:
        bios ??= texto(0x05);
        fecha ??= _fecha(texto(0x08));
      case 2:
        final s = [texto(0x04), texto(0x05)].whereType<String>().join(' ');
        if (s.isNotEmpty) placa ??= s;
      case 4:
        if ((b(0x18) ?? 0) & 0x40 == 0) break; // zócalo vacío
        zocalo ??= texto(0x04);
        nucleos += b(0x23) == 0xFF ? w(0x2A) ?? 0 : b(0x23) ?? 0;
        hilos += b(0x25) == 0xFF ? w(0x2E) ?? 0 : b(0x25) ?? 0;
      case 16:
        if (b(0x05) == 3) matrices[d.getUint16(base + 2, Endian.little)] = w(0x0D) ?? 0;
      case 17:
        final tam = w(0x0C) ?? 0;
        final bytes = switch (tam) {
          0 || 0xFFFF => 0, // vacío o desconocido
          0x7FFF => ((dw(0x1C) ?? 0) & 0x7FFFFFFF) << 20,
          _ => tam & 0x8000 != 0 ? (tam & 0x7FFF) << 10 : tam << 20,
        };
        if (bytes == 0) break;
        int? velocidad(int o, int extendida) => switch (w(o)) { null || 0 => null, 0xFFFF => dw(extendida), final v => v };
        modulos.add((
          w(0x04) ?? 0,
          ModuloMemoria(
            bytes: bytes,
            ranura: texto(0x10) ?? texto(0x11),
            tipo: _tipos[b(0x12)],
            formato: _formatos[b(0x0E)],
            mtsMax: velocidad(0x15, 0x54),
            mts: velocidad(0x20, 0x58),
            fabricante: _fabricante(texto(0x17)),
            modelo: texto(0x1A),
          )
        ));
      case 127:
        i = t.length;
    }
  }
  // Hay firmwares que listan también la memoria flash del BIOS: sólo cuenta la de una matriz del sistema.
  final propios = [for (final (matriz, m) in modulos) if (matrices.isEmpty || matrices.containsKey(matriz)) m];
  final lugares = matrices.values.fold(0, (a, b) => a + b);
  return FichaEquipo(
    modulos: propios,
    ranuras: lugares < propios.length ? 0 : lugares,
    placa: placa,
    bios: bios,
    fechaBios: fecha,
    zocalo: zocalo,
    nucleos: nucleos == 0 ? null : nucleos,
    hilos: hilos == 0 ? null : hilos,
  );
}

/// `MM/DD/AAAA` → `DD/MM/AAAA`.
String? _fecha(String? s) {
  final m = RegExp(r'^(\d{2})/(\d{2})/(\d{4})$').firstMatch(s ?? '');
  return m == null ? null : '${m[2]}/${m[1]}/${m[3]}';
}
