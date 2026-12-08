import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/sensores/gpu.dart';
import 'package:monitor_sistema/sensores/pdh.dart';

void main() {
  const inst = 'pid_1234_luid_0x00000000_0x0000D1F2_phys_0_eng_3_engtype_3D';

  test('parsearInstanciaMotor lee luid y tipo', () {
    final r = parsearInstanciaMotor(inst)!;
    expect(r.luidAlto, 0);
    expect(r.luidBajo, 0xD1F2);
    expect(r.tipo, '3D');
    expect(parsearInstanciaMotor('pid_11084_luid_0x00000000_0x0004410F_phys_0_eng_11_engtype_')!.tipo, '');
    expect(parsearInstanciaMotor('basura'), isNull);
    expect(parsearInstanciaMotor(''), isNull);
  });

  test('cargaPorAdaptador suma procesos por motor y toma el máximo', () {
    final m = {
      'pid_1_luid_0x00000000_0x0000D1F2_phys_0_eng_0_engtype_3D': 20.0,
      'pid_2_luid_0x00000000_0x0000D1F2_phys_0_eng_0_engtype_3D': 30.0,
      'pid_1_luid_0x00000000_0x0000D1F2_phys_0_eng_5_engtype_Copy': 70.0,
      'pid_1_luid_0x00000000_0x0000AAAA_phys_0_eng_0_engtype_3D': 99.0,
      'basura': 100.0,
    };
    expect(cargaPorAdaptador(m, 0xD1F2), 70);
    expect(cargaPorAdaptador({'pid_1_luid_0x00000000_0x0000D1F2_phys_0_eng_0_engtype_3D': 20.0, 'pid_2_luid_0x00000000_0x0000D1F2_phys_0_eng_0_engtype_3D': 30.0}, 0xD1F2), 50);
    expect(cargaPorAdaptador({}, 1), 0);
  });

  test('acotarMhz descarta valores absurdos', () {
    expect(acotarMhz(9e9, 1450), isNull);
    expect(acotarMhz(1300, 1450), 1300);
    expect(acotarMhz(1300, 0), isNull);
  });

  test('parsearDxgiDesc1 sobre un buffer armado a mano', () {
    final b = Uint8List(312);
    final d = ByteData.view(b.buffer);
    final nombre = 'Placa de prueba';
    for (var i = 0; i < nombre.length; i++) {
      d.setUint16(i * 2, nombre.codeUnitAt(i), Endian.little);
    }
    d.setUint64(272, 4096 * 1024 * 1024, Endian.little);
    d.setUint64(288, 8192 * 1024 * 1024, Endian.little);
    d.setUint32(296, 0xD1F2, Endian.little);
    d.setUint32(304, 0, Endian.little);
    final r = parsearDxgiDesc1(b);
    expect(r.nombre, nombre);
    expect(r.dedicadaMB, 4096);
    expect(r.compartidaMB, 8192);
    expect(r.luidBajo, 0xD1F2);
    expect(r.software, isFalse);
    d.setUint32(304, 2, Endian.little);
    expect(parsearDxgiDesc1(b).software, isTrue);
  });

  test('LectorGpu real devuelve al menos un adaptador', () {
    final p = Pdh(RutasGpu.todas)..recolectar();
    sleep(const Duration(seconds: 1));
    p.recolectar();
    final l = LectorGpu(p);
    final gpus = l.leer();
    p.cerrar();
    l.cerrar();
    // ignore: avoid_print
    for (final g in gpus) { print('${g.nombre} integrada=${g.integrada} carga=${g.cargaPct} mem=${g.memUsadaMB}/${g.memTotalMB} mhz=${g.mhz} temp=${g.tempC} fan=${g.ventiladorRpm}'); }
    expect(gpus, isNotEmpty);
    for (final g in gpus) {
      expect(g.nombre, isNotEmpty);
      if (g.cargaPct != null) expect(g.cargaPct, inInclusiveRange(0, 100));
    }
  }, tags: 'nativo');
}
