import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/acciones/canal.dart';
import 'package:monitor_sistema/acciones/control.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/actualizador.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/main.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/simulacion.dart';
import 'package:monitor_sistema/ventana_nativa.dart';

import 'ayudas.dart';

/// Anota en qué orden se le pide revertir; con [trabado] nunca termina.
class _Canal extends CanalSimulado {
  _Canal(this.orden, {this.trabado = false});
  final List<String> orden;
  final bool trabado;

  @override
  Future<HechoTodo> revertirTodo() {
    orden.add('revertir');
    return trabado ? Completer<HechoTodo>().future : super.revertirTodo();
  }

  @override
  void extender() => orden.add('extender');
}

void main() {
  group('al salir con una acción en curso', () {
    const canal = MethodChannel('monitor/ventana');
    late List<String> orden;

    /// La app con HandBrake en pausa; devuelve el control y cómo mandarle «saliendo» desde el runner.
    Future<(ControlAcciones, Future<void> Function(int ms), StreamController<Map<String, Object?>>)> armar(
        WidgetTester t, Future<void> Function(Duration)? guardar,
        {bool trabado = false}) async {
      orden = [];
      final mensajero = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      mensajero.setMockMethodCallHandler(canal, (c) async {
        if (c.method == 'listoParaSalir') orden.add('listo');
        return null;
      });
      addTearDown(() => mensajero.setMockMethodCallHandler(canal, null));
      final datos = StreamController<Map<String, Object?>>(), act = StreamController<EstadoAct>();
      addTearDown(datos.close);
      addTearDown(act.close);
      final acciones = ControlAcciones(_Canal(orden, trabado: trabado));
      await acciones.elegir(const Objetivo('handbrake|1', 'HandBrake'), TipoAccion.pausa);
      await t.pumpWidget(MonitorApp(
        datos: datos.stream,
        control: ReceivePort().sendPort,
        actualizaciones: act.stream,
        controlAct: ReceivePort().sendPort,
        equipo: 'Equipo',
        estado: EstadoApp(proveedor: ProveedorSimulado()),
        temaInicial: TemaElegido.oscuro,
        ventana: VentanaNativa(canal),
        guardarAlSalir: guardar,
        acciones: acciones,
      ));
      return (
        acciones,
        (int ms) => mensajero.handlePlatformMessage(
            'monitor/ventana', const StandardMethodCodec().encodeMethodCall(MethodCall('saliendo', {'espera': ms})), (_) {}),
        datos
      );
    }

    testWidgets('se revierte antes de guardar, y un guardado que no termina nunca no lo frena', (t) async {
      final (acciones, saliendo, _) = await armar(t, (_) {
        orden.add('guardar');
        return Completer<void>().future;
      });
      await saliendo(800);
      await t.pump();
      expect(orden, ['revertir', 'guardar']);
      expect(acciones.enCurso, isEmpty);
      await t.pump(const Duration(milliseconds: 650));
      expect(orden, ['revertir', 'guardar', 'listo'], reason: 'tampoco espera más de lo dado');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('un guardado que lanza, sincrónico o no, tampoco', (t) async {
      final (acciones, saliendo, _) = await armar(t, (_) => throw const FileSystemException('disco lleno'));
      await saliendo(800);
      await t.pump();
      expect(orden, ['revertir', 'listo']);
      expect(acciones.enCurso, isEmpty);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('una reversión trabada no frena el guardado ni la salida', (t) async {
      final (_, saliendo, _) = await armar(t, (_) async => orden.add('guardar'), trabado: true);
      await saliendo(800);
      await t.pump();
      expect(orden, ['revertir', 'guardar']);
      await t.pump(const Duration(milliseconds: 650));
      expect(orden.last, 'listo');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('sin nada que guardar también se espera la reversión', (t) async {
      final (_, saliendo, _) = await armar(t, null);
      await saliendo(800);
      await t.pump();
      expect(orden, ['revertir', 'listo']);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('cada muestra llega al control, con los incidentes vivos', (t) async {
      final (acciones, _, datos) = await armar(t, null);
      datos.add(mapaMuestra());
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(orden, ['extender']);
      expect(acciones.tocable('chrome|simulado'), Tocable.si);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('guardarPendiente', () {
    test('vuelca el historial y guarda el motor a la vez, con la misma espera', () async {
      final historial = Completer<bool>(), motor = Completer<void>();
      final esperas = <Duration>[];
      var guardados = 0;
      var listo = false;
      final f = guardarPendiente(const Duration(seconds: 5), volcar: (e) {
        esperas.add(e);
        return historial.future;
      }, guardarMotor: () {
        guardados++;
        return motor.future;
      }).then((_) => listo = true);
      await Future<void>.delayed(Duration.zero);
      expect(esperas, [const Duration(seconds: 5)]);
      expect(guardados, 1); // empezaron los dos sin esperar uno al otro
      historial.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(listo, isFalse);
      motor.complete();
      await f;
      expect(listo, isTrue);
    });

    test('un fallo de uno no impide el otro ni lanza', () async {
      var motor = false;
      await guardarPendiente(const Duration(seconds: 1),
          volcar: (_) async => throw StateError('lector muerto'), guardarMotor: () async => motor = true);
      expect(motor, isTrue);
      var volcado = false;
      await guardarPendiente(const Duration(seconds: 1), volcar: (_) async => volcado = true, guardarMotor: () async {
        throw const FileSystemException('sin acceso');
      });
      expect(volcado, isTrue);
    });

    test('no espera más que la espera aunque uno no termine nunca', () async {
      final sw = Stopwatch()..start();
      await guardarPendiente(const Duration(milliseconds: 100),
          volcar: (_) => Completer<bool>().future, guardarMotor: () => Completer<void>().future);
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('sin motor sólo vuelca', () async {
      var volcado = false;
      await guardarPendiente(const Duration(seconds: 1), volcar: (_) async => volcado = true);
      expect(volcado, isTrue);
    });
  });
}
