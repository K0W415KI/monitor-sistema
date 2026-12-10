import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/formato.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/sensores/ficha.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/caracteristicas.dart';
import 'package:monitor_sistema/ui/marco.dart';
import 'package:monitor_sistema/ui/rendimiento.dart';

import '../ayudas.dart';

class _Nada implements ProveedorIncidentes {
  @override
  List<Incidente> actualizar(Muestra m) => const [];
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

FichaEquipo _ficha(int n, {int? mts = 1600}) => FichaEquipo(
    ranuras: n * 2,
    placa: 'Gigabyte Technology Co., Ltd. Z87X-OC-CF con un nombre larguísimo que no entra en una línea',
    bios: 'F9',
    fechaBios: '21/08/2014',
    zocalo: 'SOCKET 1150',
    nucleos: 4,
    hilos: 8,
    modulos: [
      for (var i = 0; i < n; i++)
        ModuloMemoria(bytes: 8 << 30, ranura: 'ChannelA-DIMM$i', tipo: 'DDR3', formato: 'DIMM', mts: mts, mtsMax: 1866, fabricante: 'Kingston', modelo: 'KHX1866C9D3/8GX')
    ]);

Future<void> _montar(WidgetTester t, FichaEquipo f, {Size tam = const Size(1100, 720), Paleta p = Paleta.oscura, bool compacto = false}) async {
  t.view.physicalSize = tam;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final e = EstadoApp(proveedor: _Nada())..recibir(muestra(gpu: {'nombre': 'NVIDIA GeForce'}));
  Widget w = Rendimiento(
      estado: e, anim: const AlwaysStoppedAnimation(1.0), datosEquipo: DatosEquipo(ficha: f, procesador: 'Core i7-4770 @ 3.40GHz', windows: 'Windows 11 Pro'));
  if (compacto) w = AlcanceModo(modo: ModoMarco.compacto, child: w);
  await t.pumpWidget(envolver(w, p: p, tam: tam));
  await t.tap(find.text(Tx.caracteristicas));
  await t.pump();
}

void main() {
  testWidgets('muestra tipo, velocidad, ranuras y cada módulo', (t) async {
    await _montar(t, _ficha(2));
    expect(find.text('16 GB'), findsOneWidget);
    expect(find.text('DDR3 · DIMM'), findsOneWidget);
    expect(find.text(Tx.mtsDe(1600, 1866)), findsOneWidget);
    expect(find.text(Tx.ranurasEnUso(2, 4)), findsOneWidget);
    expect(find.text('8 GB · DDR3 · 1600 MT/s'), findsNWidgets(2));
    expect(find.text('Kingston · KHX1866C9D3/8GX'), findsNWidgets(2));
    expect(find.text('Core i7-4770 @ 3.40GHz'), findsOneWidget);
    expect(find.text(Tx.nucleosHilos(4, 8)), findsOneWidget);
  });

  testWidgets('sin datos del firmware: el total de memoria y el resto sin dato', (t) async {
    await _montar(t, const FichaEquipo());
    expect(find.text(gb(muestra().ramTotal, dec: 0)), findsOneWidget);
    expect(find.text(sinDato), findsWidgets);
    expect(find.text(Tx.ranuras), findsNothing);
  });

  test('encabezado: total, tipo y velocidad; sólo el total si no se sabe más', () {
    expect(resumenMemoria(16 << 30, _ficha(2)), '16 GB DDR3 1600 MT/s');
    expect(resumenMemoria(16 << 30, const FichaEquipo()), '16 GB');
  });

  for (final (nombre, p) in [('oscura', Paleta.oscura), ('clara', Paleta.clara)]) {
    for (final n in [4, 8]) {
      testWidgets('sin desbordes en compacto con $n módulos: $nombre', (t) async {
        await _montar(t, _ficha(n), tam: const Size(660, 380), p: p, compacto: true);
        expect(t.takeException(), isNull);
      });
    }
  }
}
