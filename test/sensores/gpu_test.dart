import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/sensores/gpu.dart';
import 'package:monitor_sistema/sensores/pdh.dart';

class _FalsaPdh implements FuentePdh {
  final Map<String, Map<String, double>> inst;
  _FalsaPdh(this.inst);
  @override
  void recolectar() {}
  @override
  double? valor(String ruta) => null;
  @override
  Map<String, double> instancias(String ruta) => inst[ruta] ?? const {};
  @override
  void cerrar() {}
}

String _mot(int luid, int eng, String tipo, [int pid = 1]) => 'pid_${pid}_luid_0x00000000_0x${luid.toRadixString(16).padLeft(8, '0')}_phys_0_eng_${eng}_engtype_$tipo';
String _mem(int luid) => 'luid_0x00000000_0x${luid.toRadixString(16).padLeft(8, '0')}_phys_0';
AdaptadorDxgi _ad(String n, int luid, {int ded = 128}) => AdaptadorDxgi(n, ded, 16000, 0, luid);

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

  group('leer() con PDH falso', () {
    const mb = 1024 * 1024;
    test('dos adaptadores con el mismo nombre y contadores se conservan los dos', () {
      final p = _FalsaPdh({
        RutasGpu.motores: {_mot(0x10, 0, '3D'): 40, _mot(0x20, 0, '3D'): 10},
        RutasGpu.compartida: {_mem(0x10): 100.0 * mb, _mem(0x20): 50.0 * mb},
      });
      final l = LectorGpu(p, enumerar: () => [_ad('Igual', 0x10), _ad('Igual', 0x20)]);
      final r = l.leer();
      l.cerrar();
      expect(r.map((g) => g.cargaPct), [40, 10]);
      expect(r.map((g) => g.memUsadaMB), [100, 50]);
    });

    test('el adaptador sin ningún contador y con nombre repetido se descarta', () {
      final p = _FalsaPdh({
        RutasGpu.motores: {_mot(0x10, 0, '3D'): 5},
        RutasGpu.compartida: {_mem(0x10): 1.0 * mb},
      });
      final l = LectorGpu(p, enumerar: () => [_ad('Igual', 0x10), _ad('Igual', 0x30), _ad('Otra', 0x40)]);
      final r = l.leer();
      l.cerrar();
      expect(r.map((g) => g.nombre), ['Igual', 'Otra']);
    });

    test('discreta usa memoria dedicada y completo:false reutiliza la carga', () {
      final datos = <String, Map<String, double>>{
        RutasGpu.motores: {_mot(0x10, 0, '3D'): 20, _mot(0x10, 0, '3D', 2): 30, _mot(0x10, 5, 'Copy'): 70},
        RutasGpu.dedicada: {_mem(0x10): 2048.0 * mb},
      };
      final p = _FalsaPdh(datos);
      final l = LectorGpu(p, enumerar: () => [_ad('Discreta', 0x10, ded: 8192)]);
      var r = l.leer().single;
      expect(r.integrada, isFalse);
      expect(r.cargaPct, 70);
      expect(r.memUsadaMB, 2048);
      expect(r.memTotalMB, 8192);
      datos[RutasGpu.motores] = {_mot(0x10, 0, '3D'): 1};
      datos[RutasGpu.dedicada] = {_mem(0x10): 1024.0 * mb};
      r = l.leer(completo: false).single;
      expect(r.cargaPct, 70, reason: 'no relee GPU Engine');
      expect(r.memUsadaMB, 1024);
      expect(l.leer().single.cargaPct, 1);
      l.cerrar();
      l.cerrar(); // idempotente
    });

    test('una enumeración vacía se reintenta a los 60 s y la buena se renueva a los 10 minutos', () {
      var llamadas = 0;
      var hora = DateTime(2026, 1, 1);
      final l = LectorGpu(_FalsaPdh({}), enumerar: () => ++llamadas == 1 ? [] : [_ad('A', 1)], ahora: () => hora);
      expect(l.leer(), isEmpty);
      hora = hora.add(const Duration(seconds: 2));
      expect(l.leer(), isEmpty, reason: 'la vacía se guarda 60 s');
      hora = hora.add(const Duration(seconds: 57));
      expect(l.leer(), isEmpty);
      expect(llamadas, 1);
      hora = hora.add(const Duration(seconds: 1));
      expect(l.leer(), hasLength(1));
      expect(llamadas, 2);
      l.leer();
      expect(llamadas, 2);
      hora = hora.add(const Duration(minutes: 11));
      l.leer();
      expect(llamadas, 3);
      l.cerrar();
    });
  });
}

