// Rollups de series (investigación 10 §2): cada cubeta guarda cuenta, suma, suma de cuadrados, mínimo, máximo y último,
// así la media y la varianza se fusionan exactas. Una cubeta con menos de la mitad de las muestras esperadas queda
// incompleta (idea de RRDtool `xff` 0,5) y un hueco no se rellena con ceros: simplemente no hay cubeta.
import 'dart:math' as math;

/// Niveles de los segmentos (byte de nivel del encabezado).
abstract final class Niveles {
  static const crudo = 0, minuto = 1, hora = 2;
}

class Cubeta {
  Cubeta();

  Cubeta.de(this.n, this.suma, this.sumaCuad, this.min, this.max, this.ultimo, {this.incompleta = false});

  /// Inversa de [toList]; null si la lista no tiene la forma esperada.
  static Cubeta? desdeLista(List<num> l) {
    if (l.length < 7) return null;
    return Cubeta.de(l[0].toInt(), l[1].toDouble(), l[2].toDouble(), l[3].toDouble(), l[4].toDouble(), l[5].toDouble(),
        incompleta: l[6] != 0);
  }

  int n = 0;
  double suma = 0, sumaCuad = 0, min = double.infinity, max = double.negativeInfinity, ultimo = double.nan;
  bool incompleta = false;

  void agregar(double v) {
    if (!v.isFinite) return;
    n++;
    suma += v;
    sumaCuad += v * v;
    if (v < min) min = v;
    if (v > max) max = v;
    ultimo = v;
  }

  /// Suma [o] a esta cubeta; [o] se toma como posterior (su último pasa a ser el último).
  void fusionar(Cubeta o) {
    if (o.n == 0) return;
    n += o.n;
    suma += o.suma;
    sumaCuad += o.sumaCuad;
    if (o.min < min) min = o.min;
    if (o.max > max) max = o.max;
    ultimo = o.ultimo;
  }

  double get media => n == 0 ? double.nan : suma / n;

  /// Varianza poblacional.
  double get varianza {
    if (n == 0) return double.nan;
    final m = suma / n;
    return math.max(0, sumaCuad / n - m * m);
  }

  /// `[n, suma, sumaCuad, min, max, ultimo, incompleta]`.
  List<num> toList() => [n, suma, sumaCuad, min, max, ultimo, incompleta ? 1 : 0];
}

class Rollup {
  /// [esperadas]: muestras que entran en una cubeta completa (por omisión, una cada 2 s).
  /// [maxAbiertas]: tope de cubetas abiertas (si no se pueden escribir por mucho tiempo, se olvidan las más viejas).
  Rollup(this.paso, {int? esperadas, this.maxAbiertas = 1440}) : esperadas = esperadas ?? paso.inSeconds ~/ 2;

  final Duration paso;
  final int esperadas, maxAbiertas;

  void _podar() {
    while (_abiertas.length > maxAbiertas) {
      _abiertas.remove(_abiertas.keys.reduce((a, b) => a < b ? a : b));
    }
  }

  /// Cubetas abiertas por inicio (ms desde la época).
  final _abiertas = <int, Map<String, Cubeta>>{};

  int inicioDe(DateTime t) {
    final p = paso.inMilliseconds;
    final ms = t.millisecondsSinceEpoch;
    // Las cubetas de 1 h y de 1 min se alinean a la hora local (el desfasaje horario es múltiplo de 15 min).
    final off = paso.inMinutes >= 60 ? t.timeZoneOffset.inMilliseconds : 0;
    return ((ms + off) ~/ p) * p - off;
  }

  /// Agrega una muestra; los valores null o no finitos no cuentan.
  void agregar(DateTime t, Map<String, double?> v) {
    final c = _abiertas.putIfAbsent(inicioDe(t), () => {});
    for (final MapEntry(:key, :value) in v.entries) {
      if (value == null || !value.isFinite) continue;
      c.putIfAbsent(key, Cubeta.new).agregar(value);
    }
    _podar();
  }

  /// Agrega cubetas ya armadas (por ejemplo, las de 1 min para rearmar la hora).
  void agregarCubetas(DateTime t, Map<String, Cubeta> v) {
    final c = _abiertas.putIfAbsent(inicioDe(t), () => {});
    for (final MapEntry(:key, :value) in v.entries) {
      c.putIfAbsent(key, Cubeta.new).fusionar(value);
    }
    _podar();
  }

  bool get vacio => _abiertas.isEmpty;

  /// Cierra y devuelve, en orden, las cubetas que terminan a más tardar en [t].
  List<(DateTime, Map<String, Cubeta>)> cerrarHasta(DateTime t) {
    final lim = t.millisecondsSinceEpoch, p = paso.inMilliseconds;
    final listos = [for (final k in _abiertas.keys) if (k + p <= lim) k]..sort();
    return [for (final k in listos) (DateTime.fromMillisecondsSinceEpoch(k), _cerrar(_abiertas.remove(k)!))];
  }

  /// Cierra todas las cubetas, también la que está en curso.
  List<(DateTime, Map<String, Cubeta>)> cerrarTodo() {
    final ks = _abiertas.keys.toList()..sort();
    return [for (final k in ks) (DateTime.fromMillisecondsSinceEpoch(k), _cerrar(_abiertas.remove(k)!))];
  }

  Map<String, Cubeta> _cerrar(Map<String, Cubeta> c) {
    for (final x in c.values) {
      x.incompleta = x.n < 0.5 * esperadas;
    }
    return c;
  }
}
