import 'dart:ui' show Color, FontFeature;

import 'dart:io' show Platform;

/// Diagnóstico por variables de entorno.
class Diag {
  static final _e = Platform.environment;
  static final animMs = int.tryParse(_e['MONITOR_ANIM_MS'] ?? '') ?? 600;
  static final sinCurvas = _e['MONITOR_SIN_CURVAS'] == '1';
  static final sinNumeros = _e['MONITOR_SIN_NUMEROS'] == '1';
  static final sinImagen = _e['MONITOR_SIN_IMAGEN'] == '1';
}

class T {
  static const fuente = 'Segoe UI Variable Text';
  static const fondo = Color(0xFF0B0F17);
  static const tarjeta = Color(0xFF111725);
  static const tarjetaBaja = Color(0xFF0F1522);
  static const tarjeta2 = Color(0xFF151C2C);
  static const linea = Color(0xFF1F2839);
  static const linea2 = Color(0xFF2A3549);
  static const pista = Color(0xFF1C2436);
  static const tinta = Color(0xFFE8ECF3);
  static const suave = Color(0xFF8E9AB0);
  static const tenue = Color(0xFF5D6A82);
  static const cpu = Color(0xFF60A5FA);
  static const tmp = Color(0xFF2DD4BF);
  static const ram = Color(0xFFA78BFA);
  static const pot = Color(0xFFF472B6);
  static const gpu = Color(0xFFFB923C);
  static const ok = Color(0xFF34D399);
  static const warn = Color(0xFFFBBF24);
  static const crit = Color(0xFFF87171);
  static const tab = [FontFeature.tabularFigures()];
}

class Estado {
  final Color color;
  final String texto;
  const Estado(this.color, this.texto);
}

Estado est(double v, double alto, double crit) => v >= crit ? const Estado(T.crit, 'crítico') : (v >= alto ? const Estado(T.warn, 'alto') : const Estado(T.ok, 'normal'));

Color colorPor(double v, double alto, double crit, Color base) => v >= crit ? T.crit : (v >= alto ? T.warn : base);

String f1(num v) => v.toStringAsFixed(1).replaceAll('.', ',');

String gb(num bytes, {int dec = 1}) => '${(bytes / (1 << 30)).toStringAsFixed(dec).replaceAll('.', ',')} GB';

String duracion(int seg) {
  final h = seg ~/ 3600, m = (seg % 3600) ~/ 60;
  return h > 0 ? '$h h ${m.toString().padLeft(2, '0')} min' : '$m min';
}
