import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/paleta.dart';

double _lin(double c) => c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _lum(Color c) => 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b);

/// Contraste WCAG entre dos colores.
double contraste(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  test('valores oscuros del spec', () {
    expect(Paleta.oscura.bg, const Color(0xFF0E0F11));
    expect(Paleta.oscura.ac, const Color(0xFFF2C230));
    expect(Paleta.clara.ac, const Color(0xFFB88A00));
    expect(Paleta.clara.warn, const Color(0xFFC2570C));
  });

  test('los 13 tokens del spec en los dos temas', () {
    final o = Paleta.oscura, c = Paleta.clara;
    expect([o.bg, o.s1, o.s2, o.ln, o.tx, o.t2, o.t3, o.ac, o.acTx, o.warn, o.crit, o.ok, o.chart], const [
      Color(0xFF0E0F11), Color(0xFF16181B), Color(0xFF1D2024), Color(0xFF272A2F), Color(0xFFECEDEE),
      Color(0xFF9A9EA5), Color(0xFF61666E), Color(0xFFF2C230), Color(0xFF141414), Color(0xFFF28C28),
      Color(0xFFEF5350), Color(0xFF7BC67E), Color(0xFF8B9098),
    ]);
    expect([c.bg, c.s1, c.s2, c.ln, c.tx, c.t2, c.t3, c.ac, c.acTx, c.warn, c.crit, c.ok, c.chart], const [
      Color(0xFFF3F3F1), Color(0xFFFFFFFF), Color(0xFFECECEA), Color(0xFFDCDCD8), Color(0xFF1A1B1D),
      Color(0xFF5C6067), Color(0xFF8C9096), Color(0xFFB88A00), Color(0xFF141414), Color(0xFFC2570C),
      Color(0xFFC62828), Color(0xFF2E7D32), Color(0xFF7A7F87),
    ]);
  });

  test('contraste AA de tx, t2 y acTx en los dos temas', () {
    for (final p in [Paleta.oscura, Paleta.clara]) {
      expect(contraste(p.tx, p.bg), greaterThanOrEqualTo(4.5));
      expect(contraste(p.t2, p.bg), greaterThanOrEqualTo(4.5));
      expect(contraste(p.t2, p.s1), greaterThanOrEqualTo(4.5));
      expect(contraste(p.acTx, p.ac), greaterThanOrEqualTo(4.5));
    }
  });

  test('lerp devuelve el destino en t=1 y el origen en t=0', () {
    expect(Paleta.oscura.lerp(Paleta.clara, 1).bg, Paleta.clara.bg);
    expect(Paleta.oscura.lerp(Paleta.clara, 0).bg, Paleta.oscura.bg);
  });

  test('tinte es el color al 18 % y bordeAviso mezcla warn al 45 % sobre ln', () {
    final t = Paleta.oscura.tinte(Paleta.oscura.warn);
    expect(t.a, closeTo(0.18, 0.01));
    expect(t.r, Paleta.oscura.warn.r);
    expect(Paleta.oscura.bordeAviso, Color.lerp(Paleta.oscura.ln, Paleta.oscura.warn, 0.45));
  });

  testWidgets('temaDe aplica fuente, fondo y la extensión; context.p la lee', (tester) async {
    final tema = temaDe(Paleta.clara, Brightness.light);
    expect(tema.scaffoldBackgroundColor, Paleta.clara.bg);
    expect(tema.extension<Paleta>(), Paleta.clara);
    late Paleta leida;
    await tester.pumpWidget(MaterialApp(
      theme: tema,
      home: Builder(builder: (ctx) {
        leida = ctx.p;
        return const SizedBox();
      }),
    ));
    expect(leida.ac, Paleta.clara.ac);
  });
}
