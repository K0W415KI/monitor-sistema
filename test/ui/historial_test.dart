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

EstadoApp _estado(ProveedorIncidentes prov) {
  final e = EstadoApp(proveedor: prov);
  for (var i = 0; i < 3; i++) {
    e.recibir(muestra());
  }
  return e;
}

Future<void> _montar(WidgetTester t, EstadoApp e) async {
  t.view.physicalSize = const Size(1100, 720);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(envolver(HistorialPantalla(estado: e)));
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
    expect(find.text(Tx.entreDias('12', '20')), findsOneWidget);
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
