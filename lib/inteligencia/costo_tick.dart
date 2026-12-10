// Registro del costo real de cada tick del motor (diagnóstico MONITOR_PERF=1): un anillo de enteros de tamaño fijo, así
// la memoria no crece aunque nadie lo lea (ventana oculta, diagnóstico apagado).
import 'dart:typed_data';

/// Resumen de los ticks anotados desde la última toma (µs).
typedef ResumenCostos = ({int n, int p50, int p99, int max});

class CostosTick {
  CostosTick({int capacidad = 256}) : _v = Int32List(capacidad);

  final Int32List _v;
  int _i = 0, _n = 0;

  /// Anota la duración de un tick (se pierden las más viejas pasada la capacidad).
  void anotar(Duration d) {
    final us = d.inMicroseconds;
    _v[_i] = us > 0x7fffffff ? 0x7fffffff : us;
    _i = (_i + 1) % _v.length;
    if (_n < _v.length) _n++;
  }

  /// p50, p99 y máximo de lo anotado desde la última toma (los últimos [capacidad] como mucho) y vacía el registro;
  /// null si no hay nada.
  ResumenCostos? tomar() {
    if (_n == 0) return null;
    final l = Int32List(_n);
    for (var k = 0; k < _n; k++) {
      l[k] = _v[(_i - _n + k) % _v.length];
    }
    l.sort();
    _n = 0;
    int p(double q) => l[((l.length - 1) * q).round()];
    return (n: l.length, p50: p(0.5), p99: p(0.99), max: l.last);
  }
}
