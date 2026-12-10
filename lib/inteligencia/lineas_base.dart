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

  /// Nació con el aprendizaje global ya terminado (un sensor que aparece después).
  bool tarde = false;
  _Serie(this.e);
}

/// App con línea base.
class _App {
  _App(String clave)
      : serieCpu = 'app:$clave:cpu',
        seriePriv = 'app:$clave:priv';

  /// Nombres de sus series (se arman una sola vez, no en cada tick).
  final String serieCpu, seriePriv;
  double frac = 0;
  int fracN = 0;

  /// Última muestra en la que estuvo (ms desde la época).
  int vista = 0;
}

/// Consumo suavizado de una app presente en la muestra (para elegir las que tienen línea base).
class _Candidata {
  double cpu = 0, priv = 0, enTopSeg = 0;
  int n = 0;
}

/// Líneas base robustas por serie (EWMA con calentamiento, Huber y piso de σ), por contexto y franja (con shrinkage),
/// DDSketch por hora (últimas 168) y estado «aprendiendo». Estado acotado y serializable (`guardar`/`cargar`).
///
/// Unidades (las de [valor]; `z` y `esperado` esperan x en las mismas): `cpu` y `app:<clave>:cpu` en % (la de la app sólo
/// con la app activa: CPU > U.appActivaCpu; con la app quieta no es comparable), `commit` y `memStall` en puntos
/// (fracción × 100), `potencia` en W, `temp` en °C, `hardRate` en fallos/s, `app:<clave>:priv` en MB.
class LineasBase {
  static const version = 2;
  static const _msHora = 3600000;
  static const _mb = 1 << 20;
  static const sistema = ['cpu', 'commit', 'memStall', 'potencia', 'temp', 'hardRate'];

  /// Reloj: tope para las horas de los sketches (una muestra con hora futura no los poda) y, al cargar, descarte de los
  /// de más de 168 h. Las franjas y el dt salen de la hora de cada muestra (reproducible al reprocesar lo grabado).
  final DateTime Function() reloj;
  LineasBase({this.reloj = DateTime.now});

  final _series = <String, _Serie>{};
  final _apps = <String, _App>{};
  final _candidatas = <String, _Candidata>{};
  final _congeladas = <String>{};

  /// Claves de los programas con una acción en curso. Aparte de [_congeladas]: ni se guarda ni la toca [cargar], y
  /// soltar una no suelta la otra.
  var _enCurso = const <String>{};
  final _minFranja = List<double>.filled(48, 0);
  double _segObs = 0;
  DateTime? _ultima;
  int? _horaMax;

  /// Nombres de las series con línea base.
  Iterable<String> get series => _series.keys;

  /// Claves de las apps con línea base (como mucho U.appsConBase).
  Iterable<String> get apps => _apps.keys;

  static double _piso(String serie) {
    if (serie.startsWith('app:')) return serie.endsWith(':priv') ? U.pisoSigma['priv']! : U.pisoSigma['cpu']!;
    return U.pisoSigma[serie] ?? U.pisoSigma['cpu']!;
  }

  static String _sApp(String clave, String que) => 'app:$clave:$que';

  static double? _fin(double? x) => x == null || !x.isFinite ? null : x;

  /// Valor de [serie] en la muestra, en las unidades de la línea base; null si no hay dato (o la app no está activa,
  /// para `app:<clave>:cpu`). Es la única conversión: la usan `agregar` y quien compare contra `z`/`esperado`.
  static double? valor(String serie, Muestra m, Senales s) {
    switch (serie) {
      case 'cpu':
        return _fin(m.cpu);
      case 'commit':
        final c = s.commitRatio;
        return c == null ? null : _fin(c * 100);
      case 'memStall':
        return _fin(s.memStall * 100);
      case 'potencia':
        return _fin(m.potencia);
      case 'temp':
        return _fin(m.cpuTemp);
      case 'hardRate':
        return _fin(s.hardRate);
    }
    if (!serie.startsWith('app:')) return null;
    final fin = serie.lastIndexOf(':');
    if (fin <= 4) return null;
    final clave = serie.substring(4, fin), que = serie.substring(fin + 1);
    final a = m.apps.where((x) => x.clave == clave).firstOrNull;
    if (a == null) return null;
    if (que == 'cpu') return a.cpuPct.isFinite && a.cpuPct > U.appActivaCpu ? a.cpuPct : null;
    if (que == 'priv') return a.privBytes / _mb;
    return null;
  }

  _Serie _serie(String nombre) => _series.putIfAbsent(
      nombre,
      () => _Serie(EwmaRobusta(tau: U.tauBase, pisoSigma: _piso(nombre), calentamiento: U.calentamientoBase)
        ..congelada = _congeladas.contains(nombre))
        ..tarde = aprendiendo == null);

  /// [corte]: la muestra viene tras un hueco que detectó quien llama (suspensión, cambio de hora); su intervalo cuenta
  /// como el nominal, no como el delta real.
  void agregar(Muestra m, Senales s, {bool corte = false}) {
    final ult = _ultima;
    var dt = Duration(milliseconds: (U.intervaloDefecto * 1000).round());
    if (ult != null) {
      final d = m.hora.difference(ult);
      if (d == Duration.zero) return; // Muestra repetida: no hay intervalo nuevo.
      // Hacia atrás (cambio de hora) o tras un hueco largo (suspensión), cuenta como un intervalo nominal.
      if (!corte && d > Duration.zero && d <= U.huecoMaxBase) dt = d;
    }
    _ultima = m.hora;
    final minutos = dt.inMicroseconds / 6e7;
    _segObs += dt.inMicroseconds / 1e6;
    final f = franja(m.hora);
    _minFranja[f] += minutos;
    final bin = ContextoBase.de(m).indice * 48 + f;
    // Una hora futura (reloj del lector adelantado) no entra a los sketches: podaría las 168 h buenas.
    final hora = m.hora.millisecondsSinceEpoch ~/ _msHora;
    final conSketch = hora <= reloj().millisecondsSinceEpoch ~/ _msHora + 1;
    if (conSketch && (_horaMax == null || hora > _horaMax!)) _horaMax = hora;

    void alimentar(String nombre, double? x) {
      if (x == null || !x.isFinite || _congeladas.contains(nombre)) return;
      final se = _serie(nombre);
      se.e.agregar(x, dt); // El recorte de Huber es sólo de la EWMA.
      final b = se.bins.putIfAbsent(bin, _Bin.new);
      b.suma += x * minutos; // El bin recibe el valor crudo: un contexto raro con valores altos se refleja enseguida.
      b.minutos += minutos;
      if (b.minutos > U.topeMinutosBin) {
        final k = U.topeMinutosBin / b.minutos;
        b.suma *= k;
        b.minutos = U.topeMinutosBin;
      }
      if (conSketch) _sketch(se, hora).agregar(x);
    }

    for (final n in sistema) {
      alimentar(n, valor(n, m, s));
    }

    final vista = m.hora.millisecondsSinceEpoch;
    _elegirApps(m.apps, dt, vista);
    final aFrac = 1 - math.exp(-dt.inMicroseconds / U.tauBase.inMicroseconds);
    for (final a in m.apps) {
      final ap = _apps[a.clave];
      if (ap == null) continue;
      ap.vista = vista;
      if (_enCurso.contains(a.clave)) continue;
      // Los valores salen de la app misma (lo mismo que `valor`, sin buscarla en la muestra ni armar el nombre).
      final cpu = ap.serieCpu;
      final activa = a.cpuPct.isFinite && a.cpuPct > U.appActivaCpu;
      if (a.cpuPct.isFinite && !_congeladas.contains(cpu)) {
        final ind = activa ? 1.0 : 0.0;
        ap.frac = ap.fracN == 0 ? ind : ap.frac + aFrac * (ind - ap.frac);
        ap.fracN++;
      }
      alimentar(cpu, activa ? a.cpuPct : null);
      alimentar(ap.seriePriv, a.privBytes / _mb);
    }
  }

  /// Elige las apps con línea base (como mucho U.appsConBase) con histéresis: ranking por la EWMA de consumo (CPU y
  /// privados, alternados) con ventaja para las que ya tienen base; con lugar libre entra enseguida; si no, una nueva
  /// entra sólo tras U.admisionApp seguidos en el top y desplaza a una que no esté en el top: primero las no protegidas
  /// (vistas hace más de U.protegidaVista y con menos de U.protegidaBaseMin de base), la vista hace más tiempo; si
  /// todas están protegidas, igual la vista hace más tiempo.
  void _elegirApps(List<App> apps, Duration dt, int vista) {
    final seg = dt.inMicroseconds / 1e6;
    final a = 1 - math.exp(-dt.inMicroseconds / U.tauSeleccionApps.inMicroseconds);
    final presentes = <String>{};
    for (final x in apps) {
      presentes.add(x.clave);
      final c = _candidatas.putIfAbsent(x.clave, _Candidata.new);
      final cpu = x.cpuPct.isFinite ? x.cpuPct : 0.0, priv = x.privBytes / _mb;
      if (c.n == 0) {
        c.cpu = cpu;
        c.priv = priv;
      } else {
        c.cpu += a * (cpu - c.cpu);
        c.priv += a * (priv - c.priv);
      }
      c.n++;
    }
    _candidatas.removeWhere((k, _) => !presentes.contains(k)); // Acotado a las apps de la muestra.

    double ventaja(String k) => _apps.containsKey(k) ? U.ventajaIncumbente : 1.0;
    final claves = _candidatas.keys.toList();
    double cpu(String k) => _candidatas[k]!.cpu * ventaja(k);
    double priv(String k) => _candidatas[k]!.priv * ventaja(k);
    // Empates: decide la otra medida.
    final porCpu = [...claves]..sort((x, y) => cpu(y) != cpu(x) ? cpu(y).compareTo(cpu(x)) : priv(y).compareTo(priv(x)));
    final porPriv = [...claves]..sort((x, y) => priv(y) != priv(x) ? priv(y).compareTo(priv(x)) : cpu(y).compareTo(cpu(x)));
    final top = <String>{};
    for (var i = 0; i < claves.length && top.length < U.appsConBase; i++) {
      top.add(porCpu[i]);
      if (top.length < U.appsConBase) top.add(porPriv[i]);
    }
    _candidatas.forEach((k, c) => c.enTopSeg = top.contains(k) ? c.enTopSeg + seg : 0);

    for (final k in top) {
      if (_apps.containsKey(k)) continue;
      if (_apps.length >= U.appsConBase) {
        if (_candidatas[k]!.enTopSeg < U.admisionApp.inSeconds) continue;
        final v = _victima(top, vista);
        if (v == null) continue;
        _olvidarApp(v);
      }
      _apps[k] = _App(k)..vista = vista;
    }
  }

  String? _victima(Set<String> top, int vista) {
    // Una con una acción en curso consume menos por eso: no pierde su base.
    final fuera = _apps.entries.where((e) => !top.contains(e.key) && !_enCurso.contains(e.key)).toList();
    if (fuera.isEmpty) return null;
    bool protegida(MapEntry<String, _App> e) =>
        vista - e.value.vista < U.protegidaVista.inMilliseconds || (minutos(_sApp(e.key, 'priv')) ?? 0) >= U.protegidaBaseMin;
    final libres = fuera.where((e) => !protegida(e)).toList();
    final lista = libres.isEmpty ? fuera : libres;
    double consumo(String k) => (_candidatas[k]?.cpu ?? 0) + (_candidatas[k]?.priv ?? 0);
    lista.sort((x, y) => x.value.vista != y.value.vista ? x.value.vista.compareTo(y.value.vista) : consumo(x.key).compareTo(consumo(y.key)));
    return lista.first.key;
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
      se.actual = DDSketch(maxCubos: U.maxCubosSketch);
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
  /// Decodifica hasta 168 sketches: no llamarla en cada tick (sí al armar un informe o una vez por minuto).
  DDSketch? historia(String serie, {int horas = U.horasSketch}) {
    final se = _series[serie], max = _horaMax;
    if (se == null || max == null) return null;
    final out = DDSketch(maxCubos: U.maxCubosSketch);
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

  /// Minutos de datos de la serie (null si no existe): una serie con pocos minutos es inmadura y no debería alertar.
  double? minutos(String serie) {
    final e = _series[serie]?.e;
    return e == null ? null : e.segundos / 60;
  }

  /// La serie nació con el aprendizaje global ya terminado: antes de detectar le hace falta su propia base
  /// (min(U.aprendizajeMinHoras, [horasObservadas])).
  bool nacioTarde(String serie) => _series[serie]?.tarde ?? false;

  /// Horas observadas en total (sin los huecos).
  double get horasObservadas => _segObs / 3600;

  /// Media cruda del bin de contexto y franja; null si no tiene datos.
  double? mediaBin(String serie, ContextoBase c, int franja) {
    final b = franja >= 0 && franja < 48 ? _series[serie]?.bins[c.indice * 48 + franja] : null;
    return b == null || b.minutos <= 0 ? null : b.suma / b.minutos;
  }

  /// Fracción del tiempo con la app activa (CPU > U.appActivaCpu); null si no tiene línea base.
  double? fraccionActiva(String clave) {
    final a = _apps[clave];
    return a == null || a.fracN == 0 ? null : a.frac;
  }

  /// Valor esperado por contexto y franja, en las unidades de [valor]:
  /// media_bin·n/(n + n₀) + media_global·n₀/(n + n₀), n en minutos. Sin bin, la media global; null sin datos.
  double? esperado(String serie, ContextoBase c, int franja) {
    final se = _series[serie];
    if (se == null || se.e.n == 0) return null;
    final g = se.e.media;
    final mb = mediaBin(serie, c, franja);
    if (mb == null) return g;
    const n0 = U.shrinkN0;
    final n = se.bins[c.indice * 48 + franja]!.minutos;
    return mb * n / (n + n0) + g * n0 / (n + n0);
  }

  /// Puntaje z de [x] (en las unidades de [valor]) contra la línea base global de la serie (0 sin datos).
  double z(String serie, double x) => _series[serie]?.e.z(x) ?? 0;

  /// La serie está congelada (no aprende).
  bool congelada(String serie) => _congeladas.contains(serie);

  /// Congela (o descongela) la serie: mientras hay una alerta abierta no aprende. Se guarda con el estado.
  void congelar(String serie, bool si) {
    si ? _congeladas.add(serie) : _congeladas.remove(serie);
    _series[serie]?.e.congelada = si;
  }

  /// Las series de estos programas no aprenden mientras dure su acción: tomarían el uso frenado como normal. Reemplaza a
  /// las anteriores.
  void congelarApps(Set<String> claves) => _enCurso = {...claves};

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
    _congeladas.clear();
    _apps.clear();
    _candidatas.clear();
    _minFranja.fillRange(0, 48, 0);
    _segObs = 0;
    _ultima = null;
    _horaMax = null;
  }

  /// Versión (1 byte) + JSON comprimido con zlib. Serializa y comprime todo el estado (cientos de KB a pocos MB):
  /// llamarla una vez por hora (y al cerrar), no en cada tick; la escritura a disco, fuera del isolate de la interfaz.
  Uint8List guardar() {
    final j = <String, Object?>{
      'seg': _segObs,
      'franjas': _minFranja,
      'ultima': _ultima?.millisecondsSinceEpoch,
      'horaMax': _horaMax,
      'cong': _congeladas.toList(),
      'series': {
        for (final e in _series.entries)
          e.key: {
            if (e.value.tarde) 't': true,
            'e': e.value.e.toJson(),
            'b': {for (final b in e.value.bins.entries) '${b.key}': [b.value.suma, b.value.minutos]},
            'h': {
              for (final h in e.value.horas.entries)
                if (h.key != e.value.horaActual || e.value.actual == null) '${h.key}': base64Encode(h.value),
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
      double noNeg(Object? x) => n(x) >= 0 ? n(x) : throw const FormatException('negativo');
      final franjas = (j['franjas'] as List).map(noNeg).toList();
      if (franjas.length != 48) throw const FormatException('franjas');
      final series = <String, _Serie>{};
      final cong = {for (final c in j['cong'] as List) c as String};
      final limite = reloj().millisecondsSinceEpoch ~/ _msHora - U.horasSketch;
      (j['series'] as Map<String, Object?>).forEach((nombre, v) {
        final x = v as Map<String, Object?>;
        final se = _Serie(EwmaRobusta.deJson((x['e'] as Map).cast<String, Object?>(),
            tau: U.tauBase, pisoSigma: _piso(nombre), calentamiento: U.calentamientoBase)
          ..congelada = cong.contains(nombre) || _congeladas.contains(nombre))
          ..tarde = x['t'] == true;
        (x['b'] as Map<String, Object?>).forEach((k, p) {
          final clave = int.parse(k), l = p as List;
          final minutos = noNeg(l[1]);
          if (clave < 0 || clave >= 8 * 48 || minutos > U.topeMinutosBin) throw const FormatException('bin');
          se.bins[clave] = _Bin()
            ..suma = n(l[0])
            ..minutos = minutos;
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
        apps[k] = _App(k)
          ..frac = n(l[0]).clamp(0.0, 1.0).toDouble()
          ..fracN = (l[1] as num).toInt()
          ..vista = (l[2] as num).toInt();
      });
      if (apps.length > U.appsConBase) throw const FormatException('apps');
      // Series de apps sin su app (estado inconsistente): se descartan.
      series.removeWhere((k, _) => k.startsWith('app:') && !apps.keys.any((a) => k == _sApp(a, 'cpu') || k == _sApp(a, 'priv')));
      final seg = noNeg(j['seg']);
      final ultima = j['ultima'] as int?;
      _series.addAll(series);
      _apps.addAll(apps);
      _congeladas.addAll(cong);
      _minFranja.setAll(0, franjas);
      _segObs = seg;
      _ultima = ultima == null ? null : DateTime.fromMillisecondsSinceEpoch(ultima);
      // Una hora guardada en el futuro (reloj adelantado) no puede podar los sketches buenos: tope, la hora actual + 1.
      final hm = j['horaMax'] as int?, tope = reloj().millisecondsSinceEpoch ~/ _msHora + 1;
      _horaMax = hm == null ? null : math.min(hm, tope);
    } catch (_) {
      _vaciar();
    }
  }
}
