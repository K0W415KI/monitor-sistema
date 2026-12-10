// Principio 2 (spec §8): un valor sólo se pinta en rojo si hay un incidente crítico abierto que lo respalde.
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/ui/disco.dart';
import 'package:monitor_sistema/ui/equipo.dart';

import '../ayudas.dart';

const _gb = 1 << 30;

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

final _raiz = GlobalKey();

/// Cuenta los píxeles pintados exactamente con [c] dentro de la raíz.
Future<int> _pixeles(WidgetTester t, Color c) async {
  final ro = _raiz.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final datos = await t.runAsync(() async {
    final img = await ro.toImage();
    final b = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    img.dispose();
    return b!;
  });
  final r = (c.r * 255).round(), g = (c.g * 255).round(), b = (c.b * 255).round();
  var n = 0;
  for (var i = 0; i < datos!.lengthInBytes; i += 4) {
    if (datos.getUint8(i) == r && datos.getUint8(i + 1) == g && datos.getUint8(i + 2) == b) n++;
  }
  return n;
}

Future<void> _montar(WidgetTester t, Widget w) async {
  t.view.physicalSize = const Size(1100, 720);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(envolver(RepaintBoundary(key: _raiz, child: SizedBox(width: 1000, height: 600, child: w))));
  await t.pump();
}

Muestra _critica() => muestra(
      cpu: 99,
      temp: 97,
      batPct: 10,
      enchufada: false,
      nucleos: const [
        ['P-core 0', 97.0, 3.4],
        ['P-core 1', 96.0, 3.2],
      ],
      gpu: const {
        'nombre': 'GPU', 'temp': 95.0, 'caliente': 99.0, 'carga': 99.0, 'potencia': 40.0,
        'memUsadaMB': 2048.0, 'memLibreMB': 6144.0, 'relojMHz': 1500.0, 'ventiladorRpm': 1200.0, 'freno': true,
      },
      discos: [
        {...discoMap(nombre: 'Lleno', letras: const ['C'], libre: 5 * _gb, total: 500 * _gb), 'vida': 10.0},
      ],
    );

void main() {
  final crit = Paleta.oscura.crit;

  testWidgets('Equipo con valores críticos y sin incidentes no pinta nada en rojo', (t) async {
    await _montar(t, Equipo(m: _critica(), compacto: false));
    expect(await _pixeles(t, Paleta.oscura.warn), greaterThan(0), reason: 'los valores altos quedan en advertencia');
    expect(await _pixeles(t, crit), 0);
  });

  testWidgets('Equipo: la temperatura se pinta en rojo con un incidente crítico de temperatura', (t) async {
    await _montar(t, Equipo(m: _critica(), compacto: false, abiertos: [incidente(TipoIncidente.temperatura, Nivel.critico)]));
    expect(await _pixeles(t, crit), greaterThan(0));
  });

  testWidgets('Disco con 99 % de uso y poca vida, sin incidentes, no pinta nada en rojo', (t) async {
    final e = EstadoApp(proveedor: _Fijo(const []));
    for (var i = 0; i < 3; i++) {
      e.recibir(_critica());
    }
    await _montar(t, DiscoPantalla(estado: e));
    expect(await _pixeles(t, Paleta.oscura.warn), greaterThan(0));
    expect(await _pixeles(t, crit), 0);
  });

  testWidgets('Disco: el uso se pinta en rojo con el incidente crítico de espacio de esa unidad', (t) async {
    final e = EstadoApp(proveedor: _Fijo([incidente(TipoIncidente.espacio, Nivel.critico, unidad: 'C')]));
    e.recibir(_critica());
    await _montar(t, DiscoPantalla(estado: e));
    expect(await _pixeles(t, crit), greaterThan(0));
  });
}
