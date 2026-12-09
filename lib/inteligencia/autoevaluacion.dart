// Autoevaluación nocturna de las proyecciones (tarea 1.16, investigación 07 §6): backtest de origen móvil sobre las
// series horarias del historial con MASE (Hyndman y Koehler, 2006), pinball (Gneiting y Raftery, 2007) y cobertura de
// la banda p10–p90. Una proyección con MASE >= 1 (no le gana a «todo sigue igual») no se muestra, con histéresis: vuelve
// recién con MASE <= 0,9.
//
// Qué se evalúa: en la práctica, sólo el disco (`espacio:<letra>`, uso diario, horizonte de 1 día, todos los orígenes
// con 14 días de entrenamiento). El SSD (`ssd:<n>`: % de vida en enteros, a escalones) y la batería (`bateria`: una
// serie semanal que en 30 días de historial nunca junta orígenes) quedan como «no evaluable» y nunca se ocultan. Commit,
// fugas, freno y autonomía son de minutos: no tienen serie horaria y no se evalúan (no hay entrada).
//
// La calibración de las bandas no se hace acá: el motor empuja cada ACI según la cobertura de su propio buffer (las
// bandas mostradas ya verificadas), no según la banda del pronosticador de esta evaluación.
//
// Todo lo de acá es puro y determinista dado (series, ahora): sin reloj de pared. [evaluarCarpeta] sólo lee archivos
// (para `Isolate.run`); evaluacion.json lo escribe el motor.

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

/// Estado de una proyección que no se evalúa (SSD, batería): nunca se oculta.
const noEvaluable = 'no evaluable';

/// Pronóstico a [horizonte] pasos con lo que se sabe hasta el final de [pasado] (NaN = bloque sin datos).
typedef Pronosticador = ({double p10, double mediana, double p90}) Function(List<double> pasado, int horizonte);

class ResultadoEvaluacion {
  /// [oculta]: decisión ya tomada (con histéresis, ver [conHisteresis]); por omisión, MASE >= U.maseMaxProyeccion.
  ResultadoEvaluacion(
      {required this.mase, required this.pinball10, required this.pinball90, required this.cobertura, required this.fecha, this.estado, bool? oculta})
      : oculta = oculta ?? (estado == null && mase.isFinite && mase >= U.maseMaxProyeccion);

  /// Resultado sin métricas: no oculta por sí mismo ([oculta] sólo para conservar el de la noche anterior).
  ResultadoEvaluacion.insuficiente(this.fecha, {this.estado = sinDatosSuficientes, this.oculta = false})
      : mase = double.nan,
        pinball10 = double.nan,
        pinball90 = double.nan,
        cobertura = double.nan;

  final double mase, pinball10, pinball90, cobertura;
  final DateTime fecha;

  /// Null si hubo métricas; si no, [sinDatosSuficientes] o [noEvaluable].
  final String? estado;

  /// La proyección no se muestra. Sin métricas, sólo si ya estaba oculta (una noche sin datos no rompe la histéresis).
  final bool oculta;

  bool get suficiente => estado == null && mase.isFinite;

  /// Histéresis contra la evaluación [previa] del mismo id: oculta con MASE >= U.maseMaxProyeccion; si ya estaba
  /// oculta, sigue así salvo con MASE <= U.maseMostrarDeNuevo. Sin métricas, se conserva el oculta de la [previa].
  ResultadoEvaluacion conHisteresis(ResultadoEvaluacion? previa) {
    if (!suficiente) return ResultadoEvaluacion.insuficiente(fecha, estado: estado ?? sinDatosSuficientes, oculta: previa?.oculta ?? false);
    final o = (previa?.oculta ?? false) ? mase > U.maseMostrarDeNuevo : mase >= U.maseMaxProyeccion;
    return ResultadoEvaluacion(mase: mase, pinball10: pinball10, pinball90: pinball90, cobertura: cobertura, fecha: fecha, oculta: o);
  }

  Map<String, Object> toJson() => {
        if (mase.isFinite) 'mase': mase,
        if (pinball10.isFinite) 'pinball10': pinball10,
        if (pinball90.isFinite) 'pinball90': pinball90,
        if (cobertura.isFinite) 'cobertura': cobertura,
        'fecha': fecha.millisecondsSinceEpoch,
        'oculta': oculta,
        'estado': ?estado,
      };

  /// Null si [j] no tiene la forma de [toJson].
  static ResultadoEvaluacion? deJson(Object? j) {
    if (j is! Map || j['fecha'] is! num) return null;
    double n(String k) => switch (j[k]) { final num v when v.isFinite => v.toDouble(), _ => double.nan };
    final fecha = DateTime.fromMillisecondsSinceEpoch((j['fecha'] as num).toInt());
    final m = n('mase'), estado = j['estado'], o = j['oculta'];
    if (estado != null || !m.isFinite) {
      return ResultadoEvaluacion.insuficiente(fecha, estado: estado is String ? estado : sinDatosSuficientes, oculta: o == true);
    }
    return ResultadoEvaluacion(
        mase: m, pinball10: n('pinball10'), pinball90: n('pinball90'), cobertura: n('cobertura'), fecha: fecha, oculta: o is bool ? o : null);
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

/// Hay un escalón marcado entre los índices [desde] (excluido) y [hasta] (incluido). [excluir]: índices donde cae un
/// escalón (el salto va del punto anterior a ese).
bool _cruza(Set<int> excluir, int desde, int hasta) => excluir.any((i) => i > desde && i <= hasta);

/// MASE: error absoluto medio de [pron] contra [real], dividido por el error medio del ingenuo «todo sigue igual» a
/// [paso] pasos en [entrenamiento] (a un paso por omisión; para pronósticos a h pasos se pasa h, así el ingenuo da 1).
/// El ingenuo salta los pares con un bloque sin datos (NaN) o un escalón de [excluir] en el medio. NaN sin datos o
/// sin error del ingenuo (serie plana).
double mase(List<double> real, List<double> pron, List<double> entrenamiento, {int paso = 1, Set<int> excluir = const {}}) {
  final n = math.min(real.length, pron.length);
  final escala = _media([
    for (var t = paso; t < entrenamiento.length; t++)
      if (entrenamiento[t].isFinite && entrenamiento[t - paso].isFinite && !_cruza(excluir, t - paso, t))
        (entrenamiento[t] - entrenamiento[t - paso]).abs(),
  ]);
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

/// Backtest de origen móvil sobre [serie] (bloques parejos en el tiempo; NaN = bloque sin datos): todos los orígenes
/// desde U.entrenamientoMinEvaluacion bloques; desde cada uno, [p] pronostica a [horizonte] pasos con el pasado y se
/// compara con el valor real. Se saltan los orígenes sin dato en el origen o en el objetivo y los que tienen un escalón
/// de [excluir] en la ventana (instalaciones: no son tendencia, igual que en las proyecciones). El entrenamiento del
/// MASE es la serie antes del primer origen. Con menos de [origenes] orígenes puntuados, o sin error del ingenuo,
/// «sin datos suficientes».
ResultadoEvaluacion evaluar(List<double> serie, Pronosticador p,
    {required int horizonte, int origenes = U.origenesEvaluacion, Set<int> excluir = const {}, DateTime? fecha}) {
  final f = fecha ?? DateTime.fromMillisecondsSinceEpoch(0);
  final primero = math.max(U.entrenamientoMinEvaluacion, horizonte + 1);
  if (horizonte < 1 || origenes < 1 || serie.length - horizonte < primero) return ResultadoEvaluacion.insuficiente(f);
  final real = <double>[], med = <double>[], q10 = <double>[], q90 = <double>[];
  for (var o = primero; o <= serie.length - horizonte; o++) {
    final objetivo = o + horizonte - 1;
    if (!serie[o - 1].isFinite || !serie[objetivo].isFinite || _cruza(excluir, o - 1, objetivo)) continue;
    final r = p(serie.sublist(0, o), horizonte);
    if (!r.mediana.isFinite) continue;
    real.add(serie[objetivo]);
    med.add(r.mediana);
    q10.add(r.p10);
    q90.add(r.p90);
  }
  if (real.length < origenes) return ResultadoEvaluacion.insuficiente(f);
  final m = mase(real, med, serie.sublist(0, primero), paso: horizonte, excluir: excluir);
  if (!m.isFinite) return ResultadoEvaluacion.insuficiente(f);
  return ResultadoEvaluacion(
      mase: m, pinball10: pinball(real, q10, 0.1), pinball90: pinball(real, q90, 0.9), cobertura: cobertura(real, q10, q90), fecha: f);
}

final _z80 = normalInv(0.9);

/// El pronosticador de tendencia de las proyecciones: último valor + pendiente de Theil–Sen·h, con el tiempo real
/// (índice del bloque; los bloques sin datos no se juntan) y, con [escalonMinimo], sin los escalones (como el disco).
/// Banda: cuantiles 10 y 90 de sus propios errores a h pasos dentro del pasado (con menos de
/// U.erroresMinBandaEvaluacion, el intervalo de Sen), escalada por [escala] alrededor de la mediana.
Pronosticador pronosticadorSen({double? escalonMinimo, double escala = 1}) => (pasado, h) {
      final xs = <double>[], ys = <double>[];
      final porIndice = <int, double>{};
      for (var i = 0; i < pasado.length; i++) {
        if (!pasado[i].isFinite) continue;
        xs.add(i.toDouble());
        ys.add(pasado[i]);
        porIndice[i] = pasado[i];
      }
      final n = ys.length;
      if (n == 0) return (p10: double.nan, mediana: double.nan, p90: double.nan);
      final marcas = escalonMinimo == null ? null : marcarEscalones(xs, ys, minimoGB: escalonMinimo);
      List<double> limpia(int m) => marcas == null ? ys.sublist(0, m) : limpiarEscalones(ys, marcas, m).limpia;
      double pendiente(int m) => m < 2 ? 0 : theilSen(xs.sublist(0, m), limpia(m)).pendiente;
      final b = pendiente(n);
      final hReal = pasado.length - 1 - xs.last + h; // desde el último bloque con datos
      final med = ys.last + b * hReal;
      final err = <double>[];
      for (var k = 3; k <= n; k++) {
        final real = porIndice[xs[k - 1].toInt() + h];
        if (real != null) err.add(real - (ys[k - 1] + pendiente(k) * h));
      }
      double lo = 0, hi = 0;
      if (err.length >= U.erroresMinBandaEvaluacion) {
        lo = percentil(err, 0.1) * hReal / h;
        hi = percentil(err, 0.9) * hReal / h;
      } else {
        final t = tendencia(xs, limpia(n));
        if (t != null) {
          lo = (t.pendienteEn(-_z80) - b) * hReal;
          hi = (t.pendienteEn(_z80) - b) * hReal;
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

/// Media de cada día calendario local (de medianoche a medianoche) desde el día del primer punto con datos hasta el
/// del último; NaN en los días sin datos (así el índice es el tiempo real en días). El día sale de los campos de fecha
/// (contados como días UTC), así un día de 23 h o de 25 h (cambio de hora) es un bloque y no corre el índice.
List<double> bloquesDiarios(List<PuntoHistorico> pts) {
  int dia(DateTime t) => DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  final validos = [for (final p in pts) if (!p.hueco && p.media!.isFinite) p];
  if (validos.isEmpty) return const [];
  final d0 = validos.map((p) => dia(p.t)).reduce(math.min);
  final grupos = <int, List<double>>{};
  for (final p in validos) {
    grupos.putIfAbsent(dia(p.t) - d0, () => []).add(p.media!);
  }
  final ultimo = grupos.keys.reduce(math.max);
  return [for (var i = 0; i <= ultimo; i++) grupos.containsKey(i) ? _media(grupos[i]!) : double.nan];
}

/// Evalúa cada proyección que tiene serie en el historial: `espacio:<letra>` (`usado:<letras>` en días calendario,
/// Theil–Sen sin escalones con el mínimo del disco y la escala de ACI a 1 día; los orígenes con un escalón marcado en
/// la ventana no se puntúan). `ssd:<n>` (`usadoPct:<n>`) y `bateria` (`batLlenaWh`) quedan «no evaluable».
Map<String, ResultadoEvaluacion> evaluarSeries(Map<String, List<PuntoHistorico>> horarias,
    {required DateTime ahora, Map<String, double> escalas = const {}}) {
  final out = <String, ResultadoEvaluacion>{};
  final cols = horarias.keys.toList()..sort();
  for (final col in cols) {
    final pts = horarias[col]!;
    if (col.startsWith('usado:')) {
      final letras = col.substring('usado:'.length);
      if (letras.isEmpty) continue;
      final id = 'espacio:${letras[0]}';
      final total = [for (final p in horarias['totalGB:$letras'] ?? const <PuntoHistorico>[]) if (!p.hueco) p.media!].lastOrNull;
      final minimo = math.max(U.escalonMinGB, U.escalonMinFraccion * (total ?? 0));
      final serie = bloquesDiarios(pts);
      final idx = [for (var i = 0; i < serie.length; i++) if (serie[i].isFinite) i];
      final marcas = marcarEscalones([for (final i in idx) i.toDouble()], [for (final i in idx) serie[i]], minimoGB: minimo);
      final excluir = {for (var k = 1; k < idx.length; k++) if (k - 1 < marcas.length && marcas[k - 1]) idx[k]};
      out[id] = evaluar(serie, pronosticadorSen(escalonMinimo: minimo, escala: escalas['$id@1'] ?? 1),
          horizonte: 1, excluir: excluir, fecha: ahora);
    } else if (col.startsWith('usadoPct:')) {
      out['ssd:${col.substring('usadoPct:'.length)}'] = ResultadoEvaluacion.insuficiente(ahora, estado: noEvaluable);
    } else if (col == 'batLlenaWh') {
      out['bateria'] = ResultadoEvaluacion.insuficiente(ahora, estado: noEvaluable);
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

/// Lee las series horarias de la carpeta de datos [ruta] hasta [ahora] y las evalúa. Sólo lee (el motor guarda
/// evaluacion.json si el resultado sigue vigente). Para `Isolate.run`: recibe sólo datos simples.
Future<Map<String, ResultadoEvaluacion>> evaluarCarpeta(String ruta, {required DateTime ahora, Map<String, double> escalas = const {}}) async =>
    evaluarSeries(await leerHorarias(Directory(ruta), ahora: ahora), ahora: ahora, escalas: escalas);
