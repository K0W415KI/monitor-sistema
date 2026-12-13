import 'dart:math' as math;

// Muestra recibida del lector e historial en memoria.
class Nucleo {
  final String nombre;
  final double? temp, ghz, uso;
  const Nucleo(this.nombre, this.temp, this.ghz, this.uso);
}

/// Un disco físico con sus unidades (o una unidad suelta si no se pudo asociar a ningún disco físico).
class Disco {
  final String nombre;
  final List<String> letras;
  final int libre, total;
  final double? temp, tempMax, vida, reserva, escritoGB, leidoGB, actividad;
  final bool fallo, adv;

  /// `nvme`, `sata`, `usb`, `raid`, `otro` o vacío (unidad sin disco físico).
  final String bus;

  /// Latencia media por operación en el último intervalo; null sin rendimiento del disco.
  final double? latenciaMs;
  final int? cola;
  const Disco(this.nombre, this.letras, this.libre, this.total, this.temp, this.tempMax, this.vida, this.reserva, this.escritoGB, this.leidoGB, this.actividad, this.fallo,
      this.adv, {this.bus = '', this.latenciaMs, this.cola});

  double get usoPct => total == 0 ? 0 : (total - libre) / total * 100;
  String get unidades => letras.map((l) => '$l:').join(' ');
}

/// Placa de video (dedicada o integrada).
class Gpu {
  final String nombre;
  final double? temp, caliente, carga, potencia, memUsadaMB, memLibreMB, relojMHz, ventiladorRpm;
  /// Integrada: usa memoria compartida con el sistema.
  final bool integrada;
  const Gpu(this.nombre, this.temp, this.caliente, this.carga, this.potencia, this.memUsadaMB, this.memLibreMB, this.relojMHz, this.ventiladorRpm,
      {this.integrada = false});

  double? get memTotalMB => memUsadaMB == null || memLibreMB == null ? null : memUsadaMB! + memLibreMB!;
}

/// De dónde vienen los grados del procesador.
enum FuenteTemp { pawnio, hwinfo }

/// Presión térmica del procesador (la calcula el lector con `EvaluadorPresion`).
enum Presion { normal, elevada, frenando }

/// Contexto de uso en el tick: si el usuario está frente al equipo y qué app tiene adelante (sólo el nombre de imagen).
class Contexto {
  /// Hubo entrada de teclado o ratón hace menos de 300 s.
  final bool activo;
  final bool pantallaCompleta;
  final String? appPrimerPlano;

  /// Clave de la app en primer plano, aunque no esté entre las de mayor consumo. Sólo en vivo: no se guarda en el
  /// historial, y al reprocesarlo es null.
  final String? claveAdelante;
  const Contexto({this.activo = true, this.pantallaCompleta = false, this.appPrimerPlano, this.claveAdelante});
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

  /// Procesadores lógicos (`nucleosLogicos` del lector; sin el campo, los de [logicos]). El historial crudo lo guarda en
  /// la columna `nucleos`, así que el motor lo usa en vez de `logicos.length` (replay determinista).
  final int nucleosLogicos;
  final int ramUsada, ramTotal, comUsada, comTotal, wsl;
  final List<(String, int, double)> topCpu;
  final List<(String, int, int)> topMem;
  final bool enchufada;
  final int batPct, batSeg;
  final List<Disco> discos;

  /// Hay grados del procesador de HWiNFO (abierto por el usuario, con memoria compartida).
  final bool hwOk;
  final double? cpuTemp, potencia;
  final FuenteTemp? fuenteTemp;
  final List<Nucleo> nucleos;
  final List<Gpu> gpus;
  final double? batDesgaste, batWh, batTasaCarga, batTasaDescarga, batDisenoWh;
  final int? batCiclos;

  /// Sensores nativos (PDH): % Performance Limit, MHz efectivos, fallos duros y blandos por segundo, cola del procesador
  /// y la zona térmica ACPI más caliente.
  final int? limiteFlags;
  final double? limiteRend, mhzEfectivo, hardRate, softRate, cola, zonaTermica;

  /// TjMax del procesador que publica el helper de PawnIO (null: no se conoce; se supone U.tjMaxSupuesto).
  final double? tjMax;

  /// Working set del proceso «Memory Compression».
  final int comprimidaBytes;

  /// Uso del procesador lógico más cargado y cuántos están en 95 % o más.
  final double cpuMaxNucleo;
  final int nucleosSaturados;
  final List<App> apps;

  /// Claves de las apps cuyo último proceso terminó en este tick (del lector, `appsFin`).
  final List<String> appsFin;
  final List<EventoProc> eventos;
  final Contexto ctx;
  final Presion presion;

  Muestra._({
    required this.hora,
    required this.remoto,
    required this.cpu,
    required this.logicos,
    required this.nucleosLogicos,
    required this.ramUsada,
    required this.ramTotal,
    required this.comUsada,
    required this.comTotal,
    required this.wsl,
    required this.topCpu,
    required this.topMem,
    required this.enchufada,
    required this.batPct,
    required this.batSeg,
    required this.discos,
    required this.hwOk,
    required this.cpuTemp,
    required this.fuenteTemp,
    required this.potencia,
    required this.nucleos,
    required this.gpus,
    required this.batDesgaste,
    required this.batWh,
    required this.batTasaCarga,
    required this.batTasaDescarga,
    required this.batDisenoWh,
    required this.batCiclos,
    required this.limiteRend,
    required this.limiteFlags,
    required this.mhzEfectivo,
    required this.hardRate,
    required this.softRate,
    required this.cola,
    required this.zonaTermica,
    this.tjMax,
    required this.comprimidaBytes,
    required this.cpuMaxNucleo,
    required this.nucleosSaturados,
    required this.apps,
    this.appsFin = const [],
    required this.eventos,
    required this.ctx,
    required this.presion,
  });

  /// La misma muestra con otras apps (la vista que guarda el historial, para que el motor dé lo mismo al reprocesar).
  Muestra conApps(List<App> otras, {List<String> fin = const []}) => _con(apps: otras, appsFin: fin);

  /// La misma muestra con otros valores (inyecciones del replay de calibración, tarea 17).
  Muestra con({double? cpu, int? ramUsada, int? comUsada, double? cpuTemp, double? potencia, double? hardRate}) =>
      _con(cpu: cpu, ramUsada: ramUsada, comUsada: comUsada, cpuTemp: cpuTemp, potencia: potencia, hardRate: hardRate);

  Muestra _con(
          {double? cpu,
          int? ramUsada,
          int? comUsada,
          double? cpuTemp,
          double? potencia,
          double? hardRate,
          List<App>? apps,
          List<String>? appsFin}) =>
      Muestra._(
        hora: hora,
        remoto: remoto,
        cpu: cpu ?? this.cpu,
        logicos: logicos,
        nucleosLogicos: nucleosLogicos,
        ramUsada: ramUsada ?? this.ramUsada,
        ramTotal: ramTotal,
        comUsada: comUsada ?? this.comUsada,
        comTotal: comTotal,
        wsl: wsl,
        topCpu: topCpu,
        topMem: topMem,
        enchufada: enchufada,
        batPct: batPct,
        batSeg: batSeg,
        discos: discos,
        hwOk: hwOk,
        cpuTemp: cpuTemp ?? this.cpuTemp,
        fuenteTemp: fuenteTemp,
        potencia: potencia ?? this.potencia,
        nucleos: nucleos,
        gpus: gpus,
        batDesgaste: batDesgaste,
        batWh: batWh,
        batTasaCarga: batTasaCarga,
        batTasaDescarga: batTasaDescarga,
        batDisenoWh: batDisenoWh,
        batCiclos: batCiclos,
        limiteRend: limiteRend,
        limiteFlags: limiteFlags,
        mhzEfectivo: mhzEfectivo,
        hardRate: hardRate ?? this.hardRate,
        softRate: softRate,
        cola: cola,
        zonaTermica: zonaTermica,
        tjMax: tjMax,
        comprimidaBytes: comprimidaBytes,
        cpuMaxNucleo: cpuMaxNucleo,
        nucleosSaturados: nucleosSaturados,
        apps: apps ?? this.apps,
        appsFin: appsFin ?? this.appsFin,
        eventos: eventos,
        ctx: ctx,
        presion: presion,
      );

  double get ramPct => ramTotal == 0 ? 0 : ramUsada / ramTotal * 100;
  bool get tieneBateria => batPct != 255;
  double? get ghz {
    final g = nucleos.map((n) => n.ghz).whereType<double>();
    if (g.isNotEmpty) return g.reduce((a, b) => a > b ? a : b);
    return mhzEfectivo == null ? null : mhzEfectivo! / 1000;
  }

  /// No hay ninguna señal térmica (límite, banderas de límite, zona ni grados) y la presión es normal.
  bool get sinSenalTermica => limiteRend == null && limiteFlags == null && zonaTermica == null && cpuTemp == null && presion == Presion.normal;

  /// El procesador está limitando su rendimiento (por calor o por potencia).
  bool get freno => presion == Presion.frenando;

  /// La primera placa dedicada o, si no hay, la primera.
  Gpu? get gpu {
    for (final g in gpus) {
      if (!g.integrada) return g;
    }
    return gpus.firstOrNull;
  }

  factory Muestra.desde(Map<String, Object?> m) {
    double? d(Object? x) => x is num ? x.toDouble() : null;
    Map<String, Object?> mapa(Object? x) => x is Map ? x.cast<String, Object?>() : const {};
    final ram = (m['ram'] as List).cast<int>(), com = (m['com'] as List).cast<int>();
    final ene = m['energia'] as List;
    final logicos = (m['logicos'] as List).cast<double>();
    final hw = mapa(m['hw']);
    final sen = mapa(m['sen']);
    final bt = mapa(sen['bat']);
    final ctx = mapa(m['ctx']);
    final ok = hw['ok'] == true;
    final discos = [
      for (final x in (m['discos'] as List).cast<Map>())
        Disco(x['nombre'] as String, (x['letras'] as List).cast<String>(), x['libre'] as int, x['total'] as int, d(x['temp']), d(x['tempMax']), d(x['vida']), d(x['reserva']),
            d(x['escritoGB']), d(x['leidoGB']), d(x['actividad']), x['fallo'] == true, x['adv'] == true,
            bus: x['bus'] as String? ?? '', latenciaMs: d(x['latenciaMs']), cola: x['cola'] as int?),
    ];
    final gpus = [
      for (final x in (m['gpus'] as List? ?? const []).cast<Map>())
        _gpu(x.cast<String, Object?>()),
    ];
    final cpuTemp = ok ? d(hw['cpuTemp']) : null;

    // Núcleos: temperatura (y frecuencia, si viene) de HWiNFO o PawnIO; uso de los procesadores lógicos.
    // PawnIO trae los lógicos de cada núcleo (4.º elemento, de GetLogicalProcessorInformationEx): el uso es su promedio.
    // HWiNFO no: los P-cores tienen 2 hilos (Hyper-Threading) y van primero; los E-cores, 1 hilo cada uno.
    // Una CPU no híbrida («Core 0», «Core 1»…) se trata como si fueran todos P-cores.
    final nucleos = <Nucleo>[];
    final lista = ok ? (hw['nucleos'] as List? ?? const []).cast<List>() : const <List>[];
    if (lista.isNotEmpty) {
      final nP = lista.where((x) => !(x[0] as String).startsWith('E')).length;
      final hilosP = logicos.length - (lista.length - nP) == nP * 2 ? 2 : 1;
      var e = 0, p = 0;
      for (final x in lista) {
        final nombre = x[0] as String;
        double? uso;
        if (x.length > 3 && x[3] is List) {
          final propios = [for (final i in (x[3] as List).whereType<int>()) if (i >= 0 && i < logicos.length) logicos[i]];
          if (propios.isNotEmpty) uso = propios.reduce((a, b) => a + b) / propios.length;
        } else if (!nombre.startsWith('E')) {
          final i = p * hilosP;
          if (i + hilosP <= logicos.length) uso = logicos.sublist(i, i + hilosP).reduce((a, b) => a + b) / hilosP;
          p++;
        } else {
          final i = nP * hilosP + e;
          if (i < logicos.length) uso = logicos[i];
          e++;
        }
        final ghz = x.length > 2 ? d(x[2]) : null;
        nucleos.add(Nucleo(nombre.startsWith('Core ') ? 'Núcleo ${nombre.substring(5)}' : nombre.replaceAll('-core ', ''), x.length > 1 ? d(x[1]) : null,
            ghz != null && ghz > 0 ? ghz : null, uso));
      }
    } else {
      for (var i = 0; i < logicos.length; i++) {
        nucleos.add(Nucleo('CPU $i', null, null, logicos[i]));
      }
    }

    var maxNucleo = 0.0, saturados = 0;
    for (final v in logicos) {
      if (v > maxNucleo) maxNucleo = v;
      if (v >= 95) saturados++;
    }

    return Muestra._(
      hora: DateTime.fromMillisecondsSinceEpoch(m['t'] as int),
      remoto: m['remoto'] == true,
      cpu: (m['cpu'] as num).toDouble(),
      logicos: logicos,
      nucleosLogicos: (m['nucleosLogicos'] as num?)?.toInt() ?? logicos.length,
      ramUsada: ram[0],
      ramTotal: ram[1],
      comUsada: com[0],
      comTotal: com[1],
      wsl: m['wsl'] as int,
      topCpu: [for (final x in (m['topCpu'] as List).cast<List>()) (x[0] as String, x[1] as int, (x[2] as num).toDouble())],
      topMem: [for (final x in (m['topMem'] as List).cast<List>()) (x[0] as String, x[1] as int, x[2] as int)],
      enchufada: ene[0] as bool,
      batPct: ene[1] as int,
      batSeg: ene[2] as int,
      discos: discos,
      hwOk: ok,
      cpuTemp: cpuTemp,
      fuenteTemp: cpuTemp == null ? null : FuenteTemp.values.asNameMap()[hw['fuente']] ?? FuenteTemp.hwinfo,
      potencia: d(sen['potencia']),
      nucleos: nucleos,
      gpus: gpus,
      batDesgaste: d(bt['desgaste']),
      batWh: d(bt['wh']),
      batTasaCarga: d(bt['tasaCarga']),
      batTasaDescarga: d(bt['tasaDescarga']),
      batDisenoWh: d(bt['disenoWh']),
      batCiclos: bt['ciclos'] as int?,
      limiteRend: d(sen['limiteRend']),
      limiteFlags: (sen['limiteFlags'] as num?)?.toInt(),
      mhzEfectivo: d(sen['mhzEfectivo']),
      hardRate: d(sen['hardRate']),
      softRate: d(sen['softRate']),
      cola: d(sen['cola']),
      zonaTermica: d(sen['zonaTermica']),
      tjMax: d(sen['tjMax']),
      comprimidaBytes: mapa(m['memx'])['comprimida'] as int? ?? 0,
      cpuMaxNucleo: maxNucleo,
      nucleosSaturados: saturados,
      apps: [for (final x in (m['apps'] as List? ?? const []).cast<List>()) App.fromList(x)],
      appsFin: [for (final x in (m['appsFin'] as List? ?? const [])) if (x is String) x],
      eventos: [for (final x in (m['eventos'] as List? ?? const []).cast<List>()) EventoProc.fromList(x)],
      ctx: Contexto(
          activo: ctx['activo'] != false,
          pantallaCompleta: ctx['pantallaCompleta'] == true,
          appPrimerPlano: ctx['app'] as String?,
          claveAdelante: ctx['clave'] as String?),
      presion: Presion.values.asNameMap()[sen['presion']] ?? Presion.normal,
    );
  }

  static Gpu _gpu(Map<String, Object?> g) {
    double? d(Object? x) => x is num ? x.toDouble() : null;
    final usada = d(g['memUsadaMB']), total = d(g['memTotalMB']);
    final libre = d(g['memLibreMB']) ?? (usada != null && total != null ? (total - usada).clamp(0, double.infinity).toDouble() : null);
    return Gpu(g['nombre'] as String, d(g['temp']), d(g['caliente']), d(g['carga']), d(g['potencia']), usada, libre, d(g['relojMHz']), d(g['ventiladorRpm']),
        integrada: g['integrada'] == true);
  }
}

/// Serie con capacidad fija (1 h a 2 s). La versión cambia con cada dato nuevo.
class Serie {
  static const cap = 1801;
  final _d = <double>[];
  int version = 0;

  bool get vacia => _d.isEmpty;

  /// Puntos guardados (como mucho [cap]).
  int get largo => _d.length;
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

  /// Olvida todos los puntos («Borrar historial»); la versión sube, así las cachés de los gráficos se rehacen.
  void vaciar() {
    _d.clear();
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
  final cpu = Serie(), temp = Serie(), ram = Serie(), pot = Serie(), gpu = Serie(), gpuTemp = Serie();
  double maxTemp = 0;

  void agregar(Muestra m) {
    cpu.agregar(m.cpu);
    ram.agregar(m.ramPct);
    temp.agregar(m.cpuTemp);
    pot.agregar(m.potencia);
    gpu.agregar(m.gpu?.carga);
    gpuTemp.agregar(m.gpu?.temp);
    if (m.cpuTemp != null && m.cpuTemp! > maxTemp) maxTemp = m.cpuTemp!;
  }

  /// Vacía la última hora en memoria («Borrar historial»).
  void vaciar() {
    for (final s in [cpu, temp, ram, pot, gpu, gpuTemp]) {
      s.vaciar();
    }
    maxTemp = 0;
  }
}
