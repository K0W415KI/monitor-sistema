// Detectores de la tarea 1.13 (06-estadistica-streaming §3 y §6, 01-cpu, 02-memoria): CUSUM, histéresis con duración
// mínima, presión de memoria y sobrecarga de CPU. Estado O(1) por detector; el tiempo sale de la hora de cada muestra.

import 'dart:math' as math;

import '../incidentes_base.dart';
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

/// CUSUM + histéresis sobre el z de una serie del sistema (06 §3 y §6). CUSUM vuelve a cero cada vez que la alarma abre
/// o cierra (Page). La base se congela con la alarma abierta, como mucho U.congelacionMax de tiempo observado (un hueco
/// no cuenta): después la serie adopta el nivel nuevo (la base aprende) y la alarma sigue abierta hasta cerrar sola,
/// cuando el z suavizado baja de U.zSalir porque la base ya se movió.
class DetectorSerie {
  final String serie;
  final cusum = Cusum();
  final hist = Histeresis();
  final suave = Suavizado()..reiniciar(0);

  /// Venía congelada en lo guardado (había una alarma abierta al guardar): sigue congelada hasta ver
  /// U.duracionMinima de calma, hasta que la alarma vuelva a abrir o, como mucho, U.congelacionMax de tiempo observado
  /// (un z estable entre U.zSalir y U.zEntrar, o una serie silenciada, no la deja congelada para siempre).
  bool get restaurada => _restaurada;
  set restaurada(bool v) {
    _restaurada = v;
    _restauradaPor = Duration.zero;
  }

  bool _restaurada = false;
  Duration _restauradaPor = Duration.zero;

  /// Alarma abierta que pasó la congelación máxima: la base aprende el nivel nuevo.
  bool adoptando = false;

  /// Venía adoptando en lo guardado: no abre hasta que el z suavizado baje de U.zSalir (no vuelve a avisar del mismo
  /// cambio de nivel al reiniciar la app). Ver [silenciar].
  bool silenciada = false;

  /// Restaura «adoptando» de lo guardado: el z suavizado arranca alto, así sólo baja si el valor ya es normal.
  void silenciar() {
    silenciada = true;
    suave.reiniciar(U.zTope);
  }
  DateTime? _calma;

  /// Tiempo observado (suma de dt, sin los huecos) con la alarma abierta.
  Duration _abierta = Duration.zero;
  DetectorSerie(this.serie);

  bool get abierta => hist.estado == EstadoAlarma.abierta;

  /// La línea base de la serie no debe aprender.
  bool get congela => (abierta && !adoptando) || restaurada;

  /// [sobrePiso]: el valor supera el piso absoluto de la serie; si no, z sólo puede bajar (no avisa de un 2 → 15 % y
  /// deja cerrar).
  void agregar(double z, {required bool sobrePiso, required Duration dt, required DateTime t}) {
    var zz = z.isFinite ? z.clamp(-U.zTope, U.zTope).toDouble() : 0.0;
    if (!sobrePiso) zz = math.min(zz, 0);
    final zs = suave.agregar(zz, dt);
    if (_restaurada && dt > Duration.zero) {
      _restauradaPor += dt;
      if (_restauradaPor >= U.congelacionMax) {
        restaurada = false;
        _calma = null;
      }
    }
    if (silenciada && !abierta) {
      // En silencio CUSUM no acumula; al terminar arranca de cero, así abrir vuelve a pedir su confirmación.
      if (zs < U.zSalir) {
        silenciada = false;
        cusum.reiniciar();
      }
      return;
    }
    final c = cusum.agregar(zz);
    final antes = hist.estado;
    hist.agregar(zs, c, t);
    if (hist.estado != antes) {
      cusum.reiniciar();
      _abierta = Duration.zero;
      adoptando = false;
    } else if (abierta && dt > Duration.zero) {
      _abierta += dt;
    }
    if (abierta && !adoptando && _abierta >= U.congelacionMax) {
      adoptando = true;
      restaurada = false;
    }
    if (!restaurada) return;
    if (abierta) {
      restaurada = false;
    } else if (zs < U.zSalir) {
      final calma = _calma ??= t;
      if (t.difference(calma) >= U.duracionMinima) {
        restaurada = false;
        _calma = null;
      }
    } else {
      _calma = null;
    }
  }

  /// Hueco en las muestras o serie sin línea base: olvida lo pendiente. Una alarma abierta sigue abierta y conserva su
  /// z suavizado (no empieza una racha de cierre por el hueco); una serie silenciada también lo conserva.
  void reiniciar() {
    cusum.reiniciar();
    hist.reiniciar();
    if (!abierta && !silenciada) suave.reiniciar(0);
    _calma = null;
  }
}

/// RAM en uso (%) desde la que el disponible queda bajo max(5 % de la RAM, 500 MB): el disparo real de la presión.
double limiteRamPresion(int ramTotal) =>
    ramTotal <= 0 ? (1 - U.disponibleMinFraccion) * 100 : (100 * (1 - math.max(U.disponibleMinFraccion, U.disponibleMinBytes / ramTotal))).clamp(0.0, 100.0).toDouble();

/// Presión de memoria (02-memoria), sin líneas base (vale durante «aprendiendo»): advertencia si (commit ≥ 85 % o
/// disponible < max(5 % RAM, 500 MB)) y fallos duros > 500/s durante 3 muestras; crítico con commit ≥ 95 %; sale con
/// commit < 80 % y fallos duros bajos durante 5 muestras. Sin dato de commit o disponible, esa condición no cuenta.
class PresionMemoria {
  int _altas = 0, _calmas = 0, _bajoCritico = 0;
  bool _abierta = false;

  /// Crítico «pegajoso»: una vez crítico sigue así hasta ver commit < U.commitCritico − U.margenSalidaCritico durante
  /// U.muestrasSalidaPresion muestras (un commit que oscila alrededor del 95 % no salta crítico ↔ advertencia).
  bool _critico = false;
  DateTime? _inicio, _desde;

  /// Comienzo de la racha que abrió la presión; null si no hay presión.
  DateTime? get desde => _desde;

  /// Lo que dispara la presión: el commit (true) o la RAM disponible (false). Es el de la última muestra que cumplió
  /// alguna condición; el commit manda si cumplen las dos.
  bool get porCommit => _porCommit;
  bool _porCommit = true;

  Nivel? agregar(Senales s, int ramTotal, {DateTime? t}) {
    final c = s.commitRatio, a = s.availRatio;
    final minDisp = math.max(U.disponibleMinFraccion * ramTotal, U.disponibleMinBytes.toDouble());
    final dispBajo = a != null && ramTotal > 0 && a * ramTotal < minDisp;
    final duros = s.hardRate > U.hardRatePresion;
    final critico = c != null && c >= U.commitCritico;

    final porCommit = c != null && c >= U.commitPresion;
    if (critico || (porCommit && duros)) {
      _porCommit = true;
    } else if (dispBajo && duros) {
      _porCommit = false;
    }
    if ((porCommit || dispBajo) && duros) {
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
    if (!_abierta) {
      _critico = false;
      _bajoCritico = 0;
      return null;
    }
    if (critico) {
      _critico = true;
      _bajoCritico = 0;
    } else if (_critico) {
      final bajo = c == null || c < U.commitCritico - U.margenSalidaCritico;
      _bajoCritico = bajo ? _bajoCritico + 1 : 0;
      if (_bajoCritico >= U.muestrasSalidaPresion) {
        _critico = false;
        _bajoCritico = 0;
      }
    }
    return _critico ? Nivel.critico : Nivel.advertencia;
  }

  /// Hueco en las muestras: las rachas pendientes vuelven a cero (no abre ni cierra por el hueco).
  void reiniciar() {
    _altas = 0;
    _calmas = 0;
    _bajoCritico = 0;
    _inicio = null;
  }
}

/// Sobrecarga de CPU (01-cpu), sin líneas base: EWMA τ 20 s ≥ 85 % (75 % con batería) durante 30 s, o saturación del
/// procesador sostenida 30 s; sale con EWMA < 70 % (60 % con batería) y sin saturación durante 30 s. Advertencia: el
/// crítico por CPU lo da el piso.
class SobrecargaCpu {
  final _ewma = Suavizado();
  bool _abierta = false;
  DateTime? _desde, _ultima, _inicio;

  /// Tiempo observado de la racha en curso: un lector atrasado suma su tiempo real; un hueco de más de U.huecoMaxBase
  /// (suspensión, cierre) o hacia atrás cuenta como un intervalo nominal.
  Duration? _racha;

  double? get ewma => _ewma.valor;
  DateTime? get desde => _desde;

  /// [t] es la hora de la muestra; sin ella se suponen U.intervaloDefecto segundos entre muestras.
  Nivel? agregar(double cpu, bool enchufada, bool saturacion, {DateTime? t}) {
    final ult = _ultima;
    final ahora = t ?? (ult ?? DateTime.fromMillisecondsSinceEpoch(0)).add(Duration(milliseconds: (U.intervaloDefecto * 1000).round()));
    var dt = ult == null ? Duration.zero : ahora.difference(ult);
    if (dt.isNegative || dt > U.huecoMaxBase) dt = Duration(milliseconds: (U.intervaloDefecto * 1000).round());
    _ultima = ahora;
    final v = cpu.isFinite ? _ewma.agregar(cpu, dt) : (_ewma.valor ?? 0);
    final sigue = _abierta
        ? v < (enchufada ? U.cpuSalida : U.cpuSalidaBateria) && !saturacion
        : v >= (enchufada ? U.cpuSobrecarga : U.cpuSobrecargaBateria) || saturacion;
    if (!sigue) {
      _racha = null;
      _inicio = null;
    } else {
      final r = _racha = _racha == null ? Duration.zero : _racha! + dt;
      _inicio ??= ahora;
      if (r >= U.duracionMinima) {
        _abierta = !_abierta;
        _desde = _abierta ? _inicio : null;
        _racha = null;
        _inicio = null;
      }
    }
    return _abierta ? Nivel.advertencia : null;
  }

  /// Hueco en las muestras: olvida la racha pendiente; la EWMA sigue (vuelve a la carga real en segundos).
  void reiniciar() {
    _racha = null;
    _inicio = null;
  }
}
