// Proyecciones (tarea 1.15, investigación 07): disco, commit, fugas, freno térmico, vida del SSD y batería, con rango
// p10–p90. Lo caro (series horarias de 30 días, pendientes de a pares) se calcula en otro isolate al arrancar y cada
// hora ([FuenteProyecciones]); [proyectar] combina ese análisis con las muestras recientes en memoria y es puro: el
// mismo análisis y las mismas muestras dan las mismas proyecciones (la hora sale de Muestra.hora).

import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import '../formato.dart';
import '../historial/almacen.dart';
import '../historial/segmentos.dart';
import '../incidentes.dart';
import '../modelo.dart';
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

  /// Pendiente de Sen por día y p de Mann–Kendall (Hamed–Rao).
  final double pendiente, p;

  /// √Var(S) corregida; [pares] = cantidad de pendientes de a pares.
  final double sigmaS;
  final int pares;

  /// Pendientes de a pares ordenadas (por día), submuestreadas a lo sumo a [_maxCuantiles] valores.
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
}

/// Tendencia de (x en días, y). Con [pisoSalto] se quitan los escalones: una diferencia entre puntos seguidos que se
/// aparta de la esperada (pendiente mediana × Δx) en más de U.saltoMad·MAD (y del piso) se descuenta del resto de la
/// serie. Null con menos de 3 puntos.
TendenciaSerie? tendencia(List<double> x, List<double> y, {double? pisoSalto}) {
  final n = math.min(x.length, y.length);
  if (n < 3) return null;
  final ys = pisoSalto == null ? y.sublist(0, n) : _sinSaltos(x, y, pisoSalto);
  final xs = x.sublist(0, n);
  final pend = pendientesOrdenadas(xs, ys);
  if (pend.isEmpty) return null;
  final mk = mannKendallCompleto(ys);
  final m = pend.length;
  final cuantiles = m <= _maxCuantiles
      ? pend
      : [for (var i = 0; i < _maxCuantiles; i++) pend[(i * (m - 1) / (_maxCuantiles - 1)).round()]];
  return TendenciaSerie(
    pendiente: mediana(pend),
    p: mk.p,
    sigmaS: math.sqrt(mk.varianza),
    pares: m,
    cuantiles: cuantiles,
    dias: xs.last - xs.first,
    puntos: n,
    ultimo: y[n - 1],
  );
}

List<double> _sinSaltos(List<double> x, List<double> y, double piso) {
  final n = math.min(x.length, y.length);
  final ritmos = [for (var i = 1; i < n; i++) if (x[i] > x[i - 1]) (y[i] - y[i - 1]) / (x[i] - x[i - 1])];
  final ritmo = mediana(ritmos);
  final e = [for (var i = 1; i < n; i++) (y[i] - y[i - 1]) - ritmo * (x[i] - x[i - 1])];
  final med = mediana(e);
  final mad = mediana([for (final v in e) (v - med).abs()]);
  final limite = math.max(U.saltoMad * mad, piso);
  final out = [y[0]];
  var corrimiento = 0.0;
  for (var i = 1; i < n; i++) {
    if ((e[i - 1] - med).abs() > limite) corrimiento += e[i - 1];
    out.add(y[i] - corrimiento);
  }
  return out;
}

/// Lo que se saca de las series horarias: tendencias por columna (`usado:<letras>` horaria, `usadoPct:<n>` y
/// `escritoTB:<n>` diarias, `batLlenaWh` semanal) y las horas con freno térmico.
class AnalisisHorario {
  const AnalisisHorario({this.series = const {}, this.horasFreno = const []});

  final Map<String, TendenciaSerie> series;
  final List<DateTime> horasFreno;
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

/// Análisis de las series horarias (caro: pensado para `Isolate.run`).
AnalisisHorario analizar(Map<String, List<PuntoHistorico>> horarias) {
  final series = <String, TendenciaSerie>{};
  final frenos = <DateTime>[];
  horarias.forEach((col, pts) {
    TendenciaSerie? t;
    if (col.startsWith('usado:')) {
      final (x, y) = _bloques(pts, null);
      t = tendencia(x, y, pisoSalto: U.pisoSaltoGB);
    } else if (col.startsWith('usadoPct:') || col.startsWith('escritoTB:')) {
      final (x, y) = _bloques(pts, const Duration(days: 1));
      t = tendencia(x, y);
    } else if (col == 'batLlenaWh') {
      final (x, y) = _bloques(pts, const Duration(days: 7), usarMediana: true);
      t = tendencia(x, y);
    } else if (col == 'presion') {
      frenos.addAll([for (final p in pts) if (!p.hueco && p.max! >= 2) p.t]);
    }
    if (t != null) {
      // Los días cubiertos son los de los datos, no los de los bloques.
      series[col] = TendenciaSerie(
          pendiente: t.pendiente,
          p: t.p,
          sigmaS: t.sigmaS,
          pares: t.pares,
          cuantiles: t.cuantiles,
          dias: _span(pts),
          puntos: t.puntos,
          ultimo: t.ultimo);
    }
  });
  return AnalisisHorario(series: series, horasFreno: frenos);
}

/// Columnas del nivel horario que usan las proyecciones.
bool _columnaProyectable(String c) =>
    c.startsWith('usado:') || c.startsWith('usadoPct:') || c.startsWith('escritoTB:') || c == 'batLlenaWh' || c == 'presion';

/// Series horarias de 30 días de las columnas que usan las proyecciones (las del último archivo horario). Pensada para
/// `Isolate.run`.
Future<Map<String, List<PuntoHistorico>>> leerHorarias(Directory raiz, {DateTime? ahora}) async {
  final dir = Directory('${raiz.path}${Platform.pathSeparator}hora');
  if (!dir.existsSync()) return const {};
  final archivos = [for (final f in dir.listSync().whereType<File>()) if (f.path.endsWith('.seg')) f]..sort((a, b) => a.path.compareTo(b.path));
  final columnas = <String>{};
  for (final f in archivos.reversed.take(2)) {
    for (final (tipo, pl) in leerSegmento(f)) {
      if (tipo != TipoRegistro.rollup) continue;
      try {
        columnas.addAll(decodificarRollup(pl).$3.keys.where(_columnaProyectable));
      } on FormatException {
        continue;
      } on RangeError {
        continue;
      }
    }
  }
  return {for (final c in columnas) c: await leerSerie(raiz, c, Periodo.dias30, ahora: ahora)};
}

Future<AnalisisHorario> analizarCarpeta(String ruta, {DateTime? ahora}) async => analizar(await leerHorarias(Directory(ruta), ahora: ahora));

Future<AnalisisHorario> _analizarAparte(String ruta) => Isolate.run(() => analizarCarpeta(ruta));

/// Análisis de las series horarias, leído en otro isolate al arrancar y cada hora.
class FuenteProyecciones {
  FuenteProyecciones({Future<AnalisisHorario> Function(String ruta)? leer}) : _leer = leer ?? _analizarAparte;

  final Future<AnalisisHorario> Function(String ruta) _leer;
  AnalisisHorario? _analisis;
  int _version = 0;
  Future<void>? _enCurso;

  AnalisisHorario? get analisis => _analisis;

  /// Cada análisis nuevo sube la versión (el motor recalcula las proyecciones al verla cambiar).
  set analisis(AnalisisHorario? a) {
    _analisis = a;
    _version++;
  }

  int get version => _version;

  /// Una lectura a la vez; nunca lanza (si falla, queda el análisis anterior).
  Future<void> recargar(Directory datos) => _enCurso ??= _recargar(datos.path).whenComplete(() => _enCurso = null);

  Future<void> _recargar(String ruta) async {
    try {
      analisis = await _leer(ruta);
    } catch (e) {
      dev.log('No se pudieron leer las series horarias: $e', name: 'proyecciones');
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

  /// Escala de la banda por id de proyección (Aci.escala; 1 si falta).
  final Map<String, double> escalas;
}

/// Proyecciones del modelo del spec §8. [eval]: autoevaluación por id; con MASE ≥ 1 la proyección no se muestra.
List<Proyeccion> proyectar(DatosProyeccion d, Map<String, ResultadoEvaluacion> eval) {
  final a = d.analisis ?? analizar(d.horarias);
  final rec = [...d.recientes]..sort((x, y) => x.hora.compareTo(y.hora));
  bool mostrar(String id) => !((eval[id]?.mase ?? 0) >= 1);
  final ult = rec.isEmpty ? null : rec.last;
  return [
    if (ult != null) ..._discos(a, ult, d.escalas, mostrar),
    if (ult != null) ?_commit(rec, ult, d.escalas, mostrar),
    if (ult != null) ..._fugas(rec, ult, mostrar),
    if (ult != null) ?proyeccionFreno(rec, a, mostrar: mostrar),
    if (ult != null) ..._bateria(rec, ult, a, mostrar),
    ..._ssd(a, mostrar),
  ];
}

double _dias(double libre, double pendiente) => pendiente > 0 ? math.min(libre / pendiente, U.diasMaxProyeccion) : U.diasMaxProyeccion;

String _entre(double p10, double p90) {
  final a = p10.round(), b = p90.round();
  return a == b ? Tx.enDias('$a') : Tx.entreDias('$a', '$b');
}

List<Proyeccion> _discos(AnalisisHorario a, Muestra ult, Map<String, double> escalas, bool Function(String) mostrar) {
  final filas = <(Disco, String, TendenciaSerie?)>[];
  for (final d in ult.discos) {
    if (d.letras.isEmpty || d.total <= 0) continue;
    final id = 'espacio:${d.letras.first}';
    final t = a.series['usado:${d.letras.join()}'];
    final ok = t != null && t.dias >= U.diasMinimos && t.p < U.pTendenciaDisco && t.pendiente > 0;
    filas.add((d, id, ok ? t : null));
  }
  double mediaDe((Disco, String, TendenciaSerie?) f) => _dias(f.$1.libre / _gb, f.$3!.pendiente);
  final conDias = [for (final f in filas) if (f.$3 != null && mostrar(f.$2)) f];
  final destacada = conDias.isEmpty ? null : conDias.reduce((x, y) => mediaDe(y) < mediaDe(x) ? y : x).$2;
  return [
    for (final (d, id, t) in filas)
      if (t == null)
        Proyeccion(id: id, titulo: Tx.discoSeLlena(d.letras.first), valor: Tx.sinTendencia, mostrar: mostrar(id))
      else
        () {
          final libre = d.libre / _gb, esc = escalas[id] ?? 1;
          final med = _dias(libre, t.pendiente);
          final p10 = _dias(libre, t.pendienteEn(_z80 * esc)), p90 = _dias(libre, t.pendienteEn(-_z80 * esc));
          final es = id == destacada;
          return Proyeccion(
            id: id,
            titulo: Tx.discoSeLlena(d.letras.first),
            valor: _entre(p10, p90),
            nivel: p10 <= U.p10Incidente ? Nivel.advertencia : null,
            destacada: es,
            mostrar: mostrar(id),
            confianza: t.p < U.pConfianzaAlta && t.dias >= U.diasConfianzaAlta
                ? Confianza.alta
                : t.p < U.pTendenciaFuga
                    ? Confianza.media
                    : Confianza.baja,
            cuantilesDias: es
                ? ([for (var i = 0; i < 20; i++) _dias(libre, t.pendienteEn(normalInv((i + 0.5) / 20) * esc))]..sort())
                : null,
            p10Dias: p10,
            p90Dias: p90,
            medianaDias: med,
          );
        }(),
  ];
}

/// La última muestra de cada minuto, en orden (clave: minutos desde la época).
List<(int, Muestra)> _porMinuto(List<Muestra> rec) {
  final out = <(int, Muestra)>[];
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

/// Commit por minuto (30 min) con ETS amortiguado; banda con los residuos a un paso (×√h) escalada por ACI.
Proyeccion? _commit(List<Muestra> rec, Muestra ult, Map<String, double> escalas, bool Function(String) mostrar) {
  const id = 'commit';
  final mins = _porMinuto(rec);
  if (mins.isEmpty) return null;
  final desde = mins.last.$1 - (U.minutosCommit - 1);
  final ys = [
    for (final (k, m) in mins)
      if (k >= desde && m.comTotal > 0) m.comUsada / m.comTotal * 100
  ];
  if (ys.length < U.minutosMinCommit) return null;
  final ets = EtsAmortiguado();
  final aci = Aci();
  final res = <double>[];
  double sigma() => res.isEmpty ? 0 : math.sqrt(res.fold(0.0, (s, e) => s + e * e) / res.length);
  for (final y in ys) {
    if (ets.n >= 2) {
      final f = ets.pronostico(1);
      if (res.length >= 3) aci.registrar(y, f - _z80 * sigma(), f + _z80 * sigma());
      res.add(y - f);
    }
    ets.agregar(y);
  }
  final s = math.max(sigma(), 0.01), esc = aci.escala * (escalas[id] ?? 1);
  int? med, temprano, tarde;
  for (var h = 1; h <= U.horizonteCommitMin; h++) {
    final f = ets.pronostico(h), w = _z80 * s * math.sqrt(h) * esc;
    if (med == null && f >= 100) med = h;
    if (temprano == null && f + w >= 100) temprano = h;
    if (tarde == null && f - w >= 100) tarde = h;
  }
  if (med == null) return Proyeccion(id: id, titulo: Tx.memoriaComprometidaProy, valor: Tx.sinRiesgo, mostrar: mostrar(id));
  return Proyeccion(
    id: id,
    titulo: Tx.memoriaComprometidaProy,
    valor: Tx.limiteEn(duracion(Duration(minutes: med))),
    nivel: Nivel.advertencia,
    mostrar: mostrar(id),
    confianza: tarde != null ? Confianza.media : Confianza.baja,
    medianaDias: med / 1440,
    p10Dias: (temprano ?? med) / 1440,
    p90Dias: tarde == null ? null : tarde / 1440,
    // El límite queda a menos de 30 min y la cota baja de la banda lo confirma.
    pideIncidente: tarde != null,
  );
}

/// Fugas: prefiltro barato (pendiente por mínimos cuadrados > 0 y R² ≥ U.fugaR2 en los últimos 30 min) y, sólo en las
/// candidatas, Mann–Kendall corregido sobre 30–120 puntos de 1 min y pendiente de Sen.
List<Proyeccion> _fugas(List<Muestra> rec, Muestra ult, bool Function(String) mostrar) {
  final mins = _porMinuto(rec);
  if (mins.length < U.puntosMinFuga) return const [];
  final fin = mins.last.$1, desde = fin - (U.puntosMaxFuga - 1), desdeCorto = fin - (U.ventanaFugaMin - 1);
  final xs = <String, List<double>>{}, ys = <String, List<double>>{}, nombres = <String, String>{};
  for (final (k, m) in mins) {
    if (k < desde) continue;
    for (final app in m.apps) {
      xs.putIfAbsent(app.clave, () => []).add((k - fin).toDouble());
      ys.putIfAbsent(app.clave, () => []).add(app.privBytes / _mb);
      nombres[app.clave] = app.nombre;
    }
  }
  final restanteMB = math.max(0, ult.comTotal - ult.comUsada) / _mb;
  final out = <Proyeccion>[];
  for (final clave in xs.keys.toList()..sort()) {
    final x = xs[clave]!, y = ys[clave]!;
    if (x.length < U.puntosMinFuga) continue;
    final i0 = x.indexWhere((v) => v >= desdeCorto - fin);
    if (i0 < 0 || x.length - i0 < 3) continue;
    final reg = regresion(x.sublist(i0), y.sublist(i0));
    if (!(reg.pendiente > 0) || reg.r2 < U.fugaR2) continue;
    final t = tendencia(x, y);
    if (t == null || t.p >= U.pTendenciaFuga || t.pendiente <= 0) continue;
    final mbh = t.pendiente * 60; // x en minutos
    if (mbh < U.fugaMinMBHora) continue;
    double dias(double porMin) => _dias(restanteMB, porMin * 1440);
    final id = 'fuga:${nombres[clave]}';
    out.add(Proyeccion(
      id: id,
      titulo: Tx.posibleFuga(nombres[clave]!),
      valor: Tx.fugaRitmo(mbh.round()),
      nivel: Nivel.advertencia,
      mostrar: mostrar(id),
      confianza: t.p < U.pConfianzaAlta ? Confianza.alta : Confianza.media,
      medianaDias: dias(t.pendiente),
      p10Dias: dias(t.pendienteEn(_z80)),
      p90Dias: dias(t.pendienteEn(-_z80)),
    ));
  }
  return out;
}

/// Freno térmico. Con grados: modelo RC T[k+1] = a·T[k] + b·P[k] + c ajustado con RLS sobre las últimas muestras
/// seguidas y predicción a U.horizonteTermico con la potencia actual; si cruza TjMax − margen, pide incidente. Siempre:
/// veces que frenó en las últimas 24 h.
Proyeccion? proyeccionFreno(List<Muestra> rec, AnalisisHorario? a, {bool Function(String)? mostrar}) {
  const id = 'freno';
  if (rec.isEmpty) return null;
  final ult = rec.last;
  final umbral = (U.tjMaxSupuesto - U.margenFreno).toDouble();
  // Cola de muestras seguidas (sin huecos) con grados y potencia.
  final cola = <Muestra>[];
  for (var i = rec.length - 1; i >= 0 && cola.length < U.ventanaTermica; i--) {
    final m = rec[i];
    if (m.cpuTemp == null || m.potencia == null || !m.cpuTemp!.isFinite || !m.potencia!.isFinite) break;
    if (cola.isNotEmpty) {
      final dt = cola.last.hora.difference(m.hora);
      if (dt <= Duration.zero || dt > U.huecoDeteccion) break;
    }
    cola.add(m);
  }
  final serie = cola.reversed.toList();
  int? segundos;
  if (serie.length > U.paresMinTermica && ult.cpuTemp != null && ult.cpuTemp! < umbral) {
    final rls = Rls(3);
    for (var k = 0; k + 1 < serie.length; k++) {
      rls.agregar([serie[k].cpuTemp!, serie[k].potencia!, 1], serie[k + 1].cpuTemp!);
    }
    final dt = serie.last.hora.difference(serie.first.hora).inMilliseconds / 1000 / (serie.length - 1);
    if (dt > 0) {
      final pasos = (U.horizonteTermico.inMilliseconds / 1000 / dt).round();
      var t = ult.cpuTemp!;
      final p = ult.potencia!;
      for (var j = 1; j <= pasos; j++) {
        t = rls.predecir([t, p, 1]);
        if (!t.isFinite) break;
        if (t >= umbral) {
          segundos = (j * dt).round();
          break;
        }
      }
    }
  }
  // Episodios: entradas a «frenando» en las muestras recientes y, antes de ellas, horas con freno del historial.
  final desde = ult.hora.subtract(U.ventanaFrenos);
  var veces = 0;
  Presion? anterior;
  for (final m in rec) {
    if (m.hora.isBefore(desde)) continue;
    if (m.presion == Presion.frenando && anterior != Presion.frenando) veces++;
    anterior = m.presion;
  }
  final primera = rec.first.hora;
  final inicioHora = DateTime.fromMillisecondsSinceEpoch(primera.millisecondsSinceEpoch ~/ 3600000 * 3600000);
  for (final h in a?.horasFreno ?? const <DateTime>[]) {
    if (!h.isBefore(desde) && h.isBefore(inicioHora)) veces++;
  }
  final ver = mostrar?.call(id) ?? true;
  if (segundos != null) {
    return Proyeccion(
        id: id, titulo: Tx.frenoTemperatura, valor: Tx.frenoEn(segundos), nivel: Nivel.advertencia, mostrar: ver, pideIncidente: true);
  }
  return Proyeccion(id: id, titulo: Tx.frenoTemperatura, valor: veces == 0 ? Tx.sinRiesgo : Tx.vecesHoy(veces), mostrar: ver);
}

/// Salud de la batería (desgaste: Theil–Sen semanal de la capacidad a carga completa) y, descargando, autonomía con la
/// descarga suavizada por una EWMA rápida y una lenta.
List<Proyeccion> _bateria(List<Muestra> rec, Muestra ult, AnalisisHorario a, bool Function(String) mostrar) {
  if (!ult.tieneBateria) return const [];
  final out = <Proyeccion>[];
  final desgaste = ult.batDesgaste;
  if (desgaste != null && desgaste.isFinite) {
    final salud = (100 - desgaste).round();
    final t = a.series['batLlenaWh'];
    final ref = ult.batDisenoWh ?? t?.ultimo;
    final valor = t != null && t.puntos >= U.semanasMinBateria && ref != null && ref > 0
        ? Tx.bateriaTasa(salud, math.max(0, -t.pendiente * 30 / ref * 100).round())
        : Tx.saludPct(salud);
    out.add(Proyeccion(id: 'bateria', titulo: Tx.saludBateria, valor: valor, mostrar: mostrar('bateria')));
  }
  double? rapida, lenta;
  DateTime? previa;
  for (final m in rec) {
    final w = m.batTasaDescarga;
    if (m.enchufada || w == null || !w.isFinite) {
      rapida = lenta = previa = null;
      continue;
    }
    if (previa == null) {
      rapida = lenta = w;
    } else {
      final dt = m.hora.difference(previa).inMilliseconds / 1000;
      if (dt > 0) {
        final ar = 1 - math.exp(-dt / U.tauBateriaRapida.inSeconds), al = 1 - math.exp(-dt / U.tauBateriaLenta.inSeconds);
        rapida = rapida! + ar * (w - rapida);
        lenta = lenta! + al * (w - lenta);
      }
    }
    previa = m.hora;
  }
  final diseno = ult.batDisenoWh;
  final llena = diseno != null && desgaste != null ? diseno * (1 - desgaste / 100) : null;
  final restante = llena != null ? ult.batPct / 100 * llena : ult.batWh;
  if (!ult.enchufada && rapida != null && lenta != null && lenta >= U.descargaMinW && restante != null && restante > 0) {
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

/// Incidentes que abren las proyecciones (spec §8): espacio y fuga con p10 dentro de U.p10Incidente días; commit y
/// freno cuando la proyección lo pide. Siempre advertencia. Las que no se muestran no abren nada.
List<Incidente> incidentesDe(List<Proyeccion> l, DateTime t) {
  final out = <Incidente>[];
  for (final p in l) {
    if (!p.mostrar) continue;
    final dentro = p.p10Dias != null && p.p10Dias! <= U.p10Incidente;
    if (p.id.startsWith('espacio:') && dentro) {
      final u = p.id.substring('espacio:'.length);
      out.add(Incidente(
          id: p.id, tipo: TipoIncidente.espacio, nivel: Nivel.advertencia, desde: t, titulo: p.titulo, dato: p.valor, unidad: u, confianza: p.confianza));
    } else if (p.id.startsWith('fuga:') && dentro) {
      out.add(Incidente(
          id: p.id, tipo: TipoIncidente.fuga, nivel: Nivel.advertencia, desde: t, titulo: p.titulo, dato: p.valor, confianza: p.confianza));
    } else if (p.id == 'commit' && p.pideIncidente) {
      out.add(Incidente(
          id: 'memoria:', tipo: TipoIncidente.memoria, nivel: Nivel.advertencia, desde: t, titulo: Tx.memoriaSeAgota, dato: p.valor, confianza: p.confianza));
    } else if (p.id == 'freno' && p.pideIncidente) {
      out.add(Incidente(id: 'temperatura:', tipo: TipoIncidente.temperatura, nivel: Nivel.advertencia, desde: t, titulo: Tx.riesgoFreno, dato: p.valor));
    }
  }
  return out;
}
