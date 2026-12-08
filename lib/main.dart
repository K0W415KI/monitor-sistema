import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'actualizador.dart';
import 'graficos.dart';
import 'preferencias.dart';
import 'lector.dart';
import 'modelo.dart';
import 'nativo.dart' show mhzBase, registro;
import 'tema.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final dirExe = File(Platform.resolvedExecutable).parent.path;
  final candidatos = ['$dirExe\\hwinfo\\HWiNFO64.exe', '${Platform.environment['USERPROFILE']}\\monitor-sistema\\hwinfo\\HWiNFO64.exe'];
  final hwinfo = candidatos.firstWhere((p) => File(p).existsSync(), orElse: () => candidatos.first);
  final (datos, control) = await iniciarLector(hwinfo);
  final (actualizaciones, controlAct) = await iniciarActualizador();
  const bios = r'HARDWARE\DESCRIPTION\System\BIOS';
  final equipo = [registro(bios, 'SystemManufacturer'), registro(bios, 'SystemProductName')].whereType<String>().join(' ');
  final cpu = (registro(r'HARDWARE\DESCRIPTION\System\CentralProcessor\0', 'ProcessorNameString') ?? '').replaceAll(RegExp(r'\(R\)|\(TM\)'), '').replaceAll(RegExp(r'\d+th Gen |Intel |CPU '), '').trim();
  if (Platform.environment['MONITOR_PERF'] == '1') _medirCuadros();
  corregirRuta();
  final mhz = mhzBase();
  runApp(MonitorApp(datos: datos, control: control, actualizaciones: actualizaciones, controlAct: controlAct, equipo: equipo.replaceAll(' Inc.', ''), cpu: cpu, baseGhz: mhz == null ? null : mhz / 1000));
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

class MonitorApp extends StatelessWidget {
  final Stream<Map<String, Object?>> datos;
  final SendPort control;
  final String equipo, cpu;
  final Stream<EstadoAct> actualizaciones;
  final SendPort controlAct;
  final double? baseGhz;
  const MonitorApp({super.key, required this.datos, required this.control, required this.actualizaciones, required this.controlAct, required this.equipo, required this.cpu, this.baseGhz});

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        key: _raizApp,
        child: MaterialApp(
        title: 'Monitor del sistema',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: T.fondo, fontFamily: T.fuente, fontFamilyFallback: const ['Segoe UI'], useMaterial3: true),
        home: Tablero(datos: datos, control: control, actualizaciones: actualizaciones, controlAct: controlAct, equipo: equipo, cpu: cpu, baseGhz: baseGhz),
      ),
      );
}

class Tablero extends StatefulWidget {
  final Stream<Map<String, Object?>> datos;
  final SendPort control;
  final String equipo, cpu;
  final Stream<EstadoAct> actualizaciones;
  final SendPort controlAct;
  final double? baseGhz;
  const Tablero({super.key, required this.datos, required this.control, required this.actualizaciones, required this.controlAct, required this.equipo, required this.cpu, this.baseGhz});
  @override
  State<Tablero> createState() => _TableroState();
}

class _TableroState extends State<Tablero> with SingleTickerProviderStateMixin {
  late final AnimationController _desliz = AnimationController(vsync: this, duration: Duration(milliseconds: Diag.animMs), value: 1);
  late final _anim = Cuadros(_desliz);
  late final AppLifecycleListener _ciclo;
  final _h = Historial();
  Muestra? _m;
  bool _pausado = false, _oculto = false;
  int _vista = 0;
  final _act = ValueNotifier(const EstadoAct('inactivo'));
  Timer? _buscarAct;
  static const _versionCompilada = String.fromEnvironment('VERSION', defaultValue: 'desarrollo');
  static const _ventanas = [60, 450, 1800];
  static const _etiquetas = ['2 min', '15 min', '1 h'];

  @override
  void initState() {
    super.initState();
    widget.datos.listen((mapa) {
      final m = Muestra.desde(mapa);
      _h.agregar(m);
      if (_pausado || _oculto) return; // se sigue registrando, pero no se dibuja
      // En Escritorio remoto todo se dibuja por software: un solo cuadro por dato, sin animación.
      _desliz.duration = m.remoto ? Duration.zero : Duration(milliseconds: Diag.animMs);
      setState(() => _m = m);
      _desliz.forward(from: 0);
    });
    // Diagnóstico: con MONITOR_CAPTURA=ruta.png guarda una imagen de la ventana a los 12 s.
    final captura = Platform.environment['MONITOR_CAPTURA'];
    if (Platform.environment['MONITOR_ABRIR_AJUSTES'] == '1') Future.delayed(const Duration(seconds: 6), _ajustes);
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
    widget.actualizaciones.listen((e) {
      _act.value = e;
      if (e.fase == 'salir') Future.delayed(const Duration(milliseconds: 300), () => exit(0));
      if (e.fase == 'lista' && aplicarSolo) widget.controlAct.send('aplicar');
    });
    void buscarSiCorresponde() {
      if (leerAutoActualizar()) widget.controlAct.send('buscar');
    }
    Future.delayed(const Duration(seconds: 20), () {
      buscarSiCorresponde();
      _buscarAct = Timer.periodic(const Duration(hours: 6), (_) => buscarSiCorresponde());
    });
    _ciclo = AppLifecycleListener(
      onHide: () {
        _oculto = true;
        widget.control.send(10000); // minimizada: leer cada 10 s y no dibujar
      },
      onShow: () {
        _oculto = false;
        widget.control.send(2000);
      },
    );
  }

  @override
  void dispose() {
    _ciclo.dispose();
    _buscarAct?.cancel();
    _desliz.dispose();
    super.dispose();
  }

  int get _n => _ventanas[_vista];
  bool get _desliza => _vista == 0;

  @override
  Widget build(BuildContext context) {
    final m = _m;
    if (m == null) {
      return const Scaffold(body: Center(child: Text('Leyendo el sistema…', style: TextStyle(color: T.suave))));
    }
    final angosto = MediaQuery.sizeOf(context).width < 980;
    Widget fila(List<Widget> hijos, double alto, {List<int>? flex}) => angosto
        ? Column(children: [for (final h in hijos) Padding(padding: const EdgeInsets.only(bottom: 14), child: h)])
        : Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: SizedBox(
              height: alto,
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = 0; i < hijos.length; i++) ...[if (i > 0) const SizedBox(width: 14), Expanded(flex: flex?[i] ?? 1, child: hijos[i])],
              ]),
            ),
          );

    final avisos = _avisos(m);
    final temp = m.cpuTemp, pot = m.potencia;
    // La escala de potencia se adapta: 30 W alcanza en una notebook, no en un procesador de escritorio.
    final maxPot = _h.pot.vacia ? 0.0 : _h.pot.maximo(60);
    final hiPot = math.max(30.0, ((maxPot * 1.15) / 10).ceil() * 10.0);
    // Tercera fila: la tarjeta de GPU y la de batería aparecen sólo si el equipo las tiene.
    final fila3 = <Widget>[_nucleos(m), if (m.gpu != null) _gpu(m.gpu!), if (m.tieneBateria) _bateria(m), _discos(m)];
    final flex3 = [5, if (m.gpu != null) 4, if (m.tieneBateria) 4, 4];
    final alto3 = math.max(280.0, 62.0 + m.discos.length * 60);
    return Scaffold(
      body: RepaintBoundary(
        child: ColoredBox(
        color: T.fondo,
        child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _encabezado(),
          const SizedBox(height: 14),
          for (final a in avisos) Padding(padding: const EdgeInsets.only(bottom: 8), child: a),
          const SizedBox(height: 6),
          fila([
            _kpi('CPU', _h.cpu, m.cpu, '%', m.ghz != null ? '${f1(m.ghz!)} GHz · base ${_base()}' : '${m.logicos.length} procesadores lógicos', est(m.cpu, 60, 85), 0, 100, T.cpu, 60, 85),
            _kpi('Memoria', _h.ram, m.ramPct, '%', '${gb(m.ramUsada)} de ${gb(m.ramTotal)}', est(m.ramPct, 75, 90), 40, 100, T.ram, 75, 90),
            _kpi('Temperatura', _h.temp, temp, '°C', temp == null ? 'Abrí HWiNFO para verla' : 'máx. de la sesión ${_h.maxTemp.round()} °C',
                temp == null ? const Estado(T.tenue, 'sin datos') : est(temp, 75, 90), 30, 100, T.tmp, 75, 90, decimales: 0),
            _kpi('Potencia', _h.pot, pot, 'W', pot == null ? 'sin datos de HWiNFO' : (m.pl1 != null ? 'límite sostenido ${m.pl1!.round()} W' : 'consumo del procesador'),
                pot == null ? const Estado(T.tenue, 'sin datos') : (m.potenciaRecortada ? const Estado(T.warn, 'recortada') : const Estado(T.ok, 'libre')), 0, hiPot, T.pot, 999, 999),
          ], 166),
          fila([
            _grafico('CPU', _h.cpu, '%', 0, 100, T.cpu, 60, 85, 85, 'crítico 85 %'),
            _grafico('Temperatura', _h.temp, ' °C', 30, 100, T.tmp, 75, 90, 90, 'alto 90 °C', decimales: 0),
            _grafico('Memoria', _h.ram, '%', 0, 100, T.ram, 75, 90, 90, 'alto 90 %'),
          ], 244),
          fila(fila3, alto3, flex: flex3),
          fila([_procesosCpu(m), _procesosMem(m)], 244),
          Row(children: [
            const Expanded(
              child: Text('Temperaturas, potencia, placa de video, batería y S.M.A.R.T.: HWiNFO · CPU, memoria, procesos y espacio: Windows',
                  style: TextStyle(color: T.tenue, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            Text('Última lectura ${_hora(m.hora)}', style: const TextStyle(color: T.tenue, fontSize: 12, fontFeatures: T.tab)),
          ]),
        ]),
      ),
        ),
      ),
    );
  }

  String _hora(DateTime t) => [t.hour, t.minute, t.second].map((x) => x.toString().padLeft(2, '0')).join(':');
  String _base() => widget.baseGhz != null ? '${f1(widget.baseGhz!)} GHz' : 'nominal';

  // ---------- Encabezado ----------
  Widget _encabezado() => Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 10,
        children: [
          Text(Platform.localHostname, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: T.tinta)),
          Text([widget.equipo, widget.cpu, if (_m != null) gb(_m!.ramTotal, dec: 0)].where((s) => s.isNotEmpty).join(' · '), style: const TextStyle(color: T.suave, fontSize: 13)),
          _enVivo(),
          if (_m?.remoto ?? false) _pildora(Icons.desktop_windows_outlined, 'Escritorio remoto · sin animaciones'),
          _segmentado(),
          _boton(_pausado ? Icons.play_arrow_rounded : Icons.pause_rounded, _pausado ? 'Seguir' : 'Pausar', () => setState(() => _pausado = !_pausado)),
          _boton(Icons.tune_rounded, 'Ajustes', _ajustes),
          ValueListenableBuilder(
            valueListenable: _act,
            builder: (_, e, _) => switch (e.fase) {
              'lista' => _accion(Icons.system_update_alt_rounded, 'Versión ${e.version} lista · Reiniciar', () => widget.controlAct.send('aplicar')),
              'aplicando' || 'salir' => _pildora(Icons.sync_rounded, 'Actualizando…'),
              _ => const SizedBox.shrink(),
            },
          ),
        ],
      );

  Widget _enVivo() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: const Color(0xFF0F1A17), border: Border.all(color: const Color(0xFF1D3A31)), borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          // Late una vez por dato (no en bucle): sin animación continua no se gasta CPU entre lecturas.
          AnimatedBuilder(
            animation: _anim,
            builder: (_, _) => Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: _pausado ? T.tenue : T.ok,
                shape: BoxShape.circle,
                boxShadow: _pausado ? null : [BoxShadow(color: T.ok.withValues(alpha: 0.5 * (1 - _anim.value)), spreadRadius: 7 * _anim.value)],
              ),
            ),
          ),
          const SizedBox(width: 7),
          Text(_pausado ? 'En pausa' : 'En vivo · cada 2 s', style: const TextStyle(color: T.suave, fontSize: 12.5)),
        ]),
      );

  // ---------- Ajustes ----------
  void _ajustes() {
    var inicio = leerInicio();
    var error = false;
    showDialog<void>(
      context: context,
      barrierColor: const Color(0x99000000),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          void cambiar(Inicio nuevo) => set(() {
                error = !guardarInicio(nuevo);
                inicio = error ? leerInicio() : nuevo;
              });
          return Dialog(
            backgroundColor: T.tarjeta,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: T.linea2)),
            child: SizedBox(
              width: 440,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 16),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Text('Ajustes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: T.tinta)),
                  const SizedBox(height: 4),
                  const Text('Los cambios se aplican al instante.', style: TextStyle(color: T.suave, fontSize: 12.5)),
                  const SizedBox(height: 16),
                  _interruptor('Abrir al iniciar sesión', 'Se abre sola cuando entrás a Windows.', inicio.activo, (v) => cambiar(Inicio(v, v && inicio.minimizada))),
                  const Divider(color: T.linea, height: 1),
                  _interruptor('Empezar minimizada', 'Arranca en la barra de tareas, sin ocupar la pantalla.', inicio.minimizada,
                      inicio.activo ? (v) => cambiar(Inicio(true, v)) : null),
                  _seccionActualizaciones(set),
                  const SizedBox(height: 12),
                  Text(
                    error
                        ? 'No se pudo guardar el ajuste en Windows.'
                        : 'Al abrirse, HWiNFO pide permiso de administrador para leer las temperaturas.',
                    style: TextStyle(color: error ? T.crit : T.tenue, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      style: FilledButton.styleFrom(backgroundColor: T.cpu, foregroundColor: T.fondo, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                      child: const Text('Listo', style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _interruptor(String titulo, String detalle, bool valor, ValueChanged<bool>? onChanged) => Opacity(
        opacity: onChanged == null ? 0.45 : 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(titulo, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: T.tinta)),
                const SizedBox(height: 2),
                Text(detalle, style: const TextStyle(fontSize: 12.5, color: T.suave)),
              ]),
            ),
            const SizedBox(width: 16),
            Switch(
              value: valor,
              onChanged: onChanged,
              activeThumbColor: T.fondo,
              activeTrackColor: T.cpu,
              inactiveThumbColor: T.suave,
              inactiveTrackColor: T.pista,
              trackOutlineColor: const WidgetStatePropertyAll(T.linea2),
            ),
          ]),
        ),
      );

  Widget _accion(IconData icono, String texto, VoidCallback onTap) => FilledButton.icon(
        onPressed: onTap,
        icon: Icon(icono, size: 16),
        label: Text(texto, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        style: FilledButton.styleFrom(
          backgroundColor: T.cpu,
          foregroundColor: T.fondo,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        ),
      );

  String _textoAct(EstadoAct e) => switch (e.fase) {
        'buscando' => 'Buscando actualizaciones…',
        'al-dia' => 'Estás en la última versión.',
        'descargando' => 'Descargando la versión ${e.version}…',
        'lista' => 'La versión ${e.version} está lista: se aplica al reiniciar.',
        'aplicando' || 'salir' => 'Aplicando la versión ${e.version}…',
        'error' => 'No se pudo buscar: ${e.detalle ?? 'error desconocido'}',
        'no-instalada' => 'Sólo se actualiza la versión instalada con el instalador.',
        _ => 'Se busca sola cada 6 horas.',
      };

  Widget _seccionActualizaciones(void Function(void Function()) set) => ValueListenableBuilder(
        valueListenable: _act,
        builder: (_, e, _) {
          final version = (e.fase == 'inactivo' || e.fase == 'al-dia' || e.fase == 'buscando') && e.version != null ? e.version! : _versionCompilada;
          final auto = leerAutoActualizar();
          final ocupado = e.fase == 'buscando' || e.fase == 'descargando' || e.fase == 'aplicando';
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 18),
            const Text('ACTUALIZACIONES', style: TextStyle(color: T.suave, fontSize: 11.5, fontWeight: FontWeight.w600, letterSpacing: 1)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Versión $version', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: T.tinta, fontFeatures: T.tab)),
                  const SizedBox(height: 2),
                  Text(_textoAct(e), style: TextStyle(fontSize: 12.5, color: e.fase == 'error' ? T.crit : T.suave)),
                ]),
              ),
              const SizedBox(width: 12),
              e.fase == 'lista'
                  ? _accion(Icons.restart_alt_rounded, 'Reiniciar', () => widget.controlAct.send('aplicar'))
                  : OutlinedButton(
                      onPressed: ocupado || e.fase == 'no-instalada' ? null : () => widget.controlAct.send('buscar'),
                      style: OutlinedButton.styleFrom(foregroundColor: T.tinta, side: const BorderSide(color: T.linea2), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                      child: Text(ocupado ? 'Buscando…' : 'Buscar ahora', style: const TextStyle(fontSize: 12.5)),
                    ),
            ]),
            const SizedBox(height: 4),
            _interruptor('Buscar automáticamente', 'Al abrir la app y cada 6 horas. Descarga en segundo plano.', auto, (v) => set(() => guardarAutoActualizar(v))),
          ]);
        },
      );

  Widget _pildora(IconData icono, String texto) => Tooltip(
        message: 'Por Escritorio remoto Windows dibuja sin placa de video: las animaciones se apagan para no gastar CPU. Vuelven solas en una sesión local.',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: T.tarjeta, border: Border.all(color: T.linea), borderRadius: BorderRadius.circular(99)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icono, size: 14, color: T.suave),
            const SizedBox(width: 6),
            Text(texto, style: const TextStyle(color: T.suave, fontSize: 12.5)),
          ]),
        ),
      );

  Widget _segmentado() => Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: T.tarjeta, border: Border.all(color: T.linea), borderRadius: BorderRadius.circular(10)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < _etiquetas.length; i++)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => setState(() => _vista = i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(color: _vista == i ? T.tarjeta2 : const Color(0x00000000), borderRadius: BorderRadius.circular(7), border: Border.all(color: _vista == i ? T.linea2 : const Color(0x00000000))),
                  child: Text(_etiquetas[i], style: TextStyle(fontSize: 12.5, color: _vista == i ? T.tinta : T.suave)),
                ),
              ),
            ),
        ]),
      );

  Widget _boton(IconData icono, String texto, VoidCallback onTap) => OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icono, size: 16),
        label: Text(texto, style: const TextStyle(fontSize: 12.5)),
        style: OutlinedButton.styleFrom(
          foregroundColor: T.tinta,
          backgroundColor: T.tarjeta,
          side: const BorderSide(color: T.linea),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        ),
      );

  // ---------- Avisos ----------
  List<Widget> _avisos(Muestra m) => [
        for (final d in m.discos)
          if (d.total > 0 && d.usoPct >= 90)
            _aviso(T.crit, Icons.warning_amber_rounded, 'Disco ${d.letras.isEmpty ? d.nombre : d.unidades} casi lleno.',
                'Quedan ${gb(d.libre)} libres de ${gb(d.total, dec: 0)} (${d.usoPct.round()} %).', 'Liberar espacio →', () => widget.control.send('ms-settings:storagesense')),
        for (final d in m.discos)
          if (d.fallo || d.adv)
            _aviso(T.crit, Icons.error_outline_rounded, 'El disco ${d.nombre}${d.letras.isEmpty ? '' : ' (${d.unidades})'} reporta un problema S.M.A.R.T.', 'Conviene respaldar y revisarlo.', '',
                null),
        if (m.gpu?.freno ?? false) _aviso(T.warn, Icons.local_fire_department_rounded, 'La placa de video está frenando por temperatura.', 'Revisá la ventilación del gabinete.', '', null),
        if (m.freno) _aviso(T.crit, Icons.local_fire_department_rounded, 'El procesador está frenando por temperatura.', 'Revisá la ventilación.', '', null),
        if (m.potenciaRecortada)
          _aviso(T.warn, Icons.bolt_rounded, 'El equipo recortó la potencia a ${m.pl1!.round()} W.', 'El procesador baja de frecuencia aunque la temperatura lo permite.', 'Modo térmico del BIOS', null),
        if (!m.enchufada && m.batPct < 20) _aviso(T.warn, Icons.battery_alert_rounded, 'Batería baja (${m.batPct} %).', 'Conectá el cargador.', '', null),
        if (!m.hwOk)
          _aviso(T.cpu, Icons.thermostat_rounded, 'Sin datos de HWiNFO.', 'Temperaturas, potencia, batería y salud del disco salen de HWiNFO.', 'Abrir HWiNFO →', () => widget.control.send('hwinfo')),
      ];

  Widget _aviso(Color color, IconData icono, String titulo, String texto, String accion, VoidCallback? onTap) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [color.withValues(alpha: 0.15), color.withValues(alpha: 0.04)]),
          border: Border.all(color: color.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(children: [
          Icon(icono, color: color, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text.rich(TextSpan(children: [TextSpan(text: '$titulo ', style: const TextStyle(fontWeight: FontWeight.w600)), TextSpan(text: texto)]),
                style: const TextStyle(color: T.tinta, fontSize: 13)),
          ),
          if (accion.isNotEmpty)
            onTap == null
                ? Text(accion, style: const TextStyle(color: T.suave, fontSize: 12))
                : TextButton(onPressed: onTap, style: TextButton.styleFrom(foregroundColor: T.tinta, textStyle: const TextStyle(fontSize: 12.5)), child: Text(accion)),
        ]),
      );

  // ---------- Tarjetas ----------
  static const _decoTarjeta = BoxDecoration(
    gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [T.tarjeta, T.tarjetaBaja]),
    border: Border.fromBorderSide(BorderSide(color: T.linea)),
    borderRadius: BorderRadius.all(Radius.circular(14)),
  );

  // El fondo de la tarjeta vive en su propia capa: se pinta una vez y no se repinta con las animaciones.
  Widget _card({required String titulo, Widget? chip, required Widget child, EdgeInsets padding = const EdgeInsets.fromLTRB(16, 14, 16, 14)}) => ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(14)),
        child: Stack(children: [
          const Positioned.fill(child: RepaintBoundary(child: DecoratedBox(decoration: _decoTarjeta))),
          Padding(
        padding: padding,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(titulo.toUpperCase(), style: const TextStyle(color: T.suave, fontSize: 11.5, fontWeight: FontWeight.w600, letterSpacing: 1)),
            const Spacer(),
            ?chip,
          ]),
          child,
        ]),
          ),
        ]),
      );

  Widget _chip(Estado e) => AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: e.color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(99)),
        child: Text(e.texto, style: TextStyle(color: e.color, fontSize: 11.5, fontWeight: FontWeight.w600)),
      );

  Widget _numero(double? v, String unidad, {double size = 34, int decimales = 1}) {
    final estilo = TextStyle(fontSize: size, fontWeight: FontWeight.w600, color: T.tinta, fontFeatures: T.tab, height: 1.1, letterSpacing: -0.5);
    final uni = TextSpan(text: unidad, style: TextStyle(fontSize: size * 0.45, color: T.suave, fontWeight: FontWeight.w500));
    if (v == null || v.isNaN) return Text.rich(TextSpan(children: [const TextSpan(text: '—'), uni]), style: estilo);
    return Animado(
      valor: v,
      anim: _anim,
      builder: (x) => Text.rich(TextSpan(children: [TextSpan(text: decimales == 0 ? x.round().toString() : f1(x)), uni]), style: estilo),
    );
  }

  Widget _vacio(String texto) => Center(child: Text(texto, style: const TextStyle(color: T.tenue, fontSize: 12.5)));

  Widget _kpi(String titulo, Serie s, double? valor, String unidad, String sub, Estado e, double lo, double hi, Color base, double alto, double crit, {int decimales = 1}) => _card(
        titulo: titulo,
        chip: _chip(e),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 6),
          _numero(valor, unidad, decimales: decimales),
          const SizedBox(height: 2),
          Text(sub, style: const TextStyle(color: T.suave, fontSize: 12.5), maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (_, bc) => SizedBox(
              height: 54,
              child: OverflowBox(
                maxWidth: bc.maxWidth + 32,
                child: SizedBox(
                  width: bc.maxWidth + 32,
                  height: 54,
                  child: s.vacia
                      ? const SizedBox()
                      : Grafico(datos: s.ventana(60).$1, total: 61, version: s.version, lo: lo, hi: hi, linea: colorPor(s.ultimo, alto, crit, base), grilla: T.linea, texto: T.tenue, critico: T.crit, anim: _anim, ejes: false),
                ),
              ),
            ),
          ),
        ]),
      );

  Widget _grafico(String titulo, Serie s, String unidad, double lo, double hi, Color base, double alto, double crit, double umbral, String umbralTxt, {int decimales = 1}) {
    final mx = s.maximo(_n);
    final ventana = s.ventana(_n);
    return _card(
      titulo: titulo,
      chip: Text('últimos ${_etiquetas[_vista]}', style: const TextStyle(color: T.tenue, fontSize: 12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          _numero(s.vacia ? null : s.ultimo, unidad, size: 22, decimales: decimales),
          const Spacer(),
          if (!mx.isNaN) Text('máx. ${decimales == 0 ? mx.round() : f1(mx)}$unidad', style: const TextStyle(color: T.suave, fontSize: 12, fontFeatures: T.tab)),
        ]),
        const SizedBox(height: 8),
        SizedBox(
          height: 150,
          child: s.vacia
              ? _vacio('Sin datos: abrí HWiNFO')
              : Grafico(
                  datos: ventana.$1,
                  total: ventana.$2,
                  version: s.version * 4 + _vista,
                  lo: lo,
                  hi: hi,
                  linea: colorPor(s.ultimo, alto, crit, base),
                  grilla: T.linea,
                  texto: T.tenue,
                  critico: T.crit,
                  anim: _anim,
                  desliza: _desliza,
                  umbral: umbral,
                  umbralTxt: umbralTxt,
                  izquierda: '−${_etiquetas[_vista]}',
                ),
        ),
      ]),
    );
  }

  Widget _barra(double pct, Color color, {double alto = 6}) => Container(
        height: alto,
        decoration: BoxDecoration(color: T.pista, borderRadius: BorderRadius.circular(alto)),
        alignment: Alignment.centerLeft,
        child: Animado(
          valor: (pct / 100).clamp(0.02, 1.0).toDouble(),
          anim: _anim,
          builder: (f) => FractionallySizedBox(
            widthFactor: f,
            child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(alto))),
          ),
        ),
      );

  Widget _nucleos(Muestra m) {
    final temps = m.nucleos.map((n) => n.temp).whereType<double>();
    final maxT = temps.isEmpty ? null : temps.reduce(math.max);
    final e = m.freno ? const Estado(T.crit, 'frenando por calor') : (maxT == null ? const Estado(T.tenue, 'sin temperaturas') : (est(maxT, 75, 90).color == T.ok ? const Estado(T.ok, 'sin freno térmico') : est(maxT, 75, 90)));
    final n = m.nucleos.length;
    final cols = n == 0 ? 1 : (n <= 4 ? math.min(n, 2) : (n <= 10 ? 5 : 6)); // con pocos núcleos, 2×2 llena mejor la tarjeta
    return _card(
      titulo: 'Núcleos',
      chip: _chip(e),
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: GridView(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: 8, crossAxisSpacing: 8, mainAxisExtent: 100),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final n in m.nucleos)
              Container(
                padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
                decoration: BoxDecoration(color: T.tarjeta2, border: Border.all(color: T.linea), borderRadius: BorderRadius.circular(10)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Text(n.nombre, style: const TextStyle(color: T.suave, fontSize: 11)),
                    const Spacer(),
                    if (n.uso != null) Text('${n.uso!.round()} %', style: const TextStyle(color: T.suave, fontSize: 11, fontFeatures: T.tab)),
                  ]),
                  const Spacer(),
                  n.temp == null
                      ? const Text('—', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: T.tenue))
                      : Animado(
                          valor: n.temp!,
                          anim: _anim,
                          builder: (v) => Text('${v.round()}°', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: colorPor(v, 75, 90, T.tmp), fontFeatures: T.tab)),
                        ),
                  const SizedBox(height: 5),
                  _barra(n.uso ?? 0, colorPor(n.uso ?? 0, 60, 85, T.cpu), alto: 4),
                  const SizedBox(height: 4),
                  Text(n.ghz == null ? ' ' : '${f1(n.ghz!)} GHz', style: const TextStyle(color: T.tenue, fontSize: 10.5, fontFeatures: T.tab)),
                ]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v, {Color color = T.tinta}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Text(k, style: const TextStyle(color: T.suave, fontSize: 13)),
          const Spacer(),
          Text(v, style: TextStyle(color: color, fontSize: 13, fontFeatures: T.tab)),
        ]),
      );

  Widget _bateria(Muestra m) {
    final pct = m.batPct.toDouble();
    final col = pct < 20 ? T.crit : (pct < 40 ? T.warn : T.ok);
    final estado = !m.enchufada ? const Estado(T.warn, 'Descargando') : (pct >= 100 ? const Estado(T.ok, 'Enchufada') : const Estado(T.cpu, 'Cargando'));
    final llena = (m.batWh != null && pct > 0) ? m.batWh! / (pct / 100) : null;
    final diseno = (llena != null && m.batDesgaste != null && m.batDesgaste! < 100) ? llena / (1 - m.batDesgaste! / 100) : null;
    final tasa = m.enchufada ? m.batTasaCarga : m.batTasaDescarga;
    return _card(
      titulo: 'Batería',
      chip: _chip(estado),
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(children: [
          Animado(
            valor: pct,
            anim: _anim,
            builder: (v) => SizedBox(
              width: 104,
              height: 104,
              child: CustomPaint(
                painter: Anillo(v / 100, col, T.pista),
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text('${v.round()}%', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, fontFeatures: T.tab)),
                    Text(!m.enchufada && m.batSeg > 0 ? duracion(m.batSeg) : (pct >= 100 ? 'completa' : 'cargando'), style: const TextStyle(color: T.suave, fontSize: 11)),
                  ]),
                ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              _kv(m.enchufada ? (pct >= 100 ? 'Carga' : 'Cargando') : 'Consumo', tasa == null ? '—' : '${f1(tasa)} W'),
              _kv('Capacidad', llena == null ? '—' : diseno == null ? '${f1(llena)} Wh' : '${f1(llena)} / ${diseno.round()} Wh'),
              _kv('Salud', m.batDesgaste == null ? '—' : '${(100 - m.batDesgaste!).round()} %', color: m.batDesgaste != null && m.batDesgaste! > 30 ? T.warn : T.tinta),
              _kv('Desgaste', m.batDesgaste == null ? '—' : '${f1(m.batDesgaste!)} %'),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _gpu(Gpu g) {
    final t = g.temp;
    final e = g.freno ? const Estado(T.crit, 'frenando por calor') : (t == null ? const Estado(T.tenue, 'sin temperatura') : est(t, 75, 85));
    final carga = g.carga ?? 0;
    final mem = g.memTotalMB;
    return _card(
      titulo: 'Placa de video',
      chip: _chip(e),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 8),
        Text(g.nombre, style: const TextStyle(color: T.suave, fontSize: 12.5), maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          _numero(g.carga, '%', size: 30),
          const Spacer(),
          if (t != null)
            Animado(
              valor: t,
              anim: _anim,
              builder: (v) => Text('${v.round()} °C', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: colorPor(v, 75, 85, T.tmp), fontFeatures: T.tab)),
            ),
        ]),
        const SizedBox(height: 8),
        _barra(carga, colorPor(carga, 60, 85, T.gpu), alto: 6),
        const SizedBox(height: 8),
        _kv('Punto caliente', g.caliente == null ? '—' : '${g.caliente!.round()} °C', color: colorPor(g.caliente ?? 0, 85, 95, T.tinta)),
        _kv('Potencia', g.potencia == null ? '—' : '${f1(g.potencia!)} W'),
        _kv('Memoria', g.memUsadaMB == null ? '—' : mem == null ? gb(g.memUsadaMB! * (1 << 20)) : '${f1(g.memUsadaMB! / 1024)} de ${f1(mem / 1024)} GB'),
        _kv('Reloj', g.relojMHz == null ? '—' : '${g.relojMHz!.round()} MHz'),
        _kv('Ventilador', g.ventiladorRpm == null ? '—' : g.ventiladorRpm! < 1 ? 'detenido' : '${g.ventiladorRpm!.round()} RPM'),
      ]),
    );
  }

  Widget _discos(Muestra m) {
    final ds = m.discos;
    final e = ds.any((d) => d.fallo)
        ? const Estado(T.crit, 'falla S.M.A.R.T.')
        : ds.any((d) => d.adv)
            ? const Estado(T.warn, 'advertencia')
            : ds.any((d) => d.vida != null && d.vida! < 20)
                ? const Estado(T.warn, 'vida baja')
                : ds.any((d) => d.vida != null || d.temp != null)
                    ? const Estado(T.ok, 'S.M.A.R.T. sano')
                    : const Estado(T.tenue, 'sin S.M.A.R.T.');
    String tb(double g) => '${f1(g / 1000)} TB';
    return _card(
      titulo: 'Discos',
      chip: _chip(e),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 4),
        for (final d in ds) _disco(d, tb),
        if (ds.isEmpty) Padding(padding: const EdgeInsets.only(top: 40), child: _vacio('No se encontraron discos')),
      ]),
    );
  }

  Widget _disco(Disco d, String Function(double) tb) {
    final uso = d.usoPct;
    final colUso = colorPor(uso, 85, 90, T.cpu);
    final mal = d.fallo || d.adv;
    final detalle = [
      if (d.total > 0) 'de ${gb(d.total, dec: 0)}' else 'sin unidad en Windows',
      if (d.vida != null) 'vida ${d.vida!.round()} %',
      if (d.temp != null) '${d.temp!.round()} °C',
      if (d.actividad != null && d.actividad! >= 1) 'actividad ${d.actividad!.round()} %',
      if (mal) 'problema S.M.A.R.T.',
    ];
    final ayuda = [
      if (d.temp != null && d.tempMax != null) 'Temperatura máxima de la sesión: ${d.tempMax!.round()} °C',
      if (d.reserva != null) 'Reserva: ${d.reserva!.round()} %',
      if (d.escritoGB != null || d.leidoGB != null) 'Escrito / leído: ${d.escritoGB == null ? '—' : tb(d.escritoGB!)} / ${d.leidoGB == null ? '—' : tb(d.leidoGB!)}',
    ].join('\n');
    final fila = Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (d.letras.isNotEmpty) Text('${d.unidades}  ', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          Expanded(child: Text(d.nombre, style: const TextStyle(color: T.suave, fontSize: 12.5), maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (d.total > 0) Text('${gb(d.libre)} libres', style: TextStyle(color: uso >= 85 ? colUso : T.tinta, fontSize: 13, fontFeatures: T.tab)),
        ]),
        const SizedBox(height: 6),
        if (d.total > 0) _barra(uso, colUso, alto: 6),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(children: [
            for (final (i, t) in detalle.indexed) ...[
              if (i > 0) const TextSpan(text: ' · '),
              TextSpan(
                text: t,
                style: TextStyle(
                  color: t.startsWith('vida') && d.vida! < 20 || t.startsWith('problema') ? T.crit : (t.endsWith('°C') ? colorPor(d.temp!, 60, 70, T.tenue) : T.tenue),
                ),
              ),
            ],
          ]),
          style: const TextStyle(color: T.tenue, fontSize: 12, fontFeatures: T.tab),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ]),
    );
    return ayuda.isEmpty ? fila : Tooltip(message: ayuda, child: fila);
  }

  Widget _tabla(String titulo, List<(String, String, double, String, Color)> filas) => _card(
        titulo: titulo,
        child: Column(children: [
          const SizedBox(height: 8),
          for (final (i, (n, id, pct, v, col)) in filas.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 7),
              decoration: BoxDecoration(border: i == 0 ? null : const Border(top: BorderSide(color: T.linea))),
              child: Row(children: [
                Expanded(flex: 4, child: Text(n, style: const TextStyle(fontSize: 13), maxLines: 1, overflow: TextOverflow.ellipsis)),
                Expanded(flex: 2, child: Text(id, style: const TextStyle(color: T.tenue, fontSize: 13, fontFeatures: T.tab))),
                Expanded(flex: 3, child: _barra(pct, col)),
                Expanded(flex: 2, child: Text(v, textAlign: TextAlign.right, style: TextStyle(fontSize: 13, fontFeatures: T.tab, color: col == T.cpu || col == T.ram ? T.tinta : col))),
              ]),
            ),
        ]),
      );

  Widget _procesosCpu(Muestra m) => _tabla('Más CPU', [for (final (n, pid, p) in m.topCpu) (n, '$pid', p, '${f1(p)} %', colorPor(p, 25, 50, T.cpu))]);

  Widget _procesosMem(Muestra m) {
    final mx = m.topMem.isEmpty ? 1 : m.topMem.first.$3;
    return _tabla('Más memoria', [for (final (n, c, b) in m.topMem) (n, c > 1 ? '×$c' : '', b / mx * 100, gb(b), T.ram)]);
  }
}
