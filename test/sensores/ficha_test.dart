import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/nativo.dart';
import 'package:monitor_sistema/sensores/ficha.dart';

/// Una estructura SMBIOS: [campos] lleva desplazamiento → (valor, bytes).
List<int> _est(int tipo, int largo, Map<int, (int, int)> campos, [List<String> textos = const [], int manija = 0]) {
  final b = Uint8List(largo);
  b[0] = tipo;
  b[1] = largo;
  b[2] = manija & 0xFF;
  b[3] = manija >> 8;
  campos.forEach((o, v) {
    for (var i = 0; i < v.$2; i++) {
      b[o + i] = v.$1 >> (8 * i) & 0xFF;
    }
  });
  return [...b, for (final s in textos) ...[...s.codeUnits, 0], if (textos.isEmpty) 0, 0];
}

Uint8List _tabla(List<List<int>> e) => Uint8List.fromList([for (final x in e) ...x, ..._est(127, 4, {})]);

const _matriz = 0x1000;
List<int> _memorias(int lugares, {int uso = 3, int manija = _matriz}) => _est(16, 0x17, {0x05: (uso, 1), 0x0D: (lugares, 2)}, const [], manija);
List<int> _modulo(
        {int mb = 8192, int tipo = 0x18, int formato = 0x09, int max = 1600, int? real, int largo = 0x22, int matriz = _matriz,
        int extendido = 0, List<String> textos = const ['DIMM_A1', 'Kingston', 'SERIE-SECRETA', 'KHX1600C9D3/8G']}) =>
    _est(17, largo, {
      0x04: (matriz, 2), 0x0C: (mb, 2), 0x0E: (formato, 1), 0x10: (1, 1), 0x12: (tipo, 1), 0x15: (max, 2), 0x17: (2, 1), 0x18: (3, 1), 0x1A: (4, 1), //
      if (largo > 0x1C) 0x1C: (extendido, 4), if (largo >= 0x22) 0x20: (real ?? max, 2),
    }, textos);

void main() {
  test('dos módulos DDR3 en una placa de cuatro ranuras', () {
    final f = fichaDeSmbios(_tabla([
      _est(0, 0x18, {0x04: (1, 1), 0x05: (2, 1), 0x08: (3, 1)}, ['American Megatrends', 'F9', '08/21/2014']),
      _est(2, 0x0F, {0x04: (1, 1), 0x05: (2, 1), 0x07: (3, 1)}, ['Gigabyte', 'Z87X-OC', 'SERIE-PLACA']),
      _est(4, 0x2A, {0x04: (1, 1), 0x18: (0x41, 1), 0x23: (4, 1), 0x25: (8, 1)}, ['SOCKET 1150']),
      _memorias(4),
      _modulo(real: 1333),
      _modulo(mb: 0),
      _modulo(real: 1333),
      _modulo(mb: 0),
    ]));
    expect(f.modulos, hasLength(2));
    final m = f.modulos.first;
    expect((m.bytes, m.ranura, m.tipo, m.formato, m.mts, m.mtsMax, m.fabricante, m.modelo),
        (8 << 30, 'DIMM_A1', 'DDR3', 'DIMM', 1333, 1600, 'Kingston', 'KHX1600C9D3/8G'));
    expect((f.tipo, f.formato, f.mts, f.mtsMax, f.ranuras), ('DDR3', 'DIMM', 1333, 1600, 4));
    expect((f.placa, f.bios, f.fechaBios, f.zocalo, f.nucleos, f.hilos), ('Gigabyte Z87X-OC', 'F9', '21/08/2014', 'SOCKET 1150', 4, 8));
  });

  test('firmware viejo sin velocidad configurada: vale la del módulo', () {
    final f = fichaDeSmbios(_tabla([_memorias(2), _modulo(largo: 0x1B)]));
    expect(f.modulos.single.mts, isNull);
    expect((f.mts, f.tipo), (1600, 'DDR3'));
  });

  test('módulos distintos: la velocidad es la del más lento y el tipo sólo si coincide', () {
    final f = fichaDeSmbios(_tabla([_memorias(2), _modulo(max: 3200, tipo: 0x1A), _modulo(max: 2666, tipo: 0x1A)]));
    expect((f.mts, f.mtsMax, f.tipo), (2666, null, 'DDR4'));
  });

  test('módulo de 32 GB o más: tamaño extendido; velocidad extendida', () {
    final f = fichaDeSmbios(_tabla([
      _memorias(1),
      _est(17, 0x5C, {0x04: (_matriz, 2), 0x0C: (0x7FFF, 2), 0x1C: (49152, 4), 0x12: (0x22, 1), 0x15: (0xFFFF, 2), 0x20: (0xFFFF, 2), 0x54: (70000, 4), 0x58: (65600, 4)}),
    ]));
    expect((f.modulos.single.bytes, f.tipo, f.mts, f.mtsMax), (48 << 30, 'DDR5', 65600, 70000));
  });

  test('textos de relleno y códigos JEDEC: nombre si se conoce, si no sin dato', () {
    ModuloMemoria de(String fabricante, String modelo) =>
        fichaDeSmbios(_tabla([_memorias(1), _modulo(textos: ['Default string', fabricante, 'x', modelo])])).modulos.single;
    expect((de('04CB000080AD', 'AO1P32NCSV1-BEWS   ').fabricante, de('04CB000080AD', 'AO1P32NCSV1-BEWS   ').modelo), ('ADATA', 'AO1P32NCSV1-BEWS'));
    expect((de('0x1234', 'Not Specified').fabricante, de('0x1234', 'Not Specified').modelo), (null, null));
    expect((de('Unknown', 'To Be Filled By O.E.M.').fabricante, de('Unknown', 'To Be Filled By O.E.M.').ranura), (null, null));
    expect(de('G Skill Intl', 'F3-1600').fabricante, 'G Skill Intl');
  });

  test('la memoria flash del BIOS no cuenta', () {
    final f = fichaDeSmbios(_tabla([_memorias(2), _memorias(1, uso: 5, manija: 0x2000), _modulo(), _modulo(mb: 16, matriz: 0x2000)]));
    expect((f.modulos.length, f.ranuras), (1, 2));
  });

  test('tabla vacía, cortada en cualquier punto o con basura: no lanza', () {
    final t = _tabla([_memorias(2), _modulo(), _modulo()]);
    for (var n = 0; n <= t.length; n++) {
      fichaDeSmbios(Uint8List.sublistView(t, 0, n));
    }
    expect(fichaDeSmbios(Uint8List(0)).modulos, isEmpty);
    for (var s = 0; s < 200; s++) {
      fichaDeSmbios(Uint8List.fromList([for (var i = 0; i < 300; i++) (i * 31 + s * 17 + i * i * s) & 0xFF]));
    }
  });

  test('en este equipo: se lee sin administrador y no lanza', () {
    final f = leerFicha();
    for (final m in f.modulos) {
      expect(m.bytes, greaterThan(0));
    }
    if (tablaSmbios() != null) {
      // ignore: avoid_print
      print('${f.modulos.map((m) => [m.ranura, m.bytes >> 30, m.tipo, m.formato, m.mts, m.mtsMax, m.fabricante, m.modelo])} ${f.ranuras} ${f.placa} | ${f.bios} ${f.fechaBios} | ${f.zocalo} ${f.nucleos}/${f.hilos}');
    }
  }, tags: ['nativo']);
}
