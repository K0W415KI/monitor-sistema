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
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/simulacion.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/comunes.dart';
import 'package:monitor_sistema/ui/marco.dart';
import 'package:monitor_sistema/ventana_nativa.dart';

import 'ayudas.dart';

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

class _Variable implements ProveedorIncidentes {
  _Variable(this.lista);
  List<Incidente> lista;
  @override
  List<Incidente> actualizar(Muestra m) => lista;
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

Future<(StreamController<Map<String, Object?>>, EstadoApp)> _armar(WidgetTester t, Size tam, TemaElegido tema,
    {ProveedorIncidentes? proveedor, DateTime Function()? reloj, SendPort? control, bool minimizada = false, ControlAcciones? acciones}) async {
  t.view.physicalSize = tam;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final datos = StreamController<Map<String, Object?>>();
  final act = StreamController<EstadoAct>();
  addTearDown(datos.close);
  addTearDown(act.close);
  final estado = EstadoApp(proveedor: proveedor ?? proveedorPorEntorno({'MONITOR_SIMULAR': '1'}), reloj: reloj ?? DateTime.now);
  await t.pumpWidget(MonitorApp(
    datos: datos.stream,
    control: control ?? ReceivePort().sendPort,
    actualizaciones: act.stream,
    controlAct: ReceivePort().sendPort,
    equipo: 'Fabricante Modelo · CPU',
    estado: estado,
    temaInicial: tema,
    minimizada: minimizada,
    acciones: acciones,
  ));
  return (datos, estado);
}

void _sinScroll(WidgetTester t, String motivo) {
  final fuera = find.byType(Scrollable).evaluate().where((e) => find.ancestor(of: find.byElementPredicate((x) => x == e), matching: find.byType(TablaPaginada)).evaluate().isEmpty);
  expect(fuera, isEmpty, reason: 'Scrollable fuera de TablaPaginada: $motivo');
}

void main() {
  testWidgets('muestra «Leyendo» hasta la primera muestra y después el marco', (t) async {
    final (datos, _) = await _armar(t, const Size(1100, 720), TemaElegido.oscuro);
    expect(find.text(Tx.leyendo), findsOneWidget);
    datos.add(mapaMuestra());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text(Tx.leyendo), findsNothing);
    expect(find.text(Tx.miEquipo), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('las acciones llegan a Rendimiento, y lo que está en curso sigue a la vista al volver a la sección', (t) async {
    final acciones = ControlAcciones(CanalSimulado());
    final (datos, estado) = await _armar(t, const Size(800, 520), TemaElegido.oscuro, acciones: acciones);
    datos.add(mapaMuestra());
    await t.pump();
    estado.ir(Seccion.rendimiento);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.widgetWithText(Boton, Tx.cerrarPrograma('Chrome')));
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('Abarca 12 procesos'), findsOneWidget);
    await t.tap(find.text(Tx.cancelar));
    await t.pump(const Duration(seconds: 1));
    await acciones.elegir(estado.incidentes.first.objetivo!, TipoAccion.eficiencia);
    estado.ir(Seccion.disco);
    await t.pump();
    expect(find.text(Tx.deshacer), findsNothing);
    estado.ir(Seccion.rendimiento);
    await t.pump();
    expect(find.text(Tx.deshacer), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  for (final tam in const [Size(800, 520), Size(1100, 720)]) {
    for (final tema in const [TemaElegido.claro, TemaElegido.oscuro]) {
      testWidgets('recorre las cinco secciones ${tam.width.toInt()}x${tam.height.toInt()} ${tema.name}', (t) async {
        final (datos, estado) = await _armar(t, tam, tema);
        datos.add(mapaMuestra(
          nucleos: [
            for (var i = 0; i < 4; i++) ['Core $i', 55.0 + i, 3.1]
          ],
          topCpu: [
            ['chrome.exe', 100, 12.0]
          ],
          topMem: [
            ['chrome.exe', 3, 2 * 1024 * 1024 * 1024]
          ],
        ));
        await t.pump();
        for (final s in Seccion.values) {
          estado.ir(s);
          await t.pump();
          await t.pump(const Duration(milliseconds: 700));
          expect(t.takeException(), isNull, reason: '${s.name} ${tema.name}');
          // Ninguna sección usa scroll propio salvo dentro de una tabla paginada.
          final fuera = find.byType(Scrollable).evaluate().where((e) => find.ancestor(of: find.byElementPredicate((x) => x == e), matching: find.byType(TablaPaginada)).evaluate().isEmpty);
          expect(fuera, isEmpty, reason: 'Scrollable fuera de TablaPaginada en ${s.name}');
        }
        final fondo = Theme.of(t.element(find.byType(Marco).first)).extension<Paleta>();
        expect(fondo, isNotNull);
        await t.pumpWidget(const SizedBox());
      });
    }
  }

  for (final tam in const [Size(800, 520), Size(1100, 720)]) {
    for (final tema in const [TemaElegido.claro, TemaElegido.oscuro]) {
      testWidgets('estado cargado (3 discos, 4 incidentes, GPU) ${tam.width.toInt()}x${tam.height.toInt()} ${tema.name}', (t) async {
        final incs = [
          incidente(TipoIncidente.memoria, Nivel.advertencia),
          incidente(TipoIncidente.cpu, Nivel.critico),
          incidente(TipoIncidente.temperatura, Nivel.advertencia),
          incidente(TipoIncidente.fuga, Nivel.info),
          incidente(TipoIncidente.espacio, Nivel.critico, unidad: 'D'),
          incidente(TipoIncidente.saludDisco, Nivel.advertencia, unidad: 'C'),
        ];
        final (datos, estado) = await _armar(t, tam, tema, proveedor: _Fijo(incs));
        datos.add(mapaMuestra(
          discos: [
            discoMap(nombre: 'Disco de prueba con un nombre bastante largo', letras: const ['C']),
            discoMap(nombre: 'Datos', letras: const ['D'], libre: 10 * (1 << 30)),
            discoMap(nombre: 'Externo USB', letras: const ['E', 'F']),
          ],
          gpu: const {
            'nombre': 'NVIDIA RTX', 'temp': 61.0, 'caliente': 70.0, 'carga': 30.0, 'potencia': 40.0,
            'memUsadaMB': 2048.0, 'memLibreMB': 6144.0, 'relojMHz': 1500.0, 'ventiladorRpm': 1200.0, 'freno': false,
          },
          nucleos: [
            for (var i = 0; i < 12; i++) ['Core $i', 55.0 + i, 3.1]
          ],
        ));
        await t.pump();
        for (final s in Seccion.values) {
          estado.ir(s);
          await t.pump();
          await t.pump(const Duration(milliseconds: 700));
          if (s == Seccion.rendimiento) {
            for (final v in [Tx.incidentesN(estado.incidentes.where((i) => seccionDe(i.tipo) == Seccion.rendimiento).length), Tx.procesos, Tx.equipo]) {
              await t.tap(find.text(v).first);
              await t.pump(const Duration(milliseconds: 300));
              expect(t.takeException(), isNull, reason: 'rendimiento/$v');
              _sinScroll(t, 'rendimiento/$v ${tema.name}');
            }
            // La fila «y N más» pasa a los siguientes incidentes.
            await t.tap(find.text(Tx.incidentesN(4)).first);
            await t.pump();
            final antes = estado.incidentes.where((i) => seccionDe(i.tipo) == Seccion.rendimiento).toList();
            final mas = find.textContaining(RegExp(r'^y \d+ más$'));
            expect(mas, findsOneWidget);
            expect(find.text(antes.first.titulo), findsNWidgets(2));
            await t.tap(mas);
            await t.pump();
            expect(t.takeException(), isNull);
            _sinScroll(t, 'y N más ${tema.name}');
            expect(find.text(antes[2].titulo), findsOneWidget, reason: 'un incidente posterior queda a la vista');
            // El primero sigue elegido (aparece en el encabezado del detalle) pero ya no como fila de la lista.
            expect(find.text(antes.first.titulo), findsOneWidget, reason: 'el primero ya no está como fila');
          }
          expect(t.takeException(), isNull, reason: '${s.name} ${tema.name}');
          _sinScroll(t, '${s.name} ${tema.name}');
        }
        await t.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('el tema claro y el oscuro pintan fondos distintos', (t) async {
    for (final (tema, esperado) in [(TemaElegido.claro, Paleta.clara.bg), (TemaElegido.oscuro, Paleta.oscura.bg)]) {
      final (datos, _) = await _armar(t, const Size(1100, 720), tema);
      datos.add(mapaMuestra());
      await t.pump();
      expect(Theme.of(t.element(find.byType(Marco))).scaffoldBackgroundColor, esperado, reason: tema.name);
      expect(t.widget<Material>(find.descendant(of: find.byType(Marco), matching: find.byType(Material)).first).color, esperado);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('la bandeja recibe los textos al arrancar y el estado vivo aunque la ventana esté en pausa', (t) async {
    const canal = MethodChannel('monitor/ventana');
    final llamadas = <MethodCall>[];
    final mensajero = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mensajero.setMockMethodCallHandler(canal, (c) async {
      llamadas.add(c);
      return null;
    });
    addTearDown(() => mensajero.setMockMethodCallHandler(canal, null));
    t.view.physicalSize = const Size(1100, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final datos = StreamController<Map<String, Object?>>();
    final act = StreamController<EstadoAct>();
    addTearDown(datos.close);
    addTearDown(act.close);
    final aviso = incidente(TipoIncidente.memoria, Nivel.advertencia);
    final proveedor = _Variable([]);
    final estado = EstadoApp(proveedor: proveedor);
    final acciones = ControlAcciones(CanalSimulado());
    await t.pumpWidget(MonitorApp(
      datos: datos.stream,
      control: ReceivePort().sendPort,
      actualizaciones: act.stream,
      controlAct: ReceivePort().sendPort,
      equipo: 'Equipo',
      estado: estado,
      temaInicial: TemaElegido.oscuro,
      ventana: VentanaNativa(canal),
      acciones: acciones,
    ));
    expect(llamadas.where((c) => c.method == 'textosBandeja').map((c) => c.arguments), [
      {'abrir': Tx.abrir, 'deshacer': Tx.deshacerTodo, 'pausar': Tx.pausarAvisos, 'salir': Tx.salir},
    ]);
    datos.add(mapaMuestra(cpu: 18, ramPct: 86, temp: 61));
    await t.pump();
    datos.add(mapaMuestra(cpu: 18, ramPct: 86, temp: 61));
    await t.pump();
    estado.alternarPausa();
    proveedor.lista = [aviso];
    datos.add(mapaMuestra(cpu: 30, ramPct: 86, temp: null));
    await t.pump();
    expect(estado.incidentes, isEmpty); // la ventana sigue congelada
    expect(llamadas.where((c) => c.method == 'bandeja').map((c) => c.arguments), [
      {'tooltip': 'CPU 18 % · RAM 86 % · 61 °C', 'nivel': '', 'deshacer': false},
      {'tooltip': 'CPU 30 % · RAM 86 %', 'nivel': 'advertencia', 'deshacer': false},
    ]);
    // «Deshacer todo», sólo con algo en curso; el menú llama a lo mismo que la ventana.
    await acciones.elegir(const Objetivo('handbrake|1', 'HandBrake'), TipoAccion.eficiencia);
    expect((llamadas.last.method, (llamadas.last.arguments as Map)['deshacer']), ('bandeja', true));
    await mensajero.handlePlatformMessage('monitor/ventana', const StandardMethodCodec().encodeMethodCall(const MethodCall('deshacerTodo')), (_) {});
    await t.pump();
    expect(acciones.enCurso, isEmpty);
    expect((llamadas.last.method, (llamadas.last.arguments as Map)['deshacer']), ('bandeja', false));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('«saliendo» del runner: guarda lo pendiente con 200 ms de margen y después contesta listoParaSalir', (t) async {
    const canal = MethodChannel('monitor/ventana');
    final orden = <String>[];
    final mensajero = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mensajero.setMockMethodCallHandler(canal, (c) async {
      if (c.method == 'listoParaSalir') orden.add('listo');
      return null;
    });
    addTearDown(() => mensajero.setMockMethodCallHandler(canal, null));
    final datos = StreamController<Map<String, Object?>>();
    final act = StreamController<EstadoAct>();
    addTearDown(datos.close);
    addTearDown(act.close);
    final volcado = Completer<void>();
    final esperas = <Duration>[];
    await t.pumpWidget(MonitorApp(
      datos: datos.stream,
      control: ReceivePort().sendPort,
      actualizaciones: act.stream,
      controlAct: ReceivePort().sendPort,
      equipo: 'Equipo',
      estado: EstadoApp(proveedor: _Variable([])),
      temaInicial: TemaElegido.oscuro,
      ventana: VentanaNativa(canal),
      guardarAlSalir: (espera) {
        esperas.add(espera);
        orden.add('volcar');
        return volcado.future;
      },
    ));
    Future<void> desdeRunner(int ms) => mensajero.handlePlatformMessage(
        'monitor/ventana', const StandardMethodCodec().encodeMethodCall(MethodCall('saliendo', {'espera': ms})), (_) {});
    await desdeRunner(800);
    await t.pump();
    expect(orden, ['volcar']); // todavía no contesta: el lector no avisó
    volcado.complete();
    await t.pump();
    expect(orden, ['volcar', 'listo']);
    await desdeRunner(3000); // fin de sesión: hasta 3 s
    await t.pump();
    expect(esperas, [const Duration(milliseconds: 600), const Duration(milliseconds: 2800)]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('«saliendo» del runner: si guardar falla igual contesta listoParaSalir', (t) async {
    const canal = MethodChannel('monitor/ventana');
    final orden = <String>[];
    final mensajero = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    mensajero.setMockMethodCallHandler(canal, (c) async {
      if (c.method == 'listoParaSalir') orden.add('listo');
      return null;
    });
    addTearDown(() => mensajero.setMockMethodCallHandler(canal, null));
    final datos = StreamController<Map<String, Object?>>();
    final act = StreamController<EstadoAct>();
    addTearDown(datos.close);
    addTearDown(act.close);
    await t.pumpWidget(MonitorApp(
      datos: datos.stream,
      control: ReceivePort().sendPort,
      actualizaciones: act.stream,
      controlAct: ReceivePort().sendPort,
      equipo: 'Equipo',
      estado: EstadoApp(proveedor: _Variable([])),
      temaInicial: TemaElegido.oscuro,
      ventana: VentanaNativa(canal),
      guardarAlSalir: (espera) async {
        orden.add('guardar');
        throw const FileSystemException('disco lleno');
      },
    ));
    await mensajero.handlePlatformMessage(
        'monitor/ventana', const StandardMethodCodec().encodeMethodCall(const MethodCall('saliendo', {'espera': 800})), (_) {});
    await t.pump();
    expect(orden, ['guardar', 'listo']);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('sin muestras durante más de 10 s el encabezado pasa a «Sin lecturas desde» y los puntos a t3', (t) async {
    var ahora = DateTime(2026, 12, 8, 8, 42, 16);
    final (datos, _) = await _armar(t, const Size(1100, 720), TemaElegido.oscuro, reloj: () => ahora);
    datos.add(mapaMuestra());
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text(Tx.enTiempoReal), findsOneWidget);
    ahora = ahora.add(const Duration(seconds: 11));
    await t.pump(const Duration(seconds: 1));
    expect(find.text(Tx.sinLecturasDesde('08:42')), findsOneWidget);
    final puntos = t.widgetList<Container>(find.byWidgetPredicate((x) =>
        x is Container && x.decoration is BoxDecoration && (x.decoration as BoxDecoration).shape == BoxShape.circle &&
        (x.constraints?.maxWidth == 6 || x.constraints?.maxWidth == 5)));
    expect(puntos.length, 2);
    for (final c in puntos) {
      expect((c.decoration as BoxDecoration).color, Paleta.oscura.t3);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('oculta: sigue leyendo cada 2 s (no cambia el intervalo) y no revisa el atraso', (t) async {
    final puerto = ReceivePort();
    addTearDown(puerto.close);
    final recibido = <Object?>[];
    puerto.listen(recibido.add);
    var ahora = DateTime(2026, 12, 8, 8, 42, 16);
    final (datos, estado) = await _armar(t, const Size(1100, 720), TemaElegido.oscuro, reloj: () => ahora, control: puerto.sendPort, minimizada: true);
    expect(estado.oculto, isTrue);
    datos.add(mapaMuestra());
    await t.pump();
    var avisos = 0;
    estado.addListener(() => avisos++);
    ahora = ahora.add(const Duration(seconds: 11));
    await t.pump(const Duration(seconds: 3));
    expect(avisos, 0, reason: 'oculta no hay temporizador de atraso');
    // Se muestra: vuelve a revisar el atraso.
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        'monitor/ventana', const StandardMethodCodec().encodeMethodCall(const MethodCall('mostrada')), (_) {});
    await t.pump(const Duration(seconds: 1));
    expect(estado.oculto, isFalse);
    expect(avisos, greaterThan(0));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(recibido.whereType<int>(), isEmpty, reason: 'el lector lee siempre cada 2 s');
    await t.pumpWidget(const SizedBox());
  });

  test('lib/ no usa class T ni Color(0x fuera de paleta.dart', () {
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      if (f.uri.pathSegments.last == 'paleta.dart') continue;
      final s = f.readAsStringSync();
      expect(s.contains('class T '), isFalse, reason: f.path);
      expect(s.contains('Color(0x'), isFalse, reason: f.path);
    }
    expect(File('lib/tema.dart').existsSync(), isFalse);
  });
}
