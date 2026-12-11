import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/ui/acciones.dart';

import '../ayudas.dart';

void main() {
  var toques = 0;
  Future<RenderEncoge> montar(WidgetTester t, double alto) async {
    toques = 0;
    await t.pumpWidget(envolver(SizedBox(
      width: 200,
      height: alto,
      child: Encoge(prescindibles: 2, children: [
        GestureDetector(onTap: () => toques++, child: const SizedBox(height: 40, child: ColoredBox(color: Colors.red, child: Text('boton')))),
        const SizedBox(height: 20, child: Text('resultado')),
        const SizedBox(height: 20, child: Text('nota1')),
        const SizedBox(height: 20, child: Text('nota2')),
      ]),
    )));
    expect(t.takeException(), isNull);
    return t.renderObject(find.byType(Encoge));
  }

  List<String> visibles() => [for (final s in ['boton', 'resultado', 'nota1', 'nota2']) if (find.text(s).hitTestable().evaluate().isNotEmpty) s];

  for (final (alto, escala, quedan) in [
    (100.0, 1.0, ['boton', 'resultado', 'nota1', 'nota2']),
    (80.0, 0.8, ['boton', 'resultado', 'nota1', 'nota2']),
    (78.0, 0.95, ['boton', 'resultado', 'nota1']),
    (60.0, 1.0, ['boton', 'resultado']),
    (48.0, 0.8, ['boton', 'resultado']),
  ]) {
    testWidgets('en $alto px: escala $escala y quedan $quedan', (t) async {
      final r = await montar(t, alto);
      expect(r.escala, closeTo(escala, 0.001));
      expect(visibles(), quedan);
      await t.tap(find.text('boton'));
      expect(toques, 1);
    });
  }

  testWidgets('lo que no se muestra tampoco se anuncia', (t) async {
    final s = t.ensureSemantics();
    await montar(t, 60);
    expect(find.semantics.byLabel('resultado'), findsOne);
    expect(find.semantics.byLabel('nota1'), findsNothing);
    s.dispose();
  });

  testWidgets('sin lugar ni para lo imprescindible, se achica más antes que faltar un botón o el resultado', (t) async {
    final r = await montar(t, 36);
    expect(r.escala, lessThan(RenderEncoge.minimo));
    expect(visibles(), ['boton', 'resultado']);
  });
}
