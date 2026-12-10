import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/autoevaluacion.dart';
import 'package:monitor_sistema/inteligencia/deteccion.dart';
import 'package:monitor_sistema/inteligencia/lineas_base.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/pronostico.dart';
import 'package:monitor_sistema/inteligencia/senales.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/reglas.dart';
import 'package:monitor_sistema/simulacion.dart';
import 'package:monitor_sistema/textos.dart';

import '../ayudas.dart';

/// Sin autoevaluación nocturna (tarea 16): estas pruebas borran su carpeta temporal al terminar.
Future<Map<String, ResultadoEvaluacion>?> _sinEvaluar(String _, DateTime _, Map<String, double> _) async => null;

const _gb = 1 << 30;
const _paso = Duration(seconds: 2);

/// Jueves 10/12/2026, 10:00.
final _t0 = DateTime(2026, 12, 10, 10);
var _ahora = _t0;

Muestra _m(DateTime t,
    {double cpu = 20,
    double commit = 0.33,
    double hard = 0,
    double? temp = 50,
    double potencia = 10,
    double ramPct = 40,
    List<Map<String, Object?>>? discos}) {
  final m = mapaMuestra(cpu: cpu, hora: t, temp: temp, potencia: potencia, ramPct: ramPct, discos: discos);
  m['com'] = [(24 * _gb * commit).round(), 24 * _gb];
  (m['sen'] as Map)['hardRate'] = hard;
  m['ctx'] = {'activo': true, 'pantallaCompleta': false};
  return Muestra.desde(m);
}

/// Carpeta con `lineas-base.bin` aprendido durante 73 h (una muestra por minuto): CPU 20 ± 2 %, 50 °C, 10 W.
late Directory _aprendida;

Directory _crearAprendida() {
  final dir = Directory.systemTemp.createTempSync('motor_test_');
  final lb = LineasBase(reloj: () => _t0);
  final calc = CalculadorSenales(nucleos: 4);
  final r = math.Random(7);
  for (var t = _t0.subtract(const Duration(hours: 73)); t.isBefore(_t0); t = t.add(const Duration(minutes: 1))) {
    final m = _m(t, cpu: 20 + r.nextDouble() * 4 - 2, temp: 50 + r.nextDouble() * 2 - 1, potencia: 10 + r.nextDouble() - 0.5);
    lb.agregar(m, calc.calcular(m));
  }
  expect(lb.aprendiendo, isNull);
  File('${dir.path}${Platform.pathSeparator}lineas-base.bin').writeAsBytesSync(lb.guardar());
  return dir;
}

Future<MotorInteligente> _aprendido() async {
  _ahora = _t0;
  final dir = Directory.systemTemp.createTempSync('motor_copia_');
  File('${_aprendida.path}${Platform.pathSeparator}lineas-base.bin').copySync('${dir.path}${Platform.pathSeparator}lineas-base.bin');
  final mo = MotorInteligente(evaluador: _sinEvaluar, datos: dir, reloj: () => _ahora);
  await mo.cargar();
  expect(mo.aprendiendo, isNull);
  return mo;
}

class _SinPiso extends ReglasDePiso {
  @override
  List<Incidente> actualizar(Muestra m) => const [];
}

/// Reloj de muestras: cada `tick` avanza 2 s (o lo que se pida) y procesa una muestra.
class _Guion {
  final MotorInteligente motor;
  final _r = math.Random(3);
  DateTime t;
  List<Incidente> ultimo = const [];
  _Guion(this.motor, [DateTime? desde]) : t = desde ?? _t0;

  List<Incidente> tick(
      {double cpu = 20, double ruido = 2, double commit = 0.33, double hard = 0, double ramPct = 40, double potencia = 10, Duration paso = _paso, List<Map<String, Object?>>? discos}) {
    t = t.add(paso);
    _ahora = t;
    return ultimo = motor.actualizar(_m(t,
        cpu: cpu + (_r.nextDouble() * 2 - 1) * ruido, commit: commit, hard: hard, ramPct: ramPct, potencia: potencia, discos: discos));
  }

  Incidente? de(String id) => ultimo.where((i) => i.id == id).firstOrNull;
}

void main() {
  setUpAll(() => _aprendida = _crearAprendida());
  tearDownAll(() => _aprendida.deleteSync(recursive: true));

  test('escalón sostenido de CPU 20 → 70 % con base aprendida abre un incidente cpu entre 55 y 70 s (z tope 5, 1.17)', () async {
    final g = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      expect(g.tick(), isEmpty);
    }
    final inicio = g.t;
    DateTime? abierto;
    for (var i = 0; i < 60 && abierto == null; i++) {
      if (g.tick(cpu: 70).any((x) => x.tipo == TipoIncidente.cpu)) abierto = g.t;
    }
    expect(abierto, isNotNull);
    expect(abierto!.difference(inicio).inSeconds, inInclusiveRange(55, 70));
    final i = g.de('cpu:')!;
    expect(i.nivel, Nivel.advertencia);
    expect(i.titulo, Tx.cpuAlta);
    expect(i.dato, contains(Tx.habitual('20 %')));
    expect(i.confianza, Confianza.baja);
    expect(i.serie, isNotEmpty);
    expect(g.motor.ultimoTick, greaterThan(Duration.zero));
  });

  test('una serie que aparece después del aprendizaje espera min(24 h, lo observado) de base antes de detectar', () async {
    // 73 h aprendidas sin temperatura (sin sensor); después aparece y queda alta y variable: no avisa a los 30 min.
    final dir = Directory.systemTemp.createTempSync('motor_tarde_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final lb = LineasBase(reloj: () => _t0);
    final calc = CalculadorSenales(nucleos: 4);
    final r = math.Random(7);
    for (var t = _t0.subtract(const Duration(hours: 73)); t.isBefore(_t0); t = t.add(const Duration(minutes: 1))) {
      final m = _m(t, cpu: 20 + r.nextDouble() * 4 - 2, temp: null, potencia: 10 + r.nextDouble() - 0.5);
      lb.agregar(m, calc.calcular(m));
    }
    expect(lb.aprendiendo, isNull);
    File('${dir.path}${Platform.pathSeparator}lineas-base.bin').writeAsBytesSync(lb.guardar());
    _ahora = _t0;
    final mo = MotorInteligente(evaluador: _sinEvaluar, datos: dir, reloj: () => _ahora, piso: _SinPiso());
    await mo.cargar();
    var t = _t0;
    // 40 min a 60 °C (la base nueva aprende eso), después 85 °C sostenidos: sin la espera abriría «Temperatura alta».
    for (var i = 0; i < 40 * 30; i++) {
      mo.actualizar(_m(t = t.add(_paso), temp: 60 + r.nextDouble()));
    }
    expect(mo.lineasBase.nacioTarde('temp'), isTrue);
    expect(mo.lineasBase.nacioTarde('cpu'), isFalse);
    for (var i = 0; i < 10 * 30; i++) {
      _ahora = t = t.add(_paso);
      expect(mo.actualizar(_m(t, temp: 85)).where((x) => x.id == 'temperatura:'), isEmpty, reason: 'a ${t.difference(_t0)}');
    }
  });

  test('un escalón que sube CPU y potencia a la vez es un solo incidente, con el texto de la CPU', () async {
    final g = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      g.tick();
    }
    final vistos = <String>{};
    for (var i = 0; i < 150; i++) {
      vistos.addAll(g.tick(cpu: 70, potencia: 40).map((x) => x.id));
    }
    expect(vistos, {'cpu:'});
    final i = g.de('cpu:')!;
    expect(i.titulo, Tx.cpuAlta);
    expect(i.medida, isNull);
  });

  test('la primera muestra de la sesión cuenta como un intervalo nominal en la base (corte)', () async {
    final mo = await _aprendido();
    final antes = mo.lineasBase.horasObservadas;
    // Lo aprendido termina en _t0 − 1 min; la app vuelve a abrir 4 min después (menos que el hueco máximo de la base).
    mo.actualizar(_m(_t0.add(const Duration(minutes: 3))));
    expect((mo.lineasBase.horasObservadas - antes) * 3600, closeTo(U.intervaloDefecto, 0.01));
  });

  test('una banda o un ACI no finitos no rompen el guardado: cada archivo se escribe por su lado', () async {
    final mo = await _aprendido();
    mo.aci['commit'] = Aci(gamma: double.nan)..registrar(1, 0, 2);
    final g = _Guion(mo);
    for (var i = 0; i < 30; i++) {
      g.tick();
    }
    expect(mo.pendientesAci('commit'), 0, reason: 'una banda con lo/hi no finitos no se guarda');
    final dir = mo.datos!;
    for (final n in const [archivoLineasBase, archivoEstadoMotor]) {
      final f = File('${dir.path}${Platform.pathSeparator}$n');
      if (f.existsSync()) f.deleteSync();
    }
    await mo.guardar();
    expect(File('${dir.path}${Platform.pathSeparator}$archivoLineasBase').existsSync(), isTrue);
  });

  test('pico de 10 s al 95 % no abre nada', () async {
    final g = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      g.tick();
    }
    for (var i = 0; i < 5; i++) {
      expect(g.tick(cpu: 95, ruido: 0), isEmpty);
    }
    for (var i = 0; i < 90; i++) {
      expect(g.tick(), isEmpty);
    }
  });

  test('aprendiendo: CPU 90 % sostenida abre el crítico del piso; un 20 → 60 % no abre nada', () {
    final g = _Guion(MotorInteligente(reloj: () => _ahora));
    expect(g.motor.aprendiendo, isNotNull);
    for (var i = 0; i < 20; i++) {
      g.tick(cpu: 90, ruido: 0);
    }
    expect(g.de('cpu:')?.nivel, Nivel.critico);

    final h = _Guion(MotorInteligente(reloj: () => _ahora));
    for (var i = 0; i < 30; i++) {
      expect(h.tick(), isEmpty);
    }
    for (var i = 0; i < 150; i++) {
      expect(h.tick(cpu: 60), isEmpty);
    }
    expect(h.motor.aprendiendo, isNotNull);
  });

  test('commit 90 % con 800 lecturas/s durante 3 muestras abre memoria advertencia; commit 96 % abre crítico', () {
    final g = _Guion(MotorInteligente(reloj: () => _ahora));
    expect(g.tick(commit: 0.9, hard: 800), isEmpty);
    expect(g.tick(commit: 0.9, hard: 800), isEmpty);
    g.tick(commit: 0.9, hard: 800);
    final i = g.de('memoria:')!;
    expect(i.nivel, Nivel.advertencia);
    expect(i.tipo, TipoIncidente.memoria);
    expect(i.titulo, Tx.presionMemoria);

    final h = _Guion(MotorInteligente(reloj: () => _ahora));
    h.tick(commit: 0.96);
    expect(h.de('memoria:')?.nivel, Nivel.critico);
  });

  test('la línea base no se mueve mientras la alarma está abierta', () async {
    final g = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      g.tick();
    }
    while (g.de('cpu:') == null) {
      g.tick(cpu: 70);
    }
    final lb = g.motor.lineasBase;
    expect(lb.congelada('cpu'), isTrue);
    final media = lb.media('cpu');
    for (var i = 0; i < 150; i++) {
      g.tick(cpu: 70);
    }
    expect(lb.media('cpu'), media);
    expect(g.de('cpu:'), isNotNull);
    // Vuelve a lo normal: cierra, descongela y la base sigue aprendiendo.
    var n = 0;
    while (g.de('cpu:') != null && n++ < 100) {
      g.tick();
    }
    expect(g.de('cpu:'), isNull);
    expect(lb.congelada('cpu'), isFalse);
    for (var i = 0; i < 10; i++) {
      g.tick();
    }
    expect(lb.media('cpu'), isNot(media));
  });

  test('congelarApps: la base del programa en curso no aprende, tampoco tras recargar o borrar; al soltarlo, sí', () async {
    _ahora = _t0;
    final mo = MotorInteligente(evaluador: _sinEvaluar, reloj: () => _ahora);
    void ticks(int n, double cpu) {
      for (var i = 0; i < n; i++) {
        _ahora = _ahora.add(_paso);
        final m = mapaMuestra(cpu: cpu, hora: _ahora);
        m['apps'] = [
          ['x|1', 'x', null, 1, 200 << 20, 200 << 20, cpu, 0.0, 0.0, 0.0, 0.0, false]
        ];
        mo.actualizar(Muestra.desde(m));
      }
    }

    ticks(60, 20);
    final lb = mo.lineasBase;
    (double?, double?) base() => (lb.media('app:x|1:cpu'), lb.media('app:x|1:priv'));
    final antes = base();
    expect(antes.$1, isNotNull);
    mo.congelarApps({'x|1'});
    ticks(60, 5);
    expect(base(), antes);
    lb.cargar(lb.guardar());
    ticks(60, 5);
    expect(base(), antes);
    await mo.reiniciar();
    ticks(60, 5);
    expect(lb.minutos('app:x|1:cpu') ?? 0, 0);
    mo.congelarApps(const {});
    ticks(60, 5);
    expect(lb.media('app:x|1:cpu'), closeTo(5, 0.5));
  });

  test('un tick con 3 h de hueco no abre ni cierra incidentes', () async {
    // Con la alarma pendiente (20 s de escalón), el hueco reinicia la cuenta: no abre en el hueco ni enseguida.
    final g = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      g.tick();
    }
    for (var i = 0; i < 18; i++) {
      expect(g.tick(cpu: 70), isEmpty);
    }
    expect(g.tick(cpu: 70, paso: const Duration(hours: 3)), isEmpty);
    for (var i = 0; i < 10; i++) {
      expect(g.tick(cpu: 70), isEmpty);
    }

    // Con la alarma abierta, el hueco (aunque el valor vuelva a lo normal) no la cierra ni cambia id y desde.
    final h = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      h.tick();
    }
    while (h.de('cpu:') == null) {
      h.tick(cpu: 70);
    }
    final antes = h.de('cpu:')!;
    h.tick(cpu: 20, paso: const Duration(hours: 3));
    expect(h.de('cpu:')?.desde, antes.desde);
    h.tick(cpu: 70);
    expect(h.de('cpu:')?.desde, antes.desde);
  });

  test('cerrado y reabierto a los 60 s conserva id y desde; a los 5 min no reaparece por el enfriamiento', () {
    final g = _Guion(MotorInteligente(reloj: () => _ahora));
    for (var i = 0; i < 3; i++) {
      g.tick(commit: 0.9, hard: 800);
    }
    final primero = g.de('memoria:')!;
    while (g.de('memoria:') != null) {
      g.tick(commit: 0.5);
    }
    final cierre = g.t;
    while (g.t.difference(cierre) < const Duration(seconds: 58)) {
      g.tick(commit: 0.5);
    }
    for (var i = 0; i < 3; i++) {
      g.tick(commit: 0.9, hard: 800);
    }
    final reabierto = g.de('memoria:')!;
    expect(reabierto.id, primero.id);
    expect(reabierto.desde, primero.desde);

    while (g.de('memoria:') != null) {
      g.tick(commit: 0.5);
    }
    final cierre2 = g.t;
    while (g.t.difference(cierre2) < const Duration(minutes: 5)) {
      g.tick(commit: 0.5);
    }
    for (var i = 0; i < 20; i++) {
      expect(g.tick(commit: 0.9, hard: 800), isEmpty);
    }
    // Pasado el enfriamiento, el mismo episodio sale.
    while (g.t.difference(cierre2) < const Duration(minutes: 10, seconds: 2)) {
      g.tick(commit: 0.9, hard: 800);
    }
    expect(g.de('memoria:'), isNotNull);
  });

  test('cuarta advertencia nueva en la misma hora no sale; un crítico sí', () {
    final g = _Guion(MotorInteligente(reloj: () => _ahora));
    final inicio = g.t;
    for (var episodio = 0; episodio < 4; episodio++) {
      while (g.t.difference(inicio) < Duration(minutes: 11 * episodio)) {
        g.tick(commit: 0.5);
      }
      for (var i = 0; i < 3; i++) {
        g.tick(commit: 0.9, hard: 800);
      }
      if (episodio < 3) {
        expect(g.de('memoria:')?.nivel, Nivel.advertencia, reason: 'episodio ${episodio + 1}');
      } else {
        expect(g.ultimo, isEmpty);
        for (var i = 0; i < 10; i++) {
          expect(g.tick(commit: 0.9, hard: 800), isEmpty);
        }
      }
      for (var i = 0; i < 5 && episodio < 3; i++) {
        g.tick(commit: 0.5);
      }
    }
    g.tick(commit: 0.96, hard: 800);
    expect(g.de('memoria:')?.nivel, Nivel.critico);
  });

  test('el incidente del piso nunca desaparece en la mezcla', () {
    final g = _Guion(MotorInteligente(reloj: () => _ahora));
    // Piso paralelo alimentado con las mismas muestras.
    final piso = ReglasDePiso();
    List<Incidente> tick({double commit = 0.33, double hard = 0, double ramPct = 40, double cpu = 20, List<Map<String, Object?>>? discos}) {
      final out = g.tick(commit: commit, hard: hard, ramPct: ramPct, cpu: cpu, ruido: 0, discos: discos);
      final p = piso.actualizar(_m(g.t, commit: commit, hard: hard, ramPct: ramPct, cpu: cpu, discos: discos));
      for (final i in p) {
        final o = out.where((x) => x.id == i.id).firstOrNull;
        expect(o, isNotNull, reason: '${i.id} a las ${g.t}');
        expect(o!.nivel.index, greaterThanOrEqualTo(i.nivel.index));
      }
      return out;
    }

    // Una advertencia de memoria abre y cierra: queda en enfriamiento.
    for (var i = 0; i < 3; i++) {
      tick(commit: 0.9, hard: 800);
    }
    while (g.de('memoria:') != null) {
      tick(commit: 0.5);
    }
    final cierre = g.t;
    while (g.t.difference(cierre) < const Duration(minutes: 3)) {
      tick(commit: 0.5);
    }
    // En enfriamiento, la advertencia del motor no sale, pero el crítico del piso (RAM 95 %) sí, y con disco lleno también.
    final lleno = [discoMap(libre: 10 * _gb, total: 500 * _gb)];
    for (var i = 0; i < 20; i++) {
      tick(commit: 0.9, hard: 800, ramPct: 95, discos: lleno);
    }
    expect(g.de('memoria:')?.nivel, Nivel.critico);
    expect(g.de('espacio:C')?.nivel, Nivel.critico);
    // CPU: el piso crítico y la sobrecarga del motor comparten id; queda uno solo, crítico.
    for (var i = 0; i < 60; i++) {
      tick(cpu: 95);
    }
    expect(g.ultimo.where((x) => x.id == 'cpu:').length, 1);
    expect(g.de('cpu:')!.nivel, Nivel.critico);
  });

  test('guardar y cargar conservan la línea base', () async {
    final g = _Guion(await _aprendido());
    for (var i = 0; i < 10; i++) {
      g.tick();
    }
    final dir = Directory.systemTemp.createTempSync('motor_guardar_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final a = MotorInteligente(evaluador: _sinEvaluar, datos: dir, reloj: () => _ahora);
    await a.cargar(); // sin archivo: aprende de cero
    expect(a.aprendiendo, isNotNull);
    final b = g.motor;
    await b.guardar();
    await b.guardar(); // reescribe sin fallar
    final c = MotorInteligente(evaluador: _sinEvaluar, datos: b.datos, reloj: () => _ahora);
    await c.cargar();
    expect(c.aprendiendo, isNull);
    expect(c.lineasBase.media('cpu'), b.lineasBase.media('cpu'));
  });

  test('núcleos del campo que guarda el historial (nucleosLogicos), no de la lista por núcleo', () {
    // Cola 6 con 4 lógicos = 1,5 por núcleo (sin saturación); si el motor contara los de `logicos` (vacía: 1) vería 6
    // por núcleo y, con el p90 de CPU en 95 %, saturación: abriría `cpu:` a los 30 s. La media (≈ 78 %) no llega a la
    // sobrecarga por EWMA (85 %).
    // Sin el piso (que avisa por el 95 % sostenido) para ver sólo la sobrecarga del motor.
    final mo = MotorInteligente(piso: _SinPiso(), reloj: () => _t0);
    var t = _t0;
    List<Incidente> ultimo = const [];
    for (var i = 0; i < 25; i++) {
      t = t.add(_paso);
      final m = mapaMuestra(cpu: i % 3 == 0 ? 95 : 70, hora: t, temp: 50, potencia: 10);
      m['logicos'] = <double>[];
      m['nucleosLogicos'] = 4;
      (m['sen'] as Map)['cola'] = 6.0;
      m['ctx'] = {'activo': true, 'pantallaCompleta': false};
      ultimo = mo.actualizar(Muestra.desde(m));
    }
    expect(ultimo.where((x) => x.id.startsWith('cpu:')), isEmpty);
    expect(Muestra.desde({...mapaMuestra(), 'nucleosLogicos': 12}).nucleosLogicos, 12);
    expect(Muestra.desde(mapaMuestra()).nucleosLogicos, 4); // sin el campo: los de `logicos`
  });

  test('costo por tick: mediana bajo 1 ms', () async {
    final g = _Guion(await _aprendido());
    final tiempos = <int>[];
    for (var i = 0; i < 1500; i++) {
      g.tick(cpu: i.isEven ? 20 : 30);
      if (i >= 300) tiempos.add(g.motor.ultimoTick.inMicroseconds);
    }
    tiempos.sort();
    expect(tiempos[tiempos.length ~/ 2], lessThan(1000));
  });

  test('proveedorPorEntorno elige motor, piso o simulado', () {
    expect(proveedorPorEntorno({'MONITOR_SIMULAR': '1'}), isA<ProveedorSimulado>());
    expect(proveedorPorEntorno({'MONITOR_SOLO_PISO': '1'}), isA<ReglasDePiso>());
    final m = proveedorPorEntorno({'MONITOR_DATOS': r'C:\tmp\datos'});
    expect(m, isA<MotorInteligente>());
    expect((m as MotorInteligente).datos!.path, r'C:\tmp\datos');
    expect(proveedorPorEntorno({}), isA<MotorInteligente>());
  });

  test('con el lector atrasado 12 s, la presión de memoria igual abre', () {
    final g = _Guion(MotorInteligente(reloj: () => _ahora));
    for (var i = 0; i < 3; i++) {
      g.tick(commit: 0.9, hard: 800, paso: const Duration(seconds: 12));
    }
    expect(g.de('memoria:')?.nivel, Nivel.advertencia);
  });

  test('commit estadístico: abre con su dato y gráfico; a los 30 min se descongela sin cerrar y cierra sola al adoptar', () async {
    final g = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      g.tick();
    }
    while (g.de('memoria:') == null) {
      g.tick(commit: 0.80);
    }
    final i = g.de('memoria:')!;
    final abrio = g.t;
    expect(i.nivel, Nivel.advertencia);
    expect(i.titulo, Tx.memoriaAlta);
    expect(i.dato, startsWith(Tx.comprometida('80 %')));
    expect(i.dato, contains(Tx.habitual('33 %')));
    expect(i.serie.last, closeTo(80, 0.01));
    final lb = g.motor.lineasBase;
    expect(lb.congelada('commit'), isTrue);
    while (lb.congelada('commit') && g.t.difference(abrio) < const Duration(hours: 1)) {
      expect(g.tick(commit: 0.80), isNotEmpty);
    }
    expect(g.t.difference(abrio).inSeconds, inInclusiveRange(U.congelacionMax.inSeconds, U.congelacionMax.inSeconds + 4));
    expect(g.de('memoria:'), isNotNull); // descongelar no cierra
    final media = lb.media('commit');
    while (g.de('memoria:') != null && g.t.difference(abrio) < const Duration(hours: 6)) {
      g.tick(commit: 0.80);
    }
    expect(g.de('memoria:'), isNull, reason: 'la base adopta el nivel nuevo y el incidente cierra solo');
    expect(lb.media('commit')!, greaterThan(media!));
    for (var i = 0; i < 300; i++) {
      expect(g.tick(commit: 0.80), isEmpty);
    }
  });

  test('una rampa sostenida sigue abierta al descongelar la base (no hay cierre forzado)', () async {
    final g = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      g.tick();
    }
    // +6 W por minuto (con el piso de σ de 3 W, 1.17, una rampa de 1,5 W/min no se separa de lo normal). Ojo: con la
    // base adoptando, cualquier rampa termina cerrando (la EWMA la sigue con un retraso y su σ crece con ese retraso,
    // z → 1); acá se verifica que sigue abierta bastante después de descongelar.
    var w = 10.0;
    while (g.de('cpu:') == null) {
      expect(w, lessThan(200), reason: 'la rampa no abrió');
      g.tick(potencia: w += 0.2);
    }
    final abrio = g.t;
    expect(g.de('cpu:')!.medida, MedidaSerie.vatios, reason: 'el gráfico del incidente va en W');
    expect(g.de('cpu:')!.titulo, Tx.potenciaAlta, reason: 'sólo la potencia: «Potencia alta»');
    while (g.t.difference(abrio) < const Duration(minutes: 50)) {
      g.tick(potencia: w += 0.2);
      expect(g.de('cpu:'), isNotNull, reason: 'a ${g.t.difference(abrio)} con ${w.toStringAsFixed(1)} W');
    }
    expect(g.motor.lineasBase.congelada('potencia'), isFalse);
  });

  test('esperas de memoria: 3 % no avisa; 20 % con fallos duros avisa con su título, dato y gráfico', () async {
    // Latencia del disco C: con 1000 fallos duros/s, 0,03 ms → 3 % del tiempo esperando; 0,2 ms → 20 %.
    final poca = [discoMap(latenciaMs: 0.03)], mucha = [discoMap(latenciaMs: 0.2)];
    final g = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      g.tick();
    }
    for (var i = 0; i < 150; i++) {
      expect(g.tick(hard: 1000, discos: poca), isEmpty);
    }
    // Sobre el piso de 10 puntos pero sin fallos duros sostenidos (> 500/s): tampoco.
    final h = _Guion(await _aprendido());
    for (var i = 0; i < 150; i++) {
      expect(h.tick(hard: 400, discos: [discoMap(latenciaMs: 0.5)]), isEmpty);
    }
    final k = _Guion(await _aprendido());
    while (k.de('memoria:') == null && k.t.difference(_t0) < const Duration(minutes: 3)) {
      k.tick(hard: 1000, discos: mucha);
    }
    final i = k.de('memoria:')!;
    expect(i.titulo, Tx.esperasMemoria);
    expect(i.dato, startsWith(Tx.esperandoPaginas('20 %')));
    expect(i.serie.last, closeTo(20, 0.01));
    expect(i.limite, isNull);
  });

  test('memoria: gráfico y límite salen de la misma fuente que el título', () {
    final g = _Guion(MotorInteligente(reloj: () => _ahora));
    for (var i = 0; i < 3; i++) {
      g.tick(commit: 0.9, hard: 800);
    }
    var i = g.de('memoria:')!;
    expect(i.titulo, Tx.presionMemoria);
    expect(i.dato, Tx.comprometida('90 %'));
    expect(i.serie.last, closeTo(90, 0.01));
    expect(i.limite, U.commitCritico * 100);
    // Llega el crítico del piso (RAM 95 %): gana su título, con su gráfico (RAM) y su límite.
    for (var n = 0; n < 15; n++) {
      g.tick(commit: 0.9, hard: 800, ramPct: 95);
    }
    i = g.de('memoria:')!;
    expect(i.nivel, Nivel.critico);
    expect(i.titulo, Tx.memoriaAlta);
    expect(i.serie.last, closeTo(95, 0.01));
    expect(i.limite, 90);
  });

  test('con el reloj hacia atrás, los cierres «del futuro» no frenan un aviso nuevo', () {
    final g = _Guion(MotorInteligente(reloj: () => _ahora));
    for (var i = 0; i < 3; i++) {
      g.tick(commit: 0.9, hard: 800);
    }
    final viejo = g.de('memoria:')!.desde;
    while (g.de('memoria:') != null) {
      g.tick(commit: 0.5);
    }
    g.tick(commit: 0.5, paso: const Duration(hours: -2));
    for (var i = 0; i < 3; i++) {
      g.tick(commit: 0.9, hard: 800);
    }
    // Es un incidente nuevo (no se agrupa con el cierre «del futuro»): su desde es el de ahora.
    expect(g.de('memoria:')?.desde, isNot(viejo));
    expect(g.de('memoria:')!.desde.isBefore(viejo), isTrue);
  });

  test('guardar no se superpone y un archivo roto vuelve a aprender de cero', () async {
    final dir = Directory.systemTemp.createTempSync('motor_roto_');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}${Platform.pathSeparator}$archivoLineasBase').writeAsBytesSync([2, 1, 2, 3, 4]);
    final m = MotorInteligente(evaluador: _sinEvaluar, datos: dir, reloj: () => _ahora);
    await m.cargar();
    expect(m.aprendiendo, isNotNull);
    final a = m.guardar(), b = m.guardar();
    expect(identical(a, b), isTrue);
    await Future.wait([a, b]);
    await m.guardar();
    final c = MotorInteligente(evaluador: _sinEvaluar, datos: dir, reloj: () => _ahora);
    await c.cargar();
    expect(c.aprendiendo, isNotNull);
  });

  test('presión por RAM disponible: texto, gráfico y límite de RAM; por commit, los de commit', () {
    final g = _Guion(MotorInteligente(reloj: () => _ahora));
    for (var i = 0; i < 3; i++) {
      g.tick(commit: 0.5, hard: 800, ramPct: 97); // disponible 3 % de 16 GB < 800 MB
    }
    var i = g.de('memoria:')!;
    expect(i.titulo, Tx.presionMemoria);
    expect(i.dato, Tx.enUso('97 %'));
    expect(i.serie.last, closeTo(97, 0.01));
    expect(i.limite, closeTo(limiteRamPresion(16 * _gb), 1e-9));
    g.tick(commit: 0.9, hard: 800, ramPct: 97);
    i = g.de('memoria:')!;
    expect(i.dato, Tx.comprometida('90 %'));
    expect(i.serie.last, closeTo(90, 0.01));
    expect(i.limite, U.commitCritico * 100);
  });

  test('el enfriamiento sobrevive a un reinicio', () async {
    final dir = Directory.systemTemp.createTempSync('motor_reinicio_');
    addTearDown(() => dir.deleteSync(recursive: true));
    _ahora = _t0;
    final a = _Guion(MotorInteligente(evaluador: _sinEvaluar, datos: dir, reloj: () => _ahora));
    for (var i = 0; i < 3; i++) {
      a.tick(commit: 0.9, hard: 800);
    }
    while (a.de('memoria:') != null) {
      a.tick(commit: 0.5);
    }
    final cierre = a.t;
    await a.motor.guardar();
    // Reinicia a los 3 min (fuera de la agrupación, dentro del enfriamiento): la presión vuelve y no avisa.
    final b = _Guion(MotorInteligente(evaluador: _sinEvaluar, datos: dir, reloj: () => _ahora), cierre.add(const Duration(minutes: 3)));
    await b.motor.cargar();
    for (var i = 0; i < 10; i++) {
      expect(b.tick(commit: 0.9, hard: 800), isEmpty);
    }
  });

  test('un reinicio mientras la serie adopta un nivel nuevo no vuelve a avisar del mismo cambio', () async {
    final a = _Guion(await _aprendido());
    for (var i = 0; i < 30; i++) {
      a.tick();
    }
    while (a.de('memoria:') == null) {
      a.tick(commit: 0.80);
    }
    final desde = a.t;
    while (a.motor.lineasBase.congelada('commit') && a.t.difference(desde) < const Duration(hours: 1)) {
      a.tick(commit: 0.80);
    }
    expect(a.motor.lineasBase.congelada('commit'), isFalse);
    await a.motor.guardar();
    // Reinicio 20 min después (fuera del enfriamiento: el incidente abierto cuenta como cerrado al guardar).
    final b = _Guion(MotorInteligente(evaluador: _sinEvaluar, datos: a.motor.datos, reloj: () => _ahora), a.t.add(const Duration(minutes: 20)));
    await b.motor.cargar();
    for (var i = 0; i < 300; i++) {
      expect(b.tick(commit: 0.80), isEmpty);
    }
    // Sin el estado del motor (sólo las líneas base), el mismo reinicio sí vuelve a avisar.
    File('${a.motor.datos!.path}${Platform.pathSeparator}$archivoEstadoMotor').deleteSync();
    final c = _Guion(MotorInteligente(evaluador: _sinEvaluar, datos: a.motor.datos, reloj: () => _ahora), a.t.add(const Duration(minutes: 20)));
    await c.motor.cargar();
    var avisa = false;
    for (var i = 0; i < 300 && !avisa; i++) {
      avisa = c.tick(commit: 0.80).isNotEmpty;
    }
    expect(avisa, isTrue);
  });

  test('si leer falla (isolate o disco), cargar no lanza y aprende de cero', () async {
    final m = MotorInteligente(evaluador: _sinEvaluar, datos: _aprendida, reloj: () => _ahora, leer: (_) async => throw const FileSystemException('sin acceso'));
    await m.cargar();
    expect(m.aprendiendo, isNotNull);
    final n = MotorInteligente(evaluador: _sinEvaluar, datos: _aprendida, reloj: () => _ahora, leer: (_) async => Uint8List.fromList([1, 2, 3]));
    await n.cargar(); // líneas base y estado ilegibles
    expect(n.aprendiendo, isNotNull);
  });

  test('guardar nunca lanza (carpeta imposible)', () async {
    final archivo = File('${Directory.systemTemp.createTempSync('motor_noescribe_').path}${Platform.pathSeparator}soy_un_archivo')..writeAsStringSync('x');
    addTearDown(() => archivo.parent.deleteSync(recursive: true));
    final m = MotorInteligente(evaluador: _sinEvaluar, datos: Directory(archivo.path), reloj: () => _ahora);
    await expectLater(m.guardar(), completes);
  });

  test('presión por RAM en un equipo de 4 GB: el límite del gráfico es el disparo real (500 MB libres)', () {
    _ahora = _t0;
    final m = MotorInteligente(reloj: () => _ahora);
    Incidente? i;
    var t = _t0;
    for (var n = 0; n < 3; n++) {
      t = t.add(_paso);
      final x = mapaMuestra(hora: t, ramPct: 90); // 10 % libre de 4 GB ≈ 410 MB < 500 MB
      const total = 4 * _gb;
      x['ram'] = [(total * 0.9).round(), total];
      x['com'] = [12 * _gb, 24 * _gb];
      (x['sen'] as Map)['hardRate'] = 800.0;
      i = m.actualizar(Muestra.desde(x)).where((x) => x.id == 'memoria:').firstOrNull;
    }
    expect(i, isNotNull);
    expect(i!.limite, closeTo(100 * (1 - 500 / 4096), 1e-9));
    expect(i.serie.last, closeTo(90, 0.01));
  });
}
