import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/simulacion.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/marco.dart';

import '../ayudas.dart';

Map<Seccion, WidgetBuilder> _placeholders() => {
      for (final s in Seccion.values) s: (_) => const Placeholder(),
    };

Widget _app(Widget w, Paleta p) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: temaDe(p, identical(p, Paleta.clara) ? Brightness.light : Brightness.dark),
      home: Scaffold(body: w),
    );

void main() {
  test('modos', () {
    expect(modoPara(const Size(1200, 720)), ModoMarco.normal);
    expect(modoPara(const Size(1000, 720)), ModoMarco.iconos);
    expect(modoPara(const Size(1200, 600)), ModoMarco.compacto);
    expect(modoPara(const Size(959, 800)), ModoMarco.compacto);
    expect(modoPara(const Size(1100, 640)), ModoMarco.normal);
  });

  for (final tam in const [Size(800, 520), Size(959, 639), Size(1100, 720), Size(1920, 1080)]) {
    for (final p in [Paleta.oscura, Paleta.clara]) {
      testWidgets('marco sin desbordes a $tam en todas las secciones (${identical(p, Paleta.clara) ? 'clara' : 'oscura'})', (t) async {
        t.view.physicalSize = tam;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final e = EstadoApp(proveedor: ProveedorSimulado());
        e.recibir(muestra());
        await t.pumpWidget(_app(Marco(estado: e, equipo: 'Notebook · i5 12.ª gen · 32 GB', secciones: _placeholders()), p));
        for (final s in Seccion.values) {
          e.ir(s);
          await t.pump();
          expect(t.takeException(), isNull, reason: s.name);
        }
      });
    }
  }

  testWidgets('sin muestra no falla', (t) async {
    final e = EstadoApp(proveedor: ProveedorSimulado());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    expect(t.takeException(), isNull);
  });

  testWidgets('clic en el menú cambia de sección y muestra la insignia', (t) async {
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final e = EstadoApp(proveedor: ProveedorSimulado());
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    expect(find.text('1'), findsOneWidget); // insignia en Rendimiento
    await t.tap(find.text(Tx.rendimiento));
    await t.pump();
    expect(e.seccion, Seccion.rendimiento);
    await t.tap(find.text(Tx.ajustes));
    await t.pump();
    expect(e.seccion, Seccion.ajustes);
  });

  testWidgets('modo íconos: menú de 56 px, tooltip y punto en lugar de número', (t) async {
    t.view.physicalSize = const Size(1000, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final e = EstadoApp(proveedor: ProveedorSimulado());
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    expect(find.text(Tx.rendimiento), findsNothing);
    expect(find.text('1'), findsNothing);
    expect(find.byTooltip(Tx.rendimiento), findsOneWidget);
    expect(t.getSize(find.byTooltip(Tx.resumen)).width, 39);
    await t.tap(find.byTooltip(Tx.disco));
    await t.pump();
    expect(e.seccion, Seccion.disco);
  });

  testWidgets('encabezado: tiempo real, pausa y sin lecturas', (t) async {
    var ahora = DateTime(2026, 12, 8, 8, 42, 16);
    final e = EstadoApp(proveedor: ProveedorSimulado(), reloj: () => ahora);
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    expect(find.text(Tx.enTiempoReal), findsOneWidget);
    e.alternarPausa();
    await t.pump();
    expect(find.text(Tx.enPausa), findsOneWidget);
    e.alternarPausa();
    ahora = ahora.add(const Duration(seconds: 30));
    e.ir(Seccion.disco);
    await t.pump();
    expect(find.text(Tx.sinLecturasDesde('08:42')), findsOneWidget);
  });

  testWidgets('las secciones leen el modo con ModoMarco.de', (t) async {
    t.view.physicalSize = const Size(800, 520);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final e = EstadoApp(proveedor: ProveedorSimulado());
    e.recibir(muestra());
    ModoMarco? visto;
    await t.pumpWidget(_app(
        Marco(estado: e, equipo: 'PC', secciones: {
          for (final s in Seccion.values)
            s: (c) {
              visto = ModoMarco.de(c);
              return const SizedBox();
            }
        }),
        Paleta.oscura));
    expect(visto, ModoMarco.compacto);
  });
}
