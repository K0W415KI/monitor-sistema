// Estadística robusta sin dependencias: mediana, percentil y pendiente de Theil–Sen.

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
