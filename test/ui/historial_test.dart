import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/graficos.dart';
import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/reglas.dart';
import 'package:monitor_sistema/simulacion.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/comunes.dart';
import 'package:monitor_sistema/ui/historial.dart';
import 'package:monitor_sistema/ui/marco.dart';

import '../ayudas.dart';

class _Prov implements ProveedorIncidentes {
  _Prov(this.proy);
  final List<Proyeccion> proy;
  @override
  List<Incidente> actualizar(Muestra m) => const [];
  @override
  List<Proyeccion> get proyecciones => proy;
  @override
  (int, int)? get aprendiendo => null;
}

/// 30 muestras: lo mínimo para que el gráfico de 1 h deje de decir «Juntando datos…».
EstadoApp _estado(ProveedorIncidentes prov, {int n = 30, Map<String, Object?>? gpu}) {
  final e = EstadoApp(proveedor: prov);
  for (var i = 0; i < n; i++) {
    e.recibir(muestra(gpu: gpu));
  }
  return e;
}

Future<void> _montar(WidgetTester t, EstadoApp e, {Size tam = const Size(1100, 720), ModoMarco? modo}) async {
  t.view.physicalSize = tam;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  Widget w = HistorialPantalla(estado: e);
  if (modo != null) w = AlcanceModo(modo: modo, child: w);
  await t.pumpWidget(envolver(w, tam: tam));
}

class _Aprende extends _Prov {
  _Aprende() : super(const []);
  @override
  (int, int)? get aprendiendo => (1, 3);
}

final _puntos = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('punto:'));

void main() {
  testWidgets('con ReglasDePiso hay un solo período y ninguna tarjeta de proyección', (t) async {
    await _montar(t, _estado(ReglasDePiso()));
    expect(find.text(Tx.periodo1h), findsOneWidget);
    expect(find.text(Tx.periodo24h), findsNothing);
    expect(_puntos, findsNothing);
    expect(find.text(Tx.sinTendencia), findsOneWidget);
  });

  testWidgets('con ProveedorSimulado aparece la proyección destacada y el aprendizaje', (t) async {
    await _montar(t, _estado(ProveedorSimulado()));
    expect(find.text(Tx.entreDias(12, 20)), findsOneWidget);
    expect(_puntos, findsNWidgets(20));
    expect(find.text(Tx.aprendiendo(2, 3)), findsOneWidget);
    expect(find.text(Tx.otrasProyecciones.toUpperCase()), findsOneWidget);
    expect(find.text(Tx.vidaSsd), findsOneWidget);
  });

  testWidgets('una proyección con mostrar: false no aparece', (t) async {
    await _montar(t, _estado(_Prov([
      const Proyeccion(id: 'x', titulo: 'Oculta', valor: 'valor oculto', mostrar: false),
      const Proyeccion(id: 'y', titulo: 'Visible', valor: 'valor visible'),
    ])));
    expect(find.text('Oculta'), findsNothing);
    expect(find.text('Visible'), findsOneWidget);
  });

  testWidgets('con leerHistorico muestra los cuatro períodos y «7 días» pide Periodo.dias7', (t) async {
    final pedidos = <(String, Periodo)>[];
    final fin = DateTime.now();
    final e = EstadoApp(
      proveedor: ReglasDePiso(),
      leerHistorico: (c, p) async {
        pedidos.add((c, p));
        return [
          PuntoHistorico(fin.subtract(const Duration(days: 2)), 10, 60, 30),
          PuntoHistorico(fin.subtract(const Duration(days: 2, minutes: -1)), null, null, null),
          PuntoHistorico(fin.subtract(const Duration(hours: 3)), 20, 80, 40),
          PuntoHistorico(fin.subtract(const Duration(hours: 2)), 5, 90, 45),
        ];
      },
    );
    for (var i = 0; i < 3; i++) {
      e.recibir(muestra());
    }
    await _montar(t, e);
    for (final x in [Tx.periodo1h, Tx.periodo24h, Tx.periodo7d, Tx.periodo30d]) {
      expect(find.text(x), findsOneWidget);
    }
    expect(pedidos, isEmpty); // 1 h sale de la memoria
    await t.tap(find.text(Tx.periodo7d));
    await t.pump();
    await t.pump();
    expect(pedidos, [('cpu', Periodo.dias7)]);
    expect(find.byKey(const ValueKey('hist:cpu:dias7')), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.text(Tx.memoria));
    await t.pump();
    await t.pump();
    expect(pedidos.last, ('ram', Periodo.dias7));
    e.recibir(muestra()); // otra muestra no vuelve a leer antes de un minuto
    await t.pump();
    expect(pedidos.length, 2);
  });

  testWidgets('un período largo sin datos lo dice en vez de mostrar la tarjeta vacía', (t) async {
    final e = EstadoApp(proveedor: ReglasDePiso(), leerHistorico: (c, p) async => const <PuntoHistorico>[]);
    e.recibir(muestra());
    await _montar(t, e);
    expect(find.text(Tx.sinDatosPeriodo), findsNothing);
    await t.tap(find.text(Tx.periodo24h));
    await t.pump();
    await t.pump();
    expect(find.text(Tx.sinDatosPeriodo), findsOneWidget);
  });

  testWidgets('el selector de métrica cambia el gráfico', (t) async {
    await _montar(t, _estado(ReglasDePiso()));
    expect(find.byKey(const ValueKey('hist:cpu:false')), findsOneWidget);
    await t.tap(find.text(Tx.memoria));
    await t.pump();
    expect(find.byKey(const ValueKey('hist:memoria:false')), findsOneWidget);
  });

  for (final (tam, modo) in [
    (const Size(926, 648), ModoMarco.normal),
    (const Size(880, 568), ModoMarco.iconos),
    (const Size(720, 448), ModoMarco.compacto),
  ]) {
    testWidgets('«Aprendiendo…» alineado a la derecha y sin desbordar en ${tam.width.toInt()}x${tam.height.toInt()}', (t) async {
      await _montar(t, _estado(_Aprende()), tam: tam, modo: modo);
      expect(t.takeException(), isNull);
      final texto = find.text(Tx.aprendiendo(1, 3));
      expect(texto, findsOneWidget);
      // Ocupa todo lo que sobra a la derecha de los selectores (no la mitad, como con Spacer + Flexible).
      final r = t.getRect(texto);
      expect(r.right, closeTo(tam.width, 0.5));
      expect(r.left, closeTo(t.getRect(find.byWidgetPredicate((w) => w is Segmentado).last).right + 12, 0.5));
      expect(t.widget<Text>(texto).textAlign, TextAlign.right);
    });
  }

  testWidgets('1 h anclado a la ventana: pocos datos quedan a la derecha, «−1 h» a la izquierda y caché por versión', (t) async {
    final e = _estado(ReglasDePiso(), n: 40);
    await _montar(t, e);
    final g = t.widget<Grafico>(find.byKey(const ValueKey('hist:cpu:false')));
    expect(g.datos.length, 40);
    expect(g.total, Serie.cap);
    expect(g.izquierda, Tx.hace1h);
    expect(g.version, e.historial.cpu.version);
    // Con la hora llena se reduce, y la ventana sigue siendo la hora entera.
    for (var i = 0; i < 2000; i++) {
      e.recibir(muestra(cpu: (i % 7).toDouble()));
    }
    await t.pump();
    final g2 = t.widget<Grafico>(find.byKey(const ValueKey('hist:cpu:false')));
    expect(g2.total, g2.datos.length);
    expect(g2.version, e.historial.cpu.version);
  });

  testWidgets('con menos de 30 muestras el gráfico de 1 h dice «Juntando datos…»', (t) async {
    await _montar(t, _estado(ReglasDePiso(), n: 29));
    expect(find.text(Tx.juntandoDatos), findsOneWidget);
    expect(find.byType(Grafico), findsNothing);
  });

  testWidgets('con tarjeta gráfica el selector suma GPU y Temp. GPU, que muestran sus series', (t) async {
    final e = _estado(ReglasDePiso(), gpu: const {'nombre': 'GPU', 'carga': 40.0, 'temp': 55.0});
    await _montar(t, e);
    expect(find.text(Tx.tempCpu), findsOneWidget);
    await t.tap(find.text(Tx.gpu));
    await t.pump();
    expect(t.widget<Grafico>(find.byKey(const ValueKey('hist:gpu:false'))).version, e.historial.gpu.version);
    await t.tap(find.text(Tx.tempGpu));
    await t.pump();
    final g = t.widget<Grafico>(find.byKey(const ValueKey('hist:temperaturaGpu:false')));
    expect(g.lo, 30);
    expect(g.datos.last, 55);
  });

  for (final (tam, modo) in [
    (const Size(926, 648), ModoMarco.normal),
    (const Size(880, 568), ModoMarco.iconos),
    (const Size(720, 448), ModoMarco.compacto),
  ]) {
    testWidgets('con las cinco métricas y cuatro períodos no desborda en ${tam.width.toInt()}x${tam.height.toInt()}', (t) async {
      final e = EstadoApp(proveedor: ReglasDePiso(), leerHistorico: (_, _) async => const []);
      for (var i = 0; i < 30; i++) {
        e.recibir(muestra(gpu: const {'nombre': 'GPU', 'carga': 40.0, 'temp': 55.0}));
      }
      await _montar(t, e, tam: tam, modo: modo);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('en tamaño mínimo y compacto no desborda', (t) async {
    t.view.physicalSize = const Size(800, 400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(envolver(
        AlcanceModo(modo: ModoMarco.compacto, child: HistorialPantalla(estado: _estado(ProveedorSimulado()))),
        tam: const Size(800, 400)));
    expect(t.takeException(), isNull);
    expect(find.text(Tx.otrasProyecciones.toUpperCase()), findsNothing);
  });

  group('reducirConPicos', () {
    test('conserva el valor de un pico aislado', () {
      final v = List<double>.filled(2000, 10)..[1234] = 99;
      expect(reducirConPicos(v, 300).reduce((a, b) => a > b ? a : b), 99);
    });
    test('no supera el máximo y conserva primero y último', () {
      final v = List<double>.generate(1801, (i) => (i * 7 % 13).toDouble());
      final r = reducirConPicos(v, 300);
      expect(r.length, lessThanOrEqualTo(300));
      expect(r.first, v.first);
      expect(r.last, v.last);
    });
    test('si ya entra, devuelve la misma lista', () {
      final v = [1.0, 2.0, 3.0];
      expect(identical(reducirConPicos(v, 300), v), isTrue);
    });
  });
}
