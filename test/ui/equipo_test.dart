import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/comunes.dart';
import 'package:monitor_sistema/ui/equipo.dart';

import '../ayudas.dart';

Future<void> _montar(WidgetTester t, Muestra m, {Size tam = const Size(1100, 720), Paleta p = Paleta.oscura, bool compacto = false}) async {
  t.view.physicalSize = tam;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(envolver(SizedBox(width: tam.width, height: tam.height - 120, child: Equipo(m: m, compacto: compacto)), p: p, tam: tam));
}

const _igpu = <String, Object?>{'nombre': 'Intel(R) UHD Graphics', 'integrada': true, 'carga': 12.0, 'memUsadaMB': 900.0, 'memTotalMB': 8000.0, 'relojMHz': 1100.0};
const _dgpu = <String, Object?>{'nombre': 'NVIDIA RTX', 'integrada': false, 'carga': 30.0, 'memUsadaMB': 2048.0, 'memTotalMB': 6144.0, 'temp': 61.0};

void main() {
  testWidgets('con sólo una iGPU muestra su tarjeta con «Memoria compartida»', (t) async {
    await _montar(t, muestra(gpus: [_igpu]));
    expect(find.text(Tx.tarjetaGrafica.toUpperCase()), findsOneWidget);
    expect(find.text('Intel(R) UHD Graphics'), findsOneWidget);
    expect(find.text(Tx.memoriaCompartida), findsOneWidget);
    expect(find.text(Tx.memoria), findsNothing);
  });

  testWidgets('con iGPU y dedicada se muestra la dedicada con «Memoria»', (t) async {
    await _montar(t, muestra(gpus: [_igpu, _dgpu]));
    expect(find.text('NVIDIA RTX'), findsOneWidget);
    expect(find.text(Tx.memoria), findsOneWidget);
    expect(find.text(Tx.memoriaCompartida), findsNothing);
  });

  testWidgets('batería con ciclos informados', (t) async {
    await _montar(t, muestra(batCiclos: 312, batPct: 70, enchufada: false));
    expect(find.text(Tx.ciclos), findsOneWidget);
    expect(find.text('312'), findsOneWidget);
  });

  testWidgets('batería sin ciclos: «no informado»', (t) async {
    await _montar(t, muestra(batPct: 70, enchufada: false));
    expect(find.text(Tx.ciclos), findsOneWidget);
    expect(find.text(Tx.noInformado), findsOneWidget);
  });

  for (final (nombre, p) in [('oscura', Paleta.oscura), ('clara', Paleta.clara)]) {
    testWidgets('sin desbordes compacto 800 × 520 con iGPU y batería: $nombre', (t) async {
      await _montar(t, muestra(gpus: [_igpu], batCiclos: 5), tam: const Size(800, 520), p: p, compacto: true);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('píldora de núcleos: sin señal térmica dice Sin datos', (t) async {
    await _montar(t, muestra(temp: null, hwOk: false));
    expect(find.text(Tx.sinDatos), findsOneWidget);
    expect(find.text(Tx.sinTemperaturas), findsNothing);
  });

  testWidgets('píldora de núcleos: sólo flags con presión frenando dice lo mismo que Resumen, en advertencia', (t) async {
    await _montar(t, muestra(freno: true, temp: null, hwOk: false, limiteFlags: 1));
    expect(find.text(Tx.sinDatos), findsNothing);
    expect(find.text(Tx.presionFrenando), findsOneWidget);
    final p = t.widget<Pildora>(find.widgetWithText(Pildora, Tx.presionFrenando));
    expect(p.nivel, Nivel.advertencia);
  });

  testWidgets('píldora de núcleos: freno por límite con grados fríos es advertencia; con 85 o más, por calor', (t) async {
    await _montar(t, muestra(freno: true, temp: 60, limiteRend: 62));
    expect(find.text(Tx.presionFrenando), findsOneWidget);
    expect(find.text(Tx.frenandoPorCalor), findsNothing);
    await _montar(t, muestra(freno: true, temp: 90, limiteRend: 62));
    expect(find.text(Tx.frenandoPorCalor), findsOneWidget);
  });
}
