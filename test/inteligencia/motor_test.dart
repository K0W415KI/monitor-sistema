import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/lineas_base.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/senales.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/reglas.dart';
import 'package:monitor_sistema/simulacion.dart';
import 'package:monitor_sistema/textos.dart';

import '../ayudas.dart';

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
  final mo = MotorInteligente(datos: dir, reloj: () => _ahora);
  await mo.cargar();
  expect(mo.aprendiendo, isNull);
  return mo;
}

/// Reloj de muestras: cada `tick` avanza 2 s (o lo que se pida) y procesa una muestra.
class _Guion {
  final MotorInteligente motor;
  final _r = math.Random(3);
  DateTime t;
  List<Incidente> ultimo = const [];
  _Guion(this.motor, [DateTime? desde]) : t = desde ?? _t0;

  List<Incidente> tick({double cpu = 20, double ruido = 2, double commit = 0.33, double hard = 0, double ramPct = 40, Duration paso = _paso, List<Map<String, Object?>>? discos}) {
    t = t.add(paso);
    _ahora = t;
    return ultimo = motor.actualizar(
        _m(t, cpu: cpu + (_r.nextDouble() * 2 - 1) * ruido, commit: commit, hard: hard, ramPct: ramPct, discos: discos));
  }

  Incidente? de(String id) => ultimo.where((i) => i.id == id).firstOrNull;
}

void main() {
  setUpAll(() => _aprendida = _crearAprendida());
  tearDownAll(() => _aprendida.deleteSync(recursive: true));

  test('escalón sostenido de CPU 20 → 70 % con base aprendida abre un incidente cpu entre 30 y 60 s', () async {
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
    expect(abierto!.difference(inicio).inSeconds, inInclusiveRange(30, 60));
    final i = g.de('cpu:')!;
    expect(i.nivel, Nivel.advertencia);
    expect(i.titulo, Tx.cpuAlta);
    expect(i.dato, contains(Tx.habitual('20 %')));
    expect(i.confianza, Confianza.baja);
    expect(i.serie, isNotEmpty);
    expect(g.motor.ultimoTick, greaterThan(Duration.zero));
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
    final a = MotorInteligente(datos: dir, reloj: () => _ahora);
    await a.cargar(); // sin archivo: aprende de cero
    expect(a.aprendiendo, isNotNull);
    final b = g.motor;
    await b.guardar();
    await b.guardar(); // reescribe sin fallar
    final c = MotorInteligente(datos: b.datos, reloj: () => _ahora);
    await c.cargar();
    expect(c.aprendiendo, isNull);
    expect(c.lineasBase.media('cpu'), b.lineasBase.media('cpu'));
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
}
