import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/lector.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/sensores/discos.dart';
import 'package:monitor_sistema/sensores/gpu.dart';
import 'package:monitor_sistema/sensores/pdh.dart';

/// PDH falso: la potencia de paquete sale de [mw] (null = sin instancia de Energy Meter).
class _PdhFalso implements FuentePdh {
  double? mw;
  @override
  void recolectar() {}
  @override
  double? valor(String ruta) => null;
  @override
  Map<String, double> instancias(String rutaComodin) =>
      rutaComodin == RutasPdh.energia && mw != null ? {'RAPL_Package0_PKG': mw!} : const {};
  @override
  void cerrar() {}
}

class _DiscosRotos extends LectorDiscos {
  @override
  List<DiscoFisico> leer(DateTime ahora) => throw StateError('IOCTL roto');
}

class _GpuRota extends LectorGpu {
  _GpuRota(super.pdh) : super(enumerar: () => const []);
  @override
  List<GpuLeida> leer({bool completo = true}) => throw StateError('D3DKMT roto');
}

void main() {
  group('volcarHistorial', () {
    test('manda «salir» y vuelve en cuanto el lector avisa', () async {
      final control = ReceivePort();
      final avisos = StreamController<String>.broadcast();
      addTearDown(control.close);
      addTearDown(avisos.close);
      final recibidos = <Object?>[];
      control.listen((m) {
        recibidos.add(m);
        if (m == 'salir') avisos.add(historialCerrado);
      });
      final reloj = Stopwatch()..start();
      expect(await volcarHistorial(control.sendPort, avisos.stream, espera: const Duration(seconds: 5)), isTrue);
      expect(reloj.elapsed, lessThan(const Duration(seconds: 2)));
      expect(recibidos, ['salir']);
    });

    test('sin aviso, se rinde al vencer la espera', () async {
      final control = ReceivePort();
      final avisos = StreamController<String>.broadcast();
      addTearDown(control.close);
      addTearDown(avisos.close);
      final reloj = Stopwatch()..start();
      expect(await volcarHistorial(control.sendPort, avisos.stream, espera: const Duration(milliseconds: 100)), isFalse);
      expect(reloj.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 100)));
    });
  });

  test('un sensor que lanza no tumba la lectura: el mapa trae el resto y se anota una vez por fuente', () {
    final pdh = _PdhFalso()..mw = 7000;
    final anotadas = <String>[];
    final l = Lector(pdh: pdh, gpu: _GpuRota(pdh), discos: _DiscosRotos(), anotar: (fuente, _) => anotadas.add(fuente));
    try {
      l.leer();
      final mapa = l.leer();
      for (final k in ['t', 'cpu', 'logicos', 'ram', 'com', 'energia', 'discos', 'hw', 'sen', 'gpus', 'apps', 'ctx']) {
        expect(mapa.containsKey(k), isTrue, reason: k);
      }
      expect(mapa['gpus'], isEmpty);
      final m = Muestra.desde(mapa);
      expect(m.discos.any((d) => d.letras.contains('C')), isTrue, reason: 'las unidades sueltas siguen apareciendo');
      expect(m.potencia, 7);
      expect(anotadas.where((f) => f == 'discos'), hasLength(1));
      expect(anotadas.where((f) => f == 'gpu'), hasLength(1));
    } finally {
      l.cerrar();
    }
  }, tags: ['nativo']);

  test('la potencia se sostiene hasta 2 ticks sin dato antes de quedar en null', () {
    final pdh = _PdhFalso()..mw = 7000;
    final l = Lector(pdh: pdh, gpu: LectorGpu(pdh, enumerar: () => const []), discos: _DiscosRotos(), anotar: (_, _) {});
    try {
      expect(l.leer()['appsFin'], isA<List<String>>()); // el historial marca el fin de una app con esto
      double? pot() => (l.leer()['sen'] as Map)['potencia'] as double?;
      expect(pot(), 7);
      pdh.mw = null;
      expect(pot(), 7);
      expect(pot(), 7);
      expect(pot(), isNull);
      pdh.mw = 8000;
      expect(pot(), 8);
    } finally {
      l.cerrar();
    }
  }, tags: ['nativo']);
}
