import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/iconos.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/ui/comunes.dart';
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

class _Fijo implements ProveedorIncidentes {
  _Fijo(this.lista);
  final List<Incidente> lista;
  @override
  List<Incidente> actualizar(Muestra m) => lista;
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

Finder _conAncho(double w) => find.byWidgetPredicate(
    (x) => x is Container && x.decoration is BoxDecoration && x.constraints?.maxWidth == w && x.constraints?.minWidth == w);

Finder _punto(double d) => find.byWidgetPredicate((x) =>
    x is Container &&
    x.decoration is BoxDecoration &&
    (x.decoration as BoxDecoration).shape == BoxShape.circle &&
    x.constraints?.maxWidth == d);

Color _colorPunto(WidgetTester t, Finder f) =>
    ((t.widget<Container>(f.first)).decoration as BoxDecoration).color!;

void _ventana(WidgetTester t, Size s) {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('encabezado de 30 px y menú de 150 px en modo normal', (t) async {
    _ventana(t, const Size(1200, 800));
    final e = EstadoApp(proveedor: _Fijo(const []));
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    final enc = find.byWidgetPredicate((x) => x is Container && x.constraints?.maxHeight == 30 && x.constraints?.minHeight == 30);
    expect(t.getSize(enc).height, 30);
    expect(t.getSize(_conAncho(150)).width, 150);
  });

  testWidgets('modo compacto: columna del menú de 56 px', (t) async {
    _ventana(t, const Size(800, 520));
    final e = EstadoApp(proveedor: _Fijo(const []));
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    expect(t.getSize(_conAncho(56)).width, 56);
  });

  testWidgets('ítem activo: fondo s2, filete de 2 px en ac e ícono relleno en ac', (t) async {
    _ventana(t, const Size(1200, 800));
    final e = EstadoApp(proveedor: _Fijo(const []));
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    final fondo = find.byWidgetPredicate((x) =>
        x is Container && x.decoration is BoxDecoration && (x.decoration as BoxDecoration).color == Paleta.oscura.s2);
    expect(fondo, findsOneWidget);
    final filete = find.byWidgetPredicate((x) => x is ColoredBox && x.color == Paleta.oscura.ac);
    expect(filete, findsOneWidget);
    expect(t.getSize(filete).width, 2);
    final activos = t.widgetList<Icono>(find.byType(Icono)).where((i) => i.activo).toList();
    expect(activos.length, 1);
    expect(activos.single.icono, Ic.resumen);
    expect(activos.single.color, Paleta.oscura.ac);
  });

  for (final (nivel, esperado) in [(Nivel.critico, Paleta.oscura.crit), (Nivel.advertencia, Paleta.oscura.warn)]) {
    testWidgets('insignia en ${nivel.name} usa su color', (t) async {
      _ventana(t, const Size(1200, 800));
      final e = EstadoApp(proveedor: _Fijo([incidente(TipoIncidente.memoria, nivel)]));
      e.recibir(muestra());
      await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
      final pil = t.widget<Pildora>(find.byType(Pildora));
      expect(pil.nivel, nivel);
      expect(t.widget<Text>(find.text('1')).style!.color, esperado);
    });
  }

  testWidgets('insignia de un incidente informativo: neutra (t2 sobre s2)', (t) async {
    _ventana(t, const Size(1200, 800));
    final e = EstadoApp(proveedor: _Fijo([incidente(TipoIncidente.fuga, Nivel.info)]));
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    expect(t.widget<Pildora>(find.byType(Pildora)).nivel, isNull);
    expect(t.widget<Text>(find.text('1')).style!.color, Paleta.oscura.t2);
  });

  testWidgets('clic en el estado del encabezado pausa y reanuda la vista, con tooltip', (t) async {
    _ventana(t, const Size(1200, 800));
    final e = EstadoApp(proveedor: _Fijo(const []));
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    expect(find.byTooltip(Tx.pausarVista), findsOneWidget);
    await t.tap(find.text(Tx.enTiempoReal));
    await t.pump();
    expect(e.pausado, isTrue);
    expect(find.text(Tx.enPausa), findsOneWidget);
    expect(find.byTooltip(Tx.reanudarVista), findsOneWidget);
    await t.tap(find.text(Tx.enPausa));
    await t.pump();
    expect(e.pausado, isFalse);
    final cursor = find.ancestor(of: find.text(Tx.enTiempoReal), matching: find.byType(MouseRegion));
    expect(t.widgetList<MouseRegion>(cursor).any((m) => m.cursor == SystemMouseCursors.click), isTrue);
  });

  testWidgets('Ajustes es el último ítem, abajo del espacio flexible', (t) async {
    _ventana(t, const Size(1200, 800));
    final e = EstadoApp(proveedor: _Fijo(const []));
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    final y = t.getTopLeft(find.text(Tx.ajustes)).dy;
    for (final n in [Tx.resumen, Tx.rendimiento, Tx.disco, Tx.historial]) {
      expect(y, greaterThan(t.getTopLeft(find.text(n)).dy + 200), reason: n);
    }
  });

  testWidgets('puntos del encabezado y de la barra pasan a t3 si está atrasada', (t) async {
    _ventana(t, const Size(1200, 800));
    var ahora = DateTime(2026, 12, 8, 8, 42, 16);
    final e = EstadoApp(proveedor: _Fijo(const []), reloj: () => ahora);
    e.recibir(muestra());
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    expect(_colorPunto(t, _punto(6)), Paleta.oscura.ok);
    expect(_colorPunto(t, _punto(5)), Paleta.oscura.ok);
    ahora = ahora.add(const Duration(seconds: 30));
    e.ir(Seccion.disco);
    await t.pump();
    expect(_colorPunto(t, _punto(6)), Paleta.oscura.t3);
    expect(_colorPunto(t, _punto(5)), Paleta.oscura.t3);
  });

  testWidgets('la barra tiene un separador entre ítems', (t) async {
    _ventana(t, const Size(1200, 800));
    final e = EstadoApp(proveedor: _Fijo(const []));
    e.recibir(muestra()); // CPU, RAM, temperatura, disco y batería
    await t.pumpWidget(_app(Marco(estado: e, equipo: 'PC', secciones: _placeholders()), Paleta.oscura));
    expect(_punto(2), findsNWidgets(4));
  });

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
    expect(t.getSize(_conAncho(56)).width, 56);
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
