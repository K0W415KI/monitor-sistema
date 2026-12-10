import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/iconos.dart';

void main() {
  testWidgets('Icono activo va relleno y con peso 400', (t) async {
    await t.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr,
        child: Icono(Ic.resumen, activo: true)));
    final i = t.widget<Icon>(find.byType(Icon));
    expect(i.fill, 1);
    expect(i.weight, 400);
    expect(i.icon!.fontFamily, 'MaterialSymbolsRounded');
  });

  testWidgets('Icono inactivo va en contorno y con peso 300', (t) async {
    await t.pumpWidget(const Directionality(
        textDirection: TextDirection.ltr, child: Icono(Ic.ajustes)));
    final i = t.widget<Icon>(find.byType(Icon));
    expect(i.fill, 0);
    expect(i.weight, 300);
    expect(i.size, 19);
    expect(i.opticalSize, 20);
  });
}
