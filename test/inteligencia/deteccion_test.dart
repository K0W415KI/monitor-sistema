import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/deteccion.dart';
import 'package:monitor_sistema/inteligencia/senales.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/modelo.dart';

const _gb = 1 << 30;

/// Normal estándar con Box–Muller sobre un generador con semilla.
double _normal(math.Random r) => math.sqrt(-2 * math.log(1 - r.nextDouble())) * math.cos(2 * math.pi * r.nextDouble());

Senales _s({double? commit = 0.4, double? avail = 0.5, double hard = 0}) => Senales(
      commitRatio: commit,
      availRatio: avail,
      hardRate: hard,
      softRate: 0,
      compGrowth: 0,
      memStall: 0,
      colaPorCpu: 0,
      cpuP90: 0,
      saturacionCpu: false,
      nucleosSaturados: 0,
      presion: Presion.normal,
    );

void main() {
  test('CUSUM: escalón de 3σ dispara antes de 10 muestras; ruido no', () {
    final r = math.Random(11);
    // Ruido N(0, 1): con k = 0,5 y h = 5 la tasa de falsas alarmas es baja (ARL₀ de cientos de muestras).
    final c = Cusum();
    var alarmas = 0;
    for (var i = 0; i < 10000; i++) {
      if (c.agregar(_normal(r))) {
        alarmas++;
        c.reiniciar();
      }
    }
    expect(alarmas, lessThan(25));

    final e = Cusum();
    for (var i = 0; i < 50; i++) {
      e.agregar(_normal(r));
    }
    e.reiniciar();
    var n = 0;
    while (!e.agregar(3 + _normal(r))) {
      n++;
    }
    expect(n, lessThan(10));
    expect(e.s, greaterThan(5));
  });

  test('CUSUM: s = max(0, s + z − k)', () {
    final c = Cusum(k: 0.5, h: 5);
    c.agregar(2);
    expect(c.s, 1.5);
    c.agregar(-10);
    expect(c.s, 0);
    expect(c.agregar(6), isTrue);
    c.reiniciar();
    expect(c.s, 0);
  });

  test('histéresis: abre tras 30 s sostenidos con CUSUM, cierra tras 30 s bajo salir', () {
    final h = Histeresis();
    final t0 = DateTime(2026, 12, 10, 10);
    DateTime t(int s) => t0.add(Duration(seconds: s));
    expect(h.agregar(5, false, t(0)), EstadoAlarma.inactiva); // sin CUSUM no cuenta
    expect(h.agregar(5, true, t(2)), EstadoAlarma.inactiva);
    expect(h.agregar(5, true, t(30)), EstadoAlarma.inactiva);
    expect(h.agregar(5, true, t(32)), EstadoAlarma.abierta);
    expect(h.desde, t(2));
    expect(h.agregar(1, false, t(40)), EstadoAlarma.abierta);
    expect(h.agregar(3, false, t(50)), EstadoAlarma.abierta); // vuelve a subir: reinicia la calma
    expect(h.agregar(1, false, t(60)), EstadoAlarma.abierta);
    expect(h.agregar(1, false, t(89)), EstadoAlarma.abierta);
    expect(h.agregar(1, false, t(90)), EstadoAlarma.inactiva);
    expect(h.desde, isNull);
  });

  test('histéresis: reiniciar borra lo pendiente pero no cierra', () {
    final h = Histeresis();
    final t0 = DateTime(2026, 12, 10, 10);
    DateTime t(int s) => t0.add(Duration(seconds: s));
    h.agregar(5, true, t(0));
    h.reiniciar();
    expect(h.agregar(5, true, t(30)), EstadoAlarma.inactiva);
    expect(h.agregar(5, true, t(59)), EstadoAlarma.inactiva);
    expect(h.agregar(5, true, t(60)), EstadoAlarma.abierta);
    h.reiniciar();
    expect(h.estado, EstadoAlarma.abierta);
    expect(h.desde, t(30));
  });

  test('presión de memoria: 3 muestras para advertir, crítico con commit 95 %, 5 para salir', () {
    final p = PresionMemoria();
    const ram = 16 * _gb;
    expect(p.agregar(_s(commit: 0.9, hard: 800), ram), isNull);
    expect(p.agregar(_s(commit: 0.9, hard: 800), ram), isNull);
    expect(p.agregar(_s(commit: 0.9, hard: 800), ram), Nivel.advertencia);
    expect(p.agregar(_s(commit: 0.96, hard: 0), ram), Nivel.critico);
    for (var i = 0; i < 4; i++) {
      expect(p.agregar(_s(commit: 0.5, hard: 10), ram), isNotNull);
    }
    expect(p.agregar(_s(commit: 0.5, hard: 10), ram), isNull);
    // Sin fallos duros no hay presión aunque el commit esté alto; disponible bajo con fallos duros, sí.
    for (var i = 0; i < 5; i++) {
      expect(p.agregar(_s(commit: 0.9, hard: 100), ram), isNull);
    }
    for (var i = 0; i < 2; i++) {
      p.agregar(_s(commit: 0.5, avail: 0.02, hard: 900), ram);
    }
    expect(p.agregar(_s(commit: 0.5, avail: 0.02, hard: 900), ram), Nivel.advertencia);
    // Sin dato de commit no se inventa presión.
    final q = PresionMemoria();
    for (var i = 0; i < 5; i++) {
      expect(q.agregar(_s(commit: null, avail: null, hard: 900), ram), isNull);
    }
    expect(q.agregar(_s(commit: 0.97, hard: 0), ram), Nivel.critico);
  });

  test('presión de memoria: el crítico es pegajoso (commit entre 0,94 y 0,96 no baja a advertencia)', () {
    final p = PresionMemoria();
    const ram = 16 * _gb;
    expect(p.agregar(_s(commit: 0.96, hard: 800), ram), Nivel.critico);
    for (var i = 0; i < 20; i++) {
      expect(p.agregar(_s(commit: i.isEven ? 0.94 : 0.96, hard: 800), ram), Nivel.critico);
    }
    // Baja a advertencia sólo con commit < 0,93 durante U.muestrasSalidaPresion muestras.
    for (var i = 0; i < U.muestrasSalidaPresion - 1; i++) {
      expect(p.agregar(_s(commit: 0.92, hard: 800), ram), Nivel.critico);
    }
    expect(p.agregar(_s(commit: 0.92, hard: 800), ram), Nivel.advertencia);
    // Al cerrar del todo, el próximo episodio empieza sin el crítico pegado.
    for (var i = 0; i < U.muestrasSalidaPresion; i++) {
      p.agregar(_s(commit: 0.5, hard: 0), ram);
    }
    for (var i = 0; i < 2; i++) {
      p.agregar(_s(commit: 0.9, hard: 800), ram);
    }
    expect(p.agregar(_s(commit: 0.9, hard: 800), ram), Nivel.advertencia);
  });

  test('sobrecarga de CPU: EWMA ≥ 85 % durante 30 s; con batería 75 %; sale bajo 70 % durante 30 s', () {
    final c = SobrecargaCpu();
    final t0 = DateTime(2026, 12, 10, 10);
    Nivel? n = c.agregar(0, true, false, t: t0); // la EWMA arranca con la primera muestra
    var t = t0.add(const Duration(seconds: 2));
    DateTime? abierta;
    for (var i = 0; i < 120 && abierta == null; i++) {
      n = c.agregar(100, true, false, t: t);
      if (n != null) abierta = t;
      t = t.add(const Duration(seconds: 2));
    }
    // EWMA τ 20 s de 0 → 100: cruza 85 % a los ~38 s; más 30 s sostenidos.
    expect(abierta!.difference(t0).inSeconds, inInclusiveRange(60, 76));
    expect(n, Nivel.advertencia);
    DateTime? cerrada;
    for (var i = 0; i < 200 && cerrada == null; i++) {
      if (c.agregar(0, true, false, t: t) == null) cerrada = t;
      t = t.add(const Duration(seconds: 2));
    }
    expect(cerrada, isNotNull);

    final b = SobrecargaCpu();
    Nivel? nb, ne;
    final e = SobrecargaCpu();
    t = t0;
    for (var i = 0; i < 120; i++) {
      nb = b.agregar(80, false, false, t: t);
      ne = e.agregar(80, true, false, t: t);
      t = t.add(const Duration(seconds: 2));
    }
    expect(nb, Nivel.advertencia);
    expect(ne, isNull);

    final s = SobrecargaCpu();
    t = t0;
    for (var i = 0; i < 16; i++) {
      n = s.agregar(10, true, true, t: t);
      t = t.add(const Duration(seconds: 2));
    }
    expect(n, Nivel.advertencia);
  });

  group('DetectorSerie', () {
    final t0 = DateTime(2026, 12, 10, 10);
    const paso = Duration(seconds: 2);

    /// Agrega z durante [d] y devuelve la hora en que la alarma abrió (null si no abrió).
    DateTime? correr(DetectorSerie det, double z, Duration d, DateTime desde, {void Function(DateTime)? cada}) {
      DateTime? abrio;
      for (var t = desde; t.isBefore(desde.add(d)); t = t.add(paso)) {
        final antes = det.abierta;
        det.agregar(z, sobrePiso: true, dt: paso, t: t);
        if (!antes && det.abierta) abrio ??= t;
        cada?.call(t);
      }
      return abrio;
    }

    test('CUSUM vuelve a cero al abrir y al cerrar: tras una alarma larga reabre como la primera vez', () {
      final d = DetectorSerie('cpu');
      var t = t0;
      final primera = correr(d, 8, const Duration(minutes: 29), t)!;
      expect(primera.difference(t).inSeconds, inInclusiveRange(55, 70)); // z tope 5 (1.17): ~32 s hasta z suavizado 4 + 30 s sostenido (medido 62–67 s)
      expect(d.abierta, isTrue);
      t = t.add(const Duration(minutes: 29));
      correr(d, 0, const Duration(minutes: 2), t);
      expect(d.abierta, isFalse);
      expect(d.cusum.s, lessThanOrEqualTo(d.cusum.h)); // sin el reinicio quedaría en miles
      t = t.add(const Duration(minutes: 2));
      final segunda = correr(d, 8, const Duration(minutes: 2), t)!;
      expect(segunda.difference(t).inSeconds, inInclusiveRange(55, 70)); // z tope 5 (1.17): ~32 s hasta z suavizado 4 + 30 s sostenido (medido 62–67 s)
    });

    test('congelación máxima: a los 30 min observados descongela sin cerrar; cierra sola cuando z baja', () {
      final d = DetectorSerie('commit');
      final abrio = correr(d, 8, const Duration(minutes: 29, seconds: 50), t0)!;
      // Un hueco de 3 h no cuenta como tiempo congelado.
      var t = t0.add(const Duration(hours: 3, minutes: 30));
      d.reiniciar();
      DateTime? adopto;
      correr(d, 8, const Duration(minutes: 5), t, cada: (x) {
        if (adopto == null && d.adoptando) adopto = x;
      });
      final observado = adopto!.difference(t) + const Duration(minutes: 29, seconds: 50) - abrio.difference(t0);
      expect(observado.inSeconds, inInclusiveRange(U.congelacionMax.inSeconds, U.congelacionMax.inSeconds + 2));
      expect(d.abierta, isTrue);
      expect(d.congela, isFalse);
      // Sigue alto: sigue abierta (y puede seguir así) aunque ya no congele.
      t = t.add(const Duration(minutes: 5));
      correr(d, 8, const Duration(minutes: 30), t);
      expect(d.abierta, isTrue);
      // La base alcanzó el nivel (z baja): cierra sola, sin quedar adoptando.
      t = t.add(const Duration(minutes: 30));
      correr(d, 1, const Duration(minutes: 2), t);
      expect(d.abierta, isFalse);
      expect(d.adoptando, isFalse);
    });

    test('silenciada (venía adoptando): no abre con z alto; con z normal vuelve a la detección', () {
      final d = DetectorSerie('cpu')..silenciar();
      expect(correr(d, 8, const Duration(minutes: 10), t0), isNull);
      d.reiniciar(); // un hueco no la despierta
      expect(correr(d, 8, const Duration(minutes: 2), t0.add(const Duration(hours: 1))), isNull);
      correr(d, 0, const Duration(minutes: 1), t0.add(const Duration(hours: 2)));
      expect(d.silenciada, isFalse);
      expect(correr(d, 8, const Duration(minutes: 2), t0.add(const Duration(hours: 3))), isNotNull);
    });

    test('en silencio CUSUM no acumula; al despertar, abrir vuelve a pedir la confirmación de CUSUM', () {
      final d = DetectorSerie('cpu')..silenciar();
      var t = t0;
      // Cambio sostenido tras el reinicio: silenciada, sin abrir y sin que CUSUM junte nada.
      correr(d, 8, const Duration(minutes: 10), t, cada: (_) => expect(d.cusum.s, 0));
      expect(d.abierta, isFalse);
      t = t.add(const Duration(minutes: 10));
      var n = 0;
      while (d.silenciada) {
        d.agregar(-1, sobrePiso: true, dt: paso, t: t = t.add(paso));
        n++;
      }
      expect(n, greaterThan(1));
      expect(d.cusum.s, 0);
      // Una muestra alta no alcanza: CUSUM tiene que volver a juntar evidencia y la histéresis sostenerla.
      final abrio = correr(d, 8, const Duration(minutes: 2), t)!;
      expect(abrio.difference(t).inSeconds, inInclusiveRange(50, 70)); // z tope 5 (1.17): z suavizado 4 + 30 s sostenido (medido 52 s)
    });

    test('restaurada con z estable entre salir y entrar: deja de congelar tras U.congelacionMax observados', () {
      final d = DetectorSerie('potencia')..restaurada = true;
      correr(d, 3, U.congelacionMax - const Duration(minutes: 1), t0);
      expect(d.abierta, isFalse);
      expect(d.congela, isTrue);
      correr(d, 3, const Duration(minutes: 2), t0.add(U.congelacionMax - const Duration(minutes: 1)));
      expect(d.abierta, isFalse);
      expect(d.congela, isFalse);
    });

    test('restaurada y silenciada: la congelación también se suelta tras U.congelacionMax', () {
      final d = DetectorSerie('potencia')
        ..restaurada = true
        ..silenciar();
      correr(d, 8, U.congelacionMax + const Duration(minutes: 1), t0);
      expect(d.silenciada, isTrue);
      expect(d.congela, isFalse);
    });

    test('un hueco no le cambia el z suavizado a una serie silenciada', () {
      final d = DetectorSerie('cpu')..silenciar();
      correr(d, 3, const Duration(seconds: 20), t0);
      final zs = d.suave.valor!;
      expect(zs, lessThan(U.zTope));
      expect(zs, greaterThan(U.zSalir));
      d.reiniciar();
      expect(d.suave.valor, zs);
      expect(d.silenciada, isTrue);
    });

    test('un hueco con la alarma abierta no empieza una racha de cierre', () {
      final d = DetectorSerie('cpu');
      correr(d, 8, const Duration(minutes: 2), t0);
      expect(d.abierta, isTrue);
      final zs = d.suave.valor;
      d.reiniciar();
      expect(d.suave.valor, zs);
      expect(d.abierta, isTrue);
    });
  });

  test('sobrecarga de CPU: un hueco no cuenta como tiempo sostenido', () {
    final c = SobrecargaCpu();
    final t0 = DateTime(2026, 12, 10, 10);
    expect(c.agregar(10, true, true, t: t0), isNull);
    expect(c.agregar(10, true, true, t: t0.add(const Duration(minutes: 10))), isNull); // hueco: vale 2 s
    var t = t0.add(const Duration(minutes: 10));
    Nivel? n;
    var muestras = 0;
    while (n == null) {
      t = t.add(const Duration(seconds: 2));
      n = c.agregar(10, true, true, t: t);
      muestras++;
    }
    expect(muestras, 14); // 2 s del hueco + 14 × 2 s = 30 s observados
    expect(c.desde, t0);
  });

  test('presión de memoria: dice si la dispara el commit o la RAM disponible', () {
    const ram = 16 * _gb;
    final p = PresionMemoria();
    for (var i = 0; i < 3; i++) {
      p.agregar(_s(commit: 0.5, avail: 0.02, hard: 900), ram);
    }
    expect(p.porCommit, isFalse);
    p.agregar(_s(commit: 0.9, avail: 0.02, hard: 900), ram);
    expect(p.porCommit, isTrue);
    p.agregar(_s(commit: 0.5, avail: 0.5, hard: 0), ram); // calma: conserva el último disparo
    expect(p.porCommit, isTrue);
  });

  test('sobrecarga de CPU: con el lector atrasado 12 s cuenta el tiempo real', () {
    final c = SobrecargaCpu();
    final t0 = DateTime(2026, 12, 10, 10);
    var t = t0;
    expect(c.agregar(10, true, true, t: t), isNull);
    for (var i = 0; i < 2; i++) {
      expect(c.agregar(10, true, true, t: t = t.add(const Duration(seconds: 12))), isNull);
    }
    expect(c.agregar(10, true, true, t: t.add(const Duration(seconds: 12))), Nivel.advertencia); // 36 s ≥ 30 s
  });

  test('límite de la presión por RAM: el disparo real en % de RAM en uso', () {
    expect(limiteRamPresion(16 * _gb), closeTo(95, 1e-9)); // 5 % > 500 MB
    expect(limiteRamPresion(4 * _gb), closeTo(100 * (1 - 500 / 4096), 1e-9)); // 500 MB > 5 %
    expect(limiteRamPresion(256 << 20), 0);
  });
}
