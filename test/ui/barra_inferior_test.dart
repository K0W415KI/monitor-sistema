import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/formato.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/barra_inferior.dart';

import '../ayudas.dart';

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

EstadoApp estadoCon(Muestra m, {List<Incidente> incidentes = const []}) {
  final e = EstadoApp(proveedor: _Fijo(incidentes));
  e.recibir(m);
  return e;
}

Color? colorDe(WidgetTester t, String texto) {
  final w = t.widget<Text>(find.textContaining(texto).first);
  final span = w.textSpan as TextSpan;
  return (span.children!.last as TextSpan).style!.color;
}

void main() {
  testWidgets('barra omite temperatura y batería si no hay', (t) async {
    final e = estadoCon(muestra(temp: null, batPct: 255));
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    expect(find.textContaining('°C'), findsNothing);
    expect(find.textContaining(Tx.bateria), findsNothing);
    expect(find.textContaining(Tx.cpu), findsOneWidget);
  });

  testWidgets('muestra todos los ítems si hay datos', (t) async {
    final e = estadoCon(muestra());
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    expect(find.textContaining('°C'), findsOneWidget);
    expect(find.textContaining(Tx.bateria), findsOneWidget);
    expect(find.textContaining('C: '), findsOneWidget);
    expect(find.text(hora(e.ultimaLectura!)), findsOneWidget);
  });

  testWidgets('RAM en advertencia va en warn y sin incidente nunca en crit', (t) async {
    final e = estadoCon(muestra(ramPct: 95), incidentes: const []);
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    expect(colorDe(t, Tx.ram), Paleta.oscura.warn);
  });

  testWidgets('RAM crítica con incidente crítico va en crit', (t) async {
    final e = estadoCon(muestra(ramPct: 95), incidentes: [incidente(TipoIncidente.memoria, Nivel.critico)]);
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    expect(colorDe(t, Tx.ram), Paleta.oscura.crit);
  });

  testWidgets('valor normal va en t2', (t) async {
    final e = estadoCon(muestra());
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    expect(colorDe(t, Tx.cpu), Paleta.oscura.t2);
  });

  testWidgets('barra mide 18 px', (t) async {
    final e = estadoCon(muestra());
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    expect(t.getSize(find.byType(BarraInferior)).height, 18);
  });

  testWidgets('sin muestra la barra queda vacía y no falla', (t) async {
    final e = EstadoApp(proveedor: _Fijo(const []));
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    expect(t.takeException(), isNull);
    expect(t.getSize(find.byType(BarraInferior)).height, 18);
  });

  testWidgets('clics llevan a Rendimiento y Disco', (t) async {
    final e = estadoCon(muestra());
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    await t.tap(find.textContaining('C: '));
    expect(e.seccion, Seccion.disco);
    await t.tap(find.textContaining(Tx.cpu));
    expect(e.seccion, Seccion.rendimiento);
    e.ir(Seccion.resumen);
    await t.tap(find.textContaining(Tx.bateria));
    expect(e.seccion, Seccion.rendimiento);
    e.ir(Seccion.resumen);
    await t.tap(find.textContaining('°C'));
    expect(e.seccion, Seccion.rendimiento);
  });

  testWidgets('en 400 px recorta ítems sin desbordar, con hora visible y texto de 10 px', (t) async {
    final e = estadoCon(muestra());
    await t.pumpWidget(envolver(BarraInferior(estado: e), tam: const Size(400, 100)));
    expect(t.takeException(), isNull);
    final h = find.text(hora(e.ultimaLectura!));
    expect(h, findsOneWidget);
    expect(t.getTopRight(h).dx, lessThanOrEqualTo(400));
    expect(DefaultTextStyle.of(t.element(find.textContaining(Tx.cpu))).style.fontSize, 10);
  });

  testWidgets('disco sin letras no se muestra', (t) async {
    final e = estadoCon(muestra(discos: [discoMap(letras: const [])]));
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    expect(find.textContaining(Tx.libres('')), findsNothing);
  });

  test('discoDeSistema: sin C elige el primero con letras', () {
    final m = muestra(
      discos: [
        discoMap(nombre: 'Sin unidad', letras: const []),
        discoMap(nombre: 'Datos', letras: const ['D']),
      ],
    );
    expect(BarraInferior.discoDeSistema(m)!.nombre, 'Datos');
    final conC = muestra(
      discos: [
        discoMap(nombre: 'Datos', letras: const ['D']),
        discoMap(nombre: 'Sistema', letras: const ['C']),
      ],
    );
    expect(BarraInferior.discoDeSistema(conC)!.nombre, 'Sistema');
  });

  testWidgets('tarjeta gráfica: «GPU 37 % · 64 °C» en t2, en warn si se calienta, y lleva a Rendimiento', (t) async {
    final e = estadoCon(muestra(gpu: const {'nombre': 'GPU', 'carga': 37.0, 'temp': 64.0}));
    await t.pumpWidget(envolver(BarraInferior(estado: e)));
    expect(
      find.text(
        '${Tx.gpu} 37 %$sepPunto'
        '64 °C',
      ),
      findsOneWidget,
    );
    expect(colorDe(t, '64 °C'), Paleta.oscura.t2);
    await t.tap(find.textContaining(Tx.gpu));
    expect(e.seccion, Seccion.rendimiento);
    expect(e.tomarPedidoEquipo(), isTrue);
    final caliente = estadoCon(muestra(gpu: const {'nombre': 'GPU', 'temp': 88.0}));
    await t.pumpWidget(envolver(BarraInferior(estado: caliente)));
    expect(find.text('${Tx.gpu} 88 °C'), findsOneWidget);
    expect(colorDe(t, '88 °C'), Paleta.oscura.warn);
  });

  testWidgets('sin tarjeta gráfica, o sin carga ni grados, no hay GPU', (t) async {
    await t.pumpWidget(envolver(BarraInferior(estado: estadoCon(muestra()))));
    expect(find.textContaining(Tx.gpu), findsNothing);
    await t.pumpWidget(envolver(BarraInferior(estado: estadoCon(muestra(gpu: const {'nombre': 'GPU'})))));
    expect(find.textContaining(Tx.gpu), findsNothing);
  });
}
