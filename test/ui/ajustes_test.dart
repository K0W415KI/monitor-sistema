import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/actualizador.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/sensores/pawnio.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/ajustes.dart';
import 'package:monitor_sistema/ui/comunes.dart';
import 'package:monitor_sistema/ui/marco.dart';

import '../ayudas.dart';

Widget _pantalla(ValueNotifier<TemaElegido> tema, AlmacenMemoria app, AlmacenMemoria run,
    {Paleta p = Paleta.oscura,
    Size tam = const Size(926, 648),
    EstadoAct act = const EstadoAct('inactivo'),
    ModoMarco modo = ModoMarco.normal,
    ControlPawnio? pawnio,
    bool instalado = true,
    bool modulos = true}) {
  final puerto = ReceivePort();
  return envolver(
    SizedBox(
      width: tam.width,
      height: tam.height,
      child: Align(alignment: Alignment.topLeft, child: AlcanceModo(
        modo: modo,
        child: AjustesPantalla(
          tema: tema,
          controlAct: puerto.sendPort,
          act: ValueNotifier(act),
          almacen: app,
          almacenRun: run,
          pawnio: pawnio ?? ControlPawnio(enviar: (_) {}, almacen: app),
          pawnioInstalado: () => instalado,
          pawnioModulos: () => modulos,
        ),
      )),
    ),
    p: p,
    tam: tam,
  );
}

Future<void> _superficie(WidgetTester t) async {
  await t.binding.setSurfaceSize(const Size(1100, 800));
  addTearDown(() => t.binding.setSurfaceSize(null));
}

void main() {
  testWidgets('tocar «Claro» cambia el tema y lo guarda', (t) async {
    final tema = ValueNotifier(TemaElegido.sistema);
    final app = AlmacenMemoria();
    await _superficie(t);
    await t.pumpWidget(_pantalla(tema, app, AlmacenMemoria()));
    await t.tap(find.text(Tx.temaClaro));
    await t.pump();
    expect(tema.value, TemaElegido.claro);
    expect(leerTema(app), TemaElegido.claro);
  });

  testWidgets('el interruptor de avisos guarda y el nivel mínimo cambia', (t) async {
    final app = AlmacenMemoria();
    await _superficie(t);
    await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), app, AlmacenMemoria()));
    await t.tap(find.text(Tx.critico));
    await t.pump();
    expect(leerAvisos(app).minimo, Nivel.critico);
  });

  testWidgets('abrir al iniciar escribe la clave Run en el almacén', (t) async {
    final run = AlmacenMemoria();
    await _superficie(t);
    await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), run));
    expect(leerInicio(run).activo, isFalse);
    await t.tap(find.byType(Switch).first);
    await t.pump();
    expect(leerInicio(run).activo, isTrue);
  });

  testWidgets('con la actualización lista se ofrece reiniciar', (t) async {
    await _superficie(t);
    await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), act: const EstadoAct('lista', version: '2.0.0')));
    expect(find.text(Tx.reiniciar), findsOneWidget);
    expect(find.text(Tx.actLista('2.0.0')), findsOneWidget);
  });

  for (final (p, nombre) in [(Paleta.oscura, 'oscura'), (Paleta.clara, 'clara')]) {
    for (final (tam, modo) in [(const Size(720, 448), ModoMarco.compacto), (const Size(926, 648), ModoMarco.normal)]) {
      testWidgets('cabe sin scroll en ${tam.width.toInt()}x${tam.height.toInt()} ($nombre)', (t) async {
        await t.binding.setSurfaceSize(const Size(1100, 800));
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), p: p, tam: tam, modo: modo));
        expect(t.takeException(), isNull);
        expect(find.byType(Scrollable), findsNothing);
        expect(t.getSize(find.byType(AjustesPantalla)).height, lessThanOrEqualTo(tam.height));
      });
    }
  }

  test('la clave Run lleva «"<exe>" --minimizada»', () {
    final run = AlmacenMemoria();
    guardarInicio(const Inicio(true, true), run);
    expect(run.leer('Monitor del sistema'), '"${Platform.resolvedExecutable}" --minimizada');
  });

  group('tarjeta Sensores', () {
    Future<(List<Object?>, ControlPawnio, AlmacenMemoria)> armar(WidgetTester t,
        {bool instalado = true, bool modulos = true, bool habilitado = false, LecturaPawnio? lectura, int? codigo, ModoMarco modo = ModoMarco.normal}) async {
      final enviados = <Object?>[];
      final app = AlmacenMemoria();
      guardarPawnioHabilitado(habilitado, app);
      final c = ControlPawnio(enviar: enviados.add, almacen: app);
      if (lectura != null) c.recibirMuestra({'pawnio': lectura.aMapa()});
      if (codigo != null) {
        c.pedir(AccionPawnio.instalar);
        c.recibirEvento({'evento': 'pawnio', 'accion': 'instalar', 'codigo': codigo});
        enviados.clear();
      }
      await _superficie(t);
      await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), app, AlmacenMemoria(), pawnio: c, instalado: instalado, modulos: modulos, modo: modo));
      return (enviados, c, app);
    }

    LecturaPawnio lectura({int version = 1}) => LecturaPawnio(paqueteC: 61.0, tjMaxC: 100, nucleosC: const [60, 61], estado: 0, version: version, fabricante: 1);

    testWidgets('sin PawnIO: explica y lleva a pawnio.eu', (t) async {
      final (enviados, _, _) = await armar(t, instalado: false);
      expect(find.text(Tx.sensores.toUpperCase()), findsOneWidget);
      expect(find.text(Tx.tempProcesador), findsOneWidget);
      expect(find.text(Tx.pawnioFalta), findsOneWidget);
      expect(find.text(Tx.habilitarComoAdmin), findsNothing);
      await t.tap(find.text(Tx.irAPawnio));
      expect(enviados, ['https://pawnio.eu']);
    });

    testWidgets('instalado sin habilitar: «Habilitar como administrador» pide el UAC sólo al tocarlo', (t) async {
      final (enviados, c, _) = await armar(t);
      expect(enviados, isEmpty, reason: 'nada se eleva sin un clic');
      expect(find.text(Tx.pawnioUnaVez), findsOneWidget);
      expect(find.text(Tx.pawnioAntitrampas), findsOneWidget);
      await t.tap(find.text(Tx.habilitarComoAdmin));
      await t.pump();
      expect(enviados, ['pawnio:instalar']);
      expect(c.ocupado, isTrue);
    });

    testWidgets('sin módulos: lo explica y no ofrece descargar', (t) async {
      await armar(t, modulos: false);
      expect(find.text(Tx.faltanModulos), findsOneWidget);
      expect(find.text(Tx.habilitarComoAdmin), findsNothing);
      expect(find.descendant(of: find.byKey(const Key('sensores')), matching: find.byType(Boton)), findsNothing);
    });

    testWidgets('habilitado sin lectura: esperando, con «Quitar»', (t) async {
      await armar(t, habilitado: true);
      expect(find.text(Tx.esperandoLectura), findsOneWidget);
      expect(find.text(Tx.quitar), findsOneWidget);
    });

    testWidgets('activa: muestra los grados y «Quitar» manda el pedido', (t) async {
      final (enviados, _, _) = await armar(t, habilitado: true, lectura: lectura());
      expect(find.text(Tx.activa), findsOneWidget);
      expect(find.text('61 °C'), findsOneWidget);
      await t.tap(find.text(Tx.quitar));
      expect(enviados, ['pawnio:quitar']);
    });

    testWidgets('versión vieja del lector: pide habilitar de nuevo', (t) async {
      await armar(t, habilitado: true, lectura: lectura(version: 2));
      expect(find.text(Tx.pawnioActualizar), findsOneWidget);
      expect(find.text(Tx.habilitarComoAdmin), findsOneWidget);
    });

    testWidgets('error: muestra el código; cancelar el UAC no deja error', (t) async {
      await armar(t, codigo: 13);
      expect(find.text(Tx.pawnioError(13)), findsOneWidget);
      expect(find.text(Tx.habilitarComoAdmin), findsOneWidget);
    });

    testWidgets('UAC cancelado: queda como estaba', (t) async {
      await armar(t, codigo: codigoCancelado);
      expect(find.text(Tx.pawnioUnaVez), findsOneWidget);
      expect(find.textContaining('(código'), findsNothing);
    });

    testWidgets('helper alterado: se avisa y no se lanzó', (t) async {
      await armar(t, codigo: codigoHelperAlterado);
      expect(find.text(Tx.pawnioError(codigoHelperAlterado)), findsOneWidget);
    });

    testWidgets('debajo, la nota de HWiNFO; en Acerca de, la licencia de los módulos', (t) async {
      await armar(t);
      expect(find.text(Tx.creditoHwinfo), findsOneWidget);
      expect(find.text(Tx.creditoPawnio), findsOneWidget);
    });

    for (final (tam, modo) in [(const Size(720, 448), ModoMarco.compacto), (const Size(926, 648), ModoMarco.normal)]) {
      testWidgets('con la tarjeta Sensores en su estado más alto cabe sin scroll en ${tam.width.toInt()}x${tam.height.toInt()}', (t) async {
        await _superficie(t);
        final app = AlmacenMemoria();
        await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), app, AlmacenMemoria(),
            tam: tam, modo: modo, pawnio: ControlPawnio(enviar: (_) {}, almacen: app)));
        expect(t.takeException(), isNull);
        expect(find.byType(Scrollable), findsNothing);
        expect(t.getSize(find.byType(AjustesPantalla)).height, lessThanOrEqualTo(tam.height));
      });
    }
  });
}
