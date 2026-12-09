// Historial persistente (investigación 10 §2–3): el lector agrega una muestra por tick; cada U.bloqueTicks se escribe un
// bloque crudo y las cubetas de 1 min y de 1 h que cerraron. Archivos `crudo/AAAA-MM-DD.seg`, `minuto/AAAA-MM-DD.seg` y
// `hora/AAAA-MM.seg` bajo la carpeta de datos; la retención borra archivos enteros.
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../inteligencia/umbrales.dart';
import 'codec.dart';
import 'rollups.dart';
import 'segmentos.dart';

/// `MONITOR_DATOS` o `%LOCALAPPDATA%\MonitorDelSistema\historial`.
Directory carpetaDatos(Map<String, String> env) {
  final propia = env['MONITOR_DATOS'];
  if (propia != null && propia.isNotEmpty) return Directory(propia);
  final local = env['LOCALAPPDATA'] ?? '${env['USERPROFILE'] ?? Directory.systemTemp.path}\\AppData\\Local';
  return Directory('$local\\MonitorDelSistema\\historial');
}

enum Periodo { hora1, horas24, dias7, dias30 }

class PuntoHistorico {
  const PuntoHistorico(this.t, this.min, this.max, this.media);

  final DateTime t;

  /// null = hueco (sin datos entre el punto anterior y el siguiente).
  final double? min, max, media;

  bool get hueco => media == null;
}

const _mb = 1024 * 1024, _gb = 1024 * 1024 * 1024;

double? _d(Object? x) => x is num && x.isFinite ? x.toDouble() : null;
Map<String, Object?> _mapa(Object? x) => x is Map ? x.cast<String, Object?>() : const {};
List<Object?> _lista(Object? x) => x is List ? x.cast<Object?>() : const [];
double? _pct(Object? par) {
  final l = _lista(par);
  if (l.length < 2) return null;
  final a = _d(l[0]), b = _d(l[1]);
  return a == null || b == null || b <= 0 ? null : a / b * 100;
}

double? _bool(Object? x) => x is bool ? (x ? 1 : 0) : null;

/// Columnas crudas de una muestra del lector, con su cuantización, y el valor de cada una (null = sin dato).
List<(Columna, double?)> medidasDe(Map<String, Object?> m) {
  final out = <(Columna, double?)>[];
  void c(String nombre, double escala, double? v) => out.add((Columna(nombre, escala), v));
  final sen = _mapa(m['sen']), hw = _mapa(m['hw']), bat = _mapa(sen['bat']), ctx = _mapa(m['ctx']);
  final ram = _lista(m['ram']);
  final logicos = [for (final x in _lista(m['logicos'])) ?_d(x)];
  var maxNucleo = 0.0, saturados = 0;
  for (final v in logicos) {
    if (v > maxNucleo) maxNucleo = v;
    if (v >= 95) saturados++;
  }
  final gpus = [for (final g in _lista(m['gpus'])) _mapa(g)];
  final gpu = gpus.where((g) => g['integrada'] != true).firstOrNull ?? gpus.firstOrNull ?? const {};
  final energia = _lista(m['energia']);
  final batPct = energia.length > 1 ? _d(energia[1]) : null;
  final carga = _d(bat['tasaCarga']), descarga = _d(bat['tasaDescarga']);
  final diseno = _d(bat['disenoWh']), desgaste = _d(bat['desgaste']);
  final presion = sen['presion'];

  c('cpu', 0.1, _d(m['cpu']));
  c('ram', 0.1, _pct(m['ram']));
  c('commit', 0.1, _pct(m['com']));
  c('avail', 0.1, ram.length > 1 && _d(ram[0]) != null && (_d(ram[1]) ?? 0) > 0 ? (_d(ram[1])! - _d(ram[0])!) / _d(ram[1])! * 100 : null);
  c('hard', 1, _d(sen['hardRate']));
  c('soft', 1, _d(sen['softRate']));
  final comp = _d(_mapa(m['memx'])['comprimida']);
  c('comprimidaMB', 1, comp == null ? null : comp / _mb);
  c('cola', 1, _d(sen['cola']));
  c('cpuMaxNucleo', 1, logicos.isEmpty ? null : maxNucleo);
  c('nucleosSat', 1, logicos.isEmpty ? null : saturados.toDouble());
  c('temp', 0.1, hw['ok'] == true ? _d(hw['cpuTemp']) : null);
  c('potencia', 0.1, _d(sen['potencia']));
  c('limite', 1, _d(sen['limiteRend']));
  c('mhz', 10, _d(sen['mhzEfectivo']));
  c('presion', 1, presion is String ? switch (presion) { 'normal' => 0, 'elevada' => 1, 'frenando' => 2, _ => null } : null);
  c('zona', 0.1, _d(sen['zonaTermica']));
  c('gpu', 0.1, _d(gpu['carga']));
  c('gpuTemp', 0.1, _d(gpu['temp']));
  c('bat', 1, batPct == null || batPct >= 255 ? null : batPct);
  c('batW', 0.1, carga == null && descarga == null ? null : (carga ?? 0) - (descarga ?? 0));
  c('batLlenaWh', 0.1, diseno == null || desgaste == null ? null : diseno * (1 - desgaste / 100));
  c('enchufada', 1, energia.isEmpty ? null : _bool(energia[0]));
  c('activo', 1, _bool(ctx['activo']));
  c('pantallaCompleta', 1, _bool(ctx['pantallaCompleta']));
  for (final x in _lista(m['discos'])) {
    final d = _mapa(x);
    final letras = [for (final l in _lista(d['letras'])) if (l is String) l];
    final libre = _d(d['libre']), total = _d(d['total']);
    if (letras.isNotEmpty && libre != null && total != null && total > 0) c('usado:${letras.join()}', 0.01, (total - libre) / _gb);
    final n = d['numero'];
    if (n is! int) continue;
    final vida = _d(d['vida']), escrito = _d(d['escritoGB']);
    c('actividad:$n', 0.1, _d(d['actividad']));
    c('latencia:$n', 0.01, _d(d['latenciaMs']));
    c('discoTemp:$n', 0.1, _d(d['temp']));
    c('usadoPct:$n', 1, vida == null ? null : 100 - vida);
    c('escritoTB:$n', 0.001, escrito == null ? null : escrito / 1000);
  }
  return out;
}

/// Columnas crudas de una muestra del lector (ver [medidasDe]).
List<Columna> columnasDe(Map<String, Object?> muestra) => [for (final (c, _) in medidasDe(muestra)) c];

String _dia(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
String _mes(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}';

/// Fecha al principio del nombre de un archivo (`AAAA-MM-DD…` o `AAAA-MM…`); null si no la tiene.
DateTime? _fechaDe(String nombre, {required bool mensual}) {
  final m = (mensual ? RegExp(r'^(\d{4})-(\d{2})') : RegExp(r'^(\d{4})-(\d{2})-(\d{2})')).firstMatch(nombre);
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), mensual ? 1 : int.parse(m[3]!));
}

void _cadena(BytesBuilder o, String s) {
  final b = utf8.encode(s);
  escribirVarint(o, b.length);
  o.add(b);
}

Uint8List _f64(double v) => (ByteData(8)..setFloat64(0, v, Endian.little)).buffer.asUint8List();

/// Exponente decimal de [escala] si es una potencia de diez exacta (0,1 → -1, 10 → 1); si no, null.
int? _exponente(double? escala) {
  if (escala == null || !(escala > 0)) return null;
  final e = (math.log(escala) / math.ln10).round();
  return (math.pow(10, e) - escala).abs() <= escala * 1e-9 ? e : null;
}

int? _q(double v, double escala) {
  final d = v / escala;
  return d.isFinite && d.abs() <= 9e15 ? d.round() : null;
}

/// Payload de un registro de rollup (zlib): paso en s, inicio, y por columna nombre + cubeta. Con la escala de la
/// columna (potencia de diez) los valores van cuantizados como enteros (suma y suma de cuadrados también); si no hay
/// escala o algún valor no entra, van como float64.
Uint8List codificarRollup(DateTime inicio, Duration paso, Map<String, Cubeta> cubetas,
    {Map<String, double> escalas = const {}}) {
  final o = BytesBuilder();
  escribirVarint(o, paso.inSeconds);
  escribirVarint(o, zigzag(inicio.millisecondsSinceEpoch));
  final cs = [for (final e in cubetas.entries) if (e.value.n > 0) e];
  escribirVarint(o, cs.length);
  for (final MapEntry(key: nombre, value: c) in cs) {
    _cadena(o, nombre);
    final inc = c.incompleta ? 2 : 0;
    final e = _exponente(escalas[nombre]);
    if (e != null) {
      final esc = math.pow(10, e).toDouble();
      final mn = _q(c.min, esc), mx = _q(c.max, esc), ul = _q(c.ultimo, esc), su = _q(c.suma, esc),
          sc = _q(c.sumaCuad, esc * esc);
      if (mn != null && mx != null && ul != null && su != null && sc != null) {
        o.addByte(inc);
        escribirVarint(o, zigzag(e));
        escribirVarint(o, c.n);
        for (final v in [mn, mx - mn, ul - mn, su, sc]) {
          escribirVarint(o, zigzag(v));
        }
        continue;
      }
    }
    o.addByte(inc | 1);
    escribirVarint(o, c.n);
    for (final v in [c.suma, c.sumaCuad, c.min, c.max, c.ultimo]) {
      o.add(_f64(v));
    }
  }
  return Uint8List.fromList(ZLibCodec(level: 6).encode(o.toBytes()));
}

(DateTime, Duration, Map<String, Cubeta>) decodificarRollup(Uint8List z) {
  final d = Uint8List.fromList(ZLibCodec().decode(z));
  var p = 0;
  int rv() {
    final (v, np) = leerVarint(d, p);
    p = np;
    return v;
  }

  double f() {
    if (p + 8 > d.length) throw const FormatException('rollup truncado');
    final v = ByteData.sublistView(d, p, p + 8).getFloat64(0, Endian.little);
    p += 8;
    return v;
  }

  final paso = Duration(seconds: rv());
  final inicio = DateTime.fromMillisecondsSinceEpoch(deszigzag(rv()));
  final nc = rv();
  final out = <String, Cubeta>{};
  for (var i = 0; i < nc; i++) {
    final len = rv();
    if (p + len >= d.length) throw const FormatException('rollup truncado');
    final nombre = utf8.decode(d.sublist(p, p + len));
    p += len;
    final modo = d[p++];
    final Cubeta c;
    if (modo & 1 == 0) {
      final esc = math.pow(10, deszigzag(rv())).toDouble();
      final n = rv();
      final mn = deszigzag(rv()), dmx = deszigzag(rv()), dul = deszigzag(rv()), su = deszigzag(rv()), sc = deszigzag(rv());
      c = Cubeta.de(n, su * esc, sc * esc * esc, mn * esc, (mn + dmx) * esc, (mn + dul) * esc);
    } else {
      final n = rv();
      c = Cubeta.de(n, f(), f(), f(), f(), f());
    }
    c.incompleta = modo & 2 != 0;
    out[nombre] = c;
  }
  return (inicio, paso, out);
}

Uint8List _payloadHueco(int desdeMs, int hastaMs) {
  final o = BytesBuilder();
  escribirVarint(o, zigzag(desdeMs));
  escribirVarint(o, zigzag(hastaMs));
  return o.toBytes();
}

(int, int) decodificarHueco(Uint8List d) {
  final (a, p) = leerVarint(d, 0);
  final (b, _) = leerVarint(d, p);
  return (deszigzag(a), deszigzag(b));
}

Uint8List _payloadDiccionario(int id, String clave, String nombre) {
  final o = BytesBuilder();
  escribirVarint(o, id);
  _cadena(o, clave);
  _cadena(o, nombre);
  return o.toBytes();
}

(int, String, String) decodificarDiccionario(Uint8List d) {
  var p = 0;
  int rv() {
    final (v, np) = leerVarint(d, p);
    p = np;
    return v;
  }

  String s() {
    final len = rv();
    final r = utf8.decode(d.sublist(p, p + len));
    p += len;
    return r;
  }

  final id = rv();
  return (id, s(), s());
}

class _Fila {
  _Fila(this.t, this.valores, this.apps);
  final int t;
  final Map<String, double?> valores;
  final List<List<Object?>> apps;
}

class Almacen {
  Almacen(this.raiz, {this.reloj = DateTime.now}) {
    _recuperar();
  }

  final Directory raiz;
  final DateTime Function() reloj;

  final _filas = <_Fila>[];
  final _escalas = <String, Columna>{};
  final _escalasNum = <String, double>{};

  /// Muestras agregadas (las apps se guardan una de cada [U.appsCadaTicks]).
  int _muestras = 0;
  final _min = Rollup(const Duration(minutes: 1));
  final _hora = Rollup(const Duration(hours: 1));

  /// Tiempo de la última muestra (en ms), también la del archivo al arrancar.
  int? _ultimoT;
  DateTime? _ultimaRetencion;

  /// Escritor abierto por nivel: (nombre del archivo, escritor).
  final _escritores = <int, (String, EscritorSegmento)>{};

  /// Diccionario de apps del archivo crudo abierto: clave → id.
  final _dic = <String, int>{};

  Directory _dir(int nivel) => Directory('${raiz.path}${Platform.pathSeparator}${switch (nivel) {
        Niveles.crudo => 'crudo',
        Niveles.minuto => 'minuto',
        _ => 'hora',
      }}');

  File _archivo(int nivel, String nombre) => File('${_dir(nivel).path}${Platform.pathSeparator}$nombre.seg');

  /// Archivos `.seg` de un nivel, ordenados por nombre (= por fecha).
  List<File> _archivos(int nivel) => _segmentos(_dir(nivel));

  /// Último tiempo escrito y cubetas de 1 h por rearmar a partir de las de 1 min (las de la hora en curso al cerrar o
  /// al cortarse la app no se escriben: se rearman acá).
  void _recuperar() {
    try {
      final crudos = _archivos(Niveles.crudo);
      if (crudos.isNotEmpty) _ultimoT = _ultimoTiempo(crudos.last);
    } catch (e) {
      dev.log('no se pudo leer el último tiempo del historial: $e', name: 'historial');
    }
    try {
      int? finHoras;
      final horas = _archivos(Niveles.hora);
      for (final f in horas.skip(horas.length > 2 ? horas.length - 2 : 0)) {
        for (final (tipo, pl) in leerSegmento(f)) {
          if (tipo != TipoRegistro.rollup) continue;
          final (ini, paso, _) = decodificarRollup(pl);
          final fin = ini.add(paso).millisecondsSinceEpoch;
          if (finHoras == null || fin > finHoras) finHoras = fin;
        }
      }
      final ahora = reloj();
      final desde = finHoras ?? ahora.subtract(U.retencionMinuto).millisecondsSinceEpoch;
      final diaDesde = DateTime.fromMillisecondsSinceEpoch(desde);
      final primerDia = DateTime(diaDesde.year, diaDesde.month, diaDesde.day);
      for (final f in _archivos(Niveles.minuto)) {
        final fecha = _fechaDe(_nombre(f), mensual: false);
        if (fecha == null || fecha.isBefore(primerDia)) continue;
        for (final (tipo, pl) in leerSegmento(f)) {
          if (tipo != TipoRegistro.rollup) continue;
          final (ini, _, cs) = decodificarRollup(pl);
          if (ini.millisecondsSinceEpoch < desde) continue;
          _hora.agregarCubetas(ini, cs);
        }
      }
    } catch (e) {
      dev.log('no se pudieron rearmar las horas del historial: $e', name: 'historial');
    }
  }

  int? _ultimoTiempo(File f) {
    int? t;
    Uint8List? ultimoCrudo;
    for (final (tipo, pl) in leerSegmento(f)) {
      if (tipo == TipoRegistro.crudo) ultimoCrudo = pl;
      if (tipo == TipoRegistro.hueco) {
        final (_, hasta) = decodificarHueco(pl);
        if (t == null || hasta > t) t = hasta;
      }
    }
    if (ultimoCrudo != null) {
      final b = decodificarBloque(ultimoCrudo);
      if (b.tiemposMs.isNotEmpty && (t == null || b.tiemposMs.last > t)) t = b.tiemposMs.last;
    }
    return t;
  }

  EscritorSegmento _escritor(int nivel, String nombre) {
    final actual = _escritores[nivel];
    if (actual != null && actual.$1 == nombre) return actual.$2;
    actual?.$2.cerrar();
    _escritores.remove(nivel);
    final f = _archivo(nivel, nombre);
    if (nivel == Niveles.crudo) {
      _dic.clear();
      for (final (tipo, pl) in leerSegmento(f)) {
        if (tipo != TipoRegistro.diccionario) continue;
        final (id, clave, _) = decodificarDiccionario(pl);
        _dic[clave] = id;
      }
    }
    final e = EscritorSegmento(f, nivel: nivel);
    _escritores[nivel] = (nombre, e);
    return e;
  }

  /// Agrega una muestra con el formato del lector (`t` en ms; si falta, el reloj).
  void agregar(Map<String, Object?> muestra) {
    final t = muestra['t'] is int ? muestra['t'] as int : reloj().millisecondsSinceEpoch;
    final ant = _ultimoT;
    if (ant != null && t <= ant) return; // reloj hacia atrás o muestra repetida
    final tt = DateTime.fromMillisecondsSinceEpoch(t);
    if (_filas.isNotEmpty && _dia(DateTime.fromMillisecondsSinceEpoch(_filas.first.t)) != _dia(tt)) _volcarCrudo();
    if (ant != null && t - ant > U.huecoHistorial.inMilliseconds) _hueco(ant, t);
    final valores = <String, double?>{};
    for (final (c, v) in medidasDe(muestra)) {
      _escalas.putIfAbsent(c.nombre, () => c);
      _escalasNum.putIfAbsent(c.nombre, () => c.escala);
      valores[c.nombre] = v;
    }
    // Las apps son la mayor parte del bloque: se guardan cada U.appsCadaTicks (10 s) para quedar bajo ~3 KB por minuto.
    final conApps = _muestras++ % U.appsCadaTicks == 0;
    _filas.add(_Fila(t, valores, conApps ? [for (final a in _lista(muestra['apps'])) _lista(a)] : const []));
    _min.agregar(tt, valores);
    _ultimoT = t;
  }

  /// Marca un hueco (suspensión o app cerrada) en los archivos crudo, de 1 min y de 1 h.
  void _hueco(int desde, int hasta) {
    _volcarCrudo();
    final p = _payloadHueco(desde, hasta);
    final t = DateTime.fromMillisecondsSinceEpoch(hasta);
    _escritor(Niveles.crudo, _dia(t)).agregar(TipoRegistro.hueco, p);
    _escritor(Niveles.minuto, _dia(t)).agregar(TipoRegistro.hueco, p);
    _escritor(Niveles.hora, _mes(t)).agregar(TipoRegistro.hueco, p);
  }

  void _volcarCrudo() {
    if (_filas.isEmpty) return;
    final filas = List.of(_filas);
    _filas.clear();
    final e = _escritor(Niveles.crudo, _dia(DateTime.fromMillisecondsSinceEpoch(filas.first.t)));
    final nombres = <String>{for (final f in filas) ...f.valores.keys}.toList();
    final apps = <List<List<num>>>[];
    for (final f in filas) {
      final ts = <List<num>>[];
      for (final a in f.apps) {
        if (a.length < 10 || a[0] is! String) continue;
        final clave = a[0] as String;
        var id = _dic[clave];
        if (id == null) {
          id = _dic[clave] = _dic.length;
          e.agregar(TipoRegistro.diccionario, _payloadDiccionario(id, clave, a[1] is String ? a[1] as String : clave));
        }
        ts.add([id, _d(a[6]) ?? 0, (_d(a[4]) ?? 0) / _mb, _d(a[7]) ?? 0, (_d(a[9]) ?? 0) / 1024]);
      }
      apps.add(ts);
    }
    e.agregar(
        TipoRegistro.crudo,
        codificarBloque(BloqueCrudo(
          tiemposMs: [for (final f in filas) f.t],
          columnas: [for (final n in nombres) _escalas[n]!],
          valores: [for (final n in nombres) [for (final f in filas) f.valores[n]]],
          apps: apps,
        )));
  }

  void _escribirMinutos(List<(DateTime, Map<String, Cubeta>)> cs, {required bool aHora}) {
    for (final (ini, c) in cs) {
      if (c.isEmpty) continue;
      _escritor(Niveles.minuto, _dia(ini)).agregar(TipoRegistro.rollup, codificarRollup(ini, _min.paso, c, escalas: _escalasNum));
      if (aHora) _hora.agregarCubetas(ini, c);
    }
  }

  /// Escribe el bloque crudo pendiente y las cubetas que cerraron (flush, sin fsync). Una vez por hora aplica la
  /// retención.
  void volcar() {
    _volcarCrudo();
    final t = _ultimoT;
    if (t != null) {
      final ahora = DateTime.fromMillisecondsSinceEpoch(t);
      _escribirMinutos(_min.cerrarHasta(ahora), aHora: true);
      for (final (ini, c) in _hora.cerrarHasta(ahora)) {
        if (c.isEmpty) continue;
        _escritor(Niveles.hora, _mes(ini)).agregar(TipoRegistro.rollup, codificarRollup(ini, _hora.paso, c, escalas: _escalasNum));
      }
    }
    for (final (_, e) in _escritores.values) {
      e.volcar();
    }
    final r = reloj();
    if (_ultimaRetencion == null || r.difference(_ultimaRetencion!) >= const Duration(hours: 1)) retener();
  }

  /// Borra los archivos cuyos datos ya pasaron la retención de su nivel.
  void retener() {
    final ahora = reloj();
    _ultimaRetencion = ahora;
    for (final (nivel, ret) in [
      (Niveles.crudo, U.retencionCrudo),
      (Niveles.minuto, U.retencionMinuto),
      (Niveles.hora, U.retencionHora),
    ]) {
      final mensual = nivel == Niveles.hora;
      final limite = ahora.subtract(ret);
      final abierto = _escritores[nivel]?.$1;
      final dir = _dir(nivel);
      if (!dir.existsSync()) continue;
      for (final f in dir.listSync().whereType<File>()) {
        final nombre = f.uri.pathSegments.last;
        final fecha = _fechaDe(nombre, mensual: mensual);
        if (fecha == null || (abierto != null && nombre.startsWith(abierto))) continue;
        final fin = mensual ? DateTime(fecha.year, fecha.month + 1, 1) : DateTime(fecha.year, fecha.month, fecha.day + 1);
        if (fin.isAfter(limite)) continue;
        try {
          f.deleteSync();
        } on FileSystemException catch (e) {
          dev.log('no se pudo borrar ${f.path}: $e', name: 'historial');
        }
      }
    }
  }

  /// Escribe todo lo pendiente (también la cubeta de 1 min en curso) y cierra los archivos. La hora en curso no se
  /// escribe: al volver a arrancar se rearma desde las cubetas de 1 min.
  void cerrar() {
    _volcarCrudo();
    _escribirMinutos(_min.cerrarTodo(), aHora: false);
    for (final (_, e) in _escritores.values) {
      e.cerrar();
    }
    _escritores.clear();
  }
}

String _nombre(File f) => f.uri.pathSegments.last;

List<File> _segmentos(Directory d) {
  if (!d.existsSync()) return const [];
  return [for (final f in d.listSync().whereType<File>()) if (_nombre(f).endsWith('.seg')) f]
    ..sort((a, b) => _nombre(a).compareTo(_nombre(b)));
}

/// Serie de [columna] en el período: 1 h del crudo, 24 h y 7 días de las cubetas de 1 min, 30 días de las de 1 h.
/// Entre dos puntos separados por un hueco va un punto con min, max y media null. Pensada para `Isolate.run`.
Future<List<PuntoHistorico>> leerSerie(Directory raiz, String columna, Periodo p, {DateTime? ahora}) async {
  final fin = ahora ?? DateTime.now();
  final (dur, sub, mensual, paso) = switch (p) {
    Periodo.hora1 => (const Duration(hours: 1), 'crudo', false, const Duration(seconds: 2)),
    Periodo.horas24 => (const Duration(hours: 24), 'minuto', false, const Duration(minutes: 1)),
    Periodo.dias7 => (const Duration(days: 7), 'minuto', false, const Duration(minutes: 1)),
    Periodo.dias30 => (const Duration(days: 30), 'hora', true, const Duration(hours: 1)),
  };
  final ini = fin.subtract(dur);
  final desdeMs = ini.millisecondsSinceEpoch, hastaMs = fin.millisecondsSinceEpoch;
  final primero = mensual ? DateTime(ini.year, ini.month) : DateTime(ini.year, ini.month, ini.day);
  final archivos = [
    for (final f in _segmentos(Directory('${raiz.path}${Platform.pathSeparator}$sub')))
      if (_fechaDe(_nombre(f), mensual: mensual) case final fecha? when !fecha.isBefore(primero) && !fecha.isAfter(fin)) f
  ];
  final puntos = <int, (double, double, double)>{};
  if (p == Periodo.hora1) {
    for (final f in archivos) {
      for (final (tipo, pl) in leerSegmento(f)) {
        if (tipo != TipoRegistro.crudo) continue;
        final BloqueCrudo b;
        try {
          b = decodificarBloque(pl);
        } on FormatException {
          continue;
        }
        final i = b.columnas.indexWhere((c) => c.nombre == columna);
        if (i < 0) continue;
        for (var k = 0; k < b.tiemposMs.length; k++) {
          final t = b.tiemposMs[k], v = b.valores[i][k];
          if (v == null || t < desdeMs || t > hastaMs) continue;
          puntos[t] = (v, v, v);
        }
      }
    }
  } else {
    final cubetas = <int, Cubeta>{};
    for (final f in archivos) {
      for (final (tipo, pl) in leerSegmento(f)) {
        if (tipo != TipoRegistro.rollup) continue;
        final (DateTime, Duration, Map<String, Cubeta>) r;
        try {
          r = decodificarRollup(pl);
        } on FormatException {
          continue;
        }
        final c = r.$3[columna];
        final t = r.$1.millisecondsSinceEpoch;
        if (c == null || c.n == 0 || t < desdeMs || t > hastaMs) continue;
        final ya = cubetas[t];
        if (ya == null) {
          cubetas[t] = c;
        } else {
          ya.fusionar(c);
        }
      }
    }
    for (final MapEntry(key: t, value: c) in cubetas.entries) {
      puntos[t] = (c.min, c.max, c.media);
    }
  }
  final ts = puntos.keys.toList()..sort();
  final out = <PuntoHistorico>[];
  final salto = paso.inMilliseconds * (p == Periodo.hora1 ? 5 : 2);
  for (var i = 0; i < ts.length; i++) {
    final t = ts[i];
    if (i > 0 && t - ts[i - 1] > salto) {
      out.add(PuntoHistorico(DateTime.fromMillisecondsSinceEpoch(ts[i - 1] + paso.inMilliseconds), null, null, null));
    }
    final (mn, mx, md) = puntos[t]!;
    out.add(PuntoHistorico(DateTime.fromMillisecondsSinceEpoch(t), mn, mx, md));
  }
  return out;
}
