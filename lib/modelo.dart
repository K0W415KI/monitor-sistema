import 'dart:math' as math;

// Muestra recibida del lector e historial en memoria.
class Nucleo {
  final String nombre;
  final double? temp, ghz, uso;
  const Nucleo(this.nombre, this.temp, this.ghz, this.uso);
}

/// Un disco físico con sus unidades (o una unidad suelta si HWiNFO no la asocia a ningún disco).
class Disco {
  final String nombre;
  final List<String> letras;
  final int libre, total;
  final double? temp, tempMax, vida, reserva, escritoGB, leidoGB, actividad;
  final bool fallo, adv;
  const Disco(this.nombre, this.letras, this.libre, this.total, this.temp, this.tempMax, this.vida, this.reserva, this.escritoGB, this.leidoGB, this.actividad, this.fallo,
      this.adv);

  double get usoPct => total == 0 ? 0 : (total - libre) / total * 100;
  String get unidades => letras.map((l) => '$l:').join(' ');
}

/// Placa de video dedicada.
class Gpu {
  final String nombre;
  final double? temp, caliente, carga, potencia, memUsadaMB, memLibreMB, relojMHz, ventiladorRpm;
  final bool freno;
  const Gpu(this.nombre, this.temp, this.caliente, this.carga, this.potencia, this.memUsadaMB, this.memLibreMB, this.relojMHz, this.ventiladorRpm, this.freno);

  double? get memTotalMB => memUsadaMB == null || memLibreMB == null ? null : memUsadaMB! + memLibreMB!;
}

/// Una aplicación (procesos agrupados por imagen + ruta) en un tick.
class App {
  final String clave, nombre;
  final String? padre;
  final int procesos, privBytes, wsPrivBytes;
  final double cpuPct, fallosDurosSeg, fallosBlandosSeg, ioBytesSeg, cpuSeg;
  final bool primerPlano;
  const App({
    required this.clave,
    required this.nombre,
    this.padre,
    required this.procesos,
    required this.privBytes,
    required this.wsPrivBytes,
    required this.cpuPct,
    required this.fallosDurosSeg,
    required this.fallosBlandosSeg,
    required this.ioBytesSeg,
    required this.cpuSeg,
    required this.primerPlano,
  });

  List<Object?> toList() => [clave, nombre, padre, procesos, privBytes, wsPrivBytes, cpuPct, fallosDurosSeg, fallosBlandosSeg, ioBytesSeg, cpuSeg, primerPlano];

  factory App.fromList(List x) => App(
        clave: x[0] as String,
        nombre: x[1] as String,
        padre: x[2] as String?,
        procesos: x[3] as int,
        privBytes: x[4] as int,
        wsPrivBytes: x[5] as int,
        cpuPct: (x[6] as num).toDouble(),
        fallosDurosSeg: (x[7] as num).toDouble(),
        fallosBlandosSeg: (x[8] as num).toDouble(),
        ioBytesSeg: (x[9] as num).toDouble(),
        cpuSeg: (x[10] as num).toDouble(),
        primerPlano: x[11] == true,
      );
}

/// Un proceso de vida corta (menos de U.vidaCorta) que ya terminó.
class EventoProc {
  final String app;
  final DateTime inicio, fin;
  final double cpuSeg;
  final int picoPrivBytes;
  const EventoProc(this.app, this.inicio, this.fin, this.cpuSeg, this.picoPrivBytes);

  List<Object?> toList() => [app, inicio.millisecondsSinceEpoch, fin.millisecondsSinceEpoch, cpuSeg, picoPrivBytes];

  factory EventoProc.fromList(List x) => EventoProc(x[0] as String, DateTime.fromMillisecondsSinceEpoch(x[1] as int), DateTime.fromMillisecondsSinceEpoch(x[2] as int),
      (x[3] as num).toDouble(), x[4] as int);
}

class Muestra {
  final DateTime hora;
  final bool remoto;
  final double cpu;
  final List<double> logicos;
  final int ramUsada, ramTotal, comUsada, comTotal, wsl;
  final List<(String, int, double)> topCpu;
  final List<(String, int, int)> topMem;
  final bool enchufada;
  final int batPct, batSeg;
  final List<Disco> discos;
  final bool hwOk;
  final double? cpuTemp, potencia, pl1, gpuTemp, pchTemp;
  final bool freno;
  final List<Nucleo> nucleos;
  final Gpu? gpu;
  final double? batDesgaste, batWh, batTasaCarga, batTasaDescarga;

  Muestra._(this.hora, this.remoto, this.cpu, this.logicos, this.ramUsada, this.ramTotal, this.comUsada, this.comTotal, this.wsl, this.topCpu, this.topMem, this.enchufada, this.batPct,
      this.batSeg, this.discos, this.hwOk, this.cpuTemp, this.potencia, this.pl1, this.gpuTemp, this.pchTemp, this.freno, this.nucleos, this.gpu, this.batDesgaste, this.batWh,
      this.batTasaCarga, this.batTasaDescarga);

  double get ramPct => ramTotal == 0 ? 0 : ramUsada / ramTotal * 100;
  bool get tieneBateria => batPct != 255;
  double? get ghz => nucleos.isEmpty ? null : nucleos.map((n) => n.ghz ?? 0).reduce((a, b) => a > b ? a : b);
  bool get potenciaRecortada => pl1 != null && pl1! > 0 && pl1! < 15;

  factory Muestra.desde(Map<String, Object?> m) {
    double? d(Object? x) => x is num ? x.toDouble() : null;
    final ram = (m['ram'] as List).cast<int>(), com = (m['com'] as List).cast<int>();
    final ene = m['energia'] as List;
    final logicos = (m['logicos'] as List).cast<double>();
    final hw = (m['hw'] as Map).cast<String, Object?>();
    final ok = hw['ok'] == true;
    final discos = [
      for (final x in (m['discos'] as List).cast<Map>())
        Disco(x['nombre'] as String, (x['letras'] as List).cast<String>(), x['libre'] as int, x['total'] as int, d(x['temp']), d(x['tempMax']), d(x['vida']), d(x['reserva']),
            d(x['escritoGB']), d(x['leidoGB']), d(x['actividad']), x['fallo'] == true, x['adv'] == true),
    ];
    final g = ok && hw['gpu'] is Map ? (hw['gpu'] as Map).cast<String, Object?>() : null;
    final gpu = g == null
        ? null
        : Gpu(g['nombre'] as String, d(g['temp']), d(g['caliente']), d(g['carga']), d(g['potencia']), d(g['memUsadaMB']), d(g['memLibreMB']), d(g['relojMHz']),
            d(g['ventiladorRpm']), g['freno'] == true);
    // Algunos equipos de escritorio informan un PL1 absurdo (miles de W): es «sin límite», no un dato.
    final pl1 = d(hw['pl1']);
    final bt = ok ? (hw['bateria'] as Map).cast<String, Object?>() : const <String, Object?>{};

    // Núcleos: temperatura y frecuencia de HWiNFO; uso de los procesadores lógicos.
    // Los P-cores tienen 2 hilos (Hyper-Threading) y van primero; los E-cores, 1 hilo cada uno.
    // Una CPU no híbrida («Core 0», «Core 1»…) se trata como si fueran todos P-cores.
    final nucleos = <Nucleo>[];
    final lista = ok ? (hw['nucleos'] as List).cast<List>() : const <List>[];
    if (lista.isNotEmpty) {
      final nP = lista.where((x) => !(x[0] as String).startsWith('E')).length;
      final hilosP = logicos.length - (lista.length - nP) == nP * 2 ? 2 : 1;
      var e = 0, p = 0;
      for (final x in lista) {
        final nombre = x[0] as String;
        double? uso;
        if (!nombre.startsWith('E')) {
          final i = p * hilosP;
          if (i + hilosP <= logicos.length) uso = logicos.sublist(i, i + hilosP).reduce((a, b) => a + b) / hilosP;
          p++;
        } else {
          final i = nP * hilosP + e;
          if (i < logicos.length) uso = logicos[i];
          e++;
        }
        final ghz = d(x[2]);
        nucleos.add(Nucleo(nombre.startsWith('Core ') ? 'Núcleo ${nombre.substring(5)}' : nombre.replaceAll('-core ', ''), d(x[1]), ghz != null && ghz > 0 ? ghz : null, uso));
      }
    } else {
      for (var i = 0; i < logicos.length; i++) {
        nucleos.add(Nucleo('CPU $i', null, null, logicos[i]));
      }
    }

    return Muestra._(
      DateTime.fromMillisecondsSinceEpoch(m['t'] as int),
      m['remoto'] == true,
      (m['cpu'] as num).toDouble(),
      logicos,
      ram[0], ram[1], com[0], com[1], m['wsl'] as int,
      [for (final x in (m['topCpu'] as List).cast<List>()) (x[0] as String, x[1] as int, (x[2] as num).toDouble())],
      [for (final x in (m['topMem'] as List).cast<List>()) (x[0] as String, x[1] as int, x[2] as int)],
      ene[0] as bool, ene[1] as int, ene[2] as int,
      discos,
      ok, d(hw['cpuTemp']), d(hw['potencia']), pl1 != null && pl1 < 1000 ? pl1 : null, d(hw['gpuTemp']), d(hw['pchTemp']), hw['freno'] == true, nucleos, gpu,
      d(bt['desgaste']), d(bt['wh']), d(bt['tasaCarga']), d(bt['tasaDescarga']),
    );
  }
}

/// Serie con capacidad fija (1 h a 2 s). La versión cambia con cada dato nuevo.
class Serie {
  static const cap = 1801;
  final _d = <double>[];
  int version = 0;

  bool get vacia => _d.isEmpty;
  double get ultimo => _d.isEmpty ? double.nan : _d.last;

  void agregar(double? v) {
    if (v == null || v.isNaN) {
      if (_d.isEmpty) return;
      v = _d.last; // HWiNFO momentáneamente ausente: mantener el último valor
    }
    _d.add(v);
    if (_d.length > cap) _d.removeAt(0);
    version++;
  }

  /// Ventana de [n] intervalos: hasta n+1 puntos (el último entra deslizándose) y cuántos entran a lo ancho.
  /// Para ventanas largas se promedia en [maxPuntos] cubos, alineados al final.
  (List<double>, int) ventana(int n, {int maxPuntos = 120}) {
    if (_d.isEmpty) return (const [], n + 1);
    final desde = _d.length > n + 1 ? _d.length - n - 1 : 0;
    final v = _d.sublist(desde);
    if (n + 1 <= maxPuntos + 1) return (v, n + 1);
    final paso = (n + 1) / maxPuntos, l = v.length;
    final nb = math.min(maxPuntos, (l / paso).ceil());
    final out = <double>[];
    for (var j = 0; j < nb; j++) {
      final a = math.max(0, (l - (nb - j) * paso).round()), b = math.max(a + 1, (l - (nb - 1 - j) * paso).round());
      var suma = 0.0;
      for (var i = a; i < b && i < l; i++) {
        suma += v[i];
      }
      out.add(suma / (math.min(b, l) - a));
    }
    return (out, maxPuntos);
  }

  double maximo(int n) {
    if (_d.isEmpty) return double.nan;
    final desde = _d.length > n + 1 ? _d.length - n - 1 : 0;
    var m = _d[desde];
    for (var i = desde; i < _d.length; i++) {
      if (_d[i] > m) m = _d[i];
    }
    return m;
  }
}

class Historial {
  final cpu = Serie(), temp = Serie(), ram = Serie(), pot = Serie(), gpu = Serie();
  double maxTemp = 0;

  void agregar(Muestra m) {
    cpu.agregar(m.cpu);
    ram.agregar(m.ramPct);
    temp.agregar(m.cpuTemp);
    pot.agregar(m.potencia);
    gpu.agregar(m.gpu?.carga);
    if (m.cpuTemp != null && m.cpuTemp! > maxTemp) maxTemp = m.cpuTemp!;
  }
}
