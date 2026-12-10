import 'dart:io' show Platform;

/// Diagnóstico por variables de entorno.
class Diag {
  static final _e = Platform.environment;
  static final animMs = int.tryParse(_e['MONITOR_ANIM_MS'] ?? '') ?? 600;
  static final sinCurvas = _e['MONITOR_SIN_CURVAS'] == '1';
  static final sinNumeros = _e['MONITOR_SIN_NUMEROS'] == '1';
  static final sinImagen = _e['MONITOR_SIN_IMAGEN'] == '1';
}
