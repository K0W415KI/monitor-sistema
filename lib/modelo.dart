import 'dart:math' as math;

// Muestra recibida del lector e historial en memoria.
class Nucleo {
  final String nombre;
  final double? temp, ghz, uso;
  const Nucleo(this.nombre, this.temp, this.ghz, this.uso);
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
  final int discoLibre, discoTotal;
  final bool hwOk;
  final double? cpuTemp, potencia, pl1, gpuTemp, pchTemp;
  final bool freno;
  final List<Nucleo> nucleos;
  final double? discoTemp, discoTempMax, discoVida, discoReserva, discoEscritoGB, discoLeidoGB;
  final bool discoFallo, discoAdv;
  final double? batDesgaste, batWh, batTasaCarga, batTasaDescarga;

  Muestra._(this.hora, this.remoto, this.cpu, this.logicos, this.ramUsada, this.ramTotal, this.comUsada, this.comTotal, this.wsl, this.topCpu, this.topMem, this.enchufada, this.batPct,
      this.batSeg, this.discoLibre, this.discoTotal, this.hwOk, this.cpuTemp, this.potencia, this.pl1, this.gpuTemp, this.pchTemp, this.freno, this.nucleos, this.discoTemp,
      this.discoTempMax, this.discoVida, this.discoReserva, this.discoEscritoGB, this.discoLeidoGB, this.discoFallo, this.discoAdv, this.batDesgaste, this.batWh, this.batTasaCarga,
      this.batTasaDescarga);

  double get ramPct => ramTotal == 0 ? 0 : ramUsada / ramTotal * 100;
  double get discoUsoPct => discoTotal == 0 ? 0 : (discoTotal - discoLibre) / discoTotal * 100;
  double? get ghz => nucleos.isEmpty ? null : nucleos.map((n) => n.ghz ?? 0).reduce((a, b) => a > b ? a : b);
  bool get potenciaRecortada => pl1 != null && pl1! > 0 && pl1! < 15;

  factory Muestra.desde(Map<String, Object?> m) {
    double? d(Object? x) => x is num ? x.toDouble() : null;
    final ram = (m['ram'] as List).cast<int>(), com = (m['com'] as List).cast<int>();
    final ene = m['energia'] as List, disco = (m['discoC'] as List).cast<int>();
    final logicos = (m['logicos'] as List).cast<double>();
    final hw = (m['hw'] as Map).cast<String, Object?>();
    final ok = hw['ok'] == true;
    final dk = ok ? (hw['disco'] as Map).cast<String, Object?>() : const <String, Object?>{};
    final bt = ok ? (hw['bateria'] as Map).cast<String, Object?>() : const <String, Object?>{};

    // Núcleos: temperatura y frecuencia de HWiNFO; uso de los procesadores lógicos.
    // Los P-cores tienen 2 hilos (Hyper-Threading) y van primero; los E-cores, 1 hilo cada uno.
    final nucleos = <Nucleo>[];
    if (ok) {
      final lista = (hw['nucleos'] as List).cast<List>();
      final nP = lista.where((x) => (x[0] as String).startsWith('P')).length;
      final hilosP = logicos.length - (lista.length - nP) == nP * 2 ? 2 : 1;
      var e = 0, p = 0;
      for (final x in lista) {
        final nombre = x[0] as String;
        double? uso;
        if (nombre.startsWith('P')) {
          final i = p * hilosP;
          if (i + hilosP <= logicos.length) uso = logicos.sublist(i, i + hilosP).reduce((a, b) => a + b) / hilosP;
          p++;
        } else {
          final i = nP * hilosP + e;
          if (i < logicos.length) uso = logicos[i];
          e++;
        }
        final ratio = d(x[2]) ?? 0;
        nucleos.add(Nucleo(nombre.replaceAll('-core ', ''), d(x[1]), ratio > 0 ? ratio / 10 : null, uso));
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
      disco[0], disco[1],
      ok, d(hw['cpuTemp']), d(hw['potencia']), d(hw['pl1']), d(hw['gpuTemp']), d(hw['pchTemp']), hw['freno'] == true, nucleos,
      d(dk['temp']), d(dk['tempMax']), d(dk['vida']), d(dk['reserva']), d(dk['escritoGB']), d(dk['leidoGB']), dk['fallo'] == true, dk['adv'] == true,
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
  final cpu = Serie(), temp = Serie(), ram = Serie(), pot = Serie();
  double maxTemp = 0;

  void agregar(Muestra m) {
    cpu.agregar(m.cpu);
    ram.agregar(m.ramPct);
    temp.agregar(m.cpuTemp);
    pot.agregar(m.potencia);
    if (m.cpuTemp != null && m.cpuTemp! > maxTemp) maxTemp = m.cpuTemp!;
  }
}
