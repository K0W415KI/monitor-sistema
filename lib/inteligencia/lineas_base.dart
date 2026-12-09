import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:math' as math;
import 'dart:typed_data';

import '../modelo.dart';
import 'estadistica.dart';
import 'senales.dart';
import 'umbrales.dart';

/// Contexto de uso que separa las líneas base (antes que el reloj).
class ContextoBase {
  final bool activo, bateria, pantallaCompleta;
  const ContextoBase({required this.activo, required this.bateria, required this.pantallaCompleta});

  factory ContextoBase.de(Muestra m) =>
      ContextoBase(activo: m.ctx.activo, bateria: m.tieneBateria && !m.enchufada, pantallaCompleta: m.ctx.pantallaCompleta);

  /// 0 a 7.
  int get indice => (activo ? 1 : 0) | (bateria ? 2 : 0) | (pantallaCompleta ? 4 : 0);
}

/// Franja horaria: hora × 2 + 1 en fin de semana (48 franjas).
int franja(DateTime t) => t.hour * 2 + (t.weekday == DateTime.saturday || t.weekday == DateTime.sunday ? 1 : 0);

class _Bin {
  double suma = 0, minutos = 0;
}

class _Serie {
  final EwmaRobusta e;

  /// Media por contexto y franja (clave: contexto × 48 + franja), en minutos observados.
  final bins = <int, _Bin>{};

  /// Horas cerradas (horas desde la época) como bytes de DDSketch: compactas en memoria.
  final horas = <int, Uint8List>{};
  DDSketch? actual;
  int? horaActual;
  _Serie(this.e);
}

class _App {
  double frac = 0;
  int fracN = 0;
  int vista = 0;
}

/// Líneas base robustas por serie (EWMA con Huber y piso de σ), por contexto y franja (con shrinkage), DDSketch por
/// hora (últimas 168) y estado «aprendiendo». Estado acotado y serializable (`guardar`/`cargar`).
class LineasBase {
  static const version = 1;
  static const _msHora = 3600000;
  static const _sistema = ['cpu', 'commit', 'memStall', 'potencia', 'temp', 'hardRate'];

  /// Reloj para descartar al cargar los sketches de más de 168 h. Las franjas, el dt y las horas de los sketches salen
  /// de la hora de cada muestra (reproducible al reprocesar lo grabado).
  final DateTime Function() reloj;
  LineasBase({this.reloj = DateTime.now});

  final _series = <String, _Serie>{};
  final _apps = <String, _App>{};
  final _congeladas = <String>{};
  final _minFranja = List<double>.filled(48, 0);
  double _segObs = 0;
  DateTime? _ultima;
  int? _horaMax;

  /// Nombres de las series con línea base.
  Iterable<String> get series => _series.keys;

  static double _piso(String serie) {
    if (serie.startsWith('app:')) return serie.endsWith(':priv') ? U.pisoSigma['priv']! : U.pisoSigma['cpu']!;
    return U.pisoSigma[serie] ?? U.pisoSigma['cpu']!;
  }

  static String _sApp(String clave, String que) => 'app:$clave:$que';

  _Serie _serie(String nombre) =>
      _series.putIfAbsent(nombre, () => _Serie(EwmaRobusta(tau: U.tauBase, pisoSigma: _piso(nombre))..congelada = _congeladas.contains(nombre)));

  void agregar(Muestra m, Senales s) {
    final ult = _ultima;
    var dt = Duration(milliseconds: (U.intervaloDefecto * 1000).round());
    if (ult != null) {
      final d = m.hora.difference(ult);
      if (d == Duration.zero) return; // Muestra repetida: no hay intervalo nuevo.
      // Hacia atrás (cambio de hora) o tras un hueco largo (suspensión), cuenta como un intervalo nominal.
      if (d > Duration.zero && d <= U.huecoMaxBase) dt = d;
    }
    _ultima = m.hora;
    final minutos = dt.inMicroseconds / 6e7;
    _segObs += dt.inMicroseconds / 1e6;
    final f = franja(m.hora);
    _minFranja[f] += minutos;
    final bin = ContextoBase.de(m).indice * 48 + f;
    final hora = m.hora.millisecondsSinceEpoch ~/ _msHora;
    if (_horaMax == null || hora > _horaMax!) _horaMax = hora;

    void alimentar(String nombre, double? x) {
      if (x == null || !x.isFinite || _congeladas.contains(nombre)) return;
      final se = _serie(nombre);
      final xr = se.e.recortar(x);
      se.e.agregar(x, dt);
      final b = se.bins.putIfAbsent(bin, _Bin.new);
      b.suma += xr * minutos;
      b.minutos += minutos;
      if (b.minutos > U.topeMinutosBin) {
        final k = U.topeMinutosBin / b.minutos;
        b.suma *= k;
        b.minutos = U.topeMinutosBin;
      }
      _sketch(se, hora).agregar(x);
    }

    final commit = s.commitRatio;
    final valores = <String, double?>{
      'cpu': m.cpu,
      'commit': commit == null ? null : commit * 100,
      'memStall': s.memStall * 100,
      'potencia': m.potencia,
      'temp': m.cpuTemp,
      'hardRate': s.hardRate,
    };
    for (final n in _sistema) {
      alimentar(n, valores[n]);
    }

    final vista = m.hora.millisecondsSinceEpoch;
    for (final a in _elegirApps(m.apps, vista)) {
      final ind = a.cpuPct > U.appActivaCpu ? 1.0 : 0.0;
      final cpu = _sApp(a.clave, 'cpu');
      final ap = _apps[a.clave]!..vista = vista;
      if (a.cpuPct.isFinite && !_congeladas.contains(cpu)) {
        if (ap.fracN == 0) {
          ap.frac = ind;
        } else {
          ap.frac += (1 - math.exp(-dt.inMicroseconds / U.tauBase.inMicroseconds)) * (ind - ap.frac);
        }
        ap.fracN++;
        if (ind > 0) alimentar(cpu, a.cpuPct);
      }
      alimentar(_sApp(a.clave, 'priv'), a.privBytes / (1 << 20));
    }
  }

  /// Las U.appsConBase de más consumo (alternando el ranking por CPU y por privados). Las que ya tienen línea base
  /// se conservan; para hacer lugar se quita la que hace más que no está entre las elegidas.
  List<App> _elegirApps(List<App> apps, int vista) {
    double c(App a) => a.cpuPct.isFinite ? a.cpuPct : 0;
    final porCpu = [...apps]..sort((a, b) => c(b).compareTo(c(a)) != 0 ? c(b).compareTo(c(a)) : b.privBytes.compareTo(a.privBytes));
    final porPriv = [...apps]..sort((a, b) => b.privBytes != a.privBytes ? b.privBytes.compareTo(a.privBytes) : c(b).compareTo(c(a)));
    final elegidas = <String, App>{};
    for (var i = 0; i < apps.length && elegidas.length < U.appsConBase; i++) {
      elegidas.putIfAbsent(porCpu[i].clave, () => porCpu[i]);
      if (elegidas.length < U.appsConBase) elegidas.putIfAbsent(porPriv[i].clave, () => porPriv[i]);
    }
    for (final k in elegidas.keys) {
      if (_apps.containsKey(k)) continue;
      if (_apps.length >= U.appsConBase) {
        final fuera = _apps.entries.where((e) => !elegidas.containsKey(e.key)).toList()..sort((a, b) => a.value.vista.compareTo(b.value.vista));
        if (fuera.isEmpty) continue;
        _olvidarApp(fuera.first.key);
      }
      _apps[k] = _App()..vista = vista;
    }
    return [for (final a in elegidas.values) if (_apps.containsKey(a.clave)) a];
  }

  void _olvidarApp(String clave) {
    _apps.remove(clave);
    _series.remove(_sApp(clave, 'cpu'));
    _series.remove(_sApp(clave, 'priv'));
  }

  DDSketch _sketch(_Serie se, int hora) {
    if (se.horaActual != hora || se.actual == null) {
      _cerrarHora(se);
      se.horaActual = hora;
      se.actual = DDSketch();
      _podar(se);
    }
    return se.actual!;
  }

  void _cerrarHora(_Serie se) {
    final a = se.actual, h = se.horaActual;
    if (a == null || h == null) return;
    final previa = se.horas[h];
    if (previa != null) a.fusionar(DDSketch.deBytes(previa));
    se.horas[h] = a.aBytes();
    se.actual = null;
    se.horaActual = null;
  }

  void _podar(_Serie se) {
    final max = _horaMax;
    if (max == null) return;
    se.horas.removeWhere((h, _) => h <= max - U.horasSketch);
  }

  /// Fusión de los sketches de las últimas [horas] horas; null si la serie no existe o no tiene datos.
  DDSketch? historia(String serie, {int horas = U.horasSketch}) {
    final se = _series[serie], max = _horaMax;
    if (se == null || max == null) return null;
    final out = DDSketch();
    se.horas.forEach((h, b) {
      if (h > max - horas) out.fusionar(DDSketch.deBytes(b));
    });
    if (se.actual != null && se.horaActual! > max - horas) out.fusionar(se.actual!);
    return out.n == 0 ? null : out;
  }

  /// Media global (EWMA) de la serie; null sin datos.
  double? media(String serie) {
    final e = _series[serie]?.e;
    return e == null || e.n == 0 ? null : e.media;
  }

  /// Fracción del tiempo con la app activa (CPU > U.appActivaCpu); null si no tiene línea base.
  double? fraccionActiva(String clave) {
    final a = _apps[clave];
    return a == null || a.fracN == 0 ? null : a.frac;
  }

  /// Valor esperado por contexto y franja: media_bin·n/(n + n₀) + media_global·n₀/(n + n₀), n en minutos.
  double? esperado(String serie, ContextoBase c, int franja) {
    final se = _series[serie];
    if (se == null || se.e.n == 0) return null;
    final g = se.e.media;
    final b = franja >= 0 && franja < 48 ? se.bins[c.indice * 48 + franja] : null;
    if (b == null || b.minutos <= 0) return g;
    const n0 = U.shrinkN0;
    final n = b.minutos;
    return (b.suma / n) * n / (n + n0) + g * n0 / (n + n0);
  }

  /// Puntaje z de [x] contra la línea base global de la serie (0 sin datos).
  double z(String serie, double x) => _series[serie]?.e.z(x) ?? 0;

  /// Congela (o descongela) la serie: mientras hay una alerta abierta no aprende. No se guarda.
  void congelar(String serie, bool si) {
    si ? _congeladas.add(serie) : _congeladas.remove(serie);
    _series[serie]?.e.congelada = si;
  }

  /// (día, de 3) mientras aprende; null con ≥ 72 h observadas, o ≥ 24 h y ≥ 24 franjas con al menos 30 min.
  (int, int)? get aprendiendo {
    final h = _segObs / 3600;
    if (h >= U.aprendizajeMaxHoras) return null;
    final cubiertas = _minFranja.where((m) => m >= U.minutosFranjaCubierta).length;
    if (h >= U.aprendizajeMinHoras && cubiertas >= U.franjasCubiertas) return null;
    return (math.min(3, math.max(1, (h / 24).ceil())), 3);
  }

  void _vaciar() {
    _series.clear();
    _apps.clear();
    _minFranja.fillRange(0, 48, 0);
    _segObs = 0;
    _ultima = null;
    _horaMax = null;
  }

  /// Versión (1 byte) + JSON comprimido con zlib.
  Uint8List guardar() {
    final j = <String, Object?>{
      'seg': _segObs,
      'franjas': _minFranja,
      'ultima': _ultima?.millisecondsSinceEpoch,
      'horaMax': _horaMax,
      'series': {
        for (final e in _series.entries)
          e.key: {
            'e': e.value.e.toJson(),
            'b': {for (final b in e.value.bins.entries) '${b.key}': [b.value.suma, b.value.minutos]},
            'h': {
              for (final h in e.value.horas.entries) '${h.key}': base64Encode(h.value),
              if (e.value.actual != null) '${e.value.horaActual}': base64Encode(_actualConPrevia(e.value)),
            },
          },
      },
      'apps': {
        for (final a in _apps.entries) a.key: [a.value.frac, a.value.fracN, a.value.vista],
      },
    };
    return Uint8List.fromList([version, ...ZLibCodec().encode(utf8.encode(jsonEncode(j)))]);
  }

  Uint8List _actualConPrevia(_Serie se) {
    final previa = se.horas[se.horaActual];
    if (previa == null) return se.actual!.aBytes();
    return (DDSketch.deBytes(previa)..fusionar(se.actual!)).aBytes();
  }

  /// Carga lo guardado. Con otra versión o bytes rotos, vuelve a aprender desde cero.
  void cargar(Uint8List b) {
    _vaciar();
    if (b.isEmpty || b.first != version) return;
    try {
      final j = jsonDecode(utf8.decode(ZLibCodec().decode(b.sublist(1)))) as Map<String, Object?>;
      double n(Object? x) => x is num && x.isFinite ? x.toDouble() : throw const FormatException('número');
      final franjas = (j['franjas'] as List).map(n).toList();
      if (franjas.length != 48) throw const FormatException('franjas');
      final series = <String, _Serie>{};
      final limite = reloj().millisecondsSinceEpoch ~/ _msHora - U.horasSketch;
      (j['series'] as Map<String, Object?>).forEach((nombre, v) {
        final x = v as Map<String, Object?>;
        final se = _Serie(EwmaRobusta.deJson((x['e'] as Map).cast<String, Object?>(), tau: U.tauBase, pisoSigma: _piso(nombre))
          ..congelada = _congeladas.contains(nombre));
        (x['b'] as Map<String, Object?>).forEach((k, p) {
          final l = p as List;
          se.bins[int.parse(k)] = _Bin()
            ..suma = n(l[0])
            ..minutos = n(l[1]);
        });
        (x['h'] as Map<String, Object?>).forEach((k, s) {
          final h = int.parse(k);
          final bytes = base64Decode(s as String);
          DDSketch.deBytes(bytes); // valida
          if (h > limite) se.horas[h] = bytes;
        });
        series[nombre] = se;
      });
      final apps = <String, _App>{};
      (j['apps'] as Map<String, Object?>).forEach((k, v) {
        final l = v as List;
        apps[k] = _App()
          ..frac = n(l[0]).clamp(0.0, 1.0).toDouble()
          ..fracN = (l[1] as num).toInt()
          ..vista = (l[2] as num).toInt();
      });
      if (apps.length > U.appsConBase) throw const FormatException('apps');
      // Series de apps sin su app (estado inconsistente): se descartan.
      series.removeWhere((k, _) => k.startsWith('app:') && !apps.keys.any((a) => k == _sApp(a, 'cpu') || k == _sApp(a, 'priv')));
      final seg = n(j['seg']);
      final ultima = j['ultima'] as int?;
      _series.addAll(series);
      _apps.addAll(apps);
      _minFranja.setAll(0, franjas);
      _segObs = seg;
      _ultima = ultima == null ? null : DateTime.fromMillisecondsSinceEpoch(ultima);
      _horaMax = j['horaMax'] as int?;
    } catch (_) {
      _vaciar();
    }
  }
}
