import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'actualizador.dart';
import 'diagnostico.dart';
import 'estado.dart';
import 'formato.dart';
import 'graficos.dart';
import 'incidentes.dart';
import 'lector.dart';
import 'modelo.dart';
import 'nativo.dart' show registro;
import 'paleta.dart';
import 'preferencias.dart';
import 'simulacion.dart';
import 'textos.dart';
import 'ui/ajustes.dart';
import 'ui/disco.dart';
import 'ui/historial.dart';
import 'ui/marco.dart';
import 'ui/rendimiento.dart';
import 'ui/resumen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dirExe = File(Platform.resolvedExecutable).parent.path;
  final candidatos = ['$dirExe\\hwinfo\\HWiNFO64.exe', '${Platform.environment['USERPROFILE']}\\monitor-sistema\\hwinfo\\HWiNFO64.exe'];
  final hwinfo = candidatos.firstWhere((p) => File(p).existsSync(), orElse: () => candidatos.first);
  final (datos, control) = await iniciarLector(hwinfo);
  final (actualizaciones, controlAct) = await iniciarActualizador();
  const bios = r'HARDWARE\DESCRIPTION\System\BIOS';
  final fabricante = [registro(bios, 'SystemManufacturer'), registro(bios, 'SystemProductName')].whereType<String>().join(' ').replaceAll(' Inc.', '');
  final cpu = (registro(r'HARDWARE\DESCRIPTION\System\CentralProcessor\0', 'ProcessorNameString') ?? '').replaceAll(RegExp(r'\(R\)|\(TM\)'), '').replaceAll(RegExp(r'\d+th Gen |Intel |CPU '), '').trim();
  if (Platform.environment['MONITOR_PERF'] == '1') _medirCuadros();
  corregirRuta();
  final estado = EstadoApp(proveedor: proveedorPorEntorno(Platform.environment));
  runApp(MonitorApp(
    datos: datos,
    control: control,
    actualizaciones: actualizaciones,
    controlAct: controlAct,
    equipo: [fabricante, cpu].where((s) => s.isNotEmpty).join(' · '),
    estado: estado,
  ));
}

/// Diagnóstico: con MONITOR_PERF=1 escribe cada 10 s cuántos cuadros se dibujaron y cuánto costaron.
void _medirCuadros() {
  final log = File('${Directory.systemTemp.path}/monitor-cuadros.txt');
  var n = 0, build = 0, raster = 0, inicio = DateTime.now();
  SchedulerBinding.instance.addTimingsCallback((ts) {
    for (final t in ts) {
      n++;
      build += t.buildDuration.inMicroseconds;
      raster += t.rasterDuration.inMicroseconds;
    }
    final seg = DateTime.now().difference(inicio).inMilliseconds / 1000;
    if (seg >= 10) {
      log.writeAsStringSync('${DateTime.now().toIso8601String()} cuadros=$n (${(n / seg).toStringAsFixed(1)}/s) armado=${n == 0 ? 0 : build ~/ n}µs dibujo=${n == 0 ? 0 : raster ~/ n}µs rss=${ProcessInfo.currentRss >> 20}MB\n', mode: FileMode.append);
      n = build = raster = 0;
      inicio = DateTime.now();
    }
  });
}

/// Raíz de toda la app (incluye diálogos): la usa la captura de diagnóstico.
final _raizApp = GlobalKey();

/// Tema forzado por MONITOR_TEMA=claro|oscuro (diagnóstico). No se guarda en las preferencias.
TemaElegido? _temaDeEntorno() => switch (Platform.environment['MONITOR_TEMA']) {
      'claro' => TemaElegido.claro,
      'oscuro' => TemaElegido.oscuro,
      _ => null,
    };

/// Sección inicial fijada por MONITOR_SECCION (diagnóstico); un valor desconocido se ignora.
Seccion? _seccionDeEntorno() => Seccion.values.where((s) => s.name == Platform.environment['MONITOR_SECCION']).firstOrNull;

class MonitorApp extends StatefulWidget {
  const MonitorApp({
    super.key,
    required this.datos,
    required this.control,
    required this.actualizaciones,
    required this.controlAct,
    required this.equipo,
    required this.estado,
    this.temaInicial,
  });

  final Stream<Map<String, Object?>> datos;
  final SendPort control;
  final Stream<EstadoAct> actualizaciones;
  final SendPort controlAct;

  /// «fabricante modelo · procesador»; la memoria se agrega al llegar la primera muestra.
  final String equipo;
  final EstadoApp estado;

  /// Tema con el que arranca; por omisión MONITOR_TEMA o el guardado en preferencias.
  final TemaElegido? temaInicial;

  @override
  State<MonitorApp> createState() => _MonitorAppEstado();
}

class _MonitorAppEstado extends State<MonitorApp> with SingleTickerProviderStateMixin {
  late final AnimationController _desliz = AnimationController(vsync: this, duration: Duration(milliseconds: Diag.animMs), value: 1);
  late final _anim = Cuadros(_desliz);
  late final AppLifecycleListener _ciclo;
  late final ValueNotifier<TemaElegido> _tema = ValueNotifier(widget.temaInicial ?? _temaDeEntorno() ?? leerTema());
  final _act = ValueNotifier(const EstadoAct('inactivo'));
  final _suscripciones = <StreamSubscription<Object?>>[];
  Timer? _primeraBusqueda, _buscarAct;

  EstadoApp get _estado => widget.estado;

  @override
  void initState() {
    super.initState();
    final seccion = _seccionDeEntorno();
    if (seccion != null) _estado.ir(seccion);
    _suscripciones.add(widget.datos.listen((mapa) {
      final m = Muestra.desde(mapa);
      _estado.recibir(m);
      if (_estado.pausado || _estado.oculto) return; // se sigue registrando, pero no se anima
      // En Escritorio remoto todo se dibuja por software: un solo cuadro por dato, sin animación.
      _desliz.duration = m.remoto ? Duration.zero : Duration(milliseconds: Diag.animMs);
      _desliz.forward(from: 0);
    }));
    // Diagnóstico: con MONITOR_CAPTURA=ruta.png guarda una imagen de la ventana a los 12 s.
    final captura = Platform.environment['MONITOR_CAPTURA'];
    if (captura != null) {
      Future.delayed(const Duration(seconds: 12), () async {
        final ro = _raizApp.currentContext?.findRenderObject() as RenderRepaintBoundary?;
        final img = await ro?.toImage(pixelRatio: 1);
        final png = await img?.toByteData(format: ui.ImageByteFormat.png);
        if (png != null) File(captura).writeAsBytesSync(png.buffer.asUint8List());
      });
    }
    // Actualizaciones: primera búsqueda a los 20 s y después cada 6 h (si está activado en Ajustes).
    final aplicarSolo = Platform.environment['MONITOR_ACTUALIZAR_APLICAR'] == '1'; // diagnóstico
    _suscripciones.add(widget.actualizaciones.listen((e) {
      _act.value = e;
      if (e.fase == 'salir') Future.delayed(const Duration(milliseconds: 300), () => exit(0));
      if (e.fase == 'lista' && aplicarSolo) widget.controlAct.send('aplicar');
    }));
    void buscarSiCorresponde() {
      if (leerAutoActualizar()) widget.controlAct.send('buscar');
    }

    _primeraBusqueda = Timer(const Duration(seconds: 20), () {
      buscarSiCorresponde();
      _buscarAct = Timer.periodic(const Duration(hours: 6), (_) => buscarSiCorresponde());
    });
    _ciclo = AppLifecycleListener(
      onHide: () {
        _estado.oculto = true;
        widget.control.send(10000); // minimizada: leer cada 10 s y no dibujar
      },
      onShow: () {
        _estado.oculto = false;
        widget.control.send(2000);
      },
    );
  }

  @override
  void dispose() {
    _ciclo.dispose();
    _primeraBusqueda?.cancel();
    _buscarAct?.cancel();
    for (final s in _suscripciones) {
      s.cancel();
    }
    _desliz.dispose();
    _tema.dispose();
    _act.dispose();
    super.dispose();
  }

  ThemeMode _modo(TemaElegido t) => switch (t) {
        TemaElegido.sistema => ThemeMode.system,
        TemaElegido.claro => ThemeMode.light,
        TemaElegido.oscuro => ThemeMode.dark,
      };

  Map<Seccion, WidgetBuilder> get _secciones => {
        Seccion.resumen: (_) => Resumen(estado: _estado, anim: _anim, onAbrirHwinfo: () => widget.control.send('hwinfo')),
        Seccion.rendimiento: (_) => Rendimiento(estado: _estado, anim: _anim),
        Seccion.disco: (_) => DiscoPantalla(estado: _estado, onAbrirUri: (u) => widget.control.send(u)),
        Seccion.historial: (_) => HistorialPantalla(estado: _estado),
        Seccion.ajustes: (_) => AjustesPantalla(estado: _estado, tema: _tema, controlAct: widget.controlAct, act: _act),
      };

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        key: _raizApp,
        child: ValueListenableBuilder<TemaElegido>(
          valueListenable: _tema,
          builder: (_, tema, _) => MaterialApp(
            title: Tx.nombreApp,
            debugShowCheckedModeBanner: false,
            themeMode: _modo(tema),
            theme: temaDe(Paleta.clara, Brightness.light),
            darkTheme: temaDe(Paleta.oscura, Brightness.dark),
            home: ListenableBuilder(
              listenable: _estado,
              builder: (context, _) {
                final m = _estado.muestra;
                if (m == null) {
                  return Material(
                    color: context.p.bg,
                    child: Center(child: Text(Tx.leyendo, style: TextStyle(color: context.p.t2))),
                  );
                }
                return Marco(
                  estado: _estado,
                  equipo: Platform.environment['MONITOR_EQUIPO'] ?? [widget.equipo, gb(m.ramTotal, dec: 0)].where((s) => s.isNotEmpty).join(' · '),
                  secciones: _secciones,
                );
              },
            ),
          ),
        ),
      );
}
