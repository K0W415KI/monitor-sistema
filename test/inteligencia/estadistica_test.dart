import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/inteligencia/estadistica.dart';

/// Normal estándar por Box–Muller con un generador de semilla fija.
double _normal(math.Random r) => math.sqrt(-2 * math.log(1 - r.nextDouble())) * math.cos(2 * math.pi * r.nextDouble());

void main() {
  const dt = Duration(seconds: 2);
  const tau = Duration(minutes: 30);

  group('EwmaRobusta', () {
    test('converge a μ = 20 y σ = 3 con 10 000 normales', () {
      final r = math.Random(42);
      final e = EwmaRobusta(tau: tau, pisoSigma: 0.5);
      for (var i = 0; i < 10000; i++) {
        e.agregar(20 + 3 * _normal(r), dt);
      }
      expect(e.media, closeTo(20, 0.5));
      expect(e.sigma, closeTo(3, 0.5));
    });

    test('un pico de 1000 mueve la media menos de 1 (Huber)', () {
      final r = math.Random(7);
      final e = EwmaRobusta(tau: tau, pisoSigma: 0.5);
      for (var i = 0; i < 5000; i++) {
        e.agregar(20 + 3 * _normal(r), dt);
      }
      final antes = e.media;
      e.agregar(1000, dt);
      expect((e.media - antes).abs(), lessThan(1));
    });

    test('primera muestra: media = x, varianza 0 y z usa el piso', () {
      final e = EwmaRobusta(tau: tau, pisoSigma: 0.5);
      for (var i = 0; i < 100; i++) {
        e.agregar(10, dt);
      }
      expect(e.media, 10);
      expect(e.sigma, 0.5);
      expect(e.z(11), closeTo(2, 1e-9));
    });

    test('congelada no cambia y NaN/Inf no entran', () {
      final e = EwmaRobusta(tau: tau, pisoSigma: 0.5)..agregar(10, dt);
      e.congelada = true;
      e.agregar(15, dt);
      expect(e.media, 10);
      e.congelada = false;
      e.agregar(double.nan, dt);
      e.agregar(double.infinity, dt);
      expect(e.media, 10);
      expect(e.z(double.nan), 0);
    });

    test('calentamiento: Welford sin recorte hasta 30 min, después EWMA con Huber', () {
      final e = EwmaRobusta(tau: tau, pisoSigma: 0.5)..agregar(0, dt);
      for (var i = 0; i < 149; i++) {
        e.agregar(100, dt);
      }
      // Media exacta de 150 muestras (sin recorte: la primera no fija la media).
      expect(e.media, closeTo(100 * 149 / 150, 1e-9));
      expect(e.calentando, isTrue);
      expect(e.segundos, closeTo(300, 1e-9));
      for (var i = 0; i < 800; i++) {
        e.agregar(100, dt);
      }
      expect(e.calentando, isFalse);
      final antes = e.media;
      e.agregar(1e6, dt); // Ya con Huber: un pico no la mueve.
      expect((e.media - antes).abs(), lessThan(1));
    });

    test('toJson y deJson conservan el estado', () {
      final e = EwmaRobusta(tau: tau, pisoSigma: 0.5)
        ..agregar(10, dt)
        ..agregar(12, dt);
      final f = EwmaRobusta.deJson(e.toJson(), tau: tau, pisoSigma: 0.5);
      expect(f.media, e.media);
      expect(f.sigma, e.sigma);
      expect(f.segundos, e.segundos);
      expect(() => EwmaRobusta.deJson({'m': double.nan, 'v': 0, 'n': 1, 's': 0}, tau: tau, pisoSigma: 0.5), throwsFormatException);
    });
  });

  group('hampel', () {
    test('reemplaza un pico aislado por la mediana', () {
      final v = <double>[5, 5, 5, 5, 500, 5, 5, 5, 5];
      expect(hampel(v), <double>[5, 5, 5, 5, 5, 5, 5, 5, 5]);
    });

    test('con piso de MAD, un escalón chico en una serie constante queda', () {
      final v = <double>[5, 5, 5, 6, 5, 5, 5];
      expect(hampel(v)[3], 5);
      expect(hampel(v, pisoMad: 0.5), v);
    });

    test('deja una rampa igual', () {
      final v = [for (var i = 0; i < 20; i++) i * 3.0];
      expect(hampel(v), v);
    });
  });

  group('DDSketch', () {
    test('cuantil 0,5 de 1..1000 con error relativo ≤ 2 %', () {
      final s = DDSketch();
      for (var i = 1; i <= 1000; i++) {
        s.agregar(i.toDouble());
      }
      expect(s.n, 1000);
      expect((s.cuantil(0.5) - 500).abs() / 500, lessThanOrEqualTo(0.02));
      expect((s.cuantil(0.99) - 990).abs() / 990, lessThanOrEqualTo(0.02));
    });

    test('fusionar dos mitades da lo mismo que uno solo', () {
      final a = DDSketch(), b = DDSketch(), u = DDSketch();
      for (var i = 1; i <= 1000; i++) {
        (i.isEven ? a : b).agregar(i.toDouble());
        u.agregar(i.toDouble());
      }
      a.fusionar(b);
      expect(a.n, u.n);
      for (final q in [0.0, 0.1, 0.5, 0.9, 1.0]) {
        expect(a.cuantil(q), u.cuantil(q));
      }
    });

    test('tope de cubos: junta los más bajos y la cola alta conserva el error', () {
      final s = DDSketch(maxCubos: 64);
      for (var i = 1; i <= 1000; i++) {
        s.agregar(i.toDouble());
      }
      expect(s.cubos, lessThanOrEqualTo(64));
      expect(s.n, 1000);
      expect((s.cuantil(0.99) - 990).abs() / 990, lessThanOrEqualTo(0.02));
      final t = DDSketch.deBytes(s.aBytes());
      expect(t.maxCubos, 64);
      expect(t.cuantil(0.9), s.cuantil(0.9));
    });

    test('deBytes(aBytes()) es igual, con ceros y sin NaN', () {
      final s = DDSketch();
      for (var i = 0; i <= 300; i++) {
        s.agregar(i / 3);
      }
      s.agregar(double.nan);
      s.agregar(-4);
      final t = DDSketch.deBytes(s.aBytes());
      expect(t.n, s.n);
      expect(s.n, 302);
      for (final q in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        expect(t.cuantil(q), s.cuantil(q));
      }
      expect(s.cuantil(0), 0);
      expect(DDSketch().cuantil(0.5), 0);
    });
  });
}
