// Proyecciones (tarea 1.15, investigación 07): disco, commit, fugas, freno térmico, vida del SSD y batería, con rango
// p10–p90. Lo caro (series horarias de 30 días, backtest del disco) se calcula en otro isolate al arrancar y cada hora
// ([FuenteProyecciones]); [proyectar] combina ese análisis con las muestras recientes en memoria y es puro: el mismo
// análisis y las mismas muestras dan las mismas proyecciones (la hora sale de Muestra.hora). Las muestras se leen sólo
// a través de [medidasProyeccion], con las columnas y la cuantización del historial crudo: en vivo y en el replay las
// entradas son las mismas.

import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import '../formato_base.dart';
import '../historial/almacen.dart';
import '../historial/segmentos.dart';
import '../incidentes_base.dart';
import '../modelo.dart';
import '../registro_local.dart';
import '../textos.dart';
import 'autoevaluacion.dart';
import 'estadistica.dart';
import 'pronostico.dart';
import 'umbrales.dart';

const _mb = 1 << 20, _gb = 1 << 30;
const _msDia = 86400000.0;

/// z de la banda p10–p90.
final _z80 = normalInv(0.9);

/// Pendientes de a pares que se guardan por serie (submuestreadas en cuantiles parejos).
const _maxCuantiles = 1001;

// ---------------------------------------------------------------------------------------------------------------------
// Entradas: las columnas del historial crudo, cuantizadas igual.

double? _q(double? v, double escala) => v == null || !v.isFinite ? null : (v / escala).round() * escala;

/// Valores de una muestra que usan las proyecciones, con el nombre y la cuantización de las columnas del historial
/// crudo (`medidasDe`): `usado:<letras>` y `totalGB:<letras>` (GB), `commit` (%), `comTotalMB`, `bat` (%), `batW`
/// (carga − descarga), `batLlenaWh`, `batDisenoWh`, `enchufada`, `temp`, `potencia` y `presion` (0, 1, 2).
Map<String, double> medidasProyeccion(Muestra m) {
  final out = <String, double>{};
  void c(String k, double escala, double? v) {
    final x = _q(v, escala);
    if (x != null) out[k] = x;
  }

  c('commit', 0.1, m.comTotal > 0 ? m.comUsada / m.comTotal * 100 : null);
  c('comTotalMB', 1, m.comTotal / _mb);
  c('temp', 0.1, m.cpuTemp);
  c('potencia', 0.1, m.potencia);
  c('presion', 1, m.presion.index.toDouble());
  c('tjMax', 1, m.tjMax);
  c('bat', 1, m.batPct >= 255 ? null : m.batPct.toDouble());
  final carga = m.batTasaCarga, descarga = m.batTasaDescarga;
  c('batW', 0.1, carga == null && descarga == null ? null : (carga ?? 0) - (descarga ?? 0));
  final diseno = m.batDisenoWh, desgaste = m.batDesgaste;
  c('batLlenaWh', 0.1, diseno == null || desgaste == null ? null : diseno * (1 - desgaste / 100));
  c('batDisenoWh', 0.1, diseno);
  c('enchufada', 1, m.enchufada ? 1 : 0);
  for (final d in m.discos) {
    if (d.letras.isEmpty || d.total <= 0) continue;
    c('usado:${d.letras.join()}', 0.01, (d.total - d.libre) / _gb);
    c('totalGB:${d.letras.join()}', 0.01, d.total / _gb);
  }
  return out;
}

/// Una muestra reducida a lo que el historial guarda: medidas y memoria privada por app (MB enteros, como las filas de
/// apps del crudo), por clave. Se arma una sola vez por muestra ([_entradaDe]); el mapa de apps, sólo si se pide (el
/// freno y el commit no lo usan).
class _Entrada {
  _Entrada(Muestra m)
      : hora = m.hora,
        v = medidasProyeccion(m),
        _m = m;
  final DateTime hora;
  final Map<String, double> v;
  final Muestra _m;
  late final Map<String, (String, double)> apps = {for (final a in _m.apps) a.clave: (a.nombre, (a.privBytes / _mb).roundToDouble())};
}

/// Entrada de cada muestra, memorizada: las muestras recientes se vuelven a proyectar cada 10 s y cada 5 min.
final _memo = Expando<_Entrada>('entrada');

_Entrada _entradaDe(Muestra m) => _memo[m] ??= _Entrada(m);

// ---------------------------------------------------------------------------------------------------------------------
// Tendencias robustas.

/// Tendencia robusta de una serie: pendiente de Sen (por día), Mann–Kendall corregido y la distribución de las
/// pendientes de a pares para el intervalo de confianza de Sen (Gilbert 1987).
class TendenciaSerie {
  const TendenciaSerie({
    required this.pendiente,
    required this.p,
    required this.sigmaS,
    required this.pares,
    required this.cuantiles,
    required this.dias,
    required this.puntos,
    required this.ultimo,
  });

  /// Pendiente de Sen por unidad de x y p de Mann–Kendall (Hamed–Rao).
  final double pendiente, p;

  /// √Var(S) corregida; [pares] = cantidad de pendientes de a pares.
  final double sigmaS;
  final int pares;

  /// Pendientes de a pares ordenadas, submuestreadas a lo sumo a [_maxCuantiles] valores.
  final List<double> cuantiles;

  /// Días cubiertos por los datos, puntos usados y último valor.
  final double dias, ultimo;
  final int puntos;

  /// Pendiente en el rango (N − 1)/2 + z·σ_S/2 de las pendientes ordenadas: z = −1,28 y +1,28 dan la banda del 80 %.
  double pendienteEn(double z) {
    if (cuantiles.isEmpty || pares < 2) return pendiente;
    final frac = (((pares - 1) / 2 + z * sigmaS / 2) / (pares - 1)).clamp(0.0, 1.0);
    final pos = frac * (cuantiles.length - 1);
    final i = pos.floor(), f = pos - i;
    return i + 1 < cuantiles.length ? cuantiles[i] + (cuantiles[i + 1] - cuantiles[i]) * f : cuantiles[i];
  }

  TendenciaSerie conDias(double d) =>
      TendenciaSerie(pendiente: pendiente, p: p, sigmaS: sigmaS, pares: pares, cuantiles: cuantiles, dias: d, puntos: puntos, ultimo: ultimo);
}

/// Tendencia de (x, y); null con menos de 3 puntos.
TendenciaSerie? tendencia(List<double> x, List<double> y) {
  final n = math.min(x.length, y.length);
  if (n < 3) return null;
  final xs = x.sublist(0, n), ys = y.sublist(0, n);
  final pend = pendientesOrdenadas(xs, ys);
  if (pend.isEmpty) return null;
  final mk = mannKendallCompleto(ys);
  final m = pend.length;
  final cuantiles = m <= _maxCuantiles ? pend : [for (var i = 0; i < _maxCuantiles; i++) pend[(i * (m - 1) / (_maxCuantiles - 1)).round()]];
  return TendenciaSerie(
    pendiente: mediana(pend),
    p: mk.p,
    sigmaS: math.sqrt(mk.varianza),
    pares: m,
    cuantiles: cuantiles,
    dias: xs.last - xs.first,
    puntos: n,
    ultimo: ys[n - 1],
  );
}

/// Escalones quitados de una serie de uso.
class Escalones {
  const Escalones(this.limpia, this.positivos, this.cuantos, [this.subidas = 0]);

  /// Serie sin los escalones (cada uno se descuenta del resto de la serie).
  final List<double> limpia;

  /// Suma de los escalones positivos quitados, cantidad de escalones quitados y cuántos de ellos son positivos.
  final double positivos;
  final int cuantos, subidas;
}

/// Marca los saltos que son escalones (instalaciones, borrados) en una serie de uso (x en días, y en GB). Causal: cada
/// salto se juzga contra los anteriores (con la historia que haya, desde U.escalonPasadoMin diferencias). Es escalón
/// si su apartamiento del ritmo típico pasado supera U.saltoMad·MAD de los apartamientos pasados y además [minimoGB].
List<bool> marcarEscalones(List<double> x, List<double> y, {required double minimoGB}) {
  final n = math.min(x.length, y.length);
  if (n < 2) return const [];
  final d = [for (var i = 1; i < n; i++) y[i] - y[i - 1]];
  final dx = [for (var i = 1; i < n; i++) x[i] - x[i - 1]];
  final esEscalon = List.filled(d.length, false);
  final ritmosPasados = <double>[];
  for (var i = 0; i < d.length; i++) {
    if (ritmosPasados.length >= U.escalonPasadoMin) {
      final ritmo = mediana(ritmosPasados);
      final e = [for (var j = 0; j < i; j++) if (!esEscalon[j]) d[j] - ritmo * dx[j]];
      final med = mediana(e);
      final mad = mediana([for (final v in e) (v - med).abs()]);
      final ei = d[i] - ritmo * dx[i];
      esEscalon[i] = (ei - med).abs() > U.saltoMad * mad && ei.abs() > minimoGB;
    }
    if (!esEscalon[i] && dx[i] > 0) ritmosPasados.add(d[i] / dx[i]);
  }
  return esEscalon;
}

/// Quita de los primeros [n] puntos los escalones marcados (cada uno se descuenta del resto). Si hay
/// U.escalonesRecurrentes o más y los positivos explican más de U.escalonesCrecimiento del crecimiento de esos puntos,
/// son la tendencia: no se quita ninguno. Sólo mira esos [n] puntos (en el backtest, sólo el pasado del origen).
Escalones limpiarEscalones(List<double> y, List<bool> marcas, int n) {
  final ys = y.sublist(0, n);
  var positivos = 0.0, cuantos = 0, subidas = 0;
  for (var i = 0; i + 1 < n && i < marcas.length; i++) {
    if (!marcas[i]) continue;
    cuantos++;
    final d = ys[i + 1] - ys[i];
    if (d > 0) {
      positivos += d;
      subidas++;
    }
  }
  final crecimiento = n == 0 ? 0.0 : ys.last - ys.first;
  if (cuantos == 0 || (cuantos >= U.escalonesRecurrentes && crecimiento > 0 && positivos > U.escalonesCrecimiento * crecimiento)) {
    return Escalones(ys, 0, 0);
  }
  final out = <double>[if (n > 0) ys[0]];
  var corrimiento = 0.0;
  for (var i = 1; i < n; i++) {
    if (marcas[i - 1]) corrimiento += ys[i] - ys[i - 1];
    out.add(ys[i] - corrimiento);
  }
  return Escalones(out, positivos, cuantos, subidas);
}

/// Quita los escalones de toda la serie ([marcarEscalones] + [limpiarEscalones]).
Escalones quitarEscalones(List<double> x, List<double> y, {required double minimoGB}) {
  final n = math.min(x.length, y.length);
  return limpiarEscalones(y, marcarEscalones(x, y, minimoGB: minimoGB), n);
}

/// Pendiente de Sen sobre a lo sumo U.puntosSenDisco puntos parejos (siempre con el último).
double _senDelgado(List<double> x, List<double> y, int n) {
  final k = (n / U.puntosSenDisco).ceil();
  final xs = <double>[], ys = <double>[];
  for (var i = n - 1; i >= 0; i -= k) {
    xs.add(x[i]);
    ys.add(y[i]);
  }
  return theilSen(xs, ys).pendiente;
}

/// Modelo del uso de un disco: tendencia, pendiente del pronóstico, ritmo de los escalones positivos quitados y errores
/// del backtest por horizonte (días → errores ordenados, en GB, sobre la serie cruda).
class ModeloDisco {
  const ModeloDisco(
      {required this.tendencia, required this.pendiente, required this.ritmoEscalones, required this.errores, this.escalones = 0, Map<double, List<double>>? erroresSinEscalones})
      : erroresSinEscalones = erroresSinEscalones ?? errores;

  final TendenciaSerie tendencia;
  final double pendiente, ritmoEscalones;

  /// Escalones POSITIVOS quitados en la ventana (instalaciones; un borrado no cuenta). Con menos de
  /// U.escalonesParaAvisar, su ritmo y sus errores ensanchan la banda pero no alcanzan para avisar.
  final int escalones;

  /// Errores del backtest sin las ventanas que contienen un escalón positivo quitado (para el aviso con una instalación
  /// aislada).
  final Map<double, List<double>> erroresSinEscalones;
  final Map<double, List<double>> errores;

  /// Horizontes con errores suficientes (en orden).
  List<double> get calibrados => calibradosDe(errores);
}

/// Horizontes con errores suficientes en [errores] (en orden).
List<double> calibradosDe(Map<double, List<double>> errores) =>
    [for (final h in U.horizontesDisco) if ((errores[h]?.length ?? 0) >= U.erroresMin) h];

ModeloDisco? modeloDisco(List<double> x, List<double> y, {double? totalGB}) {
  final n = math.min(x.length, y.length);
  if (n < 3) return null;
  final minimo = math.max(U.escalonMinGB, U.escalonMinFraccion * (totalGB ?? 0));
  final marcas = marcarEscalones(x, y, minimoGB: minimo);
  final esc = limpiarEscalones(y, marcas, n);
  final t = tendencia(x, esc.limpia);
  if (t == null) return null;
  // Backtest de origen móvil: pronóstico ingenuo con tendencia desde cada origen, error contra la serie cruda.
  final errores = {for (final h in U.horizontesDisco) h: <double>[]};
  final sinEscalones = {for (final h in U.horizontesDisco) h: <double>[]};
  // Escalones positivos quitados acumulados hasta cada diferencia (para saber si una ventana del backtest tiene uno).
  final quitados = esc.cuantos > 0;
  final acum = List<int>.filled(n, 0);
  for (var i = 1; i < n; i++) {
    acum[i] = acum[i - 1] + (quitados && marcas[i - 1] && y[i] > y[i - 1] ? 1 : 0);
  }
  final cada = U.origenCada.inMilliseconds / _msDia, tol = U.toleranciaHorizonte.inMilliseconds / _msDia;
  var proximo = x[0] + U.historiaOrigenDias;
  for (var o = 0; o < n; o++) {
    if (x[o] < proximo) continue;
    proximo = x[o] + cada;
    // Sólo con lo que se sabía en el origen (también la excepción de escalones recurrentes).
    final b = _senDelgado(x, limpiarEscalones(y, marcas, o + 1).limpia, o + 1);
    for (final h in U.horizontesDisco) {
      final objetivo = x[o] + h;
      if (objetivo > x[n - 1] + tol) break;
      var j = _cercano(x, objetivo, o);
      if ((x[j] - objetivo).abs() > tol) continue;
      final e = y[j] - (y[o] + b * (x[j] - x[o]));
      errores[h]!.add(e);
      if (acum[j] == acum[o]) sinEscalones[h]!.add(e);
    }
  }
  final dias = x[n - 1] - x[0];
  return ModeloDisco(
    tendencia: t,
    pendiente: _senDelgado(x, esc.limpia, n),
    ritmoEscalones: dias > 0 ? esc.positivos / dias : 0,
    escalones: esc.subidas,
    errores: _recortar(errores),
    erroresSinEscalones: _recortar(sinEscalones),
  );
}

Map<double, List<double>> _recortar(Map<double, List<double>> errores) => {
      for (final e in errores.entries) e.key: (e.value.length > U.erroresMax ? e.value.sublist(e.value.length - U.erroresMax) : e.value)..sort()
    };

/// Índice de x (ordenada) más cercano a [v], buscando desde [desde].
int _cercano(List<double> x, double v, int desde) {
  var lo = desde, hi = x.length - 1;
  while (lo < hi) {
    final m = (lo + hi) ~/ 2;
    if (x[m] < v) {
      lo = m + 1;
    } else {
      hi = m;
    }
  }
  if (lo > desde && (x[lo - 1] - v).abs() < (x[lo] - v).abs()) return lo - 1;
  return lo;
}

// ---------------------------------------------------------------------------------------------------------------------
// Análisis de las series horarias (en otro isolate).

/// Lo que se saca de las series del historial: modelos de disco por letras, tendencias (`usadoPct:<n>` y
/// `escritoTB:<n>` diarias, `batLlenaWh` semanal) y episodios de freno (inicio, fin).
class AnalisisHorario {
  const AnalisisHorario({this.discos = const {}, this.series = const {}, this.episodiosFreno = const []});

  final Map<String, ModeloDisco> discos;
  final Map<String, TendenciaSerie> series;
  final List<(DateTime, DateTime)> episodiosFreno;
}

/// Puntos (días desde el primero, valor) agrupados en bloques de [bloque] (media o mediana de las medias).
(List<double>, List<double>) _bloques(List<PuntoHistorico> pts, Duration? bloque, {bool usarMediana = false}) {
  final validos = [for (final p in pts) if (!p.hueco && p.media!.isFinite) p];
  if (validos.isEmpty) return (const [], const []);
  final t0 = validos.first.t.millisecondsSinceEpoch;
  if (bloque == null) {
    return ([for (final p in validos) (p.t.millisecondsSinceEpoch - t0) / _msDia], [for (final p in validos) p.media!]);
  }
  final grupos = <int, List<double>>{};
  for (final p in validos) {
    grupos.putIfAbsent((p.t.millisecondsSinceEpoch - t0) ~/ bloque.inMilliseconds, () => []).add(p.media!);
  }
  final ks = grupos.keys.toList()..sort();
  final dias = bloque.inMilliseconds / _msDia;
  return (
    [for (final k in ks) (k + 0.5) * dias],
    [for (final k in ks) usarMediana ? mediana(grupos[k]!) : grupos[k]!.reduce((a, b) => a + b) / grupos[k]!.length],
  );
}

double _span(List<PuntoHistorico> pts) {
  final v = [for (final p in pts) if (!p.hueco) p.t];
  return v.length < 2 ? 0 : v.last.difference(v.first).inMilliseconds / _msDia;
}

/// Episodios de freno: tramos seguidos de puntos con máximo >= 2 (dos puntos son del mismo tramo si están a menos de
/// 1,5 veces el paso típico de la serie).
List<(DateTime, DateTime)> _episodios(List<PuntoHistorico> pts) {
  final v = [for (final p in pts) if (!p.hueco) p];
  if (v.isEmpty) return const [];
  final pasos = [for (var i = 1; i < v.length; i++) v[i].t.difference(v[i - 1].t).inMilliseconds.toDouble()];
  final paso = pasos.isEmpty ? 60000.0 : mediana(pasos);
  final out = <(DateTime, DateTime)>[];
  DateTime? ini, fin;
  for (final p in v) {
    final frena = p.max! >= 2;
    if (frena && ini != null && p.t.difference(fin!).inMilliseconds <= 1.5 * paso) {
      fin = p.t;
      continue;
    }
    if (ini != null) out.add((ini, fin!));
    ini = fin = frena ? p.t : null;
  }
  if (ini != null) out.add((ini, fin!));
  return out;
}

/// Análisis de las series (caro: pensado para `Isolate.run`).
AnalisisHorario analizar(Map<String, List<PuntoHistorico>> horarias) {
  final discos = <String, ModeloDisco>{};
  final series = <String, TendenciaSerie>{};
  var frenos = const <(DateTime, DateTime)>[];
  horarias.forEach((col, pts) {
    if (col.startsWith('usado:')) {
      final letras = col.substring('usado:'.length);
      final total = [for (final p in horarias['totalGB:$letras'] ?? const <PuntoHistorico>[]) if (!p.hueco) p.media!].lastOrNull;
      final (x, y) = _bloques(pts, null);
      final m = modeloDisco(x, y, totalGB: total);
      if (m != null) discos[letras] = m;
      return;
    }
    if (col == 'presion') {
      frenos = _episodios(pts);
      return;
    }
    final (x, y) = col.startsWith('usadoPct:') || col.startsWith('escritoTB:')
        ? _bloques(pts, const Duration(days: 1))
        : col == 'batLlenaWh'
            ? _bloques(pts, const Duration(days: 7), usarMediana: true)
            : (const <double>[], const <double>[]);
    final t = tendencia(x, y);
    if (t != null) series[col] = t.conDias(_span(pts)); // los días cubiertos son los de los datos, no los de los bloques
  });
  return AnalisisHorario(discos: discos, series: series, episodiosFreno: frenos);
}

/// Columnas del nivel horario que usan las proyecciones.
bool _columnaProyectable(String c) =>
    c.startsWith('usado:') || c.startsWith('totalGB:') || c.startsWith('usadoPct:') || c.startsWith('escritoTB:') || c == 'batLlenaWh';

/// Series de 30 días (cubetas de 1 h) de las columnas que usan las proyecciones (las del último archivo horario) y la
/// presión térmica de las últimas 24 h (cubetas de 1 min). Pensada para `Isolate.run`.
Future<Map<String, List<PuntoHistorico>>> leerHorarias(Directory raiz, {required DateTime ahora}) async {
  final out = <String, List<PuntoHistorico>>{};
  final dir = Directory('${raiz.path}${Platform.pathSeparator}hora');
  if (dir.existsSync()) {
    // Los dos últimos archivos mensuales hasta [ahora] (`AAAA-MM.seg`): al reprocesar días viejos, los meses posteriores
    // no cuentan, y de esos archivos sólo las cubetas que empiezan antes de [ahora].
    final mesAhora = '${ahora.year.toString().padLeft(4, '0')}-${ahora.month.toString().padLeft(2, '0')}';
    final archivos = [
      for (final f in dir.listSync().whereType<File>())
        if (f.uri.pathSegments.last case final n when n.endsWith('.seg') && n.substring(0, math.min(n.length, 7)).compareTo(mesAhora) <= 0) f
    ]..sort((a, b) => a.path.compareTo(b.path));
    final columnas = <String>{};
    for (final f in archivos.reversed.take(2)) {
      for (final (tipo, pl) in leerSegmento(f)) {
        if (tipo != TipoRegistro.rollup) continue;
        try {
          final (inicio, _, cubetas) = decodificarRollup(pl);
          if (inicio.isAfter(ahora)) continue;
          columnas.addAll(cubetas.keys.where(_columnaProyectable));
        } on FormatException {
          continue;
        } on RangeError {
          continue;
        }
      }
    }
    for (final c in columnas) {
      out[c] = await leerSerie(raiz, c, Periodo.dias30, ahora: ahora);
    }
  }
  final presion = await leerSerie(raiz, 'presion', Periodo.horas24, ahora: ahora);
  if (presion.isNotEmpty) out['presion'] = presion;
  return out;
}

Future<AnalisisHorario> analizarCarpeta(String ruta, {required DateTime ahora}) async => analizar(await leerHorarias(Directory(ruta), ahora: ahora));

Future<AnalisisHorario> _analizarAparte(String ruta, DateTime ahora) => Isolate.run(() => analizarCarpeta(ruta, ahora: ahora));

/// Análisis de las series horarias, leído en otro isolate al arrancar y cada hora. Un análisis leído para la hora t se
/// aplica en el primer tick con hora >= t + U.aplicarAnalisisTras ([tomar]), así el tick en que cambia depende de la
/// hora de las muestras y no de cuándo terminó la lectura.
class FuenteProyecciones {
  FuenteProyecciones({Future<AnalisisHorario> Function(String ruta, DateTime ahora)? leer}) : _leer = leer ?? _analizarAparte;

  final Future<AnalisisHorario> Function(String ruta, DateTime ahora) _leer;
  AnalisisHorario? _analisis;
  (AnalisisHorario, DateTime)? _listo;
  int _version = 0;
  Future<void>? _enCurso;

  /// Sube con [olvidar]: una lectura pedida antes no aterriza.
  int _generacion = 0;

  /// El análisis vigente.
  AnalisisHorario? get analisis => _analisis;

  /// Reemplaza el análisis vigente (sube la versión).
  set analisis(AnalisisHorario? a) {
    _analisis = a;
    _listo = null;
    _version++;
  }

  int get version => _version;

  /// Hay una lectura en curso.
  bool get leyendo => _enCurso != null;

  /// Espera la lectura en curso (si hay).
  Future<void> esperarAnalisis() => _enCurso ?? Future.value();

  /// Aplica el análisis leído si ya toca para la hora [t] y devuelve el vigente.
  AnalisisHorario? tomar(DateTime t) {
    final l = _listo;
    if (l != null && !t.isBefore(l.$2.add(U.aplicarAnalisisTras))) analisis = l.$1;
    return _analisis;
  }

  /// Lee las series hasta [ahora]; con [inmediato] el análisis queda vigente al terminar (al arrancar). Una lectura a la
  /// vez; nunca lanza (si falla, queda el análisis anterior).
  Future<void> recargar(Directory datos, {required DateTime ahora, bool inmediato = false}) =>
      _enCurso ??= _recargar(datos.path, ahora, inmediato).whenComplete(() => _enCurso = null);

  /// Olvida el análisis vigente y el leído pendiente de aplicar («Borrar historial»); una lectura en curso se descarta al
  /// terminar.
  void olvidar() {
    _generacion++;
    analisis = null;
  }

  Future<void> _recargar(String ruta, DateTime ahora, bool inmediato) async {
    final g = _generacion;
    try {
      final a = await _leer(ruta, ahora);
      if (g != _generacion) return;
      if (inmediato) {
        analisis = a;
      } else {
        _listo = (a, ahora);
      }
    } catch (e) {
      anotar('No se pudieron leer las series horarias: ${describir(e)}', name: 'proyecciones');
    }
  }
}

/// Muestras recientes para proyectar: la última de cada minuto (U.puntosMaxFuga minutos) y las últimas
/// U.ventanaTermica tal como llegan.
class MuestrasRecientes {
  final _minutos = <Muestra>[];
  final _crudas = <Muestra>[];

  void agregar(Muestra m) {
    final k = m.hora.millisecondsSinceEpoch ~/ 60000;
    if (_minutos.isNotEmpty && _minutos.last.hora.millisecondsSinceEpoch ~/ 60000 == k) {
      _minutos[_minutos.length - 1] = m;
    } else {
      _minutos.add(m);
      if (_minutos.length > U.puntosMaxFuga) _minutos.removeAt(0);
    }
    _crudas.add(m);
    if (_crudas.length > U.ventanaTermica) _crudas.removeAt(0);
  }

  void vaciar() {
    _minutos.clear();
    _crudas.clear();
  }

  /// Todas, ordenadas por hora y sin repetir.
  List<Muestra> get lista {
    final vistas = Set<Muestra>.identity();
    final out = [for (final m in [..._minutos, ..._crudas]) if (vistas.add(m)) m];
    return out..sort((a, b) => a.hora.compareTo(b.hora));
  }
}

class DatosProyeccion {
  const DatosProyeccion({this.horarias = const {}, this.recientes = const [], this.analisis, this.escalas = const {}});

  /// Series horarias por columna (si no viene [analisis], se analizan acá).
  final Map<String, List<PuntoHistorico>> horarias;
  final List<Muestra> recientes;
  final AnalisisHorario? analisis;

  /// Escala de la banda (Aci.escala) por clave: `commit` o `espacio:<letra>@<días>`; 1 si falta.
  final Map<String, double> escalas;
}

double _escala(Map<String, double> e, String k) => math.max(e[k] ?? 1, Aci.escalaMin);

/// Proyecciones del modelo del spec §8. [eval]: autoevaluación por id; con MASE ≥ U.maseMaxProyeccion la proyección no
/// se muestra (con «sin datos suficientes», sí).
List<Proyeccion> proyectar(DatosProyeccion d, Map<String, ResultadoEvaluacion> eval) {
  final a = d.analisis ?? analizar(d.horarias);
  final rec = _entradas(d.recientes);
  bool mostrar(String id) => !(eval[id]?.oculta ?? false);
  final ult = rec.isEmpty ? null : rec.last;
  return [
    if (ult != null) ..._discos(a, ult, d.escalas, mostrar),
    if (ult != null) ?_commit(rec, d.escalas, mostrar),
    if (ult != null) ..._fugas(rec, ult, mostrar),
    if (ult != null) ?_freno(rec, a, mostrar),
    if (ult != null) ..._bateria(rec, ult, a, mostrar),
    ..._ssd(a, mostrar),
  ];
}

List<_Entrada> _entradas(List<Muestra> l) {
  var ordenada = true;
  for (var i = 1; i < l.length && ordenada; i++) {
    ordenada = !l[i].hora.isBefore(l[i - 1].hora);
  }
  final s = ordenada ? l : ([...l]..sort((x, y) => x.hora.compareTo(y.hora)));
  return [for (final m in s) _entradaDe(m)];
}

// ---------------------------------------------------------------------------------------------------------------------
// Disco.

/// Curva del uso a h días para el cuantil τ del error: Û(h) = U + b·h + q_τ(e_h), con q_τ de los errores del backtest
/// del horizonte (escalados por ACI alrededor de su mediana), interpolada entre horizontes y, más allá del último
/// calibrado, proporcional a h.
double Function(double h) _curva(ModeloDisco m, List<double> hs, double usado, double tau, double Function(double h) escala,
    {Map<double, List<double>>? errores}) {
  final qe = [
    for (final hk in hs)
      () {
        final e = (errores ?? m.errores)[hk]!;
        final med = _pctOrdenado(e, 0.5);
        return med + escala(hk) * (_pctOrdenado(e, tau) - med);
      }(),
  ];
  return (h) {
    double ajuste;
    if (h <= hs.first) {
      ajuste = qe.first * h / hs.first;
    } else if (h >= hs.last) {
      ajuste = qe.last * h / hs.last;
    } else {
      var k = 1;
      while (hs[k] < h) {
        k++;
      }
      ajuste = qe[k - 1] + (qe[k] - qe[k - 1]) * (h - hs[k - 1]) / (hs[k] - hs[k - 1]);
    }
    return usado + m.pendiente * h + ajuste;
  };
}

/// Percentil con interpolación lineal de una lista ya ordenada.
double _pctOrdenado(List<double> s, double p) {
  if (s.isEmpty) return 0;
  final pos = p.clamp(0.0, 1.0) * (s.length - 1);
  final i = pos.floor(), f = pos - i;
  return i + 1 < s.length ? s[i] + (s[i + 1] - s[i]) * f : s[i];
}

/// Primer h (días, hasta U.diasMaxProyeccion) en que la curva alcanza [total]; null si no llega.
double? _cruce(double Function(double h) curva, double total) {
  const paso = 0.5;
  if (curva(0) >= total) return 0;
  for (var h = paso; h <= U.diasMaxProyeccion + 1e-9; h += paso) {
    if (curva(h) < total) continue;
    // Bisección dentro del paso.
    var lo = h - paso, hi = h;
    for (var i = 0; i < 20; i++) {
      final m = (lo + hi) / 2;
      if (curva(m) >= total) {
        hi = m;
      } else {
        lo = m;
      }
    }
    return hi;
  }
  return null;
}

/// Banda (p10, p90 del uso en GB) a cada horizonte calibrado, para verificarla con ACI cuando el horizonte vence.
List<(String, Duration, double, double)> bandasDisco(AnalisisHorario a, Muestra ult, Map<String, double> escalas) {
  final v = medidasProyeccion(ult);
  final out = <(String, Duration, double, double)>[];
  for (final d in ult.discos) {
    if (d.letras.isEmpty) continue;
    final m = a.discos[d.letras.join()], usado = v['usado:${d.letras.join()}'];
    if (m == null || usado == null) continue;
    final hs = m.calibrados;
    if (hs.isEmpty) continue;
    final id = 'espacio:${d.letras.first}';
    double esc(double h) => _escala(escalas, '$id@${h.round()}');
    for (final h in hs) {
      out.add(('$id@${h.round()}', Duration(milliseconds: (h * _msDia).round()), _curva(m, hs, usado, 0.1, esc)(h), _curva(m, hs, usado, 0.9, esc)(h)));
    }
  }
  return out;
}

/// Valor real con que se verifica una banda pendiente (`commit` o `espacio:<letra>@<días>`).
double? valorParaAci(String clave, Muestra m) {
  final v = medidasProyeccion(m);
  if (clave == 'commit') return v['commit'];
  if (!clave.startsWith('espacio:')) return null;
  final letra = clave.substring('espacio:'.length).split('@').first;
  for (final d in m.discos) {
    if (d.letras.isNotEmpty && d.letras.first == letra) return v['usado:${d.letras.join()}'];
  }
  return null;
}

List<Proyeccion> _discos(AnalisisHorario a, _Entrada ult, Map<String, double> escalas, bool Function(String) mostrar) {
  final cap = U.diasMaxProyeccion;
  final filas = <Proyeccion>[];
  final candidatas = <String, double>{}; // id → mediana, con los 20 cuantiles dentro del tope
  final letrasVistas = [for (final k in ult.v.keys) if (k.startsWith('usado:')) k.substring('usado:'.length)];
  for (final letras in letrasVistas) {
    final usado = ult.v['usado:$letras'], total = ult.v['totalGB:$letras'];
    if (usado == null || total == null || total <= 0) continue;
    final letra = letras[0];
    final id = 'espacio:$letra';
    final titulo = Tx.discoSeLlena(letra);
    final m = a.discos[letras];
    final t = m?.tendencia;
    if (m == null || t == null || t.dias < U.diasMinimos) {
      filas.add(Proyeccion(id: id, titulo: titulo, valor: Tx.sinTendencia, mostrar: mostrar(id)));
      continue;
    }
    final libre = math.max(0.0, total - usado);
    if (libre < U.libreMinGB) {
      filas.add(Proyeccion(
          id: id, titulo: titulo, valor: Tx.sinEspacio, nivel: Nivel.advertencia, mostrar: mostrar(id), p10Dias: 0, medianaDias: 0, p90Dias: 0));
      continue;
    }
    // Pesimista sin calibrar = cota alta de Sen + ritmo de los escalones quitados; calibrada = cruce de la curva q90 del
    // backtest (cuantil τ del valor ↔ 1 − τ de los días). Se calculan antes de decidir «sin tendencia» o «más de un año».
    final hs = m.calibrados;
    double esc(double h) => _escala(escalas, '$id@${h.round()}');
    double? diasC(double tau) => hs.isEmpty ? null : _cruce(_curva(m, hs, usado, 1 - tau, esc), total);
    final sAlta = t.pendienteEn(_z80) + m.ritmoEscalones, sBaja = t.pendienteEn(-_z80);
    final p10Pesimista = sAlta > 0 ? libre / sAlta : double.infinity;
    // El cruce calibrado sólo cuenta dentro de los horizontes calibrados (más allá es extrapolación).
    double? dentroCalibrado(double? d) => d != null && hs.isNotEmpty && d <= hs.last ? d : null;
    final p10C = dentroCalibrado(diasC(0.1));
    final p10Bruto = math.min(p10Pesimista, p10C ?? double.infinity);
    // Para avisar, el ritmo de los escalones sólo cuenta con dos o más en la ventana (una instalación aislada ensancha
    // la banda pero no abre una advertencia).
    final variosEscalones = m.escalones >= U.escalonesParaAvisar;
    final sAviso = t.pendienteEn(_z80) + (variosEscalones ? m.ritmoEscalones : 0);
    // Lo mismo con el p10 calibrado: con una instalación aislada, el de los errores sin las ventanas que la contienen.
    double? p10CAviso = p10C;
    if (!variosEscalones) {
      final hs2 = calibradosDe(m.erroresSinEscalones);
      p10CAviso = hs2.isEmpty
          ? null
          : (() {
              final d = _cruce(_curva(m, hs2, usado, 0.9, esc, errores: m.erroresSinEscalones), total);
              return d != null && d <= hs2.last ? d : null;
            })();
    }
    final p10Aviso = math.min(sAviso > 0 ? libre / sAviso : double.infinity, p10CAviso ?? double.infinity);
    final hayTendencia = t.p < U.pTendenciaDisco && m.pendiente > 0;
    final medF = hayTendencia ? libre / m.pendiente : double.infinity;
    if (medF > cap) {
      if (p10Bruto > cap) {
        // Ni el borde pesimista llega a llenarlo dentro del tope.
        filas.add(Proyeccion(id: id, titulo: titulo, valor: hayTendencia ? Tx.masDeUnAnio : Tx.sinTendencia, mostrar: mostrar(id)));
      } else {
        // Sin mediana dentro del tope pero con un riesgo temprano: sólo el p10. Dentro de U.p10Incidente días «podría
        // llenarse en ≈ N días» (advertencia si el p10 sin una instalación aislada también cae ahí); si no, «en más de N
        // días», informativa.
        final cerca = p10Bruto <= U.p10Incidente;
        filas.add(Proyeccion(
          id: id,
          titulo: titulo,
          valor: cerca ? Tx.podriaLlenarseEn(p10Bruto.round()) : Tx.enMasDeDias(p10Bruto.round()),
          nivel: cerca && p10Aviso <= U.p10Incidente ? Nivel.advertencia : null,
          mostrar: mostrar(id),
          p10Dias: p10Bruto,
        ));
      }
      continue;
    }
    // Sin calibrar: ancho mínimo alrededor de la mediana.
    final p10F = math.min(p10Pesimista, U.anchoMinP10 * medF);
    final p90Crudo = math.max(sBaja > 0 ? libre / sBaja : double.infinity, U.anchoMinP90 * medF);
    final double? p90F = p90Crudo > cap ? null : p90Crudo;
    double? diasF(double tau) {
      final z = normalInv(tau);
      if (z <= 0) return medF * math.pow(p10F / medF, z / -_z80);
      if (p90F == null) return null;
      final v = medF * math.pow(p90F / medF, z / _z80);
      return v > cap ? null : v.toDouble();
    }

    final medC = diasC(0.5);
    final calibrada = hs.isNotEmpty && medC != null && medC <= hs.last;
    final med = calibrada ? medC : medF;
    // La banda nunca es más angosta que la de sin calibrar.
    final p90C = diasC(0.9);
    final p10 = math.min(p10F, p10C ?? double.infinity);
    // El mismo p10 sin el ritmo de una instalación aislada: es el que decide la advertencia.
    final p10Alerta = math.min(p10Aviso, U.anchoMinP10 * medF);
    final double? p90 = p90F == null || (hs.isNotEmpty && p90C == null) ? null : math.max(p90F, p90C ?? 0);
    List<double>? cuantiles = [];
    for (var i = 0; i < 20; i++) {
      final tau = (i + 0.5) / 20;
      final f = diasF(tau), c = diasC(tau);
      final double? v = tau < 0.5
          ? math.min(f!, dentroCalibrado(c) ?? double.infinity)
          : f == null || (hs.isNotEmpty && c == null)
              ? null
              : math.max(f, c ?? 0);
      if (v == null) {
        cuantiles = null;
        break;
      }
      cuantiles!.add(v);
    }
    cuantiles?.sort();
    if (cuantiles != null && mostrar(id)) candidatas[id] = med;
    filas.add(Proyeccion(
      id: id,
      titulo: titulo,
      // Una advertencia nunca se lee tranquilizadora: sin p90, «podría llenarse en ≈ N días» en vez de «en más de N días».
      valor: p90 != null
          ? Tx.entreDias(p10.round(), p90.round())
          : p10Alerta <= U.p10Incidente
              ? Tx.podriaLlenarseEn(p10.round())
              : Tx.enMasDeDias(p10.round()),
      nivel: p10Alerta <= U.p10Incidente ? Nivel.advertencia : null,
      mostrar: mostrar(id),
      confianza: !calibrada
          ? Confianza.baja
          : t.p < U.pConfianzaAltaDisco && t.dias >= U.diasConfianzaAltaDisco
              ? Confianza.alta
              : Confianza.media,
      cuantilesDias: cuantiles,
      p10Dias: p10,
      p90Dias: p90,
      medianaDias: med,
    ));
  }
  final destacada = candidatas.isEmpty ? null : candidatas.entries.reduce((x, y) => y.value < x.value ? y : x).key;
  return [
    for (final p in filas)
      Proyeccion(
        id: p.id,
        titulo: p.titulo,
        valor: p.valor,
        nivel: p.nivel,
        mostrar: p.mostrar,
        confianza: p.confianza,
        destacada: p.id == destacada,
        // Los 20 cuantiles sólo en la destacada (spec §8).
        cuantilesDias: p.id == destacada ? p.cuantilesDias : null,
        p10Dias: p.p10Dias,
        p90Dias: p.p90Dias,
        medianaDias: p.medianaDias,
      ),
  ];
}

// ---------------------------------------------------------------------------------------------------------------------
// Commit.

/// La última entrada de cada minuto, en orden (clave: minutos desde la época).
List<(int, _Entrada)> _porMinuto(List<_Entrada> rec) {
  final out = <(int, _Entrada)>[];
  for (final m in rec) {
    final k = m.hora.millisecondsSinceEpoch ~/ 60000;
    if (out.isNotEmpty && out.last.$1 == k) {
      out[out.length - 1] = (k, m);
    } else {
      out.add((k, m));
    }
  }
  return out;
}

/// ETS sobre el commit por minuto (U.minutosCommit) y σ de sus residuos a un paso; null con pocos datos.
(EtsAmortiguado, double)? _etsCommit(List<_Entrada> rec) {
  final mins = _porMinuto(rec);
  if (mins.isEmpty) return null;
  final desde = mins.last.$1 - (U.minutosCommit - 1);
  final ys = [for (final (k, m) in mins) if (k >= desde && m.v['commit'] != null) m.v['commit']!];
  if (ys.length < U.minutosMinCommit) return null;
  final ets = EtsAmortiguado();
  var suma = 0.0, n = 0;
  for (final y in ys) {
    if (ets.n >= 2) {
      final e = y - ets.pronostico(1);
      suma += e * e;
      n++;
    }
    ets.agregar(y);
  }
  return (ets, math.max(n == 0 ? 0.0 : math.sqrt(suma / n), 0.05));
}

/// Banda del commit a [minutos] (p10, p90), para verificarla con ACI.
(double, double)? bandaCommit(List<Muestra> recientes, int minutos, Map<String, double> escalas) {
  final e = _etsCommit(_entradas(recientes));
  if (e == null) return null;
  final (ets, s) = e;
  final w = _z80 * s * math.sqrt(ets.varianzaRelativa(minutos)) * _escala(escalas, 'commit');
  final f = ets.pronostico(minutos);
  return (f - w, f + w);
}

/// Commit por minuto (30 min) con ETS amortiguado; banda con la varianza a h pasos de (A,Ad,N) escalada por ACI.
Proyeccion? _commit(List<_Entrada> rec, Map<String, double> escalas, bool Function(String) mostrar) {
  const id = 'commit';
  final e = _etsCommit(rec);
  if (e == null) return null;
  final (ets, s) = e;
  final esc = _escala(escalas, id);
  int? med, temprano, tarde;
  for (var h = 1; h <= U.horizonteCommitMin; h++) {
    final f = ets.pronostico(h), w = _z80 * s * math.sqrt(ets.varianzaRelativa(h)) * esc;
    if (med == null && f >= 100) med = h;
    if (temprano == null && f + w >= 100) temprano = h;
    if (tarde == null && f - w >= 100) tarde = h;
  }
  String dur(int min) => duracion(Duration(minutes: min));
  // «Sin riesgo» sólo si ni el borde alto de la banda llega al 100 % dentro del horizonte.
  if (temprano == null) return Proyeccion(id: id, titulo: Tx.memoriaComprometidaProy, valor: Tx.sinRiesgo, mostrar: mostrar(id));
  if (med == null || tarde == null) {
    // Sólo la banda (o la mediana sin la cota baja) llega: posible, con confianza baja.
    return Proyeccion(
      id: id,
      titulo: Tx.memoriaComprometidaProy,
      valor: Tx.posibleEn(dur(temprano)),
      nivel: med == null ? null : Nivel.advertencia,
      mostrar: mostrar(id),
      confianza: Confianza.baja,
      medianaDias: med == null ? null : med / 1440,
      p10Dias: temprano / 1440,
    );
  }
  return Proyeccion(
    id: id,
    titulo: Tx.memoriaComprometidaProy,
    valor: temprano == tarde ? Tx.limiteEn(dur(med)) : Tx.limiteEntre(rangoDuracion(Duration(minutes: temprano), Duration(minutes: tarde))),
    nivel: Nivel.advertencia,
    mostrar: mostrar(id),
    confianza: Confianza.media,
    medianaDias: med / 1440,
    p10Dias: temprano / 1440,
    p90Dias: tarde / 1440,
    // El límite queda a menos de 30 min y la cota baja de la banda lo confirma.
    pideIncidente: true,
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// Fugas.

/// Serie por minuto (min relativos al último, MB) y nombre de cada app con indicios de fuga, ya filtrada.
List<(String clave, String nombre, List<double> x, List<double> y, TendenciaSerie t)> _candidatasFuga(List<_Entrada> rec) {
  final mins = _porMinuto(rec);
  if (mins.length < U.puntosMinFuga) return const [];
  final fin = mins.last.$1, desde = fin - (U.puntosMaxFuga - 1);
  final primerMin = mins.firstWhere((e) => e.$1 >= desde).$1;
  final xs = <String, List<double>>{}, ys = <String, List<double>>{}, nombres = <String, String>{}, vista = <String, int>{};
  final ultimaVez = <String, int>{}; // índice en mins de la última muestra con la app
  for (var i = 0; i < mins.length; i++) {
    final (k, m) = mins[i];
    if (k < desde) continue;
    m.apps.forEach((clave, a) {
      // Una app que aparece (o reaparece tras faltar en algún minuto: se volvió a abrir) dentro de la ventana arranca:
      // su serie empieza de nuevo y sus primeros minutos no cuentan.
      final previa = ultimaVez[clave];
      ultimaVez[clave] = i;
      if (previa == null) {
        vista[clave] = k;
      } else if (previa != i - 1) {
        vista[clave] = k;
        xs.remove(clave);
        ys.remove(clave);
      }
      final v = vista[clave]!;
      if (v > primerMin && k < v + U.fugaIgnorarInicio.inMinutes) return;
      xs.putIfAbsent(clave, () => []).add((k - fin).toDouble());
      ys.putIfAbsent(clave, () => []).add(a.$2);
      nombres[clave] = a.$1;
    });
  }
  final out = <(String, String, List<double>, List<double>, TendenciaSerie)>[];
  for (final clave in xs.keys.toList()..sort()) {
    final x = xs[clave]!, y = ys[clave]!;
    if (x.length < U.puntosMinFuga) continue;
    // Prefiltro barato: los últimos 30 min suben en línea recta.
    final i0 = x.indexWhere((v) => v > -U.ventanaFugaMin);
    if (i0 < 0 || x.length - i0 < 3) continue;
    final reg = regresion(x.sublist(i0), y.sublist(i0));
    if (!(reg.pendiente > 0) || reg.r2 < U.fugaR2) continue;
    // Contra escaleras: la mayoría de los minutos suben y ningún salto explica gran parte del crecimiento.
    final crecimiento = y.last - y.first;
    if (!(crecimiento > 0)) continue;
    var subidas = 0, saltoMax = 0.0;
    for (var i = 1; i < y.length; i++) {
      final d = y[i] - y[i - 1];
      if (d > 0) subidas++;
      if (d > saltoMax) saltoMax = d;
    }
    if (subidas < U.fugaFraccionSubidas * (y.length - 1) || saltoMax > U.fugaSaltoMax * crecimiento) continue;
    // Test caro: Mann–Kendall con preblanqueo (TFPW) y, como TFPW solo es liberal con autocorrelación fuerte, también
    // con la varianza de Hamed–Rao: tienen que confirmar los dos. Pendiente de Sen.
    if (mannKendallTfpw(y).p >= U.pTendenciaFuga) continue;
    final t = tendencia(x, y);
    if (t == null || t.p >= U.pTendenciaFuga || t.pendiente <= 0 || t.pendiente * 60 < U.fugaMinMBHora) continue;
    // Contra aplanamiento: los últimos 15 min siguen subiendo al ritmo de la ventana.
    final j0 = x.indexWhere((v) => v > -U.ventanaAplanamientoMin);
    final reciente = j0 < 0 || x.length - j0 < 3 ? 0.0 : theilSen(x.sublist(j0), y.sublist(j0)).pendiente;
    if (reciente < U.fugaAplanamiento * t.pendiente) continue;
    out.add((clave, nombres[clave]!, x, y, t));
  }
  return out;
}

/// Fugas: prefiltro barato (pendiente por mínimos cuadrados > 0 y R² ≥ U.fugaR2 en los últimos 30 min), descarte de
/// escaleras y aplanamientos y, sólo en las candidatas, Mann–Kendall con TFPW sobre 60–120 puntos de 1 min y pendiente
/// de Sen. Los días son hasta el límite de commit.
List<Proyeccion> _fugas(List<_Entrada> rec, _Entrada ult, bool Function(String) mostrar) {
  final comTotal = ult.v['comTotalMB'], commit = ult.v['commit'];
  final restanteMB = comTotal == null || commit == null ? null : math.max(0.0, (100 - commit) / 100 * comTotal);
  return [
    for (final (clave, nombre, _, _, t) in _candidatasFuga(rec))
      () {
        final id = 'fuga:$clave';
        double? dias(double porMin) => restanteMB == null ? null : (porMin > 0 ? math.min(restanteMB / (porMin * 1440), U.diasMaxProyeccion) : null);
        return Proyeccion(
          id: id,
          titulo: Tx.posibleFuga(nombre),
          valor: Tx.fugaRitmo((t.pendiente * 60).round()),
          nivel: Nivel.advertencia,
          mostrar: mostrar(id),
          confianza: t.p < U.pConfianzaAltaFuga ? Confianza.alta : Confianza.media,
          medianaDias: dias(t.pendiente),
          p10Dias: dias(t.pendienteEn(_z80)),
          p90Dias: dias(t.pendienteEn(-_z80)),
        );
      }(),
  ];
}

// ---------------------------------------------------------------------------------------------------------------------
// Freno térmico.

/// Freno térmico (pública para recalcularla más seguido que el resto).
Proyeccion? proyeccionFreno(List<Muestra> rec, AnalisisHorario? a, {bool Function(String)? mostrar}) =>
    _freno(_entradas(rec), a, mostrar ?? (_) => true);

/// Cola de entradas seguidas (sin huecos) con grados y potencia, en orden.
List<_Entrada> _colaTermica(List<_Entrada> rec) {
  final cola = <_Entrada>[];
  for (var i = rec.length - 1; i >= 0 && cola.length < U.ventanaTermica; i--) {
    final m = rec[i];
    if (m.v['temp'] == null || m.v['potencia'] == null) break;
    if (cola.isNotEmpty) {
      final dt = cola.last.hora.difference(m.hora);
      if (dt <= Duration.zero || dt > U.huecoDeteccion) break;
    }
    cola.add(m);
  }
  return cola.reversed.toList();
}

/// Segundos hasta el freno según el modelo RC T[k+1] = a·T[k] + b·P[k] + c (RLS) con la potencia actual. [creible]:
/// hay datos suficientes y el ajuste es físico (0 < a < 1, b ≥ 0) y mejor que la persistencia a un paso; [segundos]:
/// null si no llega en U.horizonteTermico o si la temperatura no viene subiendo.
({bool creible, int? segundos}) _segundosAlFreno(List<_Entrada> serie, double umbral) {
  const no = (creible: false, segundos: null);
  if (serie.length <= U.paresMinTermica) return no;
  final temp = [for (final m in serie) m.v['temp']!], pot = [for (final m in serie) m.v['potencia']!];
  if (temp.last >= umbral) return no;
  final rls = Rls(3);
  for (var k = 0; k + 1 < serie.length; k++) {
    rls.agregar([temp[k], pot[k], 1], temp[k + 1]);
  }
  final th = rls.theta;
  if (!(th[0] > 0 && th[0] < 1) || !(th[1] >= 0)) return no;
  var errModelo = 0.0, errPersistencia = 0.0;
  for (var k = 0; k + 1 < serie.length; k++) {
    final e = temp[k + 1] - rls.predecir([temp[k], pot[k], 1]), p = temp[k + 1] - temp[k];
    errModelo += e * e;
    errPersistencia += p * p;
  }
  if (!(errModelo < errPersistencia)) return no;
  const sinFreno = (creible: true, segundos: null);
  final n0 = math.max(0, serie.length - U.ventanaPendienteTermica);
  final seg = [for (var i = n0; i < serie.length; i++) serie[i].hora.difference(serie[n0].hora).inMilliseconds / 1000];
  if (!(regresion(seg, temp.sublist(n0)).pendiente > 0)) return sinFreno;
  final dt = serie.last.hora.difference(serie.first.hora).inMilliseconds / 1000 / (serie.length - 1);
  if (!(dt > 0)) return no;
  final pasos = (U.horizonteTermico.inMilliseconds / 1000 / dt).round();
  var t = temp.last;
  for (var j = 1; j <= pasos; j++) {
    t = rls.predecir([t, pot.last, 1]);
    if (!t.isFinite) return no;
    if (t >= umbral) return (creible: true, segundos: (j * dt).round());
  }
  return sinFreno;
}

/// Grados del freno: TjMax del helper (o el supuesto) menos el margen; lo mismo que usa la presión térmica del lector.
double limiteFreno(double? tjMax) => (tjMax ?? U.tjMaxSupuesto.toDouble()) - U.margenFreno;

/// Freno térmico: con grados, modelo RC con RLS y predicción a U.horizonteTermico con la potencia actual (si cruza
/// TjMax − margen, pide incidente); siempre, episodios de freno en las últimas 24 h. Sin ninguna señal térmica, nada.
Proyeccion? _freno(List<_Entrada> rec, AnalisisHorario? a, bool Function(String) mostrar) {
  const id = 'freno';
  if (rec.isEmpty) return null;
  final ult = rec.last;
  final umbral = limiteFreno(ult.v['tjMax']);
  final hayEpisodios = (a?.episodiosFreno ?? const []).isNotEmpty;
  if (!hayEpisodios && rec.every((m) => m.v['temp'] == null && (m.v['presion'] ?? 0) == 0)) return null; // sin señal
  final cola = _colaTermica(rec);
  final ajuste = cola.isEmpty ? (creible: false, segundos: null) : _segundosAlFreno(cola, umbral);
  final segundos = ajuste.segundos;
  // Con grados, «sin riesgo» sólo si el modelo es creíble o si los grados están lejos del freno.
  final lejos = cola.isNotEmpty && cola.every((m) => m.v['temp']! < umbral - U.margenSinRiesgoTermico);
  final conGrados = ult.v['temp'] != null;
  // Episodios: los del historial anteriores a las muestras recientes y las entradas a «frenando» de las recientes.
  final desde = ult.hora.subtract(U.ventanaFrenos), primera = rec.first.hora;
  var veces = 0;
  var siguePrevio = false;
  for (final (ini, fin) in a?.episodiosFreno ?? const <(DateTime, DateTime)>[]) {
    if (!fin.isBefore(desde) && ini.isBefore(primera)) {
      veces++;
      if (!fin.isBefore(primera.subtract(const Duration(minutes: 1)))) siguePrevio = true;
    }
  }
  var anterior = siguePrevio ? 2.0 : null;
  for (final m in rec) {
    if (m.hora.isBefore(desde)) continue;
    final p = m.v['presion'] ?? 0;
    if (p == 2 && anterior != 2) veces++;
    anterior = p;
  }
  final ver = mostrar(id);
  if (segundos != null) {
    return Proyeccion(
        id: id, titulo: Tx.frenoTemperatura, valor: Tx.frenoEn(segundos), nivel: Nivel.advertencia, mostrar: ver, pideIncidente: true);
  }
  if (veces > 0) return Proyeccion(id: id, titulo: Tx.frenoTemperatura, valor: Tx.vecesHoy(veces), mostrar: ver);
  if (!conGrados) return null; // sin grados no hay con qué afirmar «sin riesgo»
  if (conGrados && !ajuste.creible && !lejos) return null; // ajuste rechazado cerca del freno: no se afirma nada
  return Proyeccion(id: id, titulo: Tx.frenoTemperatura, valor: Tx.sinRiesgo, mostrar: ver);
}

// ---------------------------------------------------------------------------------------------------------------------
// Batería y SSD.

/// Salud de la batería (desgaste: Theil–Sen semanal de la capacidad a carga completa) y, descargando, autonomía con la
/// descarga suavizada por una EWMA rápida y una lenta.
List<Proyeccion> _bateria(List<_Entrada> rec, _Entrada ult, AnalisisHorario a, bool Function(String) mostrar) {
  final pct = ult.v['bat'];
  if (pct == null) return const [];
  final out = <Proyeccion>[];
  final llena = ult.v['batLlenaWh'], diseno = ult.v['batDisenoWh'];
  if (llena != null && diseno != null && diseno > 0) {
    final salud = (llena / diseno * 100).round();
    final t = a.series['batLlenaWh'];
    final valor = t != null && t.puntos >= U.semanasMinBateria
        ? Tx.bateriaTasa(salud, math.max(0, -t.pendiente * 30 / diseno * 100).round())
        : Tx.saludPct(salud);
    out.add(Proyeccion(id: 'bateria', titulo: Tx.saludBateria, valor: valor, mostrar: mostrar('bateria')));
  }
  double? rapida, lenta;
  DateTime? previa;
  for (final m in rec) {
    final w = m.v['batW'];
    if ((m.v['enchufada'] ?? 1) == 1 || w == null || w >= 0) {
      rapida = lenta = previa = null;
      continue;
    }
    final descarga = -w;
    if (previa == null) {
      rapida = lenta = descarga;
    } else {
      final dt = m.hora.difference(previa).inMilliseconds / 1000;
      if (dt > 0) {
        final ar = 1 - math.exp(-dt / U.tauBateriaRapida.inSeconds), al = 1 - math.exp(-dt / U.tauBateriaLenta.inSeconds);
        rapida = rapida! + ar * (descarga - rapida);
        lenta = lenta! + al * (descarga - lenta);
      }
    }
    previa = m.hora;
  }
  final restante = llena == null ? null : pct / 100 * llena;
  if (rapida != null && lenta != null && lenta >= U.descargaMinW && restante != null && restante > 0) {
    const id = 'bateria:autonomia';
    final h = restante / lenta, corta = restante / math.max(rapida, lenta), larga = restante / math.min(rapida, lenta);
    String d(double horas) => duracion(Duration(minutes: (horas * 60).round()));
    out.add(Proyeccion(
      id: id,
      titulo: Tx.autonomia,
      valor: d(corta) == d(larga) ? d(h) : Tx.autonomiaEntre(d(corta), d(larga)),
      mostrar: mostrar(id),
      medianaDias: h / 24,
      p10Dias: corta / 24,
      p90Dias: larga / 24,
    ));
  }
  return out;
}

/// Vida del SSD: regresión diaria del % de vida usado (o, si no se mueve, de los TB escritos) → años al ritmo actual.
List<Proyeccion> _ssd(AnalisisHorario a, bool Function(String) mostrar) {
  final discos = [for (final k in a.series.keys) if (k.startsWith('usadoPct:')) k.substring('usadoPct:'.length)]..sort();
  return [
    for (final n in discos)
      () {
        final id = 'ssd:$n';
        final titulo = discos.length > 1 ? Tx.vidaSsdDisco(int.tryParse(n) ?? 0) : Tx.vidaSsd;
        final t = a.series['usadoPct:$n']!, tb = a.series['escritoTB:$n'];
        final usado = t.ultimo;
        var ritmo = t.dias >= U.diasMinimos ? t.pendiente * 365 : 0.0;
        if (!(ritmo > 0) && tb != null && tb.dias >= U.diasMinimos && tb.pendiente > 0 && tb.ultimo > 0 && usado > 0) {
          ritmo = tb.pendiente * 365 * usado / tb.ultimo;
        }
        if (!(ritmo > 0)) return Proyeccion(id: id, titulo: titulo, valor: Tx.sinTendencia, mostrar: mostrar(id));
        final anios = math.max(0.0, 100 - usado) / ritmo;
        return Proyeccion(
          id: id,
          titulo: titulo,
          valor: anios > U.aniosMaxSsd ? Tx.masDeAnios(U.aniosMaxSsd) : Tx.anios(anios.round()),
          mostrar: mostrar(id),
        );
      }(),
  ];
}

// ---------------------------------------------------------------------------------------------------------------------
// Incidentes.

/// Incidentes que abren las proyecciones (spec §8): espacio y fuga con p10 dentro de U.p10Incidente días y nivel
/// advertencia (una proyección informativa, como «en más de N días» o la de una instalación aislada, no abre); commit y
/// freno cuando la proyección lo pide. Siempre advertencia, con la serie reciente del recurso. Las que no se muestran no
/// abren nada.
List<Incidente> incidentesDe(List<Proyeccion> l, DateTime t, List<Muestra> recientes) {
  bool dentroDe(Proyeccion p) => p.nivel == Nivel.advertencia && p.p10Dias != null && p.p10Dias! <= U.p10Incidente;
  if (l.every((p) => !p.mostrar || !(p.pideIncidente || dentroDe(p)))) return const [];
  final rec = _entradas(recientes);
  final mins = [for (final (_, m) in _porMinuto(rec)) m];
  final ult = rec.isEmpty ? null : rec.last;
  List<double> serie(List<_Entrada> l, double? Function(_Entrada) f) => [for (final m in l) ?f(m)];
  final out = <Incidente>[];
  for (final p in l) {
    if (!p.mostrar) continue;
    final dentro = dentroDe(p);
    if (p.id.startsWith('espacio:') && dentro) {
      final u = p.id.substring('espacio:'.length);
      // Columna exacta del disco cuya primera letra es la de la proyección.
      final letras = [
        for (final k in ult?.v.keys ?? const <String>[])
          if (k.startsWith('usado:') && k.length > 'usado:'.length && k['usado:'.length] == u) k.substring('usado:'.length)
      ].firstOrNull;
      out.add(Incidente(
        id: p.id,
        tipo: TipoIncidente.espacio,
        nivel: Nivel.advertencia,
        desde: t,
        titulo: p.titulo,
        // El título ya dice «se llena»: el dato no lo repite.
        dato: p.p10Dias != null && p.valor == Tx.podriaLlenarseEn(p.p10Dias!.round()) ? Tx.posibleEnDias(p.p10Dias!.round()) : p.valor,
        unidad: u,
        confianza: p.confianza,
        serie: letras == null
            ? const []
            : serie(mins, (m) {
                final a = m.v['usado:$letras'], b = m.v['totalGB:$letras'];
                return a == null || b == null || b <= 0 ? null : a / b * 100;
              }),
        limite: letras == null ? null : 100,
      ));
    } else if (p.id.startsWith('fuga:') && dentro) {
      final clave = p.id.substring('fuga:'.length);
      final nombre = ult?.apps[clave]?.$1 ?? clave;
      out.add(Incidente(
        id: p.id,
        tipo: TipoIncidente.fuga,
        nivel: Nivel.advertencia,
        desde: t,
        titulo: p.titulo,
        dato: p.valor,
        confianza: p.confianza,
        involucrados: [Involucrado(nombre, 0, p.valor, Papel.causa)],
        serie: serie(mins, (m) => m.apps[clave]?.$2),
        medida: MedidaSerie.megabytes,
      ));
    } else if (p.id == 'commit' && p.pideIncidente) {
      out.add(Incidente(
        id: 'memoria:',
        tipo: TipoIncidente.memoria,
        nivel: Nivel.advertencia,
        desde: t,
        titulo: Tx.memoriaSeAgota,
        dato: p.valor,
        confianza: p.confianza,
        serie: serie(mins, (m) => m.v['commit']),
        limite: 100,
      ));
    } else if (p.id == 'freno' && p.pideIncidente) {
      out.add(Incidente(
        id: 'temperatura:',
        tipo: TipoIncidente.temperatura,
        nivel: Nivel.advertencia,
        desde: t,
        titulo: Tx.riesgoFreno,
        dato: p.valor,
        serie: serie(rec, (m) => m.v['temp']),
        limite: limiteFreno(rec.isEmpty ? null : rec.last.v['tjMax']),
      ));
    }
  }
  return out;
}
