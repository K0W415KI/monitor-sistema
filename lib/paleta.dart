import 'package:material_ui/material_ui.dart';

/// Tokens de color «Grafito y amarillo» (spec §6), uno por tema.
class Paleta extends ThemeExtension<Paleta> {
  final Color bg, s1, s2, ln, tx, t2, t3, ac, acTx, warn, crit, ok, chart;

  const Paleta({
    required this.bg,
    required this.s1,
    required this.s2,
    required this.ln,
    required this.tx,
    required this.t2,
    required this.t3,
    required this.ac,
    required this.acTx,
    required this.warn,
    required this.crit,
    required this.ok,
    required this.chart,
  });

  static const oscura = Paleta(
    bg: Color(0xFF0E0F11),
    s1: Color(0xFF16181B),
    s2: Color(0xFF1D2024),
    ln: Color(0xFF272A2F),
    tx: Color(0xFFECEDEE),
    t2: Color(0xFF9A9EA5),
    t3: Color(0xFF61666E),
    ac: Color(0xFFF2C230),
    acTx: Color(0xFF141414),
    warn: Color(0xFFF28C28),
    crit: Color(0xFFEF5350),
    ok: Color(0xFF7BC67E),
    chart: Color(0xFF8B9098),
  );

  static const clara = Paleta(
    bg: Color(0xFFF3F3F1),
    s1: Color(0xFFFFFFFF),
    s2: Color(0xFFECECEA),
    ln: Color(0xFFDCDCD8),
    tx: Color(0xFF1A1B1D),
    t2: Color(0xFF5C6067),
    t3: Color(0xFF8C9096),
    ac: Color(0xFFB88A00),
    acTx: Color(0xFF141414),
    warn: Color(0xFFC2570C),
    crit: Color(0xFFC62828),
    ok: Color(0xFF2E7D32),
    chart: Color(0xFF7A7F87),
  );

  /// Fondo tintado (píldoras, insignias): el color al 18 %.
  Color tinte(Color c) => c.withValues(alpha: 0.18);

  /// Borde de tarjeta en advertencia: `warn` al 45 % sobre `ln`.
  Color get bordeAviso => Color.lerp(ln, warn, 0.45)!;

  @override
  Paleta copyWith({
    Color? bg, Color? s1, Color? s2, Color? ln, Color? tx, Color? t2, Color? t3,
    Color? ac, Color? acTx, Color? warn, Color? crit, Color? ok, Color? chart,
  }) =>
      Paleta(
        bg: bg ?? this.bg, s1: s1 ?? this.s1, s2: s2 ?? this.s2, ln: ln ?? this.ln,
        tx: tx ?? this.tx, t2: t2 ?? this.t2, t3: t3 ?? this.t3, ac: ac ?? this.ac,
        acTx: acTx ?? this.acTx, warn: warn ?? this.warn, crit: crit ?? this.crit,
        ok: ok ?? this.ok, chart: chart ?? this.chart,
      );

  @override
  Paleta lerp(ThemeExtension<Paleta>? other, double t) {
    if (other is! Paleta) return this;
    Color m(Color a, Color b) => Color.lerp(a, b, t)!;
    return Paleta(
      bg: m(bg, other.bg), s1: m(s1, other.s1), s2: m(s2, other.s2), ln: m(ln, other.ln),
      tx: m(tx, other.tx), t2: m(t2, other.t2), t3: m(t3, other.t3), ac: m(ac, other.ac),
      acTx: m(acTx, other.acTx), warn: m(warn, other.warn), crit: m(crit, other.crit),
      ok: m(ok, other.ok), chart: m(chart, other.chart),
    );
  }
}

extension PaletaDe on BuildContext {
  Paleta get p => Theme.of(this).extension<Paleta>()!;
}

/// Tema de la aplicación para una paleta.
ThemeData temaDe(Paleta p, Brightness b) => ThemeData(
      brightness: b,
      fontFamily: 'Segoe UI Variable Text',
      fontFamilyFallback: const ['Segoe UI'],
      scaffoldBackgroundColor: p.bg,
      extensions: [p],
    );

/// Código QR del vínculo con el celular: negro sobre blanco en los dos temas (las cámaras leen mejor así).
const qrFondo = Color(0xFFFFFFFF);
const qrModulo = Color(0xFF000000);
