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
/// |x − mediana| > k·1,4826·max(MAD, [pisoMad]). Con MAD = 0 (serie casi constante) cualquier escalón chico sería un
/// «pico»: conviene pasar como [pisoMad] el piso de σ de la serie.
List<double> hampel(List<double> v, {int ventana = 7, double k = 3, double pisoMad = 0}) {
  final medio = ventana ~/ 2;
  final out = [...v];
  for (var i = 0; i < v.length; i++) {
    final w = v.sublist(math.max(0, i - medio), math.min(v.length, i + medio + 1));
    final med = mediana(w);
    final mad = mediana([for (final x in w) (x - med).abs()]);
    if ((v[i] - med).abs() > k * 1.4826 * math.max(mad, pisoMad)) out[i] = med;
  }
  return out;
}

/// Media y varianza con ponderación exponencial (Welford/West) y entrada recortada a media ± 3·σ (Huber).
/// α = 1 − e^(−dt/τ); σ nunca baja de [pisoSigma]. Los valores no finitos se ignoran.
/// Calentamiento: mientras haya menos de [calentamiento] de datos, α_ef = max(α, 1/(n + 1)) y sin recorte (Welford
/// puro), así la primera muestra no fija la media durante horas.
class EwmaRobusta {
  final Duration tau, calentamiento;
  final double pisoSigma;

  /// Recorte de Huber en sigmas.
  static const k = 3.0;
  double _m = 0, _v = 0, _seg = 0;
  int _n = 0;

  /// Mientras hay una alerta abierta la línea base no aprende.
  bool congelada = false;
  EwmaRobusta({required this.tau, required this.pisoSigma, this.calentamiento = const Duration(minutes: 30)});

  /// Lanza [FormatException] si el estado no es válido.
  factory EwmaRobusta.deJson(Map<String, Object?> j, {required Duration tau, required double pisoSigma, Duration calentamiento = const Duration(minutes: 30)}) {
    final e = EwmaRobusta(tau: tau, pisoSigma: pisoSigma, calentamiento: calentamiento);
    final m = j['m'], v = j['v'], n = j['n'], s = j['s'];
    if (m is! num || v is! num || n is! num || s is! num || !m.isFinite || !v.isFinite || v < 0 || n < 0 || !s.isFinite || s < 0) {
      throw const FormatException('EwmaRobusta inválida');
    }
    e._m = m.toDouble();
    e._v = v.toDouble();
    e._n = n.toInt();
    e._seg = s.toDouble();
    return e;
  }

  /// Muestras recibidas (0: sin datos).
  int get n => _n;

  /// Segundos de datos recibidos (suma de los dt de las muestras aceptadas).
  double get segundos => _seg;
  bool get calentando => _seg < calentamiento.inMicroseconds / 1e6;
  double get media => _m;
  double get sigma => math.max(math.sqrt(_v), pisoSigma);

  /// Valor recortado a media ± k·σ (sin datos, el mismo valor).
  double recortar(double x) => _n == 0 ? x : x.clamp(_m - k * sigma, _m + k * sigma).toDouble();

  void agregar(double x, Duration dt) {
    if (congelada || !x.isFinite) return;
    final seg = dt.inMicroseconds / 1e6, t = tau.inMicroseconds / 1e6;
    if (_n == 0) {
      _m = x;
      _v = 0;
      _n = 1;
      _seg = math.max(0, seg);
      return;
    }
    if (seg <= 0 || t <= 0) return;
    final alfa = 1 - math.exp(-seg / t);
    final cal = calentando;
    final a = cal ? math.max(alfa, 1 / (_n + 1)) : alfa;
    final d = (cal ? x : recortar(x)) - _m;
    _m += a * d;
    _v = (1 - a) * (_v + a * d * d);
    _n++;
    _seg += seg;
  }

  /// Puntaje z; 0 sin datos o con x no finito.
  double z(double x) => _n == 0 || !x.isFinite ? 0 : (x - _m) / sigma;

  Map<String, num> toJson() => {'m': _m, 'v': _v, 'n': _n, 's': _seg};
}

/// DDSketch (Masson et al., 2019): cuantiles con error relativo α, fusionable. Índice ⌈log(x)/log γ⌉ con
/// γ = (1 + α)/(1 − α); los valores menores que [minimo] (ceros, negativos) van a un contador aparte y valen 0.
/// Con más de [maxCubos] cubos se juntan los más bajos (la cola baja pierde precisión; la alta, nunca).
class DDSketch {
  static const _version = 2;
  final double alfa, minimo;
  final int maxCubos;
  final double _logGamma;
  final _cubos = <int, int>{};
  int _ceros = 0, _n = 0;
  DDSketch({this.alfa = 0.02, this.minimo = 0.1, this.maxCubos = 2048}) : _logGamma = math.log((1 + alfa) / (1 - alfa));

  int get cubos => _cubos.length;

  void _colapsar() {
    if (_cubos.length <= maxCubos) return;
    final claves = _cubos.keys.toList()..sort();
    final sobran = claves.length - maxCubos, destino = claves[sobran];
    for (var j = 0; j < sobran; j++) {
      _cubos[destino] = _cubos[destino]! + _cubos.remove(claves[j])!;
    }
  }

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
    _colapsar();
  }

  void fusionar(DDSketch o) {
    if (o.alfa != alfa || o.minimo != minimo) throw ArgumentError('DDSketch con otros parámetros');
    _n += o._n;
    _ceros += o._ceros;
    o._cubos.forEach((i, c) => _cubos[i] = (_cubos[i] ?? 0) + c);
    _colapsar();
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

  /// Versión, α, mínimo, máximo de cubos, ceros, cantidad de cubos y pares (índice, cuenta).
  Uint8List aBytes() {
    final b = ByteData(_cab + _cubos.length * 8);
    var o = 0;
    b.setUint8(o, _version);
    o += 1;
    b.setFloat64(o, alfa);
    o += 8;
    b.setFloat64(o, minimo);
    o += 8;
    b.setUint32(o, maxCubos);
    o += 4;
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
  static const _cab = 1 + 8 + 8 + 4 + 4 + 4;

  factory DDSketch.deBytes(Uint8List bytes) {
    final b = ByteData.sublistView(bytes);
    if (bytes.length < _cab || b.getUint8(0) != _version) throw const FormatException('DDSketch inválido');
    final alfa = b.getFloat64(1), minimo = b.getFloat64(9), max = b.getUint32(17);
    if (!(alfa > 0 && alfa < 1) || !minimo.isFinite || minimo <= 0 || max < 1) throw const FormatException('DDSketch inválido');
    final s = DDSketch(alfa: alfa, minimo: minimo, maxCubos: max);
    s._ceros = b.getUint32(21);
    final nc = b.getUint32(25);
    if (nc > max || bytes.length != _cab + nc * 8) throw const FormatException('DDSketch inválido');
    s._n = s._ceros;
    for (var j = 0; j < nc; j++) {
      final c = b.getUint32(_cab + j * 8 + 4);
      s._cubos[b.getInt32(_cab + j * 8)] = c;
      s._n += c;
    }
    return s;
  }
}

/// Distribución normal estándar acumulada (Abramowitz y Stegun 7.1.26 sobre erf; error < 1,5e-7).
double normalCdf(double z) {
  if (z.isNaN) return 0.5;
  final x = z.abs() / math.sqrt2;
  final t = 1 / (1 + 0.3275911 * x);
  final erf = 1 - ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * math.exp(-x * x);
  return z >= 0 ? 0.5 * (1 + erf) : 0.5 * (1 - erf);
}

/// Cuantil de la normal estándar (aproximación racional de Acklam; error relativo < 1,2e-9). p fuera de (0, 1) se
/// recorta.
double normalInv(double p) {
  const a = [-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02, 1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00];
  const b = [-5.447609879822406e+01, 1.615858368580409e+02, -1.556989798598866e+02, 6.680131188771972e+01, -1.328068155288572e+01];
  const c = [-7.784894002430293e-03, -3.223964580411365e-01, -2.400758277161838e+00, -2.549732539343734e+00, 4.374664141464968e+00, 2.938163982698783e+00];
  const d = [7.784695709041462e-03, 3.224671290700398e-01, 2.445134137142996e+00, 3.754408661907416e+00];
  final q0 = p.isNaN ? 0.5 : p.clamp(1e-12, 1 - 1e-12).toDouble();
  const bajo = 0.02425;
  if (q0 < bajo || q0 > 1 - bajo) {
    final q = math.sqrt(-2 * math.log(q0 < bajo ? q0 : 1 - q0));
    final v = (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) / ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1);
    return q0 < bajo ? v : -v;
  }
  final q = q0 - 0.5, r = q * q;
  return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q /
      (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1);
}

/// Rangos (desde 1) con empates promediados.
List<double> rangos(List<double> v) {
  final idx = List.generate(v.length, (i) => i)..sort((a, b) => v[a].compareTo(v[b]));
  final r = List<double>.filled(v.length, 0);
  var i = 0;
  while (i < idx.length) {
    var j = i;
    while (j + 1 < idx.length && v[idx[j + 1]] == v[idx[i]]) {
      j++;
    }
    final prom = (i + j) / 2 + 1;
    for (var k = i; k <= j; k++) {
      r[idx[k]] = prom;
    }
    i = j + 1;
  }
  return r;
}

/// Mann–Kendall con la varianza de S (con corrección por empates y, si se pide, por autocorrelación).
({double s, double varianza, double z, double p}) mannKendallCompleto(List<double> y, {bool corregirAutocorrelacion = true}) {
  final n = y.length;
  if (n < 3) return (s: 0, varianza: 0, z: 0, p: 1);
  var s = 0.0;
  for (var i = 0; i < n - 1; i++) {
    for (var j = i + 1; j < n; j++) {
      final d = y[j] - y[i];
      if (d > 0) {
        s++;
      } else if (d < 0) {
        s--;
      }
    }
  }
  // Empates: Σ t(t−1)(2t+5) sobre los grupos de valores iguales.
  final orden = [...y]..sort();
  var empates = 0.0;
  for (var i = 0; i < n;) {
    var j = i;
    while (j + 1 < n && orden[j + 1] == orden[i]) {
      j++;
    }
    final t = (j - i + 1).toDouble();
    if (t > 1) empates += t * (t - 1) * (2 * t + 5);
    i = j + 1;
  }
  var varianza = (n * (n - 1) * (2 * n + 5) - empates) / 18;
  if (corregirAutocorrelacion) varianza *= _factorHamedRao(y);
  if (!(varianza > 0)) return (s: s, varianza: 0, z: 0, p: 1);
  final sd = math.sqrt(varianza);
  final z = s > 0 ? (s - 1) / sd : s < 0 ? (s + 1) / sd : 0.0;
  return (s: s, varianza: varianza, z: z, p: (2 * (1 - normalCdf(z.abs()))).clamp(0.0, 1.0).toDouble());
}

/// Factor n/n* de Hamed y Rao (1998): sobre los rangos de la serie sin la tendencia de Sen, suma las autocorrelaciones
/// significativas (|ρ_k| > z_{0,975}/√n). 1 si no se puede calcular.
double _factorHamedRao(List<double> y) {
  final n = y.length;
  final x = [for (var i = 0; i < n; i++) i.toDouble()];
  final b = theilSen(x, y).pendiente;
  final r = rangos([for (var i = 0; i < n; i++) y[i] - b * i]);
  final media = (n + 1) / 2;
  var den = 0.0;
  for (final v in r) {
    den += (v - media) * (v - media);
  }
  if (!(den > 0)) return 1;
  final limite = 1.959963984540054 / math.sqrt(n);
  var suma = 0.0;
  for (var k = 1; k < n - 2; k++) {
    var num = 0.0;
    for (var i = 0; i + k < n; i++) {
      num += (r[i] - media) * (r[i + k] - media);
    }
    final rho = num / den;
    if (rho.abs() > limite) suma += (n - k) * (n - k - 1) * (n - k - 2) * rho;
  }
  final f = 1 + 2 / (n * (n - 1) * (n - 2)) * suma;
  return f.isFinite && f > 0 ? f : 1;
}

/// Prueba de tendencia de Mann–Kendall: S, z y p de dos colas. Con [corregirAutocorrelacion], varianza de Hamed–Rao
/// (sin ella, una serie autocorrelacionada sin tendencia da p chicos falsos).
({double s, double z, double p}) mannKendall(List<double> y, {bool corregirAutocorrelacion = true}) {
  final r = mannKendallCompleto(y, corregirAutocorrelacion: corregirAutocorrelacion);
  return (s: r.s, z: r.z, p: r.p);
}

/// Pendientes de a pares (x distinta), ordenadas.
List<double> pendientesOrdenadas(List<double> x, List<double> y) {
  final n = math.min(x.length, y.length);
  final out = <double>[];
  for (var i = 0; i < n; i++) {
    for (var j = i + 1; j < n; j++) {
      final dx = x[j] - x[i];
      if (dx != 0) out.add((y[j] - y[i]) / dx);
    }
  }
  return out..sort();
}

/// Regresión lineal por mínimos cuadrados: pendiente y R² (0 sin varianza).
({double pendiente, double r2}) regresion(List<double> x, List<double> y) {
  final n = math.min(x.length, y.length);
  if (n < 2) return (pendiente: 0, r2: 0);
  var mx = 0.0, my = 0.0;
  for (var i = 0; i < n; i++) {
    mx += x[i];
    my += y[i];
  }
  mx /= n;
  my /= n;
  var sxx = 0.0, sxy = 0.0, syy = 0.0;
  for (var i = 0; i < n; i++) {
    sxx += (x[i] - mx) * (x[i] - mx);
    sxy += (x[i] - mx) * (y[i] - my);
    syy += (y[i] - my) * (y[i] - my);
  }
  if (!(sxx > 0)) return (pendiente: 0, r2: 0);
  return (pendiente: sxy / sxx, r2: syy > 0 ? sxy * sxy / (sxx * syy) : 0);
}

/// Mann–Kendall con preblanqueo libre de tendencia (TFPW, Yue et al. 2002): se quita la tendencia de Sen, se quita el
/// AR(1) de lag 1 del residuo, se vuelve a sumar la tendencia y se corre la prueba sin corrección.
({double s, double z, double p}) mannKendallTfpw(List<double> y) {
  final n = y.length;
  if (n < 4) return mannKendall(y, corregirAutocorrelacion: false);
  final x = [for (var i = 0; i < n; i++) i.toDouble()];
  final b = theilSen(x, y).pendiente;
  final d = [for (var i = 0; i < n; i++) y[i] - b * i];
  final m = d.reduce((a, c) => a + c) / n;
  var num = 0.0, den = 0.0;
  for (var i = 0; i < n; i++) {
    den += (d[i] - m) * (d[i] - m);
    if (i + 1 < n) num += (d[i] - m) * (d[i + 1] - m);
  }
  final r1 = den > 0 ? num / den : 0.0;
  return mannKendall([for (var i = 1; i < n; i++) d[i] - r1 * d[i - 1] + b * i], corregirAutocorrelacion: false);
}
