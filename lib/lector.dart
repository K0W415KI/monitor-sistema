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
  final _maxDiscoT = <String, double>{};

  // Índices de lecturas de HWiNFO por rol (offset del valor).
  final _rol = <String, int>{};
  final _rolLista = <String, List<(String, int)>>{};
  // Placa de video dedicada (la primera que aparezca): nombre y offset por rol.
  String? _gpuNombre;
  final _gpu = <String, int>{};
  // Discos físicos: nombre → letras y offset por rol (S.M.A.R.T. y actividad).
  final _discos = <String, (List<String>, Map<String, int>)>{};

  Lector(this.hwinfoExe);

  static final _rx = <String, RegExp>{
    'cpuTemp': RegExp(r'^(CPU Entera|CPU Package)$'),
    'potencia': RegExp(r'^(Potencia total de CPU|CPU Package Power)$'),
    'pl1': RegExp(r'PL1 \(Dynamic\)'),
    'gpuTemp': RegExp(r'^GPU (Core )?Temperat'),
    'pchTemp': RegExp(r'^PCH Temperat'),
    'batCarga': RegExp(r'^(Nivel de carga|Charge Level)$'),
    'batDesgaste': RegExp(r'^(Nivel de desgaste|Wear Level)$'),
    'batWh': RegExp(r'^(Capacidad restante|Remaining Capacity)$'),
    'batTasaCarga': RegExp(r'^(Tasa de carga|Charge Rate)$'),
    'batTasaDescarga': RegExp(r'^(Tasa de descarga|Discharge Rate)$'),
  };

  // Lecturas de cada disco (sensores «S.M.A.R.T.: …» y «Drive: …»), en inglés y en castellano.
  static final _rxDisco = <String, RegExp>{
    'temp': RegExp(r'^(Temperatura del disco|Drive Temperature)$'),
    'vida': RegExp(r'^(Vida restante del disco|Drive Remaining Life)$'),
    'reserva': RegExp(r'^(Reserva disponible del disco|Drive Available Spare)$'),
    'fallo': RegExp(r'^(Fallo de disco|Drive Failure)$'),
    'adv': RegExp(r'^(Advertencia de disco|Drive Warning)$'),
    'escrito': RegExp(r'^(Escrituras totales del host|Total Host Writes)$'),
    'leido': RegExp(r'^(Lecturas totales del host|Total Host Reads)$'),
    'actividad': RegExp(r'^(Actividad total|Total Activity)$'),
  };

  // Lecturas de la placa de video dedicada (NVIDIA / AMD).
  static final _rxGpu = <String, RegExp>{
    'temp': RegExp(r'^(GPU Temperature|Temperatura de la GPU)$'),
    'caliente': RegExp(r'(Hot ?Spot|punto caliente)', caseSensitive: false),
    'carga': RegExp(r'^(GPU Core Load|GPU Utilization|Carga de n.cleo de GPU|Utilizaci.n de la GPU)$'),
    'potencia': RegExp(r'^(GPU Power|GPU Potencia|Potencia de la GPU|Total Board Power|GPU ASIC Power)$'),
    'memUsada': RegExp(r'^(GPU Memory Allocated|Memoria de GPU asignada)$'),
    'memLibre': RegExp(r'^(GPU Memory Available|Memoria de GPU disponible)$'),
    'reloj': RegExp(r'^(GPU Clock|Reloj GPU)$'),
    'ventilador': RegExp(r'^GPU (Fan|Ventilador) ?1$'),
    'freno': RegExp(r'^(Performance Limit - Thermal|L.mite de rendimiento: T.rmico)$'),
  };

  // «S.M.A.R.T.: KINGSTON SA400S37240G (50026B7782F633E9) [C:]» → ('KINGSTON SA400S37240G', ['C']).
  static final _rxNombreDisco = RegExp(r'^(?:S\.M\.A\.R\.T\.|Drive): (.+?)(?: \([^)]*\))?(?: \[([^\]]*)\])?$');
  static final _rxNucleo = RegExp(r'^((?:[PE]-core|Core) \d+)$');
  static final _rxNucleoReloj = RegExp(r'^((?:[PE]-core|Core) \d+) (Reloj|Clock)$');
  static final _rxNucleoRatio = RegExp(r'^((?:[PE]-core|Core) \d+) (Relaci|Ratio)');

  void _indexar() {
    _ind = hw.indice();
    _indN = hw.nR;
    _rol.clear();
    _rolLista.clear();
    _gpu.clear();
    _gpuNombre = null;
    _discos.clear();
    final temps = <(String, int)>[], ratios = <(String, int)>[], relojes = <(String, int)>[], freno = <(String, int)>[];
    String? sensorGpu;
    for (final l in _ind) {
      final dts = l.sensor.endsWith('DTS');
      if (dts && _rxNucleo.hasMatch(l.etiqueta)) temps.add((l.etiqueta, l.offValor));
      if (dts && RegExp(r'aceleraci.n t.rmica|Thermal Throttling').hasMatch(l.etiqueta)) freno.add((l.etiqueta, l.offValor));
      if (RegExp(r'^CPU \[#\d+\]: [^:]+$').hasMatch(l.sensor)) {
        final r = _rxNucleoRatio.firstMatch(l.etiqueta), c = _rxNucleoReloj.firstMatch(l.etiqueta);
        if (r != null) ratios.add((r.group(1)!, l.offValor));
        if (c != null) relojes.add((c.group(1)!, l.offValor));
      }
      // Placa dedicada: «dGPU [#1]: NVIDIA GeForce RTX 3060: …» (o «GPU [#0]: NVIDIA …» en versiones viejas de HWiNFO).
      final esGpu = l.sensor.startsWith('dGPU [') || RegExp(r'^GPU \[#\d+\]: (NVIDIA|AMD|Radeon)').hasMatch(l.sensor);
      if (esGpu && (sensorGpu == null || sensorGpu == l.sensor)) {
        sensorGpu = l.sensor;
        _gpuNombre ??= l.sensor.substring(l.sensor.indexOf(': ') + 2).split(': ').first.trim();
        for (final MapEntry(:key, :value) in _rxGpu.entries) {
          if (_gpu.containsKey(key) || !value.hasMatch(l.etiqueta)) continue;
          if (key == 'ventilador' && l.unidad != 'RPM') continue;
          _gpu[key] = l.offValor;
        }
      }
      // Discos: se agrupan por modelo; las letras vienen entre corchetes al final del nombre del sensor.
      if (l.sensor.startsWith('S.M.A.R.T.: ') || l.sensor.startsWith('Drive: ')) {
        final mm = _rxNombreDisco.firstMatch(l.sensor);
        if (mm != null) {
          final letras = [for (final x in (mm.group(2) ?? '').split(',')) if (x.trim().isNotEmpty) x.trim()[0].toUpperCase()];
          final d = _discos.putIfAbsent(mm.group(1)!, () => (letras, <String, int>{}));
          for (final MapEntry(:key, :value) in _rxDisco.entries) {
            if (!d.$2.containsKey(key) && value.hasMatch(l.etiqueta)) d.$2[key] = l.offValor;
          }
        }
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
    _rolLista['relojes'] = relojes;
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
    final relojes = {for (final (n, o) in _rolLista['relojes']!) n: hw.valor(o)};
    double? ghz(String n) {
      final mhz = relojes[n] ?? 0, r = ratios[n] ?? 0;
      return mhz > 0 ? mhz / 1000 : (r > 0 ? r / 10 : null);
    }

    double? g(String rol) => _gpu[rol] == null ? null : hw.valor(_gpu[rol]!);
    final discos = <Map<String, Object?>>[];
    for (final MapEntry(key: nombre, value: (letras, campos)) in _discos.entries) {
      double? v(String rol) => campos[rol] == null ? null : hw.valor(campos[rol]!);
      final t = v('temp');
      if (t != null && t > (_maxDiscoT[nombre] ?? 0)) _maxDiscoT[nombre] = t;
      discos.add({
        'nombre': nombre, 'letras': letras, 'temp': t, 'tempMax': _maxDiscoT[nombre], 'vida': v('vida'), 'reserva': v('reserva'),
        'fallo': (v('fallo') ?? 0) >= 1, 'adv': (v('adv') ?? 0) >= 1, 'escritoGB': v('escrito'), 'leidoGB': v('leido'), 'actividad': v('actividad'),
      });
    }
    return {
      'ok': true,
      'cpuTemp': _v('cpuTemp'),
      'potencia': _v('potencia'),
      'pl1': _v('pl1'),
      'gpuTemp': _v('gpuTemp'),
      'pchTemp': _v('pchTemp'),
      'freno': _rolLista['freno']!.any((e) => hw.valor(e.$2) >= 1),
      'nucleos': [for (final (n, t) in temps) [n, t, ghz(n)]],
      'discos': discos,
      'gpu': _gpuNombre == null
          ? null
          : {
              'nombre': _gpuNombre, 'temp': g('temp'), 'caliente': g('caliente'), 'carga': g('carga'), 'potencia': g('potencia'),
              'memUsadaMB': g('memUsada'), 'memLibreMB': g('memLibre'), 'relojMHz': g('reloj'), 'ventiladorRpm': g('ventilador'),
              'freno': (g('freno') ?? 0) >= 1,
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
    final hwDatos = _hw();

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
      'discos': _armarDiscos((hwDatos['discos'] as List?)?.cast<Map<String, Object?>>() ?? const []),
      'hw': hwDatos,
    };
  }

  /// Une las unidades de Windows (espacio libre) con los discos físicos de HWiNFO (salud).
  /// Una unidad que HWiNFO no asocia a ningún disco aparece sola, sin S.M.A.R.T.
  static List<Map<String, Object?>> _armarDiscos(List<Map<String, Object?>> hwDiscos) {
    final espacios = {for (final l in unidadesFijas()) l: espacio('$l:\\')};
    final usadas = <String>{};
    final out = <Map<String, Object?>>[];
    for (final d in hwDiscos) {
      final letras = [for (final l in (d['letras'] as List).cast<String>()) if (espacios.containsKey(l)) l];
      usadas.addAll(letras);
      var libre = 0, total = 0;
      for (final l in letras) {
        libre += espacios[l]!.$1;
        total += espacios[l]!.$2;
      }
      out.add({...d, 'letras': letras, 'libre': libre, 'total': total});
    }
    for (final MapEntry(key: l, value: (libre, total)) in espacios.entries) {
      if (usadas.contains(l) || total == 0) continue;
      out.add({'nombre': 'Unidad $l:', 'letras': [l], 'libre': libre, 'total': total});
    }
    // Primero el disco del sistema, después por letra; los discos sin letra (sin particiones visibles) al final.
    int orden(Map<String, Object?> d) {
      final ls = (d['letras'] as List).cast<String>();
      if (ls.contains('C')) return -1;
      return ls.isEmpty ? 99 : ls.first.codeUnitAt(0);
    }
    out.sort((a, b) => orden(a).compareTo(orden(b)));
    return out;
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
