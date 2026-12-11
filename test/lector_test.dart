import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/lector.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/nativo.dart' show NucleoFisico;
import 'package:monitor_sistema/sensores/discos.dart';
import 'package:monitor_sistema/sensores/gpu.dart';
import 'package:monitor_sistema/sensores/pawnio.dart';
import 'package:monitor_sistema/sensores/pdh.dart';

import 'ayudas.dart';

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

class _CompartidaFalsa implements FuenteCompartida {
  @override
  Uint8List? leerBytes() => compartida(marcaMs: 100000);
  @override
  void cerrar() {}
}

/// PawnIO publicando 95 °C con TjMax 110 °C.
class _CompartidaCaliente implements FuenteCompartida {
  @override
  Uint8List? leerBytes() => compartida(marcaMs: 100000, paqueteDc: 950, tjMaxDc: 1100, nucleosDc: const [950]);
  @override
  void cerrar() {}
}

class _DiscosRotos extends LectorDiscos {
  @override
  List<DiscoFisico> leer(DateTime ahora, {List<String>? unidades}) => throw StateError('IOCTL roto');
}

class _GpuRota extends LectorGpu {
  _GpuRota(super.pdh) : super(enumerar: () => const []);
  @override
  List<GpuLeida> leer({bool completo = true}) => throw StateError('D3DKMT roto');
}

/// Lector de mentira para iniciarLector: avisa que arrancó, contesta «pong» y termina con «morir».
void _lectorFalso((SendPort, String?) args) {
  final (salida, _) = args;
  final comandos = ReceivePort();
  salida.send(comandos.sendPort);
  salida.send('hola');
  comandos.listen((m) {
    if (m == 'fallar') throw StateError('error que se escapó');
    if (m == 'morir') Isolate.exit();
    if (m == 'ping') salida.send('pong');
  });
}

void main() {
  test('iniciarLector: un error que se escapa no mata al lector; si el isolate termina, se vuelve a lanzar', () async {
    final (_, control, avisos) = await iniciarLector(principal: _lectorFalso, relanzarTras: const Duration(milliseconds: 10));
    final vistos = <String>[];
    final sub = avisos.listen(vistos.add);
    addTearDown(sub.cancel);
    Future<void> esperar() => Future<void>.delayed(const Duration(milliseconds: 300));
    control.send('fallar');
    control.send('ping');
    await esperar();
    int cuantos(String x) => vistos.where((v) => v == x).length;
    expect(cuantos('pong'), 1, reason: 'errorsAreFatal: false');
    final holas = cuantos('hola');
    control.send('morir');
    await esperar();
    control.send('ping');
    await esperar();
    expect(cuantos('hola'), holas + 1, reason: 'relanzado');
    expect(cuantos('pong'), 2, reason: 'con el mismo control');
  });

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
      expect(mapa['ctx'], contains('clave')); // clave de la app en primer plano (null si no hay)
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
      final primera = l.leer();
      expect(primera['appsFin'], isA<List<String>>()); // el historial marca el fin de una app con esto
      // Procesadores lógicos en cada muestra (aunque falle la lectura por núcleo): el motor los toma de acá y el
      // historial los guarda, así el replay usa los mismos.
      expect(primera['nucleosLogicos'], isA<int>().having((n) => n, 'n', greaterThan(0)));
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

  test('una topología vacía no se guarda: se reintenta; una con núcleos se guarda', () {
    final pdh = _PdhFalso();
    var llamadas = 0;
    var resultado = <NucleoFisico>[];
    final l = Lector(
        pdh: pdh,
        gpu: LectorGpu(pdh, enumerar: () => const []),
        discos: _DiscosRotos(),
        anotar: (_, _) {},
        pawnio: LectorPawnio(abrir: _CompartidaFalsa.new, reloj: () => 101000),
        leerTopologia: () {
          llamadas++;
          return resultado;
        });
    try {
      l.leer();
      expect(llamadas, 1);
      l.leer();
      expect(llamadas, 1, reason: 'dentro de los 60 s no se vuelve a pedir');
      l.reintentoTopologia = Duration.zero;
      l.leer();
      expect(llamadas, 2, reason: 'vacía: se reintenta');
      resultado = const [NucleoFisico(0, [0, 1])];
      l.leer();
      expect(llamadas, 3);
      l.leer();
      l.leer();
      expect(llamadas, 3, reason: 'con núcleos se guarda');
    } finally {
      l.cerrar();
    }
  });

  test('el TjMax de PawnIO se usa para la presión térmica y viaja en la muestra: 95 °C con TjMax 110 no es freno', () {
    final pdh = _PdhFalso();
    final l = Lector(
        pdh: pdh,
        gpu: LectorGpu(pdh, enumerar: () => const []),
        discos: _DiscosRotos(),
        anotar: (_, _) {},
        pawnio: LectorPawnio(abrir: _CompartidaCaliente.new, reloj: () => 101000));
    try {
      late Map<String, Object?> mapa;
      for (var i = 0; i < 12; i++) {
        mapa = l.leer();
      }
      final m = Muestra.desde(mapa);
      expect(m.cpuTemp, 95.0);
      expect(m.tjMax, 110.0);
      expect(m.presion, isNot(Presion.frenando));
    } finally {
      l.cerrar();
    }
  }, tags: ['nativo']);

  test('con PawnIO publicando, los grados del procesador salen de PawnIO y la muestra trae la lectura', () {
    final pdh = _PdhFalso();
    final l = Lector(
        pdh: pdh,
        gpu: LectorGpu(pdh, enumerar: () => const []),
        discos: _DiscosRotos(),
        anotar: (_, _) {},
        pawnio: LectorPawnio(abrir: _CompartidaFalsa.new, reloj: () => 101000));
    try {
      final mapa = l.leer();
      final m = Muestra.desde(mapa);
      expect(m.cpuTemp, 61.0);
      expect(m.fuenteTemp, FuenteTemp.pawnio);
      expect(m.nucleos.first.temp, 60.0);
      expect(LecturaPawnio.desde(mapa['pawnio'])!.paqueteC, 61.0);
    } finally {
      l.cerrar();
    }
  }, tags: ['nativo']);

  group('abrirUriAparte', () {
    test('abre aunque quien llama tenga un archivo abierto en su contexto', () async {
      final dir = Directory.systemTemp.createTempSync('uri');
      final raf = File('${dir.path}/h.bin').openSync(mode: FileMode.write);
      try {
        // El cierre de un lector con el historial abierto: no se puede mandar a otro isolate.
        await expectLater(Isolate.run(() => raf.path.isNotEmpty), throwsA(anything));
        // La función de nivel superior sólo captura la URI y el abridor.
        expect(await abrirUriAparte('https://ejemplo.invalid/', con: _abridorFalso), isTrue);
        expect(await abrirUriAparte('', con: _abridorFalso), isFalse);
      } finally {
        raf.closeSync();
        dir.deleteSync(recursive: true);
      }
    });
  });
}

bool _abridorFalso(String uri) => uri.startsWith('https:');
