// Autoevaluación nocturna de las proyecciones (tarea 1.16, investigación 07 §6): backtest de origen móvil sobre las
// series horarias del historial con MASE (Hyndman y Koehler, 2006), pinball (Gneiting y Raftery, 2007) y cobertura de
// la banda p10–p90. Una proyección con MASE >= 1 (no le gana a «todo sigue igual») no se muestra hasta que otra
// evaluación diga lo contrario; con cobertura fuera de 75–85 % se da un empujón acotado a su ACI (en el motor).
//
// Todo lo de acá es puro y determinista dado (series, ahora): sin reloj de pared. [evaluarCarpeta] lee y escribe
// archivos: se corre con `Isolate.run`.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../historial/almacen.dart';
import 'estadistica.dart';
import 'proyecciones.dart';
import 'umbrales.dart';

/// Nombre del archivo de la autoevaluación dentro de la carpeta de datos (lo borra también «Borrar historial»).
const archivoAutoevaluacion = 'evaluacion.json';

/// Estado de una proyección sin orígenes suficientes o sin error del ingenuo con que escalar el MASE.
const sinDatosSuficientes = 'sin datos suficientes';

/// Pronóstico a [horizonte] pasos con lo que se sabe hasta el final de [pasado].
typedef Pronosticador = ({double p10, double mediana, double p90}) Function(List<double> pasado, int horizonte);

class ResultadoEvaluacion {
  const ResultadoEvaluacion({required this.mase, required this.pinball10, required this.pinball90, required this.cobertura, required this.fecha, this.estado});

  /// Resultado sin métricas (se muestra la proyección).
  ResultadoEvaluacion.insuficiente(this.fecha)
      : mase = double.nan,
        pinball10 = double.nan,
        pinball90 = double.nan,
        cobertura = double.nan,
        estado = sinDatosSuficientes;

  final double mase, pinball10, pinball90, cobertura;
  final DateTime fecha;

  /// Null si hubo métricas; si no, [sinDatosSuficientes].
  final String? estado;

  bool get suficiente => estado == null && mase.isFinite;

  /// La proyección no se muestra: no le gana al ingenuo. Sin datos suficientes, nunca.
  bool get oculta => suficiente && mase >= U.maseMaxProyeccion;

  Map<String, Object> toJson() => {
        if (mase.isFinite) 'mase': mase,
        if (pinball10.isFinite) 'pinball10': pinball10,
        if (pinball90.isFinite) 'pinball90': pinball90,
        if (cobertura.isFinite) 'cobertura': cobertura,
        'fecha': fecha.millisecondsSinceEpoch,
        'estado': ?estado,
      };

  /// Null si [j] no tiene la forma de [toJson].
  static ResultadoEvaluacion? deJson(Object? j) {
    if (j is! Map || j['fecha'] is! num) return null;
    double n(String k) => switch (j[k]) { final num v when v.isFinite => v.toDouble(), _ => double.nan };
    final fecha = DateTime.fromMillisecondsSinceEpoch((j['fecha'] as num).toInt());
    final m = n('mase');
    if (j['estado'] != null || !m.isFinite) return ResultadoEvaluacion.insuficiente(fecha);
    return ResultadoEvaluacion(mase: m, pinball10: n('pinball10'), pinball90: n('pinball90'), cobertura: n('cobertura'), fecha: fecha);
  }
}

double _media(Iterable<double> v) {
  var s = 0.0, k = 0;
  for (final x in v) {
    s += x;
    k++;
  }
  return k == 0 ? double.nan : s / k;
}

/// MASE: error absoluto medio de [pron] contra [real], dividido por el error medio del ingenuo «todo sigue igual» a
/// [paso] pasos en [entrenamiento] (a un paso por omisión; para pronósticos a h pasos se pasa h, así el ingenuo da 1).
/// NaN sin datos o sin error del ingenuo (serie plana).
double mase(List<double> real, List<double> pron, List<double> entrenamiento, {int paso = 1}) {
  final n = math.min(real.length, pron.length);
  final escala = _media([for (var t = paso; t < entrenamiento.length; t++) (entrenamiento[t] - entrenamiento[t - paso]).abs()]);
  if (n == 0 || !(escala > 0)) return double.nan;
  return _media([for (var i = 0; i < n; i++) (real[i] - pron[i]).abs()]) / escala;
}

/// Pérdida pinball media del cuantil [tau] ([q]) contra [real]. NaN sin datos.
double pinball(List<double> real, List<double> q, double tau) {
  final n = math.min(real.length, q.length);
  return _media([
    for (var i = 0; i < n; i++)
      real[i] >= q[i] ? tau * (real[i] - q[i]) : (tau - 1) * (real[i] - q[i]),
  ]);
}

/// Parte de [real] dentro de la banda [p10]–[p90] (bordes incluidos). NaN sin datos.
double cobertura(List<double> real, List<double> p10, List<double> p90) {
  final n = math.min(real.length, math.min(p10.length, p90.length));
  return _media([
    for (var i = 0; i < n; i++) real[i] >= math.min(p10[i], p90[i]) && real[i] <= math.max(p10[i], p90[i]) ? 1.0 : 0.0,
  ]);
}

/// Backtest de origen móvil: [origenes] orígenes seguidos al final de [serie]; desde cada uno, [p] pronostica a
/// [horizonte] pasos con el pasado y se compara con el valor real. El entrenamiento del MASE es la serie antes del
/// primer origen (al menos U.entrenamientoMinEvaluacion puntos). Con menos datos, o sin error del ingenuo,
/// «sin datos suficientes».
ResultadoEvaluacion evaluar(List<double> serie, Pronosticador p, {required int horizonte, int origenes = U.origenesEvaluacion, DateTime? fecha}) {
  final f = fecha ?? DateTime.fromMillisecondsSinceEpoch(0);
  final primero = serie.length - horizonte - origenes + 1;
  if (horizonte < 1 || origenes < 1 || primero < math.max(U.entrenamientoMinEvaluacion, horizonte + 1)) {
    return ResultadoEvaluacion.insuficiente(f);
  }
  final real = <double>[], med = <double>[], q10 = <double>[], q90 = <double>[];
  for (var o = primero; o < primero + origenes; o++) {
    final r = p(serie.sublist(0, o), horizonte);
    real.add(serie[o + horizonte - 1]);
    med.add(r.mediana);
    q10.add(r.p10);
    q90.add(r.p90);
  }
  final m = mase(real, med, serie.sublist(0, primero), paso: horizonte);
  if (!m.isFinite) return ResultadoEvaluacion.insuficiente(f);
  return ResultadoEvaluacion(
      mase: m, pinball10: pinball(real, q10, 0.1), pinball90: pinball(real, q90, 0.9), cobertura: cobertura(real, q10, q90), fecha: f);
}

final _z80 = normalInv(0.9);

/// El pronosticador de tendencia de las proyecciones: último valor + pendiente de Theil–Sen·h (con [escalonMinimo], sin
/// los escalones, como el disco). Banda: cuantiles 10 y 90 de sus propios errores a h pasos dentro del pasado (con
/// menos de U.erroresMinBandaEvaluacion, el intervalo de Sen), escalada por [escala] (la de ACI) alrededor de la mediana.
Pronosticador pronosticadorSen({double? escalonMinimo, double escala = 1}) => (pasado, h) {
      final n = pasado.length;
      if (n == 0) return (p10: double.nan, mediana: double.nan, p90: double.nan);
      final x = [for (var i = 0; i < n; i++) i.toDouble()];
      final marcas = escalonMinimo == null ? null : marcarEscalones(x, pasado, minimoGB: escalonMinimo);
      List<double> limpia(int m) => marcas == null ? pasado.sublist(0, m) : limpiarEscalones(pasado, marcas, m).limpia;
      double pendiente(int m) => m < 2 ? 0 : theilSen(x.sublist(0, m), limpia(m)).pendiente;
      final b = pendiente(n);
      final med = pasado.last + b * h;
      final err = [for (var o = 3; o + h <= n; o++) pasado[o + h - 1] - (pasado[o - 1] + pendiente(o) * h)];
      double lo = 0, hi = 0;
      if (err.length >= U.erroresMinBandaEvaluacion) {
        lo = percentil(err, 0.1);
        hi = percentil(err, 0.9);
      } else {
        final t = tendencia(x, limpia(n));
        if (t != null) {
          lo = (t.pendienteEn(-_z80) - b) * h;
          hi = (t.pendienteEn(_z80) - b) * h;
        }
      }
      final e = math.max(escala, 0.0);
      return (p10: med + math.min(0.0, lo) * e, mediana: med, p90: med + math.max(0.0, hi) * e);
    };

/// Hay que evaluar: después de las U.horaEvaluacion y más de U.entreEvaluaciones desde la [ultima] (o nunca). Una
/// [ultima] en el futuro por más de U.relojAdelantadoMax (el reloj volvió atrás) cuenta como nunca.
bool debeEvaluar(DateTime? ultima, DateTime ahora) {
  if (ahora.hour < U.horaEvaluacion) return false;
  if (ultima == null || ultima.difference(ahora) > U.relojAdelantadoMax) return true;
  return ahora.difference(ultima) > U.entreEvaluaciones;
}

/// Evalúa cada proyección que tiene serie en el historial: `espacio:<letra>` (`usado:*`, bloques diarios, Theil–Sen sin
/// escalones y la escala de ACI a 1 día), `ssd:<n>` (`usadoPct:<n>` diaria o, si no alcanza, `escritoTB:<n>`) y
/// `bateria` (`batLlenaWh` semanal). Horizonte de un bloque. Las de minutos (commit, fugas, freno, autonomía) no tienen
/// serie horaria con qué evaluarse.
Map<String, ResultadoEvaluacion> evaluarSeries(Map<String, List<PuntoHistorico>> horarias,
    {required DateTime ahora, Map<String, double> escalas = const {}}) {
  final out = <String, ResultadoEvaluacion>{};
  const dia = Duration(days: 1), semana = Duration(days: 7);
  ResultadoEvaluacion ev(List<double> y, Pronosticador p) => evaluar(y, p, horizonte: 1, fecha: ahora);
  final cols = horarias.keys.toList()..sort();
  for (final col in cols) {
    final pts = horarias[col]!;
    if (col.startsWith('usado:')) {
      final letras = col.substring('usado:'.length);
      if (letras.isEmpty) continue;
      final id = 'espacio:${letras[0]}';
      final total = [for (final p in horarias['totalGB:$letras'] ?? const <PuntoHistorico>[]) if (!p.hueco) p.media!].lastOrNull;
      final minimo = math.max(U.escalonMinGB, U.escalonMinFraccion * (total ?? 0));
      out[id] = ev(bloquesDe(pts, dia), pronosticadorSen(escalonMinimo: minimo, escala: escalas['$id@1'] ?? 1));
    } else if (col.startsWith('usadoPct:')) {
      final n = col.substring('usadoPct:'.length);
      var r = ev(bloquesDe(pts, dia), pronosticadorSen());
      final tb = horarias['escritoTB:$n'];
      if (!r.suficiente && tb != null) r = ev(bloquesDe(tb, dia), pronosticadorSen());
      out['ssd:$n'] = r;
    } else if (col == 'batLlenaWh') {
      out['bateria'] = ev(bloquesDe(pts, semana, usarMediana: true), pronosticadorSen());
    }
  }
  return out;
}

/// Contenido de evaluacion.json.
Map<String, Object> evaluacionJson(DateTime fecha, Map<String, ResultadoEvaluacion> r) => {
      'v': 1,
      'fecha': fecha.millisecondsSinceEpoch,
      'proyecciones': {for (final e in r.entries) e.key: e.value.toJson()},
    };

/// (fecha, resultados) de un evaluacion.json; null si está roto o no tiene la forma esperada.
(DateTime, Map<String, ResultadoEvaluacion>)? leerEvaluacion(List<int> bytes) {
  try {
    final j = jsonDecode(utf8.decode(bytes));
    if (j is! Map || j['v'] != 1 || j['fecha'] is! num || j['proyecciones'] is! Map) return null;
    final out = <String, ResultadoEvaluacion>{};
    (j['proyecciones'] as Map).forEach((k, v) {
      final r = ResultadoEvaluacion.deJson(v);
      if (k is String && r != null) out[k] = r;
    });
    return (DateTime.fromMillisecondsSinceEpoch((j['fecha'] as num).toInt()), out);
  } catch (_) {
    return null;
  }
}

/// Lee las series horarias de la carpeta de datos [ruta] hasta [ahora], las evalúa y guarda evaluacion.json (archivo
/// temporal + renombrar). Para `Isolate.run`: recibe sólo datos simples.
Future<Map<String, ResultadoEvaluacion>> evaluarCarpeta(String ruta, {required DateTime ahora, Map<String, double> escalas = const {}}) async {
  final r = evaluarSeries(await leerHorarias(Directory(ruta), ahora: ahora), ahora: ahora, escalas: escalas);
  // Sin crear la carpeta: si ya no existe (se borró), la escritura falla y el motor conserva la evaluación anterior.
  final sep = Platform.pathSeparator;
  final tmp = File('$ruta$sep$archivoAutoevaluacion.tmp');
  tmp.writeAsStringSync(jsonEncode(evaluacionJson(ahora, r)), flush: true);
  tmp.renameSync('$ruta$sep$archivoAutoevaluacion');
  return r;
}
