// Estadística robusta sin dependencias: mediana, percentil, Theil–Sen, Hampel, EWMA robusta y DDSketch.

import 'dart:math' as math;
import 'dart:typed_data';

double mediana(List<double> v) => percentil(v, 0.5);

/// Percentil [p] (0 a 1) con interpolación lineal; 0 si la lista está vacía.
double percentil(List<double> v, double p) {
  if (v.isEmpty) return 0;
  final s = [...v]..sort();
  final pos = p.clamp(0.0, 1.0) * (s.length - 1);
  final i = pos.floor(), f = pos - i;
  return i + 1 < s.length ? s[i] + (s[i + 1] - s[i]) * f : s[i];
}

/// Recta de Theil–Sen: pendiente = mediana de las pendientes entre pares con x distinta; ordenada = mediana de y − pendiente·x.
({double pendiente, double ordenada}) theilSen(List<double> x, List<double> y) {
  final n = x.length < y.length ? x.length : y.length;
  final pend = <double>[];
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      final dx = x[j] - x[i];
      if (dx != 0) pend.add((y[j] - y[i]) / dx);
    }
  }
  if (pend.isEmpty) return (pendiente: 0, ordenada: n == 0 ? 0 : mediana(y.sublist(0, n)));
  final a = mediana(pend);
  return (pendiente: a, ordenada: mediana([for (var i = 0; i < n; i++) y[i] - a * x[i]]));
}

/// Filtro de Hampel: reemplaza por la mediana de la ventana centrada (recortada en los bordes) cada valor con
/// |x − mediana| > k·1,4826·MAD.
List<double> hampel(List<double> v, {int ventana = 7, double k = 3}) {
  final medio = ventana ~/ 2;
  final out = [...v];
  for (var i = 0; i < v.length; i++) {
    final w = v.sublist(math.max(0, i - medio), math.min(v.length, i + medio + 1));
    final med = mediana(w);
    final mad = mediana([for (final x in w) (x - med).abs()]);
    if ((v[i] - med).abs() > k * 1.4826 * mad) out[i] = med;
  }
  return out;
}

/// Media y varianza con ponderación exponencial (Welford/West) y entrada recortada a media ± 3·σ (Huber).
/// α = 1 − e^(−dt/τ); σ nunca baja de [pisoSigma]. Los valores no finitos se ignoran.
class EwmaRobusta {
  final Duration tau;
  final double pisoSigma;

  /// Recorte de Huber en sigmas.
  static const k = 3.0;
  double _m = 0, _v = 0;
  int _n = 0;

  /// Mientras hay una alerta abierta la línea base no aprende.
  bool congelada = false;
  EwmaRobusta({required this.tau, required this.pisoSigma});

  factory EwmaRobusta.deJson(Map<String, Object?> j, {required Duration tau, required double pisoSigma}) {
    final e = EwmaRobusta(tau: tau, pisoSigma: pisoSigma);
    final m = j['m'], v = j['v'], n = j['n'];
    if (m is num && v is num && n is num && m.isFinite && v.isFinite && v >= 0 && n >= 0) {
      e._m = m.toDouble();
      e._v = v.toDouble();
      e._n = n.toInt();
    }
    return e;
  }

  /// Muestras recibidas (0: sin datos).
  int get n => _n;
  double get media => _m;
  double get sigma => math.max(math.sqrt(_v), pisoSigma);

  /// Valor recortado a media ± k·σ (sin datos, el mismo valor).
  double recortar(double x) => _n == 0 ? x : x.clamp(_m - k * sigma, _m + k * sigma).toDouble();

  void agregar(double x, Duration dt) {
    if (congelada || !x.isFinite) return;
    if (_n == 0) {
      _m = x;
      _v = 0;
      _n = 1;
      return;
    }
    final seg = dt.inMicroseconds / 1e6, t = tau.inMicroseconds / 1e6;
    if (seg <= 0 || t <= 0) return;
    final a = 1 - math.exp(-seg / t);
    final d = recortar(x) - _m;
    _m += a * d;
    _v = (1 - a) * (_v + a * d * d);
    _n++;
  }

  /// Puntaje z; 0 sin datos o con x no finito.
  double z(double x) => _n == 0 || !x.isFinite ? 0 : (x - _m) / sigma;

  Map<String, num> toJson() => {'m': _m, 'v': _v, 'n': _n};
}

/// DDSketch (Masson et al., 2019): cuantiles con error relativo α, fusionable. Índice ⌈log(x)/log γ⌉ con
/// γ = (1 + α)/(1 − α); los valores menores que [minimo] (ceros, negativos) van a un contador aparte y valen 0.
class DDSketch {
  static const _version = 1;
  final double alfa, minimo;
  final double _logGamma;
  final _cubos = <int, int>{};
  int _ceros = 0, _n = 0;
  DDSketch({this.alfa = 0.02, this.minimo = 0.1}) : _logGamma = math.log((1 + alfa) / (1 - alfa));

  int get n => _n;

  void agregar(double x) {
    if (x.isNaN || x.isInfinite) return;
    _n++;
    if (x < minimo) {
      _ceros++;
      return;
    }
    final i = (math.log(x) / _logGamma).ceil();
    _cubos[i] = (_cubos[i] ?? 0) + 1;
  }

  void fusionar(DDSketch o) {
    if (o.alfa != alfa || o.minimo != minimo) throw ArgumentError('DDSketch con otros parámetros');
    _n += o._n;
    _ceros += o._ceros;
    o._cubos.forEach((i, c) => _cubos[i] = (_cubos[i] ?? 0) + c);
  }

  /// Cuantil q (0 a 1); 0 si está vacío.
  double cuantil(double q) {
    if (_n == 0) return 0;
    final rango = (q.isNaN ? 0.5 : q.clamp(0.0, 1.0)) * (_n - 1);
    var acum = _ceros;
    if (acum > rango) return 0;
    final g = math.exp(_logGamma);
    final claves = _cubos.keys.toList()..sort();
    for (final i in claves) {
      acum += _cubos[i]!;
      if (acum > rango) return 2 * math.exp(i * _logGamma) / (g + 1);
    }
    return 2 * math.exp(claves.last * _logGamma) / (g + 1);
  }

  /// Versión, α, mínimo, ceros, cantidad de cubos y pares (índice, cuenta).
  Uint8List aBytes() {
    final b = ByteData(1 + 8 + 8 + 4 + 4 + _cubos.length * 8);
    var o = 0;
    b.setUint8(o, _version);
    o += 1;
    b.setFloat64(o, alfa);
    o += 8;
    b.setFloat64(o, minimo);
    o += 8;
    b.setUint32(o, _ceros);
    o += 4;
    b.setUint32(o, _cubos.length);
    o += 4;
    _cubos.forEach((i, c) {
      b.setInt32(o, i);
      b.setUint32(o + 4, c);
      o += 8;
    });
    return b.buffer.asUint8List();
  }

  /// Lanza [FormatException] si los bytes no son de esta versión o están cortados.
  factory DDSketch.deBytes(Uint8List bytes) {
    final b = ByteData.sublistView(bytes);
    if (bytes.length < 25 || b.getUint8(0) != _version) throw const FormatException('DDSketch inválido');
    final alfa = b.getFloat64(1), minimo = b.getFloat64(9);
    if (!(alfa > 0 && alfa < 1) || !minimo.isFinite || minimo <= 0) throw const FormatException('DDSketch inválido');
    final s = DDSketch(alfa: alfa, minimo: minimo);
    s._ceros = b.getUint32(17);
    final nc = b.getUint32(21);
    if (bytes.length != 25 + nc * 8) throw const FormatException('DDSketch inválido');
    s._n = s._ceros;
    for (var j = 0; j < nc; j++) {
      final c = b.getUint32(25 + j * 8 + 4);
      s._cubos[b.getInt32(25 + j * 8)] = c;
      s._n += c;
    }
    return s;
  }
}
