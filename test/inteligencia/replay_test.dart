import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/apps_guardadas.dart';
import 'package:monitor_sistema/historial/codec.dart';
import 'package:monitor_sistema/historial/rollups.dart';
import 'package:monitor_sistema/historial/segmentos.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/replay.dart';
import 'package:monitor_sistema/modelo.dart';

import '../ayudas.dart';

const _sep = '/';
const _gb = 1 << 30;

/// Valores de la muestra con el nombre y la cuantización de las columnas del crudo (las que reconstruye el replay).
Map<String, double> _cuantizados(Muestra m) {
  double q(double v, double e) => (v / e).round() * e;
  return {
    'cpu': q(m.cpu, 0.1),
    'ram': q(m.ramPct, 0.1),
    'commit': q(m.comUsada / m.comTotal * 100, 0.1),
    'temp': q(m.cpuTemp!, 0.1),
    'potencia': q(m.potencia!, 0.1),
    'hard': q(m.hardRate!, 1),
    'soft': q(m.softRate!, 1),
    'cola': q(m.cola!, 1),
    'comprimidaMB': q(m.comprimidaBytes / (1 << 20), 1),
    'nucleos': m.nucleosLogicos.toDouble(),
    'nucleosSat': m.nucleosSaturados.toDouble(),
    'usado:C': q((m.discos.first.total - m.discos.first.libre) / _gb, 0.01),
    'latencia': q(m.discos.first.latenciaMs!, 0.01),
    'enchufada': m.enchufada ? 1 : 0,
    'activo': m.ctx.activo ? 1 : 0,
  };
}

String _firma(List<TickReplay> ticks) => [
      for (final x in ticks)
        for (final i in x.incidentes) '${x.t.millisecondsSinceEpoch} ${i.id} ${i.nivel} ${i.desde.millisecondsSinceEpoch} ${i.titulo} ${i.dato} ${i.confianza} ${i.causa?.app} ${i.objetivo?.clave} ${i.objetivo?.enAviso} ${i.objetivo?.automatico}'
    ].join('\n');

void main() {
  // Día anterior (25 h, sólo en memoria) para que la base termine de aprender y día grabado con `Almacen`.
  final previo = DateTime(2026, 12, 8, 23);
  final dia = DateTime(2026, 12, 10);
  late Directory dir;
  late List<Map<String, Object?>> grabados;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('replay_');
    grabados = diasSinteticos(dia, const Duration(days: 1), semilla: 3).toList();
    grabar(dir, grabados);
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  Iterable<Muestra> previas() => diasSinteticos(previo, dia.difference(previo), semilla: 2).map(Muestra.desde);

  test('muestrasDesde: la misma cantidad de ticks, los mismos valores cuantizados y las apps de la vista guardada', () {
    final repro = muestrasDesde(dir).toList();
    expect(repro, hasLength(grabados.length));
    final vivo = AppsComoGuardadas();
    for (var i = 0; i < grabados.length; i++) {
      final m = Muestra.desde(grabados[i]);
      final r = repro[i];
      expect(r.hora, m.hora);
      final a = _cuantizados(m), b = _cuantizados(r);
      for (final k in a.keys) {
        expect(b[k], closeTo(a[k]!, 1e-6), reason: 'tick $i, $k');
      }
      expect(r.ramTotal, m.ramTotal, reason: 'tick $i');
      expect(r.comTotal, m.comTotal, reason: 'tick $i');
      expect(r.discos.first.bus, 'nvme');
      String f(List<App> l) => [for (final x in l) '${x.clave} ${x.cpuPct} ${x.privBytes} ${x.wsPrivBytes} ${x.primerPlano}'].join(';');
      expect(f(r.apps), f(vivo.aplicar(m).apps), reason: 'tick $i');
    }
  });

  test('muestrasDesde filtra por desde y hasta', () {
    final desde = dia.add(const Duration(hours: 3)), hasta = dia.add(const Duration(hours: 4));
    final l = muestrasDesde(dir, desde: desde, hasta: hasta).toList();
    expect(l.first.hora, desde);
    expect(l.last.hora, hasta);
    expect(l, hasLength(1801));
  });

  test('5 escalones de CPU de +50 puntos y 2 min con la base aprendida: recall >= 0,8 y <= 2 falsas alarmas por día', () async {
    final inyecciones = [
      for (final h in const [2, 7, 11, 15, 21]) Escalon('cpu', 50, Duration(hours: h), const Duration(minutes: 2)),
    ];
    final detector = <TickReplay>[];
    final ticks =
        await reproducir([...previas(), ...muestrasDesde(dir)], datos: dir, inyecciones: inyecciones, inicio: dia, detector: detector);
    final m = evaluarDeteccion(ticks, eventosDe(inyecciones), const Duration(days: 1), inicio: dia);
    expect(m.recall, greaterThanOrEqualTo(0.8), reason: '$m');
    expect(m.falsasPorDia, lessThanOrEqualTo(2), reason: '$m');
    expect(m.demoraMediana, lessThan(const Duration(minutes: 2)), reason: '$m');
    // El detector estadístico solo (sin reglas de piso ni proyecciones): un tick por muestra, ids propios y el mismo
    // recall en escalones de +50 (no llegan a la sobrecarga absoluta).
    expect(detector, hasLength(ticks.length));
    expect({for (final x in detector) for (final i in x.incidentes) i.id}, everyElement(startsWith('estadistico:')));
    final md = evaluarDeteccion(detector, eventosDe(inyecciones), const Duration(days: 1), inicio: dia);
    expect(md.recall, greaterThanOrEqualTo(0.8), reason: '$md');
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('dos corridas del replay dan incidentes idénticos', () async {
    // Sin la base aprendida: inyecciones que disparan las reglas absolutas (sobrecarga, piso y presión crítica).
    final iny = [Escalon('cpu', 90, const Duration(hours: 1), const Duration(minutes: 3)), Rampa('commit', 5, const Duration(hours: 2), const Duration(minutes: 12))];
    Future<String> correr() async =>
        _firma(await reproducir(muestrasDesde(dir, hasta: dia.add(const Duration(hours: 3))), datos: dir, inyecciones: iny, inicio: dia));
    final a = await correr(), b = await correr();
    expect(a, contains('cpu:'));
    expect(a, contains('memoria:'));
    expect(b, a);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('con la autoevaluación nocturna (cruzando las 03:00) dos corridas dan incidentes idénticos', () async {
    // La evaluación se pide con la hora de la muestra y se espera en cada tick: aunque tarde distinto en cada corrida,
    // se aplica en el mismo tick. No escribe evaluacion.json en la carpeta reproducida.
    final desde = dia.add(const Duration(hours: 2, minutes: 40));
    final iny = [Escalon('cpu', 90, const Duration(minutes: 10), const Duration(minutes: 3)), Escalon('cpu', 90, const Duration(minutes: 30), const Duration(minutes: 3))];
    Future<(String, List<DateTime>)> correr(Duration demora) async {
      final llamadas = <DateTime>[];
      final ticks = await reproducir(muestrasDesde(dir, desde: desde, hasta: dia.add(const Duration(hours: 3, minutes: 20))),
          datos: dir, inyecciones: iny, inicio: desde, evaluador: (ruta, ahora, escalas) async {
        llamadas.add(ahora);
        await Future<void>.delayed(demora);
        return evaluacionHasta(ruta, ahora, escalas);
      });
      return (_firma(ticks), llamadas);
    }

    final (a, la) = await correr(Duration.zero);
    final (b, lb) = await correr(const Duration(milliseconds: 300));
    expect(la, hasLength(1));
    expect(la.single.hour, 3, reason: 'hora de la muestra, no del reloj de pared');
    expect(lb, la);
    expect(a, contains('cpu:'));
    expect(b, a);
    expect(File('${dir.path}${Platform.pathSeparator}evaluacion.json').existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('una rampa de commit que llega al 100 % abre un incidente de memoria antes de llegar', () async {
    final desde = dia.add(const Duration(hours: 9)), hasta = dia.add(const Duration(hours: 10));
    final rampa = Rampa('commit', 3, const Duration(minutes: 10), const Duration(minutes: 40));
    // Cuándo llega al 100 % (con el commit de cada muestra, ya inyectado).
    DateTime? lleno;
    for (final m in muestrasDesde(dir, desde: desde, hasta: hasta)) {
      final x = rampa.aplicar(m, m.hora.difference(desde));
      if (x.comUsada >= x.comTotal) {
        lleno = x.hora;
        break;
      }
    }
    expect(lleno, isNotNull, reason: 'la rampa llega al 100 %');
    final ticks = await reproducir(muestrasDesde(dir, desde: desde, hasta: hasta), datos: dir, inyecciones: [rampa], inicio: desde);
    final primero = ticks.firstWhere((x) => x.incidentes.any((i) => i.tipo == TipoIncidente.memoria), orElse: () => (t: hasta, incidentes: const []));
    expect(primero.t.isBefore(lleno!), isTrue, reason: 'abre a las ${primero.t}, llega al 100 % a las $lleno');
    final m = evaluarDeteccion(ticks, eventosDe([rampa]), hasta.difference(desde), inicio: desde);
    expect(m.recall, 1, reason: '$m');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('inyecciones: escalón, rampa y pico sólo dentro de su ventana', () {
    final m = muestra(cpu: 20, ramPct: 40);
    final e = Escalon('cpu', 50, const Duration(minutes: 1), const Duration(minutes: 2));
    expect(e.aplicar(m, Duration.zero).cpu, 20);
    expect(e.aplicar(m, const Duration(minutes: 2)).cpu, 70);
    expect(e.aplicar(m, const Duration(minutes: 3)).cpu, 20);
    expect(Escalon('cpu', 95, Duration.zero, const Duration(minutes: 1)).aplicar(m, Duration.zero).cpu, 100);
    final r = Rampa('commit', 2, Duration.zero, const Duration(minutes: 10));
    final c0 = m.comUsada / m.comTotal * 100;
    expect(r.aplicar(m, const Duration(minutes: 5)).comUsada / m.comTotal * 100, closeTo(c0 + 10, 0.01));
    expect(Pico('cpu', 100, Duration.zero, const Duration(seconds: 10)).aplicar(m, const Duration(seconds: 8)).cpu, 100);
    expect(Pico('cpu', 100, Duration.zero, const Duration(seconds: 10)).aplicar(m, const Duration(seconds: 10)).cpu, 20);
    expect(Escalon('ram', 10, Duration.zero, const Duration(minutes: 1)).aplicar(m, Duration.zero).ramPct, closeTo(50, 0.01));
    // Los picos no son eventos a detectar; escalones y rampas sí, con el tipo de su columna.
    expect(eventosDe([e, r, Pico('cpu', 100, Duration.zero, const Duration(seconds: 10))]),
        [(const Duration(minutes: 1), const Duration(minutes: 2), TipoIncidente.cpu), (Duration.zero, const Duration(minutes: 10), TipoIncidente.memoria)]);
  });

  test('parsearInyeccion: escalon:cpu:+50:120s@3600s, rampa y pico', () {
    final e = parsearInyeccion('escalon:cpu:+50:120s@3600s') as Escalon;
    expect((e.columna, e.delta, e.duracion, e.inicio), ('cpu', 50.0, const Duration(minutes: 2), const Duration(hours: 1)));
    final r = parsearInyeccion('rampa:commit:+2:15m@2h') as Rampa;
    expect((r.columna, r.porMinuto, r.duracion, r.inicio), ('commit', 2.0, const Duration(minutes: 15), const Duration(hours: 2)));
    final p = parsearInyeccion('pico:cpu:100:10s@90s') as Pico;
    expect((p.columna, p.valor, p.duracion, p.inicio), ('cpu', 100.0, const Duration(seconds: 10), const Duration(seconds: 90)));
    expect(() => parsearInyeccion('escalon:cpu'), throwsFormatException);
  });

  test('evaluarDeteccion: verdaderos, falsos, perdidos y demora', () {
    final t0 = DateTime(2026, 12, 10);
    Incidente inc(String id, TipoIncidente t, int minDesde) =>
        Incidente(id: id, tipo: t, nivel: Nivel.advertencia, desde: t0.add(Duration(minutes: minDesde)), titulo: '', dato: '');
    final ticks = <TickReplay>[
      for (var s = 0; s < 4 * 3600; s += 60)
        (
          t: t0.add(Duration(seconds: s)),
          incidentes: [
            if (s >= 61 * 60 && s <= 64 * 60) inc('cpu:', TipoIncidente.cpu, 61), // evento 1, 1 min tarde
            if (s >= 150 * 60 && s <= 155 * 60) inc('memoria:', TipoIncidente.memoria, 150), // falsa
          ],
        ),
    ];
    final m = evaluarDeteccion(
        ticks,
        [
          (const Duration(hours: 1), const Duration(minutes: 2), TipoIncidente.cpu),
          (const Duration(hours: 3), const Duration(minutes: 2), TipoIncidente.cpu), // perdido
        ],
        const Duration(hours: 4),
        inicio: t0);
    expect((m.verdaderos, m.falsos, m.perdidos), (1, 1, 1));
    expect(m.precision, 0.5);
    expect(m.recall, 0.5);
    expect(m.falsasPorDia, 6);
    expect(m.demoraMediana, const Duration(minutes: 1));
  });

  test('evaluarDeteccion: un episodio que ya estaba abierto antes del evento no lo detecta', () {
    final t0 = DateTime(2026, 12, 10);
    Incidente inc(DateTime desde) => Incidente(id: 'cpu:', tipo: TipoIncidente.cpu, nivel: Nivel.advertencia, desde: desde, titulo: '', dato: '');
    // Abierto desde los 50 min (10 min antes del evento de la hora 1) y sigue durante el evento; otro, desde antes del
    // inicio evaluado, sigue durante el evento de la hora 2. Ninguno cuenta: los dos eventos quedan perdidos.
    final antes = t0.subtract(const Duration(minutes: 5));
    final ticks = <TickReplay>[
      for (var s = 0; s < 3 * 3600; s += 60)
        (
          t: t0.add(Duration(seconds: s)),
          incidentes: [
            if (s >= 50 * 60 && s <= 64 * 60) inc(t0.add(const Duration(minutes: 50))),
            if (s <= 125 * 60) inc(antes),
          ],
        ),
    ];
    final m = evaluarDeteccion(
        ticks,
        [
          (const Duration(hours: 1), const Duration(minutes: 2), TipoIncidente.cpu),
          (const Duration(hours: 2), const Duration(minutes: 2), TipoIncidente.cpu),
        ],
        const Duration(hours: 3),
        inicio: t0);
    expect((m.verdaderos, m.falsos, m.perdidos), (0, 2, 2), reason: '$m');
    // Dentro del margen (abre 4 s antes del inicio del evento, el redondeo de un tick): sí cuenta.
    final cerca = <TickReplay>[
      for (var s = 3596; s < 3700; s += 2)
        (t: t0.add(Duration(seconds: s)), incidentes: [inc(t0.add(const Duration(seconds: 3596)))]),
    ];
    final c = evaluarDeteccion(cerca, [(const Duration(hours: 1), const Duration(minutes: 2), TipoIncidente.cpu)], const Duration(hours: 3),
        inicio: t0);
    expect((c.verdaderos, c.perdidos), (1, 0), reason: '$c');
  });

  test('un archivo viejo (sin las columnas nuevas) se reproduce con valores por omisión', () {
    final viejo = Directory.systemTemp.createTempSync('replay_viejo_');
    addTearDown(() => viejo.deleteSync(recursive: true));
    final t0 = DateTime(2026, 11, 20, 10);
    final columnas = [
      for (final (n, e) in const [('cpu', 0.1), ('ram', 0.1), ('commit', 0.1), ('hard', 1.0), ('cola', 1.0), ('usado:C', 0.01), ('latencia:0', 0.01)]) Columna(n, e)
    ];
    final tiempos = [for (var i = 0; i < 30; i++) t0.add(Duration(seconds: 2 * i)).millisecondsSinceEpoch];
    final bloque = BloqueCrudo(
      tiemposMs: tiempos,
      columnas: columnas,
      valores: [
        for (final v in const [35.0, 60.0, 50.0, 10.0, 2.0, 300.0, 0.08]) [for (var i = 0; i < 30; i++) v]
      ],
      apps: [for (var i = 0; i < 30; i++) <List<num>>[]],
    );
    final crudo = Directory('${viejo.path}${_sep}crudo')..createSync();
    final e = EscritorSegmento(File('${crudo.path}${_sep}2026-11-20.seg'), nivel: Niveles.crudo);
    e.agregar(TipoRegistro.crudo, codificarBloque(bloque));
    e.cerrar();
    final l = muestrasDesde(viejo).toList();
    expect(l, hasLength(30));
    final m = l.first;
    expect(m.cpu, 35);
    expect(m.nucleosLogicos, nucleosPorOmision);
    expect(m.ramTotal, ramTotalPorOmisionMB * (1 << 20));
    expect(m.ramPct, closeTo(60, 0.01));
    expect(m.comUsada / m.comTotal * 100, closeTo(50, 0.01));
    expect(m.discos.single.latenciaMs, closeTo(0.08, 1e-9)); // el disco de C toma la latencia del único disco
    expect(m.discos.single.letras, ['C']);
    expect(m.enchufada, isTrue);
    expect(m.ctx.activo, isTrue);
    expect(m.cpuTemp, isNull);
  });
}
