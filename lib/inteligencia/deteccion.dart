// Detectores de la tarea 1.13 (06-estadistica-streaming §3 y §6, 01-cpu, 02-memoria): CUSUM, histéresis con duración
// mínima, presión de memoria y sobrecarga de CPU. Estado O(1) por detector; el tiempo sale de la hora de cada muestra.

import 'dart:math' as math;

import '../incidentes.dart';
import 'senales.dart';
import 'umbrales.dart';

/// CUSUM de Page de un lado sobre la serie estandarizada: s = max(0, s + z − k); alarma con s > h.
class Cusum {
  final double k, h;
  double _s = 0;
  Cusum({this.k = U.cusumK, this.h = U.cusumH});

  double get s => _s;

  /// Agrega z (los no finitos se ignoran) y dice si está en alarma.
  bool agregar(double z) {
    if (z.isFinite) _s = math.max(0, _s + z - k);
    return _s > h;
  }

  void reiniciar() => _s = 0;
}

/// EWMA con α = 1 − e^(−dt/τ); arranca con el primer valor.
class Suavizado {
  final Duration tau;
  double? _v;
  Suavizado({this.tau = U.tauSuave});

  double? get valor => _v;

  double agregar(double x, Duration dt) {
    final v = _v;
    if (v == null || !v.isFinite) return _v = x;
    final a = dt <= Duration.zero ? 0.0 : 1 - math.exp(-dt.inMicroseconds / tau.inMicroseconds);
    return _v = v + a * (x - v);
  }

  /// Vuelve a un valor fijo (o a «sin valor»).
  void reiniciar([double? v]) => _v = v;
}

enum EstadoAlarma { inactiva, abierta }

/// Histéresis con duración mínima: abre con CUSUM en alarma y zSuave > [entrar] sostenidos [minAbrir]; cierra con
/// zSuave < [salir] sostenido [minCerrar]. [desde] es el comienzo de la racha que la abrió.
class Histeresis {
  final double entrar, salir;
  final Duration minAbrir, minCerrar;
  EstadoAlarma _estado = EstadoAlarma.inactiva;
  DateTime? _desde, _racha;
  Histeresis({this.entrar = U.zEntrar, this.salir = U.zSalir, this.minAbrir = U.duracionMinima, this.minCerrar = U.duracionMinima});

  EstadoAlarma get estado => _estado;
  DateTime? get desde => _desde;

  EstadoAlarma agregar(double zSuave, bool cusum, DateTime t) {
    final abierta = _estado == EstadoAlarma.abierta;
    final sigue = abierta ? zSuave < salir : cusum && zSuave > entrar;
    if (!sigue) {
      _racha = null;
      return _estado;
    }
    final r = _racha ??= t;
    if (t.difference(r) >= (abierta ? minCerrar : minAbrir)) {
      _estado = abierta ? EstadoAlarma.inactiva : EstadoAlarma.abierta;
      _desde = abierta ? null : r;
      _racha = null;
    }
    return _estado;
  }

  /// Hueco en las muestras: olvida la racha pendiente (ni abre ni cierra por el hueco), conserva el estado.
  void reiniciar() => _racha = null;
}

/// Presión de memoria (02-memoria), sin líneas base (vale durante «aprendiendo»): advertencia si (commit ≥ 85 % o
/// disponible < max(5 % RAM, 500 MB)) y fallos duros > 500/s durante 3 muestras; crítico con commit ≥ 95 %; sale con
/// commit < 80 % y fallos duros bajos durante 5 muestras. Sin dato de commit o disponible, esa condición no cuenta.
class PresionMemoria {
  int _altas = 0, _calmas = 0;
  bool _abierta = false;
  DateTime? _inicio, _desde;

  /// Comienzo de la racha que abrió la presión; null si no hay presión.
  DateTime? get desde => _desde;

  Nivel? agregar(Senales s, int ramTotal, {DateTime? t}) {
    final c = s.commitRatio, a = s.availRatio;
    final minDisp = math.max(U.disponibleMinFraccion * ramTotal, U.disponibleMinBytes.toDouble());
    final dispBajo = a != null && ramTotal > 0 && a * ramTotal < minDisp;
    final duros = s.hardRate > U.hardRatePresion;
    final critico = c != null && c >= U.commitCritico;

    if ((c != null && c >= U.commitPresion || dispBajo) && duros) {
      if (_altas == 0) _inicio = t;
      _altas++;
    } else {
      _altas = 0;
      _inicio = null;
    }
    if (!_abierta && (critico || _altas >= U.muestrasPresion)) {
      _abierta = true;
      _calmas = 0;
      _desde = critico && _altas < U.muestrasPresion ? t : _inicio;
    } else if (_abierta) {
      final calma = (c == null || c < U.commitSalida) && !duros;
      _calmas = calma ? _calmas + 1 : 0;
      if (_calmas >= U.muestrasSalidaPresion) {
        _abierta = false;
        _desde = null;
        _calmas = 0;
      }
    }
    if (!_abierta) return null;
    return critico ? Nivel.critico : Nivel.advertencia;
  }

  /// Hueco en las muestras: las rachas pendientes vuelven a cero (no abre ni cierra por el hueco).
  void reiniciar() {
    _altas = 0;
    _calmas = 0;
    _inicio = null;
  }
}

/// Sobrecarga de CPU (01-cpu), sin líneas base: EWMA τ 20 s ≥ 85 % (75 % con batería) durante 30 s, o saturación del
/// procesador sostenida 30 s; sale con EWMA < 70 % (60 % con batería) y sin saturación durante 30 s. Advertencia: el
/// crítico por CPU lo da el piso.
class SobrecargaCpu {
  final _ewma = Suavizado();
  bool _abierta = false;
  DateTime? _racha, _desde, _ultima;

  double? get ewma => _ewma.valor;
  DateTime? get desde => _desde;

  /// [t] es la hora de la muestra; sin ella se suponen U.intervaloDefecto segundos entre muestras.
  Nivel? agregar(double cpu, bool enchufada, bool saturacion, {DateTime? t}) {
    final ult = _ultima;
    final ahora = t ?? (ult ?? DateTime.fromMillisecondsSinceEpoch(0)).add(Duration(milliseconds: (U.intervaloDefecto * 1000).round()));
    final dt = ult == null ? Duration.zero : ahora.difference(ult);
    _ultima = ahora;
    final v = cpu.isFinite ? _ewma.agregar(cpu, dt) : (_ewma.valor ?? 0);
    final sigue = _abierta
        ? v < (enchufada ? U.cpuSalida : U.cpuSalidaBateria) && !saturacion
        : v >= (enchufada ? U.cpuSobrecarga : U.cpuSobrecargaBateria) || saturacion;
    if (!sigue) {
      _racha = null;
    } else {
      final r = _racha ??= ahora;
      if (ahora.difference(r) >= U.duracionMinima) {
        _abierta = !_abierta;
        _desde = _abierta ? r : null;
        _racha = null;
      }
    }
    return _abierta ? Nivel.advertencia : null;
  }

  /// Hueco en las muestras: olvida la racha pendiente; la EWMA sigue (vuelve a la carga real en segundos).
  void reiniciar() => _racha = null;
}
