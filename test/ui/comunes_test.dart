import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/ui/comunes.dart';

import '../ayudas.dart';

Widget _tabla(int n, double alto) => SizedBox(
    height: alto,
    child: TablaPaginada(
        columnas: const ['Proceso', 'Mem'],
        derecha: const {1},
        filas: [for (var i = 0; i < n; i++) [Text('p$i'), Text('$i')]]));

void main() {
  testWidgets('TablaPaginada con 40 filas en 200 px no desborda y ofrece «y N más»', (t) async {
    await t.pumpWidget(envolver(_tabla(40, 200)));
    expect(t.takeException(), isNull);
    expect(find.textContaining('más'), findsOneWidget);
    await t.tap(find.textContaining('más'));
    await t.pump();
    expect(find.text('p0'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('TablaPaginada: la última página vuelve al inicio', (t) async {
    await t.pumpWidget(envolver(_tabla(12, 200)));
    for (var i = 0; i < 3; i++) {
      await t.tap(find.textContaining('más'));
      await t.pump();
    }
    expect(find.text('p0'), findsOneWidget);
  });

  testWidgets('TablaPaginada sin faltante no muestra «y N más»', (t) async {
    await t.pumpWidget(envolver(_tabla(3, 200)));
    expect(find.textContaining('más'), findsNothing);
    expect(find.text('p2'), findsOneWidget);
  });

  testWidgets('TablaPaginada vuelve a la página 0 si la actual deja de existir', (t) async {
    await t.pumpWidget(envolver(_tabla(40, 200)));
    await t.tap(find.textContaining('más'));
    await t.pump();
    await t.tap(find.textContaining('más'));
    await t.pump();
    expect(find.text('p0'), findsNothing);
    await t.pumpWidget(envolver(_tabla(3, 200)));
    expect(find.text('p0'), findsOneWidget);
  });

  testWidgets('Boton peligro usa crit', (t) async {
    await t.pumpWidget(envolver(const Boton('Cerrar', tipo: TipoBoton.peligro, onTap: null)));
    final txt = t.widget<Text>(find.text('Cerrar'));
    expect(txt.style!.color, Paleta.oscura.crit);
  });

  testWidgets('Boton llama onTap y principal usa acTx', (t) async {
    var n = 0;
    await t.pumpWidget(envolver(Boton('Ok', tipo: TipoBoton.principal, onTap: () => n++)));
    await t.tap(find.text('Ok'));
    expect(n, 1);
    expect(t.widget<Text>(find.text('Ok')).style!.color, Paleta.oscura.acTx);
  });

  testWidgets('Boton: con Enter sostenido actúa una sola vez', (t) async {
    var n = 0;
    await t.pumpWidget(envolver(StatefulBuilder(builder: (_, cambiar) => Boton('Vez $n', foco: true, onTap: () => cambiar(() => n++)))));
    await t.pump();
    for (final k in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      final antes = n;
      await t.sendKeyDownEvent(k);
      for (var i = 0; i < 5; i++) {
        await t.sendKeyRepeatEvent(k);
        await t.pump();
      }
      await t.sendKeyUpEvent(k);
      expect(n, antes + 1, reason: k.debugName);
      await t.sendKeyEvent(k); // soltar y volver a apretar sí cuenta
      expect(n, antes + 2, reason: k.debugName);
    }
  });

  for (final (que, boton) in [('un clic mientras estaba deshabilitado', kPrimaryButton), ('un clic derecho', kSecondaryButton)]) {
    testWidgets('Boton: $que no hace perder la activación siguiente del lector de pantalla', (t) async {
      final semantica = t.ensureSemantics();
      var n = 0;
      Widget con(String s, VoidCallback? f) => envolver(Boton(s, onTap: f));
      await t.pumpWidget(con('Antes', boton == kPrimaryButton ? null : () => n++));
      await t.tap(find.byType(Boton), buttons: boton, kind: PointerDeviceKind.mouse);
      await t.pump();
      await t.pumpWidget(con('Después', () => n++));
      t.semantics.tap(find.semantics.byLabel('Después'));
      await t.pump();
      expect(n, 1);
      semantica.dispose();
    });
  }

  testWidgets('Pildora con nivel usa el color del nivel; sin nivel t2', (t) async {
    await t.pumpWidget(envolver(const Column(children: [
      Pildora('a', nivel: Nivel.advertencia),
      Pildora('b'),
    ])));
    expect(t.widget<Text>(find.text('a')).style!.color, Paleta.oscura.warn);
    expect(t.widget<Text>(find.text('b')).style!.color, Paleta.oscura.t2);
  });

  testWidgets('Tarjeta pone la etiqueta en mayúsculas; FilaDato y Valor se arman', (t) async {
    await t.pumpWidget(envolver(const Tarjeta(
        etiqueta: 'Memoria',
        child: Column(children: [FilaDato('Libre', '4 GB'), Valor('72', '%')]))));
    expect(find.text('MEMORIA'), findsOneWidget);
    expect(find.text('4 GB'), findsOneWidget);
    expect(find.textContaining('72'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final alto in [40.0, 60.0, 78.0]) {
    for (final n in [40, 0]) {
      testWidgets('TablaPaginada $n filas en $alto px no desborda', (t) async {
        await t.pumpWidget(envolver(_tabla(n, alto)));
        expect(t.takeException(), isNull);
        expect(t.getSize(find.byType(TablaPaginada)).height, lessThanOrEqualTo(alto));
      });
    }
  }

  testWidgets('TablaPaginada recorta celdas largas en una línea', (t) async {
    await t.pumpWidget(envolver(
        SizedBox(
            height: 200,
            child: TablaPaginada(columnas: const ['A', 'B'], filas: [
              [Text('x' * 300), Text('y' * 300)]
            ])),
        tam: const Size(150, 300)));
    expect(t.takeException(), isNull);
    expect(t.getSize(find.text('x' * 300)).height, lessThan(20));
  });
}
