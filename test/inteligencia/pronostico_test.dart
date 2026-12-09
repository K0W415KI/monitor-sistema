import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/inteligencia/estadistica.dart';
import 'package:monitor_sistema/inteligencia/pronostico.dart';

/// Normal estándar con Box–Muller sobre un Random con semilla.
double _normal(math.Random r) => math.sqrt(-2 * math.log(1 - r.nextDouble())) * math.cos(2 * math.pi * r.nextDouble());

void main() {
  group('mannKendall', () {
    test('una rampa con ruido tiene tendencia (p < 0,01)', () {
      final r = math.Random(1);
      final y = [for (var i = 0; i < 60; i++) 0.5 * i + _normal(r) * 3];
      expect(mannKendall(y).p, lessThan(0.01));
      expect(mannKendall(y).s, greaterThan(0));
    });

    test('ruido blanco no tiene tendencia (p > 0,05)', () {
      final r = math.Random(2);
      final y = [for (var i = 0; i < 100; i++) _normal(r)];
      expect(mannKendall(y).p, greaterThan(0.05));
    });

    test('un AR(1) con φ = 0,8 sin tendencia: la versión corregida no se engaña y la sin corregir sí', () {
      final r = math.Random(4); // semilla fija: sin corregir p ≈ 0,006; corregida p ≈ 0,15
      var x = 0.0;
      final y = <double>[];
      for (var i = 0; i < 100; i++) {
        x = 0.8 * x + _normal(r);
        y.add(x);
      }
      expect(mannKendall(y, corregirAutocorrelacion: false).p, lessThan(0.05));
      expect(mannKendall(y).p, greaterThan(0.05));
    });

    test('con menos de 3 datos no hay tendencia', () {
      expect(mannKendall([1, 2]).p, 1);
    });
  });

  test('normalInv es la inversa de normalCdf', () {
    for (final p in [0.01, 0.1, 0.5, 0.9, 0.975]) {
      expect(normalCdf(normalInv(p)), closeTo(p, 1e-6));
    }
    expect(normalInv(0.9), closeTo(1.2816, 1e-4));
  });

  group('EtsAmortiguado', () {
    test('de una constante pronostica la constante', () {
      final e = EtsAmortiguado();
      for (var i = 0; i < 50; i++) {
        e.agregar(42);
      }
      expect(e.pronostico(1), closeTo(42, 1e-9));
      expect(e.pronostico(30), closeTo(42, 1e-9));
    });

    test('de una recta con φ = 0,98 pronostica por debajo de la extrapolación lineal', () {
      final e = EtsAmortiguado(phi: 0.98);
      for (var i = 0; i < 50; i++) {
        e.agregar(10 + 2.0 * i);
      }
      final lineal = 10 + 2.0 * (49 + 30);
      final p = e.pronostico(30);
      expect(p, lessThan(lineal));
      expect(p, greaterThan(10 + 2.0 * 49)); // sigue subiendo
    });
  });

  test('varianza a h pasos de (A,Ad,N): 1 a un paso y creciente', () {
    final e = EtsAmortiguado();
    expect(e.varianzaRelativa(1), 1);
    expect(e.varianzaRelativa(10), greaterThan(e.varianzaRelativa(2)));
  });

  test('TFPW: una rampa con ruido tiene tendencia; ruido blanco no', () {
    final r = math.Random(4);
    expect(mannKendallTfpw([for (var i = 0; i < 60; i++) i + _normal(r)]).p, lessThan(0.01));
    expect(mannKendallTfpw([for (var i = 0; i < 100; i++) _normal(r)]).p, greaterThan(0.05));
  });

  group('Aci', () {
    test('con errores siempre afuera agranda la escala', () {
      final a = Aci();
      expect(a.escala, closeTo(1, 1e-9));
      for (var i = 0; i < 200; i++) {
        a.registrar(100, 0, 1);
      }
      expect(a.escala, greaterThan(1));
      expect(a.cobertura, 0);
    });

    test('con todo adentro achica la escala', () {
      final a = Aci();
      for (var i = 0; i < 200; i++) {
        a.registrar(0.5, 0, 1);
      }
      expect(a.escala, lessThan(1));
      expect(a.escala, greaterThanOrEqualTo(Aci.escalaMin)); // nunca ancho 0
      for (var i = 0; i < 5000; i++) {
        a.registrar(0.5, 0, 1);
      }
      expect(a.escala, Aci.escalaMin);
    });
  });

  test('Rls recupera a = 0,9, b = 0,5, c = 3 (±1 %)', () {
    final rls = Rls(3);
    final r = math.Random(3);
    var t = 40.0;
    for (var k = 0; k < 600; k++) {
      final p = 10 + 30 * r.nextDouble();
      final sig = 0.9 * t + 0.5 * p + 3;
      rls.agregar([t, p, 1], sig);
      t = sig;
    }
    final th = rls.theta;
    expect(th[0], closeTo(0.9, 0.009));
    expect(th[1], closeTo(0.5, 0.005));
    expect(th[2], closeTo(3, 0.03));
  });
}
