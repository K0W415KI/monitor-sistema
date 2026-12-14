import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/actualizador.dart';
import 'package:monitor_sistema/historial/exportar.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/reporte_control.dart';
import 'package:monitor_sistema/sensores/pawnio.dart';
import 'package:monitor_sistema/sensores/pawnio_control.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/ajustes.dart';
import 'package:monitor_sistema/ui/comunes.dart';
import 'package:monitor_sistema/ui/dialogos.dart';
import 'package:monitor_sistema/ui/marco.dart';

import 'package:monitor_sistema/iconos.dart';
import 'package:monitor_sistema/remoto/control.dart';
import 'package:monitor_sistema/remoto/vinculo.dart';
import 'package:monitor_sistema/ui/celular.dart';

import '../ayudas.dart';

/// Un control como el que arma main.dart, con lo que el lector ya informó.
ControlPawnio _control({void Function(Object?)? enviar, bool instalado = true, bool modulos = true, bool habilitado = false, bool instalador = false}) =>
    ControlPawnio(enviar: enviar ?? (_) {})
      ..recibirEvento({'evento': 'pawnioDisponible', 'instalado': instalado, 'modulos': modulos, 'habilitado': habilitado, 'instalador': instalador});

Widget _pantalla(ValueNotifier<TemaElegido> tema, AlmacenMemoria app, AlmacenMemoria run,
    {Paleta p = Paleta.oscura,
    Size tam = const Size(926, 648),
    EstadoAct act = const EstadoAct('inactivo'),
    ModoMarco modo = ModoMarco.normal,
    ControlPawnio? pawnio,
    ControlPrivacidad? privacidad,
    ControlReporte? reporte,
    ControlRemoto? remoto}) {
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
          pawnio: pawnio ?? _control(),
          privacidad: privacidad,
          reporte: reporte,
          remoto: remoto,
        ),
      )),
    ),
    p: p,
    tam: tam,
  );
}

ControlReporte _reporte({List<String>? textos}) => ControlReporte(
    datos: Directory.systemTemp,
    texto: ({required nombres}) => 'nombres=$nombres',
    destino: () async => Directory.systemTemp,
    crear: (d, o, t) async {
      textos?.add(t);
      return File('${o.path}\\monitor-reporte-20261210-0930.zip');
    },
    mostrarArchivo: (_) async {},
    abrirUrl: (_) async {});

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

  testWidgets('el límite de GitHub se explica sin el error técnico, y cabe en modo compacto', (t) async {
    await _superficie(t);
    await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(),
        tam: const Size(720, 448), modo: ModoMarco.compacto, act: const EstadoAct('error', version: '2.0.2', detalle: 'Network(Http(StatusCode(403)))')));
    expect(t.takeException(), isNull);
    expect(find.text(Tx.actLimite), findsOneWidget);
    expect(find.textContaining('StatusCode'), findsNothing);
    expect(find.text(Tx.buscarAhora), findsOneWidget);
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
      final c = _control(enviar: enviados.add, instalado: instalado, modulos: modulos, habilitado: habilitado);
      if (lectura != null) c.recibirMuestra({'pawnio': lectura.aMapa()});
      if (codigo != null) {
        c.pedir(AccionPawnio.instalar);
        c.recibirEvento({'evento': 'pawnio', 'accion': 'instalar', 'codigo': codigo});
        enviados.clear();
      }
      await _superficie(t);
      await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), app, AlmacenMemoria(), pawnio: c, modo: modo));
      expect(enviados, ['pawnio:revisar'], reason: 'al abrir, Ajustes le pide al lector que mire PawnIO y los módulos');
      enviados.clear();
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

    testWidgets('con el instalador en el paquete: explica, y sólo tras confirmar lo pide', (t) async {
      final enviados = <Object?>[];
      final c = _control(enviar: enviados.add, instalado: false, instalador: true);
      addTearDown(c.dispose);
      await _superficie(t);
      await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), pawnio: c));
      enviados.clear();
      expect(find.text(Tx.irAPawnio), findsOneWidget);
      await t.tap(find.text(Tx.instalarPawnio));
      await t.pumpAndSettle();
      expect(find.text(Tx.pawnioAdvertencia), findsOneWidget);
      expect(find.text(Tx.pawnioPermiso), findsOneWidget);
      await t.tap(find.text(Tx.cancelar));
      await t.pumpAndSettle();
      expect(enviados, isEmpty);
      await t.tap(find.text(Tx.instalarPawnio));
      await t.pumpAndSettle();
      await t.tap(find.text(Tx.instalar));
      await t.pumpAndSettle();
      expect(enviados, ['pawnio:driver']);
      expect(find.text(Tx.pawnioInstalando), findsOneWidget);
      c.recibirEvento({'evento': 'pawnio', 'accion': 'driver', 'codigo': 10005});
      await t.pump();
      expect(find.text(Tx.pawnioError(10005)), findsOneWidget);
      // Reintenta y sale bien: se ofrece habilitar.
      c.recibirEvento({'evento': 'pawnio', 'accion': 'driver', 'codigo': 0});
      c.recibirEvento({'evento': 'pawnioDisponible', 'instalado': true, 'modulos': true, 'habilitado': false, 'instalador': true});
      await t.pump();
      expect(find.text(Tx.habilitarComoAdmin), findsOneWidget);
    });

    testWidgets('con el texto al 200 % en la ventana mínima, los diálogos no desbordan y los botones se ven', (t) async {
      const tam = Size(800, 520);
      await t.binding.setSurfaceSize(tam);
      addTearDown(() => t.binding.setSurfaceSize(null));
      final rep = _reporte();
      addTearDown(rep.dispose);
      for (final (d, boton) in [(const ConfirmarPawnio() as Widget, Tx.instalar), (DialogoReporte(control: rep), Tx.reporteCrear)]) {
        await t.pumpWidget(envolver(MediaQuery(data: const MediaQueryData(size: tam, textScaler: TextScaler.linear(2)), child: d), p: Paleta.oscura, tam: tam));
        expect(t.takeException(), isNull);
        expect(t.getRect(find.text(boton)).bottom, lessThanOrEqualTo(tam.height));
      }
    });

    testWidgets('PawnIO pide reiniciar: se dice y no se ofrece habilitar', (t) async {
      final c = _control(instalador: true)..recibirEvento({'evento': 'pawnio', 'accion': 'driver', 'codigo': codigoReiniciar});
      addTearDown(c.dispose);
      await _superficie(t);
      await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), pawnio: c));
      expect(find.text(Tx.pawnioError(codigoReiniciar)), findsOneWidget);
      expect(find.text(Tx.habilitarComoAdmin), findsNothing);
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

    testWidgets('compacto: igual muestra el aviso de antitrampas y la licencia de los módulos', (t) async {
      await armar(t, modo: ModoMarco.compacto);
      expect(find.text(Tx.pawnioUnaVez), findsOneWidget);
      expect(find.text(Tx.pawnioAntitrampas), findsOneWidget);
      expect(find.text(Tx.creditoPawnioCorto), findsOneWidget);
    });

    testWidgets('quitar bien: deja de decir «Activa» en el acto', (t) async {
      final (_, c, _) = await armar(t, habilitado: true, lectura: lectura());
      expect(find.text(Tx.activa), findsOneWidget);
      c.pedir(AccionPawnio.quitar);
      c.recibirEvento(const {'evento': 'pawnio', 'accion': 'quitar', 'codigo': 0});
      await t.pump();
      expect(find.text(Tx.activa), findsNothing);
      c.recibirEvento(const {'evento': 'pawnioDisponible', 'instalado': true, 'modulos': true, 'habilitado': false});
      await t.pump();
      expect(find.text(Tx.habilitarComoAdmin), findsOneWidget);
    });

    testWidgets('sin respuesta del lector todavía: sólo el título, sin estado inventado', (t) async {
      final enviados = <Object?>[];
      await _superficie(t);
      await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), pawnio: ControlPawnio(enviar: enviados.add)));
      expect(enviados, ['pawnio:revisar']);
      expect(find.text(Tx.tempProcesador), findsOneWidget);
      expect(find.text(Tx.pawnioFalta), findsNothing);
      expect(find.text(Tx.habilitarComoAdmin), findsNothing);
    });

    test('la tarjeta no lee el registro ni archivos ni hashea: eso corre en el isolate del lector', () {
      final fuente = File('lib/ui/ajustes.dart').readAsStringSync();
      for (final prohibido in ['pawnioInstalado(', 'hayModulosPawnio(', 'disponibilidadPawnio(', 'sha256(', 'registro(', 'dart:ffi']) {
        expect(fuente.contains(prohibido), isFalse, reason: prohibido);
      }
    });

    for (final (tam, modo) in [(const Size(720, 448), ModoMarco.compacto), (const Size(926, 648), ModoMarco.normal)]) {
      for (final (nombre, control) in [
        ('sin habilitar', () => _control()),
        ('error largo', () => _control()..pedir(AccionPawnio.instalar)..recibirEvento(const {'evento': 'pawnio', 'accion': 'instalar', 'codigo': codigoHelperAlterado})),
        ('sin módulos', () => _control(modulos: false)),
      ]) {
        testWidgets('con la tarjeta Sensores ($nombre) cabe sin scroll ni recortes en ${tam.width.toInt()}x${tam.height.toInt()}', (t) async {
          await _superficie(t);
          await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), tam: tam, modo: modo, pawnio: control()));
          expect(t.takeException(), isNull);
          expect(find.byType(Scrollable), findsNothing);
          expect(t.getSize(find.byType(AjustesPantalla)).height, lessThanOrEqualTo(tam.height));
          for (final txt in t.widgetList<Text>(find.descendant(of: find.byKey(const Key('sensores')), matching: find.byType(Text)))) {
            if (txt.data != Tx.sensores.toUpperCase()) expect(txt.overflow, isNot(TextOverflow.ellipsis), reason: txt.data);
          }
        });
      }
    }
  });

  group('tarjeta Privacidad', () {
    ControlPrivacidad ctl(List<Object?> enviados, {List<String>? carpetas}) => ControlPrivacidad(
        datos: Directory(r'C:\Users\yo\AppData\Local\MonitorDelSistema\historial'),
        enviar: enviados.add,
        abrirCarpeta: (r) async => carpetas?.add(r),
        exportar: (d, o) async => File('${o.path}/x.csv'),
        destino: () async => Directory.systemTemp,
        mostrarArchivo: (_) async {});

    testWidgets('«Borrar historial» pide confirmación; «Cancelar» no borra y «Borrar» sí', (t) async {
      final enviados = <Object?>[];
      final c = ctl(enviados);
      addTearDown(c.dispose);
      await _superficie(t);
      await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), privacidad: c));
      expect(find.text(Tx.privacidad.toUpperCase()), findsOneWidget);
      expect(find.text(Tx.privacidadNota), findsOneWidget);
      expect(t.getSize(find.text(Tx.privacidadNota)).height, lessThan(34), reason: "el pie ocupa a lo sumo dos líneas");
      expect(t.widget<Text>(find.text(Tx.privacidadNota)).overflow, TextOverflow.ellipsis, reason: 'si no entra, «…»');
      await t.tap(find.text(Tx.borrarHistorial));
      await t.pumpAndSettle();
      expect(find.text(Tx.borrarConfirmar), findsOneWidget);
      expect(find.byType(Scrollable), findsNothing);
      expect(enviados, isEmpty);
      await t.tap(find.text(Tx.cancelar));
      await t.pumpAndSettle();
      expect(find.text(Tx.borrarConfirmar), findsNothing);
      expect(enviados, isEmpty, reason: 'cancelar no borra');
      await t.tap(find.text(Tx.borrarHistorial));
      await t.pumpAndSettle();
      await t.tap(find.text(Tx.borrar));
      await t.pumpAndSettle();
      expect(enviados, ['borrarHistorial']);
    });

    for (final tam in const [Size(720, 480), Size(1100, 800)]) {
      testWidgets('«Crear reporte»: dice qué lleva, los nombres van sólo si se marcan y avisa que GitHub es público (${tam.width.toInt()})', (t) async {
        final c = ctl([]), textos = <String>[];
        final rep = _reporte(textos: textos);
        addTearDown(c.dispose);
        addTearDown(rep.dispose);
        await t.binding.setSurfaceSize(tam);
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(),
            tam: tam, modo: tam.width < 800 ? ModoMarco.compacto : ModoMarco.normal, privacidad: c, reporte: rep));
        await t.tap(find.text(Tx.crearReporte));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text(Tx.reporteSinDatos), findsOneWidget);
        await t.tap(find.text(Tx.reporteCrear));
        await t.pumpAndSettle();
        expect(textos, ['nombres=false']);
        expect(find.text(Tx.reportePublico), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.tap(find.text(Tx.cerrar));
        await t.pumpAndSettle();
        await t.tap(find.text(Tx.crearReporte));
        await t.pumpAndSettle();
        await t.tap(find.text(Tx.reporteNombres));
        await t.pump();
        await t.tap(find.text(Tx.reporteCrear));
        await t.pumpAndSettle();
        expect(textos.last, 'nombres=true');
      });
    }

    for (final tam in const [Size(720, 480), Size(1100, 800)]) {
      testWidgets('«Celular»: explica antes de activar; activo muestra el código, la IP y la MAC, y se apaga (${tam.width.toInt()})', (t) async {
        final c = ctl([]);
        final app = AlmacenMemoria();
        final r = ControlRemoto(
          estado: () => const {},
          equipo: 'DESKTOP-JF01',
          almacen: app,
          puerto: 0,
          direcciones: () async => [const DireccionLocal('192.168.1.50', 'Ethernet', 7)],
          macs: () => {7: '1C:69:7A:0B:2F:4D'},
        );
        addTearDown(c.dispose);
        addTearDown(r.dispose);
        await t.binding.setSurfaceSize(tam);
        addTearDown(() => t.binding.setSurfaceSize(null));
        await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), app, AlmacenMemoria(),
            tam: tam, modo: tam.width < 800 ? ModoMarco.compacto : ModoMarco.normal, privacidad: c, remoto: r));
        expect(t.takeException(), isNull, reason: 'el botón entra en la tarjeta sin desbordar');
        await t.tap(find.text(Tx.celular));
        await t.pumpAndSettle();
        expect(find.text(Tx.celularPrivacidad), findsOneWidget);
        expect(find.byType(CodigoQr), findsNothing, reason: 'apagado no hay código');
        await t.runAsync(r.activar);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.byType(CodigoQr), findsOneWidget);
        expect(find.textContaining('192.168.1.50'), findsOneWidget);
        expect(find.text(Tx.celularMac('1C:69:7A:0B:2F:4D')), findsOneWidget);
        expect(find.text(Tx.celularNunca), findsOneWidget);
        await t.tap(find.text(Tx.cerrar));
        await t.pumpAndSettle();
        expect(find.byIcon(Ic.vistaPrevia), findsOneWidget, reason: 'el botón muestra que está activo');
        expect(find.text(Tx.privacidadNotaCelular), findsOneWidget, reason: 'el pie ya no dice «Nada sale del equipo»');
        await t.tap(find.text(Tx.celular));
        await t.pumpAndSettle();
        await t.runAsync(() async {
          await r.desactivar();
        });
        await t.pumpAndSettle();
        expect(find.byType(CodigoQr), findsNothing);
        expect(leerCelularActivo(app), isFalse);
      });
    }

    testWidgets('«Abrir carpeta» abre la del historial y «Exportar historial» muestra dónde quedó', (t) async {
      final carpetas = <String>[];
      final c = ctl([], carpetas: carpetas);
      addTearDown(c.dispose);
      await _superficie(t);
      await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(), privacidad: c));
      expect(find.textContaining('MonitorDelSistema'), findsOneWidget);
      await t.tap(find.text(Tx.abrirCarpeta));
      expect(carpetas, [c.ruta]);
      await t.tap(find.text(Tx.exportar));
      await t.pumpAndSettle();
      expect(find.textContaining('Exportado en '), findsOneWidget);
    });

    for (final (tam, modo) in [
      (const Size(720, 448), ModoMarco.compacto),
      (const Size(926, 648), ModoMarco.normal),
      (const Size(880, 568), ModoMarco.iconos) // ventana de 960x640: el área real del contenido
    ]) {
      for (final conMensaje in [false, true]) {
        testWidgets('cabe sin scroll ni recortes en ${tam.width.toInt()}x${tam.height.toInt()}${conMensaje ? ' (con resultado)' : ''}', (t) async {
          final c = ctl([]);
          addTearDown(c.dispose);
          if (conMensaje) {
            c.borrar();
            c.recibirEvento({'evento': 'historialBorrado', 'ok': false});
          }
          await _superficie(t);
          final rep = _reporte();
          addTearDown(rep.dispose);
          await t.pumpWidget(_pantalla(ValueNotifier(TemaElegido.sistema), AlmacenMemoria(), AlmacenMemoria(),
              tam: tam, modo: modo, privacidad: c, reporte: rep, pawnio: _control(instalado: false, instalador: true)));
          expect(t.takeException(), isNull);
          expect(find.text(Tx.crearReporte), findsOneWidget);
          expect(find.byType(Scrollable), findsNothing);
          expect(t.getSize(find.byType(AjustesPantalla)).height, lessThanOrEqualTo(tam.height));
          for (final txt in t.widgetList<Text>(find.descendant(of: find.byKey(const Key('privacidad')), matching: find.byType(Text)))) {
            if (txt.data != Tx.privacidad.toUpperCase() && txt.data != c.ruta) expect(txt.overflow, isNot(TextOverflow.ellipsis), reason: txt.data);
          }
        });
      }
    }
  });
}
