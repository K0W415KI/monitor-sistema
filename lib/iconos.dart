import 'package:material_ui/material_ui.dart';

/// Glifos de Material Symbols Rounded (fuente variable en assets/fuentes).
/// Los codepoints salen de MaterialSymbolsRounded.codepoints.
abstract final class Ic {
  static const String _f = 'MaterialSymbolsRounded';

  static const IconData resumen = IconData(0xe66b, fontFamily: _f); // space_dashboard
  static const IconData rendimiento = IconData(0xe9e4, fontFamily: _f); // speed
  static const IconData disco = IconData(0xf80e, fontFamily: _f); // hard_drive
  static const IconData historial = IconData(0xe8b3, fontFamily: _f); // history
  static const IconData ajustes = IconData(0xe8b8, fontFamily: _f); // settings
  static const IconData eficiencia = IconData(0xea35, fontFamily: _f); // eco
  static const IconData pausar = IconData(0xe034, fontFamily: _f); // pause
  static const IconData ignorar = IconData(0xe7f8, fontFamily: _f); // notifications_paused
  static const IconData cerrar = IconData(0xe5cd, fontFamily: _f); // close
  static const IconData administrador = IconData(0xf650, fontFamily: _f); // shield_person
  static const IconData reanudar = IconData(0xe037, fontFamily: _f); // play_arrow
  static const IconData deshacer = IconData(0xe166, fontFamily: _f); // undo
  static const IconData problema = IconData(0xf083, fontFamily: _f); // warning
  static const IconData vistaPrevia = IconData(0xe8f4, fontFamily: _f); // visibility
}

/// Ícono con los ejes variables de la app: relleno y más grueso si está activo.
class Icono extends StatelessWidget {
  const Icono(this.icono, {super.key, this.activo = false, this.tam = 19, this.color});

  final IconData icono;
  final bool activo;
  final double tam;
  final Color? color;

  @override
  Widget build(BuildContext context) => Icon(
        icono,
        size: tam,
        fill: activo ? 1 : 0,
        weight: activo ? 400 : 300,
        opticalSize: 20,
        color: color,
      );
}
