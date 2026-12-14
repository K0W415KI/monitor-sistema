import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'acciones/control.dart';
import 'acciones/pedidos.dart';
import 'actualizador.dart';
import 'avisos.dart';
import 'diagnostico.dart';
import 'estado.dart';
import 'formato.dart';
import 'graficos.dart';
import 'historial/almacen.dart';
import 'historial/exportar.dart';
import 'incidentes.dart';
import 'inteligencia/motor.dart';
import 'inteligencia/umbrales.dart';
import 'lector.dart';
import 'modelo.dart';
import 'nativo.dart' show registro;
import 'paleta.dart';
import 'preferencias.dart';
import 'remoto/api.dart';
import 'remoto/control.dart';
import 'registro_local.dart';
import 'reporte.dart';
import 'reporte_control.dart';
import 'sensores/pawnio.dart' show versionPawnio;
import 'sensores/ficha.dart';
import 'sensores/pawnio_control.dart';
import 'simulacion.dart';
import 'textos.dart';
import 'ui/ajustes.dart';
import 'ui/disco.dart';
import 'ui/caracteristicas.dart';
import 'ui/historial.dart';
import 'ui/marco.dart';
import 'ui/rendimiento.dart';
import 'ui/resumen.dart';
import 'ventana_nativa.dart';
import 'version.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final carpeta = carpetaDatos(Platform.environment);
  _registrarErrores(carpeta);
  // Antes que el lector: lo que dejó cambiado una sesión cortada se revierte antes del primer dato.
  final canalAcciones = await canalPorEntorno(Platform.environment, carpeta);
  final (datos, control, avisosLector) = await iniciarLector(datos: carpeta);
  final (actualizaciones, controlAct) = await iniciarActualizador();
  const bios = r'HARDWARE\DESCRIPTION\System\BIOS';
  final fabricante = [registro(bios, 'SystemManufacturer'), registro(bios, 'SystemProductName')].whereType<String>().join(' ').replaceAll(' Inc.', '');
  final cpu = (registro(r'HARDWARE\DESCRIPTION\System\CentralProcessor\0', 'ProcessorNameString') ?? '').replaceAll(RegExp(r'\(R\)|\(TM\)'), '').replaceAll(RegExp(r'\d+th Gen |Intel |CPU '), '').trim();
  corregirRuta();
  final proveedor = proveedorPorEntorno(Platform.environment);
  if (Platform.environment['MONITOR_PERF'] == '1') _medirCuadros(proveedor is MotorInteligente ? proveedor : null);
  // Líneas base: se leen antes de la primera muestra y se guardan cada hora y al salir.
  if (proveedor is MotorInteligente) {
    await proveedor.cargar();
    Timer.periodic(U.guardarBaseCada, (_) => proveedor.guardar());
  }
  final acciones = ControlAcciones(canalAcciones, alCambiarProgramas: proveedor is MotorInteligente ? proveedor.congelarApps : null);
  final ruta = carpeta.path;
  final estado = EstadoApp(
    proveedor: proveedor,
    leerHistorico: (columna, periodo) => _leerAparte(ruta, columna, periodo),
  );
  // Acceso desde el celular (WOL-Android): apagado salvo que se haya activado en Ajustes › Privacidad.
  final equipoRed = Platform.localHostname;
  final remoto = ControlRemoto(
    equipo: equipoRed,
    estado: () => estadoApi(
      m: estado.muestraViva,
      incidentes: estado.incidentesVivos,
      historial: estado.historial,
      equipo: equipoRed,
      version: versionApp,
      ahora: DateTime.now(),
      aprendiendo: estado.aprendiendo,
    ),
  );
  unawaited(remoto.iniciar());
  runApp(MonitorApp(
    datos: datos,
    remoto: remoto,
    control: control,
    actualizaciones: actualizaciones,
    controlAct: controlAct,
    privacidad: ControlPrivacidad(
        datos: carpeta,
        enviar: control.send,
        alBorrar: () {
          estado.olvidarHistorial();
          acciones.olvidar();
          if (proveedor is MotorInteligente) unawaited(proveedor.reiniciar());
        }),
    guardarAlSalir: (espera) {
      cerrarSesion(carpeta, versionApp); // antes de guardar: si el runner no espera más, igual fue un cierre pedido
      return guardarPendiente(espera,
          volcar: (e) => volcarHistorial(control, avisosLector, espera: e), guardarMotor: proveedor is MotorInteligente ? proveedor.guardar : null);
    },
    equipo: [fabricante, cpu].where((s) => s.isNotEmpty).join(' · '),
    datosEquipo: DatosEquipo(ficha: leerFicha(), procesador: cpu, windows: nombreWindows()),
    estado: estado,
    acciones: acciones,
    ventana: VentanaNativa(),
    minimizada: args.contains('--minimizada'),
  ));
}

/// Los módulos de memoria en una línea, para el reporte.
String? _memoriaInstalada(FichaEquipo f) => f.modulos.isEmpty
    ? null
    : [
        for (final m in f.modulos)
          [gb(m.bytes, dec: 0), m.tipo, if ((m.mts ?? m.mtsMax) != null) Tx.mts((m.mts ?? m.mtsMax)!), m.fabricante, m.modelo].whereType<String>().join(' ')
      ].join(' + ');

/// Desde acá, lo que se anota y todo error que nadie atrapó queda en el registro local.
void _registrarErrores(Directory carpeta) {
  iniciarRegistro(carpeta, archivoRegistroApp);
  for (final a in abrirSesion(carpeta, versionApp)) {
    anotar(a, name: 'sesion');
  }
  anotar('Inicio: versión $versionApp, ${nombreWindows()}', name: 'sesion');
  final previo = FlutterError.onError;
  FlutterError.onError = (d) {
    previo?.call(d);
    anotar('error de la interfaz (${d.library ?? 'app'}): ${describir(d.exception).split('\n').first}', name: 'interfaz', stackTrace: d.stack);
  };
  ui.PlatformDispatcher.instance.onError = (e, pila) {
    anotar('error sin atrapar: ${describir(e).split('\n').first}', name: 'app', stackTrace: pila);
    return true;
  };
}

/// Antes de salir: el lector vuelca el historial y el motor guarda sus líneas base, a la vez y como mucho [espera]
/// cada uno. Un fallo (o un tiempo agotado) de uno no frena al otro; nunca lanza.
Future<void> guardarPendiente(Duration espera,
    {Future<bool> Function(Duration espera)? volcar, Future<void> Function()? guardarMotor}) async {
  Future<void> seguro(String que, Future<Object?> Function() f) async {
    try {
      await f().timeout(espera);
    } catch (e) {
      anotar('al salir no se pudo $que: ${describir(e)}', name: 'salida');
    }
  }

  await Future.wait([
    if (volcar != null) seguro('volcar el historial', () => volcar(espera)),
    if (guardarMotor != null) seguro('guardar el motor', guardarMotor),
  ]);
}

/// Los períodos largos se leen de los archivos en otro isolate: la interfaz nunca espera al disco. Función de nivel
/// superior para que el cierre que viaja al isolate capture sólo sus argumentos.
Future<List<PuntoHistorico>> _leerAparte(String ruta, String columna, Periodo periodo) =>
    Isolate.run(() => leerSerie(Directory(ruta), columna, periodo));

/// Diagnóstico: con MONITOR_PERF=1 escribe cada 10 s cuántos cuadros se dibujaron y cuánto costaron (sólo cuando hay
/// cuadros) y, con su propio temporizador (también con la ventana oculta), el p50, p99 y máximo del costo real de cada
/// tick del motor desde la línea anterior (`MotorInteligente.costos`, memoria acotada).
void _medirCuadros(MotorInteligente? motor) {
  final ruta = '${Directory.systemTemp.path}/monitor-cuadros.txt';
  final log = File(ruta);
  var n = 0, build = 0, raster = 0, inicio = DateTime.now();
  if (motor != null) {
    Timer.periodic(const Duration(seconds: 10), (_) {
      final c = motor.costos.tomar();
      if (c == null) return;
      final linea = '${DateTime.now().toIso8601String()} motor ticks=${c.n} p50=${c.p50}µs p99=${c.p99}µs max=${c.max}µs\n';
      // Fuera del isolate de la interfaz.
      unawaited(Isolate.run(() => File(ruta).writeAsStringSync(linea, mode: FileMode.append)).catchError((Object _) {}));
    });
  }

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
    this.datosEquipo = const DatosEquipo(),
    required this.estado,
    this.temaInicial,
    this.ventana,
    this.minimizada = false,
    this.guardarAlSalir,
    this.privacidad,
    this.acciones,
    this.remoto,
  });

  final Stream<Map<String, Object?>> datos;

  /// Carpeta, exportación y borrado del historial (Ajustes → Privacidad); el lector avisa por [datos] cuando borró.
  final ControlPrivacidad? privacidad;
  final SendPort control;

  /// Acciones sobre programas: recibe cada muestra y revierte todo al salir.
  final ControlAcciones? acciones;

  /// Acceso desde el celular (Ajustes › Privacidad › Celular).
  final ControlRemoto? remoto;
  final Stream<EstadoAct> actualizaciones;
  final SendPort controlAct;

  /// «fabricante modelo · procesador»; la memoria se agrega al llegar la primera muestra.
  final String equipo;
  final DatosEquipo datosEquipo;
  final EstadoApp estado;

  /// Tema con el que arranca; por omisión MONITOR_TEMA o el guardado en preferencias.
  final TemaElegido? temaInicial;

  /// Canal con el runner; por omisión, el real.
  final VentanaNativa? ventana;

  /// Arrancó con --minimizada: la ventana no se muestra (queda en la bandeja).
  final bool minimizada;

  /// Guarda lo pendiente antes de salir (historial del lector y motor, ver [guardarPendiente]) como mucho el tiempo
  /// dado. Por omisión sólo manda `'salir'` por [control], sin esperar.
  final Future<void> Function(Duration espera)? guardarAlSalir;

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
  /// Última muestra tal como llegó y cuándo se abrió la app, para el reporte.
  Map<String, Object?>? _ultimaMuestra;
  final _inicio = DateTime.now();
  late final ControlReporte? _reporte =
      widget.privacidad == null ? null : ControlReporte(datos: widget.privacidad!.datos, texto: _textoReporte);

  String _textoReporte({required bool nombres}) {
    final d = _pawnio.disponible;
    return textoReporte(
      DatosReporte(
        version: versionApp,
        windows: nombreWindows(),
        equipo: widget.equipo,
        memoria: _memoriaInstalada(widget.datosEquipo.ficha),
        ahora: DateTime.now(),
        inicio: _inicio,
        rssMB: ProcessInfo.currentRss >> 20,
        escala: View.maybeOf(context)?.devicePixelRatio,
        aprendiendo: _estado.aprendiendo,
        muestra: _ultimaMuestra,
        pawnio: d == null
            ? null
            : (
                instalado: d.instalado,
                version: versionPawnio(),
                instalador: d.instalador,
                modulos: d.modulos,
                habilitado: d.habilitado,
                codigo: _pawnio.ultimoCodigo
              ),
        incidentes: _estado.bitacora.entradas,
        acciones: widget.acciones?.conteo ?? const [],
        medidas: widget.acciones?.medidas ?? const [],
      ),
      nombres: nombres,
    );
  }

  /// Los pedidos de la ventana viven lo que la app: cambiar de sección no pierde uno sin contestar.
  late final PedidosAcciones? _pedidos =
      widget.acciones == null ? null : PedidosAcciones(widget.acciones!, procesosDe: widget.estado.procesosDe);

  late final _bandeja = SincroBandeja(_ventana);
  late final Avisos _avisos;
  Timer? _salirDiag;

  /// Revisa cada segundo si la lectura se atrasó (sólo con la ventana visible).
  Timer? _vigia;

  /// Deshace las acciones en curso y, a la vez, guarda el historial y el motor, cada cosa como mucho [espera]; nunca lanza.
  /// Toda salida pasa por acá: menú, actualización y fin de sesión.
  Future<void> _guardarPendiente(Duration espera) async {
    // Se pide primero y no espera al guardado: ningún programa puede quedar cambiado porque el disco tarde.
    final deshecho = widget.acciones?.alSalir(espera);
    final f = widget.guardarAlSalir;
    if (f == null) {
      widget.control.send('salir');
    } else {
      try {
        await f(espera).timeout(espera);
      } catch (e) {
        anotar('al salir no se pudo guardar: ${describir(e)}', name: 'salida');
      }
    }
    await deshecho;
  }

  /// Sale por el runner (saca el ícono y guarda la posición) después de guardar lo pendiente (hasta 600 ms).
  Future<void> _salir() async {
    try {
      await _guardarPendiente(const Duration(milliseconds: 600));
    } finally {
      await _ventana.salir();
    }
  }

  /// El runner va a salir por su cuenta (menú «Salir» con 800 ms o fin de sesión con 3 s) y espera [espera]: se guarda
  /// lo pendiente dejando 200 ms de margen y se le contesta.
  Future<void> _alSalirElRunner(Duration espera) async {
    final margen = espera - const Duration(milliseconds: 200);
    try {
      await _guardarPendiente(margen < const Duration(milliseconds: 100) ? const Duration(milliseconds: 100) : margen);
    } finally {
      await _ventana.listoParaSalir();
    }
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
    _pedidos?.aLaVista = visible;
    // Ocultar le saca el foco (EstadoApp). Al volver se toma el estado actual del ciclo de vida: si el motor no ve
    // cambio (seguía en resumed), onStateChange no llega.
    if (visible) _estado.enfocada = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _vigilarAtraso(visible);
    // Con la ventana oculta el lector lee GPU Engine (la consulta más cara) cada 5 ticks.
    widget.control.send(visible ? 'visible' : 'oculta');
    _anotar('${visible ? 'visible' : 'oculta'} ($motivo)');
  }

  void _alCambiarAcciones() => _bandeja.deshacer(widget.acciones!.enCurso.isNotEmpty);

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
    _avisos = Avisos(_estado, _ventana, leerAvisos, anotar: _anotarAviso, acciones: _pedidos);
    widget.acciones?.addListener(_alCambiarAcciones);
    _suscripciones.add(widget.datos.listen((mapa) {
      // El lector manda por el mismo stream los resultados del helper de PawnIO y lo que averiguó (instalado, módulos):
      // no son muestras.
      if (mapa.containsKey('evento')) {
        if (widget.privacidad?.recibirEvento(mapa) != true) _pawnio.recibirEvento(mapa);
        return;
      }
      _ultimaMuestra = mapa;
      _pawnio.recibirMuestra(mapa);
      final m = Muestra.desde(mapa);
      _estado.recibir(m);
      widget.acciones?.alRecibir(m, _estado.incidentesVivos);
      _avisos.alRecibir();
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
      if (const {'error', 'lista', 'salir'}.contains(e.fase)) {
        anotar('Actualización: ${[e.fase, e.version, e.detalle].whereType<String>().join(', ')}', name: 'actualizaciones');
      }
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
    _ventana.textosBandeja(abrir: Tx.abrir, deshacer: Tx.deshacerTodo, pausar: Tx.pausarAvisos, salir: Tx.salir);
    _suscripciones.add(_ventana.eventos.listen((e) {
      switch (e) {
        case Cerrada():
          _visible(false, 'cerrada');
          avisarPrimerCierre(_ventana);
        case Mostrada():
          _visible(true, 'mostrada');
        case PausarAvisos():
          _anotar('pausar avisos'); // la pausa la maneja Avisos
        case DeshacerTodo():
          _anotar('deshacer todo'); // también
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
    widget.acciones?.removeListener(_alCambiarAcciones);
    _primeraBusqueda?.cancel();
    _buscarAct?.cancel();
    _salirDiag?.cancel();
    _vigia?.cancel();
    for (final s in _suscripciones) {
      s.cancel();
    }
    _desliz.dispose();
    _pawnio.dispose();
    _pedidos?.dispose();
    widget.privacidad?.dispose();
    widget.remoto?.dispose();
    _reporte?.dispose();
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
        Seccion.rendimiento: (_) => Rendimiento(estado: _estado, anim: _anim, datosEquipo: widget.datosEquipo, acciones: _pedidos),
        Seccion.disco: (_) => DiscoPantalla(estado: _estado, onAbrirUri: (u) => widget.control.send(u)),
        Seccion.historial: (_) => HistorialPantalla(estado: _estado),
        Seccion.ajustes: (_) => AjustesPantalla(tema: _tema, controlAct: widget.controlAct, act: _act, pawnio: _pawnio, privacidad: widget.privacidad, reporte: _reporte, remoto: widget.remoto),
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
                  equipo: Platform.environment['MONITOR_EQUIPO'] ?? [widget.equipo, resumenMemoria(m.ramTotal, widget.datosEquipo.ficha)].where((s) => s.isNotEmpty).join(' · '),
                  secciones: _secciones,
                );
              },
            ),
          ),
        ),
      );
}
