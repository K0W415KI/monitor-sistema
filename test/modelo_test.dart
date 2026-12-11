import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/lector.dart';
import 'package:monitor_sistema/modelo.dart';

import 'ayudas.dart';

void main() {
  test('sin las claves nuevas: apps vacía, contexto activo, presión normal', () {
    final m = muestra();
    expect(m.apps, isEmpty);
    expect(m.eventos, isEmpty);
    expect(m.ctx.activo, isTrue);
    expect(m.ctx.pantallaCompleta, isFalse);
    expect(m.ctx.appPrimerPlano, isNull);
    expect(m.presion, Presion.normal);
    expect(m.comprimidaBytes, 0);
    expect(m.batCiclos, isNull);
    expect(m.limiteRend, isNull);
  });

  test('un mapa mínimo, sin hw ni claves nuevas, no revienta', () {
    final mapa = mapaMuestra()..remove('hw')..remove('sen')..remove('gpus');
    final m = Muestra.desde(mapa);
    expect(m.hwOk, isFalse);
    expect(m.cpuTemp, isNull);
    expect(m.fuenteTemp, isNull);
    expect(m.gpu, isNull);
    expect(m.gpus, isEmpty);
    expect(m.potencia, isNull);
  });

  test('con todas las claves arma App, Contexto, sensores y dos placas (la dedicada es gpu)', () {
    final ini = DateTime(2026, 12, 8, 10);
    final app = App(
      clave: 'chrome|0011aabb',
      nombre: 'chrome',
      padre: 'explorer',
      procesos: 12,
      privBytes: 3 << 30,
      wsPrivBytes: 2 << 30,
      cpuPct: 7.5,
      fallosDurosSeg: 3,
      fallosBlandosSeg: 120,
      ioBytesSeg: 4096,
      cpuSeg: 0.3,
      primerPlano: true,
    );
    final ev = EventoProc('cmd|00000000', ini, ini.add(const Duration(seconds: 4)), 0.2, 1 << 20);
    final mapa = mapaMuestra(gpus: [
      {'nombre': 'Intel UHD', 'integrada': true, 'carga': 5.0, 'memUsadaMB': 300.0, 'memTotalMB': 8000.0},
      {'nombre': 'NVIDIA RTX', 'integrada': false, 'carga': 40.0, 'memUsadaMB': 2048.0, 'memTotalMB': 6144.0, 'relojMHz': 1500.0, 'temp': 61.0},
    ]);
    mapa['logicos'] = <double>[10, 96, 99, 50];
    mapa['apps'] = [app.toList()];
    mapa['eventos'] = [ev.toList()];
    mapa['ctx'] = {'activo': false, 'pantallaCompleta': true, 'app': 'chrome', 'clave': 'chrome|0011aabb'};
    mapa['memx'] = {'comprimida': 512 << 20};
    mapa['sen'] = {
      ...(mapa['sen'] as Map<String, Object?>),
      'limiteRend': 82.0,
      'mhzEfectivo': 2900.0,
      'hardRate': 12.0,
      'softRate': 300.0,
      'cola': 3.0,
      'zonaTermica': 45.0,
      'bat': {'desgaste': 10.0, 'wh': 40.0, 'tasaCarga': 20.0, 'tasaDescarga': null, 'ciclos': 312, 'disenoWh': 57.0},
    };
    final m = Muestra.desde(mapa);
    expect(m.apps.single.nombre, 'chrome');
    expect(m.apps.single.padre, 'explorer');
    expect(m.apps.single.primerPlano, isTrue);
    expect(m.eventos.single.app, 'cmd|00000000');
    expect(m.ctx.activo, isFalse);
    expect(m.ctx.pantallaCompleta, isTrue);
    expect(m.ctx.appPrimerPlano, 'chrome');
    expect(m.ctx.claveAdelante, 'chrome|0011aabb');
    expect(m.conApps(const []).ctx.claveAdelante, 'chrome|0011aabb');
    expect(m.comprimidaBytes, 512 << 20);
    expect(m.gpus, hasLength(2));
    expect(m.gpu!.nombre, 'NVIDIA RTX');
    expect(m.gpu!.integrada, isFalse);
    expect(m.gpu!.memTotalMB, 6144);
    expect(m.gpus.first.integrada, isTrue);
    expect(m.limiteRend, 82);
    expect(m.mhzEfectivo, 2900);
    expect(m.hardRate, 12);
    expect(m.softRate, 300);
    expect(m.cola, 3);
    expect(m.zonaTermica, 45);
    expect(m.batCiclos, 312);
    expect(m.batDisenoWh, 57);
    expect(m.batDesgaste, 10);
    expect(m.batTasaCarga, 20);
    expect(m.cpuMaxNucleo, 99);
    expect(m.nucleosSaturados, 2);
    expect(m.fuenteTemp, FuenteTemp.hwinfo);
    expect(m.potencia, 9.4);
  });

  test('sólo una integrada: gpu es esa', () {
    final m = muestra(gpus: [
      {'nombre': 'Intel UHD', 'integrada': true, 'carga': 5.0},
    ]);
    expect(m.gpu!.nombre, 'Intel UHD');
    expect(m.gpu!.integrada, isTrue);
  });

  test('disco con bus, latencia y cola', () {
    final m = muestra(discos: [
      {...discoMap(actividad: 12), 'bus': 'nvme', 'latenciaMs': 0.4, 'cola': 2},
    ]);
    final d = m.discos.single;
    expect(d.bus, 'nvme');
    expect(d.latenciaMs, 0.4);
    expect(d.cola, 2);
    expect(d.actividad, 12);
  });

  test('sin temperatura de HWiNFO no hay fuente', () {
    final m = muestra(temp: null, hwOk: false);
    expect(m.cpuTemp, isNull);
    expect(m.fuenteTemp, isNull);
  });

  test('núcleos de HWiNFO sin reloj (sólo nombre y grados)', () {
    final m = muestra(nucleos: const [
      ['P-core 0', 60.0],
      ['P-core 1', 62.0],
    ]);
    expect(m.nucleos, hasLength(2));
    expect(m.nucleos.first.temp, 60);
    expect(m.nucleos.first.ghz, isNull);
  });

  test('lector real: dos lecturas se leen como Muestra con sensores nativos', () {
    final l = Lector();
    try {
      l.leer();
      final m = Muestra.desde(l.leer());
      expect(m.discos.any((d) => d.letras.contains('C')), isTrue);
      expect(m.ctx, isNotNull);
      expect(m.apps, isNotEmpty);
    } finally {
      l.cerrar();
    }
  }, tags: ['nativo']);
}
