import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/actualizador.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/ajustes.dart';
import 'package:monitor_sistema/ui/marco.dart';

import '../ayudas.dart';

class _Nada implements ProveedorIncidentes {
  @override
  List<Incidente> actualizar(Muestra m) => const [];
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

Widget _pantalla(ValueNotifier<TemaElegido> tema, AlmacenMemoria app, AlmacenMemoria run,
    {Paleta p = Paleta.oscura, Size tam = const Size(1100, 720), EstadoAct act = const EstadoAct('inactivo'), ModoMarco modo = ModoMarco.normal}) {
  final puerto = ReceivePort();
  return envolver(
    SizedBox(
      width: tam.width,
      height: tam.height,
      child: AlcanceModo(
        modo: modo,
        child: AjustesPantalla(
          estado: EstadoApp(proveedor: _Nada()),
          tema: tema,
          controlAct: puerto.sendPort,
          act: ValueNotifier(act),
          almacen: app,
          almacenRun: run,
        ),
      ),
    ),
    p: p,
    tam: tam,
  );
}

void main() {
  testWidgets('tocar «Claro» cambia el tema y lo guarda', (t) async {
    final tema = ValueNotifier(TemaElegido.sistema);
    final app = AlmacenMemoria();
    await t.pumpWidget(_pantalla(tema, app, AlmacenMemoria()));
    await t.tap(find.text(Tx.temaClaro));
    await t.pump();
    expect(tema.value, TemaElegido.claro);
    expect(leerTema(app), TemaElegido.claro);
  });

  testWidgets('el interruptor de avisos guarda y el nivel mínimo cambia', (t) async {
    final app = AlmacenMemoria();
    await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), app, AlmacenMemoria()));
    await t.tap(find.text(Tx.critico));
    await t.pump();
    expect(leerAvisos(app).minimo, Nivel.critico);
  });

  testWidgets('abrir al iniciar escribe la clave Run en el almacén', (t) async {
    final run = AlmacenMemoria();
    await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), run));
    expect(leerInicio(run).activo, isFalse);
    await t.tap(find.byType(Switch).first);
    await t.pump();
    expect(leerInicio(run).activo, isTrue);
  });

  testWidgets('con la actualización lista se ofrece reiniciar', (t) async {
    await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), act: const EstadoAct('lista', version: '2.0.0')));
    expect(find.text(Tx.reiniciar), findsOneWidget);
    expect(find.text(Tx.actLista('2.0.0')), findsOneWidget);
  });

  for (final (p, nombre) in [(Paleta.oscura, 'oscura'), (Paleta.clara, 'clara')]) {
    for (final (tam, modo) in [(const Size(800, 520), ModoMarco.compacto), (const Size(1100, 720), ModoMarco.normal), (const Size(900, 600), ModoMarco.compacto)]) {
      testWidgets('no desborda a ${tam.width.toInt()}x${tam.height.toInt()} ($nombre)', (t) async {
        await t.binding.setSurfaceSize(tam);
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), p: p, tam: tam, modo: modo));
        expect(t.takeException(), isNull);
        expect(find.text(Tx.acercaDe.toUpperCase()), findsWidgets);
      });
    }
  }
}
