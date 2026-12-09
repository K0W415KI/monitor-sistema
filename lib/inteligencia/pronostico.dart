// Pronosticadores livianos (investigación 07 §1, §2 y §4): ETS con tendencia amortiguada, intervalos con Adaptive
// Conformal Inference y mínimos cuadrados recursivos con olvido para el modelo térmico.

import 'dart:math' as math;

import 'estadistica.dart';
import 'umbrales.dart';

/// Suavizado exponencial (A,Ad,N): nivel y tendencia amortiguada por φ (Gardner y McKenzie, 1985). O(1) por dato.
class EtsAmortiguado {
  EtsAmortiguado({this.alfa = 0.3, this.beta = 0.05, this.phi = 0.98});

  final double alfa, beta, phi;
  double _nivel = 0, _tendencia = 0;
  int _n = 0;

  int get n => _n;

  /// Los valores no finitos se ignoran. Con dos datos la tendencia arranca en su diferencia.
  void agregar(double y) {
    if (!y.isFinite) return;
    if (_n == 0) {
      _nivel = y;
    } else if (_n == 1) {
      _tendencia = y - _nivel;
      _nivel = y;
    } else {
      final anterior = _nivel;
      _nivel = alfa * y + (1 - alfa) * (anterior + phi * _tendencia);
      _tendencia = beta * (_nivel - anterior) + (1 - beta) * phi * _tendencia;
    }
    _n++;
  }

  /// Varianza del error a [h] pasos en unidades de σ² a un paso (Hyndman et al. 2008, tabla 6.1, ETS(A,Ad,N)):
  /// 1 + Σ_{j=1}^{h−1} c_j², con c_j = α + αβ·(φ + … + φ^j) (β de la forma de corrección de errores = αβ de Holt).
  double varianzaRelativa(int h) {
    var v = 1.0, fj = 0.0, f = 1.0;
    for (var j = 1; j < h; j++) {
      f *= phi;
      fj += f;
      final c = alfa + alfa * beta * fj;
      v += c * c;
    }
    return v;
  }

  /// Pronóstico a [h] pasos: nivel + (φ + φ² + … + φ^h)·tendencia. Sin datos, 0.
  double pronostico(int h) {
    var suma = 0.0, f = 1.0;
    for (var i = 0; i < h; i++) {
      f *= phi;
      suma += f;
    }
    return _nivel + suma * _tendencia;
  }
}

/// Adaptive Conformal Inference (Gibbs y Candès, 2021): α_{t+1} = α_t + γ(α − err_t), con err_t = 1 si el valor real
/// quedó fuera de la banda p10–p90. [escala] multiplica el ancho de la banda: > 1 si la banda viene quedando corta.
class Aci {
  Aci({this.objetivo = 0.8, this.gamma = 0.005, this.tamBuffer = 200}) : _alfa = 1 - objetivo;

  /// Cobertura buscada de la banda (0,8: entre p10 y p90).
  final double objetivo, gamma;
  final int tamBuffer;
  double _alfa;
  final _errores = <bool>[];

  /// Registros desde siempre y cuántos había en el último [empujar] (para empujar sólo con datos nuevos).
  int _total = 0, _marca = 0;

  /// Topes de la escala: una banda nunca se ensancha más de [escalaMax] ni se achica por debajo de [escalaMin] (nunca
  /// queda en ancho 0) [propuesta].
  static const escalaMax = 5.0;
  static const escalaMin = 0.25;

  void registrar(double real, double p10, double p90) {
    if (!real.isFinite || !p10.isFinite || !p90.isFinite) return;
    final err = real < math.min(p10, p90) || real > math.max(p10, p90);
    _alfa += gamma * ((1 - objetivo) - (err ? 1 : 0));
    _errores.add(err);
    _total++;
    if (_errores.length > tamBuffer) _errores.removeAt(0);
  }

  /// Empujón de la autoevaluación nocturna: α se mueve una sola vez hacia la [cobertura] medida, a lo sumo
  /// U.empujeAciMax (cobertura baja → α baja → banda más ancha). No toca el buffer ni reinicia nada; marca los
  /// registros hasta acá como ya usados ([nuevos] vuelve a 0).
  void empujar(double cobertura) {
    if (!cobertura.isFinite) return;
    _alfa = (_alfa + (cobertura - objetivo).clamp(-U.empujeAciMax, U.empujeAciMax)).clamp(0.0, 1.0).toDouble();
    _marca = _total;
  }

  /// Registros agregados desde el último [empujar] (o desde siempre).
  int get nuevos => _total - _marca;

  /// Cobertura de los últimos [k] registros del buffer (null sin registros).
  double? coberturaUltimos(int k) {
    final n = math.min(k, _errores.length);
    if (n <= 0) return null;
    return _errores.sublist(_errores.length - n).where((e) => !e).length / n;
  }

  Map<String, Object> toJson() => {'a': _alfa, 'e': [for (final e in _errores) e ? 1 : 0], 'n': _total, 'm': _marca};

  /// Null si [j] no tiene la forma de [toJson].
  static Aci? deJson(Object? j) {
    if (j is! Map) return null;
    final a = j['a'], e = j['e'];
    if (a is! num || !a.isFinite || e is! List) return null;
    final x = Aci().._alfa = a.toDouble();
    for (final v in e) {
      if (v is num) x._errores.add(v != 0);
    }
    // Un JSON anterior no tiene los contadores: todo lo del buffer cuenta como nuevo.
    final n = j['n'], m = j['m'];
    x._total = n is int && n >= e.length ? n : e.length;
    x._marca = m is int ? m.clamp(0, x._total) : 0;
    if (x._errores.length > x.tamBuffer) x._errores.removeRange(0, x._errores.length - x.tamBuffer);
    return x;
  }

  /// Registros en el buffer (bandas verificadas, a lo sumo [tamBuffer]).
  int get registros => _errores.length;

  /// Cobertura empírica de los últimos [tamBuffer] registros (null sin registros).
  double? get cobertura => _errores.isEmpty ? null : _errores.where((e) => !e).length / _errores.length;

  /// z(1 − α_t/2) / z(1 − α/2): la banda nominal de 80 % escalada para cubrir lo que viene cubriendo de menos o de más.
  double get escala {
    final base = normalInv(1 - (1 - objetivo) / 2);
    if (_alfa <= 0) return escalaMax;
    if (_alfa >= 1) return escalaMin;
    return (normalInv(1 - _alfa / 2) / base).clamp(escalaMin, escalaMax).toDouble();
  }
}

/// Mínimos cuadrados recursivos con factor de olvido λ: y ≈ θ·x.
class Rls {
  Rls(this.n, {this.lambda = 0.995, double p0 = 1e6})
      : _theta = List.filled(n, 0.0),
        _p = List.generate(n, (i) => List.generate(n, (j) => i == j ? p0 : 0.0));

  final int n;
  final double lambda;
  final List<double> _theta;
  final List<List<double>> _p;
  int _datos = 0;

  int get datos => _datos;

  List<double> get theta => List.unmodifiable(_theta);

  void agregar(List<double> x, double y) {
    if (x.length != n || !y.isFinite || x.any((v) => !v.isFinite)) return;
    final px = List.generate(n, (i) {
      var s = 0.0;
      for (var j = 0; j < n; j++) {
        s += _p[i][j] * x[j];
      }
      return s;
    });
    var den = lambda;
    for (var i = 0; i < n; i++) {
      den += x[i] * px[i];
    }
    if (!(den > 0) || !den.isFinite) return;
    final k = [for (final v in px) v / den];
    final e = y - predecir(x);
    for (var i = 0; i < n; i++) {
      _theta[i] += k[i] * e;
    }
    // P = (P − k·xᵀP) / λ, simétrica.
    for (var i = 0; i < n; i++) {
      for (var j = 0; j < n; j++) {
        _p[i][j] = (_p[i][j] - k[i] * px[j]) / lambda;
      }
    }
    _datos++;
  }

  double predecir(List<double> x) {
    var s = 0.0;
    for (var i = 0; i < n && i < x.length; i++) {
      s += _theta[i] * x[i];
    }
    return s;
  }
}
