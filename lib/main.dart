import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'actualizador.dart';
import 'avisos.dart';
import 'diagnostico.dart';
import 'estado.dart';
import 'formato.dart';
import 'graficos.dart';
import 'historial/almacen.dart';
import 'incidentes.dart';
import 'inteligencia/motor.dart';
import 'inteligencia/umbrales.dart';
import 'lector.dart';
import 'modelo.dart';
import 'nativo.dart' show registro;
import 'paleta.dart';
import 'preferencias.dart';
import 'sensores/pawnio.dart';
import 'simulacion.dart';
import 'textos.dart';
import 'ui/ajustes.dart';
import 'ui/disco.dart';
import 'ui/historial.dart';
import 'ui/marco.dart';
import 'ui/rendimiento.dart';
import 'ui/resumen.dart';
import 'ventana_nativa.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final carpeta = carpetaDatos(Platform.environment);
  final (datos, control, avisosLector) = await iniciarLector(datos: carpeta);
  final (actualizaciones, controlAct) = await iniciarActualizador();
  const bios = r'HARDWARE\DESCRIPTION\System\BIOS';
  final fabricante = [registro(bios, 'SystemManufacturer'), registro(bios, 'SystemProductName')].whereType<String>().join(' ').replaceAll(' Inc.', '');
  final cpu = (registro(r'HARDWARE\DESCRIPTION\System\CentralProcessor\0', 'ProcessorNameString') ?? '').replaceAll(RegExp(r'\(R\)|\(TM\)'), '').replaceAll(RegExp(r'\d+th Gen |Intel |CPU '), '').trim();
  if (Platform.environment['MONITOR_PERF'] == '1') _medirCuadros();
  corregirRuta();
  final proveedor = proveedorPorEntorno(Platform.environment);
  // Líneas base: se leen antes de la primera muestra y se guardan cada hora y al salir.
  if (proveedor is MotorInteligente) {
    await proveedor.cargar();
    Timer.periodic(U.guardarBaseCada, (_) => proveedor.guardar());
  }
  final ruta = carpeta.path;
  final estado = EstadoApp(
    proveedor: proveedor,
    leerHistorico: (columna, periodo) => _leerAparte(ruta, columna, periodo),
  );
  runApp(MonitorApp(
    datos: datos,
    control: control,
    actualizaciones: actualizaciones,
    controlAct: controlAct,
    volcarHistorial: (espera) => volcarHistorial(control, avisosLector, espera: espera),
    equipo: [fabricante, cpu].where((s) => s.isNotEmpty).join(' · '),
    estado: estado,
    ventana: VentanaNativa(),
    minimizada: args.contains('--minimizada'),
    alSalir: proveedor is MotorInteligente ? proveedor.guardar : null,
  ));
}

/// Los períodos largos se leen de los archivos en otro isolate: la interfaz nunca espera al disco. Función de nivel
/// superior para que el cierre que viaja al isolate capture sólo sus argumentos.
Future<List<PuntoHistorico>> _leerAparte(String ruta, String columna, Periodo periodo) =>
    Isolate.run(() => leerSerie(Directory(ruta), columna, periodo));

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
    this.ventana,
    this.minimizada = false,
    this.alSalir,
    this.volcarHistorial,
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

  /// Canal con el runner; por omisión, el real.
  final VentanaNativa? ventana;

  /// Arrancó con --minimizada: la ventana no se muestra (queda en la bandeja).
  final bool minimizada;

  /// Se espera antes de salir por el runner (guarda las líneas base).
  final Future<void> Function()? alSalir;

  /// Pide al lector que vuelque el historial y espera su aviso hasta el tiempo dado (true = avisó). Por omisión sólo
  /// manda `'salir'` por [control], sin esperar.
  final Future<bool> Function(Duration espera)? volcarHistorial;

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

  late final VentanaNativa _ventana = widget.ventana ?? VentanaNativa();

  /// Estado de PawnIO para Ajustes: la lectura llega con cada muestra y el resultado del helper como evento.
  late final _pawnio = ControlPawnio(enviar: widget.control.send);
  late final _bandeja = SincroBandeja(_ventana);
  late final Avisos _avisos;
  Timer? _salirDiag;

  /// Revisa cada segundo si la lectura se atrasó (sólo con la ventana visible).
  Timer? _vigia;

  /// Vuelca el historial del lector y espera su aviso, como mucho [espera].
  Future<void> _volcarHistorial(Duration espera) async {
    final f = widget.volcarHistorial;
    if (f == null) {
      widget.control.send('salir');
      return;
    }
    await f(espera);
  }

  /// Sale por el runner (saca el ícono y guarda la posición); antes el lector vuelca el historial (hasta 600 ms).
  Future<void> _salir() async {
    await _volcarHistorial(const Duration(milliseconds: 600));
    await widget.alSalir?.call().timeout(const Duration(seconds: 2), onTimeout: () {});
    await _ventana.salir();
  }

  /// El runner va a salir por su cuenta (menú «Salir» o fin de sesión) y espera [espera]: se vuelca el historial dejando
  /// 200 ms de margen y se le contesta.
  Future<void> _alSalirElRunner(Duration espera) async {
    final margen = espera - const Duration(milliseconds: 200);
    await _volcarHistorial(margen < const Duration(milliseconds: 100) ? const Duration(milliseconds: 100) : margen);
    await _ventana.listoParaSalir();
  }

  EstadoApp get _estado => widget.estado;

  /// Diagnóstico: con MONITOR_LOG_VENTANA=ruta anota los cambios de visibilidad.
  void _anotar(String que) {
    final ruta = Platform.environment['MONITOR_LOG_VENTANA'];
    if (ruta != null) File(ruta).writeAsStringSync('${DateTime.now().toIso8601String()} $que\n', mode: FileMode.append);
  }

  /// Diagnóstico: con MONITOR_LOG_AVISOS=ruta anota cada decisión de los avisos (el runner anota ahí los toasts).
  static void _anotarAviso(String que) {
    final ruta = Platform.environment['MONITOR_LOG_AVISOS'];
    if (ruta != null) File(ruta).writeAsStringSync('${DateTime.now().toIso8601String()} [avisos] $que\n', mode: FileMode.append);
  }

  /// La lectura sigue cada 2 s siempre (spec §9); oculta sólo deja de animar y de revisar el atraso.
  void _visible(bool visible, String motivo) {
    _estado.oculto = !visible;
    // Ocultar le saca el foco (EstadoApp). Al volver se toma el estado actual del ciclo de vida: si el motor no ve
    // cambio (seguía en resumed), onStateChange no llega.
    if (visible) _estado.enfocada = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _vigilarAtraso(visible);
    // Con la ventana oculta el lector lee GPU Engine (la consulta más cara) cada 5 ticks.
    widget.control.send(visible ? 'visible' : 'oculta');
    _anotar('${visible ? 'visible' : 'oculta'} ($motivo)');
  }

  void _vigilarAtraso(bool activo) {
    _vigia?.cancel();
    _vigia = activo ? Timer.periodic(const Duration(seconds: 1), (_) => _estado.revisarAtraso()) : null;
  }

  @override
  void initState() {
    super.initState();
    final seccion = _seccionDeEntorno();
    if (seccion != null) _estado.ir(seccion);
    // Antes de la primera muestra, para no perder los incidentes que ya están abiertos al arrancar.
    _avisos = Avisos(_estado, _ventana, leerAvisos, anotar: _anotarAviso);
    _suscripciones.add(widget.datos.listen((mapa) {
      // El lector manda por el mismo stream los resultados del helper de PawnIO y lo que averiguó (instalado, módulos):
      // no son muestras.
      if (mapa.containsKey('evento')) {
        _pawnio.recibirEvento(mapa);
        return;
      }
      _pawnio.recibirMuestra(mapa);
      final m = Muestra.desde(mapa);
      _estado.recibir(m);
      // El ícono muestra siempre lo vivo, aunque la ventana esté en pausa u oculta.
      _bandeja.actualizar(m, _estado.nivelVivo);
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
      // Se sale por el runner (saca el ícono y guarda la posición); si en 3 s sigue viva, se fuerza.
      if (e.fase == 'salir') {
        Future.delayed(const Duration(milliseconds: 300), () async {
          await _salir();
          Timer(const Duration(seconds: 3), () => exit(0));
        });
      }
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
      onHide: () => _visible(false, 'ciclo'),
      onShow: () => _visible(true, 'ciclo'),
      // Sin foco (otra ventana adelante) también se avisa.
      onStateChange: (s) => _estado.enfocada = s == AppLifecycleState.resumed,
    );
    // Con --minimizada la ventana nunca se mostró: el motor no avisa onHide, así que se arranca oculta.
    if (widget.minimizada) {
      _visible(false, 'minimizada');
    } else {
      _vigilarAtraso(true);
    }
    _ventana.textosBandeja(abrir: Tx.abrir, pausar: Tx.pausarAvisos, salir: Tx.salir);
    _suscripciones.add(_ventana.eventos.listen((e) {
      switch (e) {
        case Cerrada():
          _visible(false, 'cerrada');
          avisarPrimerCierre(_ventana);
        case Mostrada():
          _visible(true, 'mostrada');
        case PausarAvisos():
          _anotar('pausar avisos'); // la pausa la maneja Avisos
        case ClicNotificacion():
          break; // lo maneja Avisos
        case Saliendo(:final espera):
          _anotar('saliendo');
          unawaited(_alSalirElRunner(espera));
      }
    }));
    // Diagnóstico: con MONITOR_SALIR_A_LOS=segundos sale por el runner, como «Salir» del menú.
    final salirA = int.tryParse(Platform.environment['MONITOR_SALIR_A_LOS'] ?? '');
    if (salirA != null) _salirDiag = Timer(Duration(seconds: salirA), _salir);
  }

  @override
  void dispose() {
    _ciclo.dispose();
    _avisos.dispose();
    _primeraBusqueda?.cancel();
    _buscarAct?.cancel();
    _salirDiag?.cancel();
    _vigia?.cancel();
    for (final s in _suscripciones) {
      s.cancel();
    }
    _desliz.dispose();
    _pawnio.dispose();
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
        Seccion.resumen: (_) => Resumen(estado: _estado, anim: _anim),
        Seccion.rendimiento: (_) => Rendimiento(estado: _estado, anim: _anim),
        Seccion.disco: (_) => DiscoPantalla(estado: _estado, onAbrirUri: (u) => widget.control.send(u)),
        Seccion.historial: (_) => HistorialPantalla(estado: _estado),
        Seccion.ajustes: (_) => AjustesPantalla(tema: _tema, controlAct: widget.controlAct, act: _act, pawnio: _pawnio),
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
