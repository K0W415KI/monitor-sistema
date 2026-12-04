// Lector de datos: corre en su propio isolate y manda una muestra por intervalo.
// La interfaz sólo recibe mapas simples; nunca toca FFI.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'nativo.dart';

class Lector {
  Tiempos? _sis;
  List<Tiempos> _nuc = const [];
  Map<int, int> _procPrev = {};
  DateTime _tPrev = DateTime.now();
  final hw = HwInfo();
  final String hwinfoExe;
  List<HwLectura> _ind = const [];
  int _indN = -1;
  DateTime _ultimoIntentoHw = DateTime(2000);
  double _maxDiscoT = 0;

  // Índices de lecturas de HWiNFO por rol (offset del valor).
  final _rol = <String, int>{};
  final _rolLista = <String, List<(String, int)>>{};

  Lector(this.hwinfoExe);

  static final _rx = <String, RegExp>{
    'cpuTemp': RegExp(r'^(CPU Entera|CPU Package)$'),
    'potencia': RegExp(r'^(Potencia total de CPU|CPU Package Power)$'),
    'pl1': RegExp(r'PL1 \(Dynamic\)'),
    'gpuTemp': RegExp(r'^GPU (Core )?Temperat'),
    'pchTemp': RegExp(r'^PCH Temperat'),
    'discoTemp': RegExp(r'^(Temperatura del disco|Drive Temperature)$'),
    'discoVida': RegExp(r'^(Vida restante del disco|Drive Remaining Life)$'),
    'discoReserva': RegExp(r'^Drive Available Spare$'),
    'discoFallo': RegExp(r'^(Fallo de disco|Drive Failure)$'),
    'discoAdv': RegExp(r'^(Advertencia de disco|Drive Warning)$'),
    'discoEscrito': RegExp(r'^(Escrituras totales del host|Total Host Writes)$'),
    'discoLeido': RegExp(r'^(Lecturas totales del host|Total Host Reads)$'),
    'batCarga': RegExp(r'^(Nivel de carga|Charge Level)$'),
    'batDesgaste': RegExp(r'^(Nivel de desgaste|Wear Level)$'),
    'batWh': RegExp(r'^(Capacidad restante|Remaining Capacity)$'),
    'batTasaCarga': RegExp(r'^(Tasa de carga|Charge Rate)$'),
    'batTasaDescarga': RegExp(r'^(Tasa de descarga|Discharge Rate)$'),
  };

  void _indexar() {
    _ind = hw.indice();
    _indN = hw.nR;
    _rol.clear();
    _rolLista.clear();
    final temps = <(String, int)>[], ratios = <(String, int)>[], freno = <(String, int)>[];
    for (final l in _ind) {
      final dts = l.sensor.endsWith('DTS');
      if (dts && RegExp(r'^[PE]-core \d+$').hasMatch(l.etiqueta)) temps.add((l.etiqueta, l.offValor));
      if (dts && RegExp(r'aceleraci.n t.rmica|Thermal Throttling').hasMatch(l.etiqueta)) freno.add((l.etiqueta, l.offValor));
      if (RegExp(r'^CPU \[#\d+\]: [^:]+$').hasMatch(l.sensor) && RegExp(r'^[PE]-core \d+ (Relaci|Ratio)').hasMatch(l.etiqueta)) {
        ratios.add((l.etiqueta.split(' ').take(2).join(' '), l.offValor));
      }
      for (final MapEntry(:key, :value) in _rx.entries) {
        if (_rol.containsKey(key) || !value.hasMatch(l.etiqueta)) continue;
        if (key == 'cpuTemp' && !dts) continue;
        if (key == 'gpuTemp' && !l.sensor.startsWith('iGPU') && !l.sensor.startsWith('GPU')) continue;
        _rol[key] = l.offValor;
      }
    }
    _rolLista['temps'] = temps;
    _rolLista['ratios'] = ratios;
    _rolLista['freno'] = freno;
  }

  double? _v(String rol) {
    final o = _rol[rol];
    return o == null ? null : hw.valor(o);
  }

  Map<String, Object?> _hw() {
    if (!hw.abierto) {
      if (DateTime.now().difference(_ultimoIntentoHw).inSeconds < 5) return {'ok': false};
      _ultimoIntentoHw = DateTime.now();
      if (!hw.abrir()) return {'ok': false};
    }
    if (hw.congelado) {
      hw.cerrar();
      _indN = -1;
      return {'ok': false, 'congelado': true};
    }
    if (hw.nR != _indN) _indexar();
    final temps = [for (final (n, o) in _rolLista['temps']!) (n, hw.valor(o))];
    final ratios = {for (final (n, o) in _rolLista['ratios']!) n: hw.valor(o)};
    final dT = _v('discoTemp');
    if (dT != null && dT > _maxDiscoT) _maxDiscoT = dT;
    return {
      'ok': true,
      'cpuTemp': _v('cpuTemp'),
      'potencia': _v('potencia'),
      'pl1': _v('pl1'),
      'gpuTemp': _v('gpuTemp'),
      'pchTemp': _v('pchTemp'),
      'freno': _rolLista['freno']!.any((e) => hw.valor(e.$2) >= 1),
      'nucleos': [for (final (n, t) in temps) [n, t, ratios[n] ?? 0.0]],
      'disco': {
        'temp': dT, 'tempMax': _maxDiscoT, 'vida': _v('discoVida'), 'reserva': _v('discoReserva'),
        'fallo': (_v('discoFallo') ?? 0) >= 1, 'adv': (_v('discoAdv') ?? 0) >= 1,
        'escritoGB': _v('discoEscrito'), 'leidoGB': _v('discoLeido'),
      },
      'bateria': {
        'carga': _v('batCarga'), 'desgaste': _v('batDesgaste'), 'wh': _v('batWh'),
        'tasaCarga': _v('batTasaCarga'), 'tasaDescarga': _v('batTasaDescarga'),
      },
    };
  }

  static double _pct(Tiempos a, Tiempos b) {
    final tot = b.total - a.total;
    return tot <= 0 ? 0 : (100 * (1 - (b.idle - a.idle) / tot)).clamp(0, 100).toDouble();
  }

  Map<String, Object?> leer() {
    final ahora = DateTime.now();
    final dt = ahora.difference(_tPrev).inMicroseconds * 10; // en unidades de 100 ns
    _tPrev = ahora;

    final s = tiemposSistema();
    final cpu = _sis == null ? 0.0 : _pct(_sis!, s);
    _sis = s;

    final nuc = tiemposNucleos();
    final usoLogicos = [for (var i = 0; i < nuc.length; i++) i < _nuc.length ? _pct(_nuc[i], nuc[i]) : 0.0];
    _nuc = nuc;

    final m = memoria();
    final procs = procesos();
    final nLog = nuc.isEmpty ? Platform.numberOfProcessors : nuc.length;
    final topCpu = <List<Object>>[];
    final porNombre = <String, List<int>>{};
    final nuevo = <int, int>{};
    var wsl = 0;
    for (final p in procs) {
      nuevo[p.pid] = p.cpu100ns;
      final prev = _procPrev[p.pid];
      if (p.pid != 0 && prev != null && dt > 0 && p.cpu100ns > prev) {
        topCpu.add([p.nombre, p.pid, (p.cpu100ns - prev) / dt / nLog * 100]);
      }
      if (p.pid == 0) continue;
      final g = porNombre.putIfAbsent(p.nombre, () => [0, 0]);
      g[0]++;
      g[1] += p.workingSet;
      if (p.nombre.startsWith('vmmem')) wsl += p.workingSet;
    }
    _procPrev = nuevo;
    topCpu.sort((a, b) => (b[2] as double).compareTo(a[2] as double));
    final topMem = porNombre.entries.toList()..sort((a, b) => b.value[1].compareTo(a.value[1]));

    final e = energia();
    final (libres, total) = espacio(r'C:\');

    return {
      't': ahora.millisecondsSinceEpoch,
      'remoto': sesionRemota(),
      'cpu': cpu,
      'logicos': usoLogicos,
      'ram': [m.total - m.libre, m.total],
      'com': [m.comTotal - m.comLibre, m.comTotal],
      'wsl': wsl,
      'topCpu': topCpu.take(5).toList(),
      'topMem': [for (final x in topMem.take(5)) [x.key, x.value[0], x.value[1]]],
      'energia': [e.enchufada, e.porcentaje, e.segundosRestantes],
      'discoC': [libres, total],
      'hw': _hw(),
    };
  }

  bool lanzarHwinfo() => File(hwinfoExe).existsSync() && abrir(hwinfoExe);
}

/// Mensajes de la interfaz al lector: int = intervalo en ms; 'hwinfo' = abrirlo; String con ':' = URI a abrir.
Future<(Stream<Map<String, Object?>>, SendPort)> iniciarLector(String hwinfoExe) async {
  final entrada = ReceivePort();
  await Isolate.spawn(_principal, (entrada.sendPort, hwinfoExe), debugName: 'lector');
  final c = StreamController<Map<String, Object?>>();
  final control = Completer<SendPort>();
  entrada.listen((m) {
    if (m is SendPort) {
      control.complete(m);
    } else if (m is Map<String, Object?>) {
      c.add(m);
    }
  });
  return (c.stream, await control.future);
}

void _principal((SendPort, String) args) {
  final (salida, exe) = args;
  final comandos = ReceivePort();
  salida.send(comandos.sendPort);
  final lector = Lector(exe);
  var intervalo = 2000;
  lector.leer(); // primera lectura: inicializa los acumulados
  if (!lector.hw.abrir()) lector.lanzarHwinfo();
  Timer? t;
  void programar() {
    t?.cancel();
    t = Timer.periodic(Duration(milliseconds: intervalo), (_) => salida.send(lector.leer()));
  }

  Timer(const Duration(milliseconds: 400), () => salida.send(lector.leer()));
  programar();
  comandos.listen((m) {
    if (m is int && m != intervalo) {
      intervalo = m;
      programar();
    } else if (m == 'hwinfo') {
      lector.lanzarHwinfo();
    } else if (m is String) {
      abrir(m, mostrar: 1);
    }
  });
}
