// Replay determinista (tarea 1.17): reprocesa el historial crudo con el mismo `MotorInteligente` que corre en vivo, con
// inyecciones sintéticas (escalones, rampas y picos) y métricas de detección, para calibrar los umbrales sin esperar
// semanas. También arma días sintéticos reproducibles (semilla fija) para calibrar y medir el costo por tick.
//
// Sin dependencias de la interfaz: lo usan `tool/replay.dart` y `tool/medir_motor.dart` con `dart run`/`dart compile`.
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import '../historial/almacen.dart';
import '../historial/apps_guardadas.dart';
import '../incidentes_base.dart';
import '../modelo.dart';
import 'autoevaluacion.dart';
import 'motor.dart';
import 'proyecciones.dart';
import 'umbrales.dart';

const _mb = 1024 * 1024;
const _gb = 1024 * 1024 * 1024;

/// Valores por omisión para archivos anteriores a las columnas `nucleos` y `ramTotalMB`: sin ellos la cola por núcleo
/// y el disponible mínimo saldrían de 1 núcleo y 0 bytes.
const nucleosPorOmision = 8;
const ramTotalPorOmisionMB = 16384;

// ---------------------------------------------------------------------------------------------------------------------
// Muestras desde el crudo

/// Muestra armada con las columnas de un tick del crudo (el mismo `Map` que espera `Muestra.desde`) y las apps de la
/// vista guardada. Lo que el crudo no guarda queda en su valor neutro (sin dato, sin S.M.A.R.T., sin eventos).
Muestra muestraDeColumnas(DateTime t, Map<String, double> v, {List<App> apps = const [], List<String> fin = const []}) {
  final cpu = v['cpu'] ?? 0;
  // Procesadores lógicos: los saturados al máximo del núcleo más cargado, el resto a la CPU total (sin pasar de 95 %),
  // así `Muestra.desde` devuelve el mismo máximo y la misma cantidad de saturados.
  final n = (v['nucleos'] ?? nucleosPorOmision.toDouble()).round().clamp(1, 4096);
  final sat = (v['nucleosSat'] ?? 0).round().clamp(0, n);
  final mx = v['cpuMaxNucleo'] ?? cpu;
  final primero = sat > 0 ? math.max(mx, 95.0) : math.min(mx, 94.99);
  final resto = math.min(math.min(cpu, primero), 94.99);
  final logicos = <double>[for (var i = 0; i < n; i++) i < sat || (sat == 0 && i == 0) ? primero : resto];

  final ramTotalMB = v['ramTotalMB'] ?? ramTotalPorOmisionMB.toDouble();
  final ramTotal = (ramTotalMB * _mb).round();
  final ramPct = v['ram'] ?? (v['avail'] == null ? 0.0 : 100 - v['avail']!);
  final commit = v['commit'];
  final comTotal = ((v['comTotalMB'] ?? (commit == null ? 0 : 2 * ramTotalMB)) * _mb).round();

  final w = v['batW'], diseno = v['batDisenoWh'], llena = v['batLlenaWh'];
  return Muestra.desde({
    't': t.millisecondsSinceEpoch,
    'remoto': false,
    'cpu': cpu,
    'logicos': logicos,
    'nucleosLogicos': n,
    'ram': [(ramTotal * ramPct / 100).round(), ramTotal],
    'com': [commit == null ? 0 : (comTotal * commit / 100).round(), comTotal],
    'wsl': 0,
    'topCpu': const <List<Object>>[],
    'topMem': const <List<Object>>[],
    'energia': [(v['enchufada'] ?? 1) == 1, v['bat']?.round() ?? 255, 0],
    'discos': _discos(v),
    'hw': {'ok': v['temp'] != null, 'cpuTemp': v['temp'], 'nucleos': const <List<Object?>>[]},
    'sen': {
      'presion': switch (v['presion']?.round()) { 1 => 'elevada', 2 => 'frenando', _ => 'normal' },
      'limiteRend': v['limite'],
      'potencia': v['potencia'],
      'mhzEfectivo': v['mhz'],
      'hardRate': v['hard'],
      'softRate': v['soft'],
      'cola': v['cola'],
      'zonaTermica': v['zona'],
      'tjMax': v['tjMax'],
      'bat': {
        'disenoWh': diseno,
        'desgaste': diseno == null || llena == null || diseno <= 0 ? null : (1 - llena / diseno) * 100,
        'tasaCarga': w == null ? null : math.max(0.0, w),
        'tasaDescarga': w == null ? null : math.max(0.0, -w),
      },
    },
    'memx': {'comprimida': ((v['comprimidaMB'] ?? 0) * _mb).round()},
    'gpus': [
      if (v['gpu'] != null || v['gpuTemp'] != null) {'nombre': '', 'carga': v['gpu'], 'temp': v['gpuTemp']}
    ],
    'ctx': {'activo': (v['activo'] ?? 1) == 1, 'pantallaCompleta': (v['pantallaCompleta'] ?? 0) == 1},
  }).conApps(apps, fin: fin);
}

final _numerada = RegExp(r'^(actividad|latencia|discoTemp|usadoPct|escritoTB|bus):(\d+)$');

/// Discos del tick: un grupo de unidades por `usado:<letras>` con su disco físico (`disco:<letras>`; en archivos
/// anteriores, el de C con el de menor número y los demás en orden) y los físicos sin unidades aparte.
List<Map<String, Object?>> _discos(Map<String, double> v) {
  final grupos = <String>{};
  final numeros = <int>{};
  for (final k in v.keys) {
    if (k.startsWith('usado:')) grupos.add(k.substring(6));
    final m = _numerada.firstMatch(k);
    if (m != null) numeros.add(int.parse(m[2]!));
  }
  final orden = grupos.toList()..sort((a, b) => a.contains('C') != b.contains('C') ? (a.contains('C') ? -1 : 1) : a.compareTo(b));
  final libres = numeros.toList()..sort();
  final de = <String, int?>{};
  for (final g in orden) {
    final n = v['disco:$g']?.round();
    if (n != null) {
      de[g] = n;
      libres.remove(n);
    }
  }
  for (final g in orden) {
    if (de.containsKey(g)) continue;
    de[g] = libres.isEmpty ? null : libres.removeAt(0);
  }
  Map<String, Object?> disco(String letras, int? n) {
    final usado = v['usado:$letras'], total = v['totalGB:$letras'];
    final conTotal = usado != null && total != null && total > 0;
    final vida = n == null ? null : v['usadoPct:$n'];
    final escrito = n == null ? null : v['escritoTB:$n'];
    return {
      'nombre': n == null ? letras : 'Disco $n',
      'letras': letras.split(''),
      'libre': conTotal ? ((total - usado) * _gb).round() : 0,
      'total': conTotal ? (total * _gb).round() : 0,
      'temp': n == null ? null : v['discoTemp:$n'],
      'vida': vida == null ? null : 100 - vida,
      'escritoGB': escrito == null ? null : escrito * 1000,
      'actividad': n == null ? null : v['actividad:$n'],
      'latenciaMs': n == null ? null : v['latencia:$n'],
      'bus': switch (n == null ? null : v['bus:$n']?.round()) { 1 => 'nvme', 2 => 'sata', _ => '' },
      'numero': ?n,
      'fallo': false,
      'adv': false,
    };
  }

  return [for (final g in orden) disco(g, de[g]), for (final n in libres) disco('', n)];
}

DateTime _diaDe(DateTime t) => DateTime(t.year, t.month, t.day);

/// Reconstruye las muestras de los archivos crudos de [datos] (de [desde] a [hasta], inclusive), con las columnas y la
/// vista de apps que guarda el historial: lo mismo que ve el motor en vivo. Perezoso: un archivo por vez.
Iterable<Muestra> muestrasDesde(Directory datos, {DateTime? desde, DateTime? hasta}) sync* {
  final dir = Directory('${datos.path}${Platform.pathSeparator}crudo');
  if (!dir.existsSync()) return;
  final fecha = RegExp(r'^(\d{4})-(\d{2})-(\d{2})\.seg$');
  final archivos = <(DateTime, File)>[];
  for (final f in dir.listSync().whereType<File>()) {
    final m = fecha.firstMatch(f.uri.pathSegments.last);
    if (m == null) continue;
    final d = DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    if (desde != null && d.isBefore(_diaDe(desde))) continue;
    if (hasta != null && d.isAfter(hasta)) continue;
    archivos.add((d, f));
  }
  archivos.sort((a, b) => a.$1.compareTo(b.$1));
  final vista = VistaApps();
  for (final (_, f) in archivos) {
    for (final x in recorrerCrudo(f, vista: vista)) {
      if (desde != null && x.t.isBefore(desde)) continue;
      if (hasta != null && x.t.isAfter(hasta)) continue;
      yield muestraDeColumnas(x.t, x.valores, apps: x.apps, fin: x.fin);
    }
  }
}

// ---------------------------------------------------------------------------------------------------------------------
// Inyecciones

/// Una alteración sintética de una columna durante una ventana (desde el inicio del replay). Columnas: `cpu` (%),
/// `ram` y `commit` (puntos de %), `temp` (°C), `potencia` (W) y `hard` (fallos duros/s).
///
/// Sólo cambia esa columna: una inyección de `cpu` no toca los núcleos (máximo y saturados), la CPU de las apps, la
/// potencia ni la temperatura, así que mide la serie de la CPU total sola (no la atribución ni las señales derivadas,
/// y la potencia no la acompaña como en un escalón real).
sealed class Inyeccion {
  const Inyeccion(this.columna, this.inicio, this.duracion);
  final String columna;
  final Duration inicio, duracion;

  bool _dentro(Duration t) => t >= inicio && t < inicio + duracion;

  /// Valor nuevo de la columna a [t] desde el inicio de la inyección.
  double _valor(double actual, Duration t);

  Muestra aplicar(Muestra m, Duration desdeInicio) {
    if (!_dentro(desdeInicio)) return m;
    final t = desdeInicio - inicio;
    double pctDe(int usado, int total) => total <= 0 ? 0 : usado / total * 100;
    int usadoDe(double pct, int total) => (pct.clamp(0.0, 100.0) / 100 * total).round();
    return switch (columna) {
      'cpu' => m.con(cpu: _valor(m.cpu, t).clamp(0.0, 100.0).toDouble()),
      'ram' => m.con(ramUsada: usadoDe(_valor(pctDe(m.ramUsada, m.ramTotal), t), m.ramTotal)),
      'commit' => m.con(comUsada: usadoDe(_valor(pctDe(m.comUsada, m.comTotal), t), m.comTotal)),
      'temp' => m.con(cpuTemp: _valor(m.cpuTemp ?? 0, t)),
      'potencia' => m.con(potencia: _valor(m.potencia ?? 0, t)),
      'hard' => m.con(hardRate: math.max(0.0, _valor(m.hardRate ?? 0, t))),
      _ => throw ArgumentError.value(columna, 'columna', 'no se puede inyectar'),
    };
  }

  /// Tipo de incidente que debería abrir (null: no es un evento a detectar, como un pico corto).
  TipoIncidente? get tipo => switch (columna) {
        'cpu' || 'potencia' => TipoIncidente.cpu,
        'ram' || 'commit' || 'hard' => TipoIncidente.memoria,
        _ => TipoIncidente.temperatura,
      };
}

/// Suma [delta] a la columna durante [duracion].
final class Escalon extends Inyeccion {
  const Escalon(String columna, this.delta, Duration inicio, Duration duracion) : super(columna, inicio, duracion);
  final double delta;
  @override
  double _valor(double actual, Duration t) => actual + delta;
}

/// Suma [porMinuto] por cada minuto desde su inicio (una fuga o un crecimiento sostenido).
final class Rampa extends Inyeccion {
  const Rampa(String columna, this.porMinuto, Duration inicio, Duration duracion) : super(columna, inicio, duracion);
  final double porMinuto;
  @override
  double _valor(double actual, Duration t) => actual + porMinuto * t.inMilliseconds / 60000;
}

/// Fija la columna en [valor] (un pico corto: no debería abrir nada).
final class Pico extends Inyeccion {
  const Pico(String columna, this.valor, Duration inicio, Duration duracion) : super(columna, inicio, duracion);
  final double valor;
  @override
  double _valor(double actual, Duration t) => valor;
  @override
  TipoIncidente? get tipo => null;
}

/// Evento que se espera detectar: (inicio, duración, tipo), desde el inicio del replay.
typedef Evento = (Duration, Duration, TipoIncidente);

/// Eventos verdaderos de las inyecciones (escalones y rampas; los picos no).
List<Evento> eventosDe(List<Inyeccion> l) => [for (final i in l) if (i.tipo case final t?) (i.inicio, i.duracion, t)];

Duration _duracion(String s) {
  final m = RegExp(r'^(\d+(?:\.\d+)?)(ms|s|m|h)?$').firstMatch(s);
  if (m == null) throw FormatException('duración inválida', s);
  final x = double.parse(m[1]!);
  final ms = switch (m[2]) { 'ms' => x, 'm' => x * 60000, 'h' => x * 3600000, _ => x * 1000 };
  return Duration(milliseconds: ms.round());
}

/// `tipo:columna:valor:duración@inicio`, p. ej. `escalon:cpu:+50:120s@3600s`, `rampa:commit:+2:15m@2h` (por minuto) o
/// `pico:cpu:100:10s@90s`.
Inyeccion parsearInyeccion(String s) {
  final at = s.split('@');
  final p = at.first.split(':');
  if (at.length != 2 || p.length != 4) throw FormatException('se espera tipo:columna:valor:duración@inicio', s);
  final v = double.tryParse(p[2]);
  if (v == null) throw FormatException('valor inválido', s);
  final dur = _duracion(p[3]), ini = _duracion(at[1]);
  return switch (p[0]) {
    'escalon' => Escalon(p[1], v, ini, dur),
    'rampa' => Rampa(p[1], v, ini, dur),
    'pico' => Pico(p[1], v, ini, dur),
    _ => throw FormatException('tipo desconocido (escalon, rampa, pico)', s),
  };
}

// ---------------------------------------------------------------------------------------------------------------------
// Replay

/// Incidentes que dio el motor en un tick (sin la serie del gráfico, salvo su último punto: así entran días enteros en
/// memoria).
typedef TickReplay = ({DateTime t, List<Incidente> incidentes});

Incidente _liviano(Incidente i) => Incidente(
      id: i.id,
      tipo: i.tipo,
      nivel: i.nivel,
      desde: i.desde,
      titulo: i.titulo,
      dato: i.dato,
      confianza: i.confianza,
      causa: i.causa,
      cargaRepartida: i.cargaRepartida,
      involucrados: i.involucrados,
      unidad: i.unidad,
      serie: i.serie.isEmpty ? const [] : [i.serie.last],
      limite: i.limite,
      medida: i.medida,
      objetivo: i.objetivo,
    );

/// Series horarias de [ruta] hasta [ahora], sin cubetas que cierran después (en vivo todavía no existen).
Future<Map<String, List<PuntoHistorico>>> _horariasHasta(String ruta, DateTime ahora) async {
  final h = await leerHorarias(Directory(ruta), ahora: ahora);
  final fin = ahora.millisecondsSinceEpoch;
  return {
    for (final MapEntry(key: c, value: pts) in h.entries)
      c: [
        for (final p in pts)
          if (p.t.add(c == 'presion' ? const Duration(minutes: 1) : const Duration(hours: 1)).millisecondsSinceEpoch <= fin) p
      ],
  };
}

/// Análisis horario de [ruta] hasta [ahora] (ver [_horariasHasta]).
Future<AnalisisHorario> _analisisHasta(String ruta, DateTime ahora) =>
    Isolate.run(() async => analizar(await _horariasHasta(ruta, ahora)));

/// Autoevaluación nocturna del replay: con lo que había hasta [ahora] (la hora de la muestra, nunca el reloj de pared).
Future<Map<String, ResultadoEvaluacion>?> evaluacionHasta(String ruta, DateTime ahora, Map<String, double> escalas) =>
    Isolate.run(() async => evaluarSeries(await _horariasHasta(ruta, ahora), ahora: ahora, escalas: escalas));

/// Corre las [muestras] por un `MotorInteligente` nuevo con `reloj` = hora de cada muestra, las apps tal como se
/// guardaron y las proyecciones leyendo las series horarias de [datos] (si se da) hasta la hora de la muestra. Las
/// [inyecciones] cuentan desde [inicio] (por omisión, la primera muestra). Determinista: el análisis horario se espera
/// antes del tick siguiente y se aplica en el mismo tick que en vivo; lo mismo la autoevaluación nocturna (con la hora de
/// la muestra y las series hasta ella, ver [evaluacionHasta]; no escribe evaluacion.json en [datos]). [costo] recibe `ultimoTick` de cada tick.
Future<List<TickReplay>> reproducir(Iterable<Muestra> muestras,
    {Directory? datos,
    List<Inyeccion> inyecciones = const [],
    DateTime? inicio,
    void Function(Duration)? costo,
    List<TickReplay>? detector,
    Evaluador evaluador = evaluacionHasta}) async {
  var ahora = DateTime.fromMillisecondsSinceEpoch(0);
  final motor = MotorInteligente(
    reloj: () => ahora,
    appsReproducidas: true,
    datos: datos,
    fuente: datos == null ? null : FuenteProyecciones(leer: _analisisHasta),
    evaluador: evaluador,
    guardarEvaluacion: false,
  );
  final out = <TickReplay>[];
  final abiertas = <String, DateTime>{};
  DateTime? t0 = inicio;
  for (var m in muestras) {
    ahora = m.hora;
    t0 ??= m.hora;
    final d = m.hora.difference(t0);
    for (final i in inyecciones) {
      m = i.aplicar(m, d);
    }
    final l = motor.actualizar(m);
    costo?.call(motor.ultimoTick);
    out.add((t: m.hora, incidentes: l.isEmpty ? const [] : [for (final i in l) _liviano(i)]));
    if (detector != null) _anotarDetector(detector, m.hora, motor.seriesAbiertas, abiertas);
    await motor.esperarAnalisis();
  }
  return out;
}

/// Tipo de incidente de cada serie del detector estadístico (el mismo que le da el motor).
TipoIncidente _tipoSerie(String serie) => switch (serie) {
      'cpu' || 'potencia' => TipoIncidente.cpu,
      'commit' || 'memStall' => TipoIncidente.memoria,
      _ => TipoIncidente.temperatura,
    };

/// Agrega a [detector] un tick con un incidente por serie con la alarma estadística abierta (id `estadistico:<serie>`,
/// desde su apertura), sin reglas de piso, proyecciones, agrupación ni tope por hora: para medir el recall del detector
/// solo con [evaluarDeteccion]. [abiertas] guarda la apertura de cada serie entre ticks.
void _anotarDetector(List<TickReplay> detector, DateTime t, Set<String> series, Map<String, DateTime> abiertas) {
  abiertas.removeWhere((s, _) => !series.contains(s));
  for (final s in series) {
    abiertas.putIfAbsent(s, () => t);
  }
  detector.add((
    t: t,
    incidentes: [
      for (final MapEntry(key: s, value: desde) in abiertas.entries)
        Incidente(id: 'estadistico:$s', tipo: _tipoSerie(s), nivel: Nivel.advertencia, desde: desde, titulo: s, dato: ''),
    ],
  ));
}

// ---------------------------------------------------------------------------------------------------------------------
// Métricas

/// Un incidente que abre a más de esto del fin del evento ya no se le atribuye.
const margenEvento = Duration(minutes: 2);

/// Un episodio abierto más de esto antes del inicio del evento (ya estaba por otra cosa) no lo detecta; el margen cubre
/// el redondeo de unos ticks.
const margenApertura = Duration(seconds: 10);

class MetricasEvento {
  const MetricasEvento({
    required this.verdaderos,
    required this.falsos,
    required this.perdidos,
    required this.precision,
    required this.recall,
    required this.falsasPorDia,
    required this.demoraMediana,
    this.falsasPorId = const {},
    this.demoras = const [],
    this.episodios = const [],
  });

  /// Episodios (incidente con su id y su «desde», del primer al último tick en que salió) que se solapan con un evento
  /// de su tipo, los que no, y eventos sin ningún episodio.
  final int verdaderos, falsos, perdidos;
  final double precision, recall, falsasPorDia;

  /// Mediana de (primer tick en que salió − inicio del evento), entre los eventos detectados.
  final Duration demoraMediana;

  /// Falsas alarmas por id de incidente (para ver qué regla las da).
  final Map<String, int> falsasPorId;

  /// Demora de cada evento (en su orden; null: perdido) y cada episodio: id, primer y último tick (desde el inicio) y
  /// si fue verdadero.
  final List<Duration?> demoras;
  final List<(String, Duration, Duration, bool)> episodios;

  @override
  String toString() => 'verdaderos $verdaderos, falsos $falsos, perdidos $perdidos, precisión ${precision.toStringAsFixed(2)}, '
      'recall ${recall.toStringAsFixed(2)}, falsas por día ${falsasPorDia.toStringAsFixed(2)}, demora mediana ${demoraMediana.inSeconds} s, '
      'falsas por id $falsasPorId';
}

/// Compara los incidentes de cada tick con los eventos inyectados (desde [inicio]): un episodio que abre (su «desde» o
/// su primer tick, lo que sea antes) desde [margenApertura] antes del inicio de un evento de su tipo hasta
/// [margenEvento] después de su fin es verdadero; uno que ya estaba abierto antes no. Demora = primer tick del
/// episodio − inicio del evento. Sólo cuentan los ticks desde [inicio]; [total] es el tiempo evaluado (para las falsas por día).
MetricasEvento evaluarDeteccion(List<TickReplay> abiertosPorTick, List<Evento> eventosVerdaderos, Duration total, {required DateTime inicio}) {
  // Episodios: (id, desde) → (tipo, primer tick, último tick); la apertura es la del «desde» si es anterior.
  final episodios = <(String, int), (TipoIncidente, Duration, Duration)>{};
  final apertura = <(String, int), Duration>{};
  for (final x in abiertosPorTick) {
    if (x.t.isBefore(inicio)) continue;
    final d = x.t.difference(inicio);
    for (final i in x.incidentes) {
      final k = (i.id, i.desde.millisecondsSinceEpoch);
      final e = episodios[k];
      episodios[k] = e == null ? (i.tipo, d, d) : (e.$1, e.$2, d);
      if (e == null) {
        final desde = i.desde.difference(inicio);
        apertura[k] = desde < d ? desde : d;
      }
    }
  }
  final detectado = List<Duration?>.filled(eventosVerdaderos.length, null);
  var verdaderos = 0, falsos = 0;
  final falsasPorId = <String, int>{};
  final lista = <(String, Duration, Duration, bool)>[];
  episodios.forEach((k, e) {
    final (tipo, a, b) = e;
    final abre = apertura[k]!;
    var es = false;
    for (var j = 0; j < eventosVerdaderos.length; j++) {
      final (ini, dur, t) = eventosVerdaderos[j];
      if (t != tipo || b < ini || abre < ini - margenApertura || a > ini + dur + margenEvento) continue;
      es = true;
      final demora = a - ini;
      if (detectado[j] == null || demora < detectado[j]!) detectado[j] = demora;
    }
    lista.add((k.$1, a, b, es));
    if (es) {
      verdaderos++;
    } else {
      falsos++;
      falsasPorId[k.$1] = (falsasPorId[k.$1] ?? 0) + 1;
    }
  });
  final demoras = [for (final d in detectado) if (d != null) d.isNegative ? Duration.zero : d]..sort();
  final n = eventosVerdaderos.length;
  final dias = total.inMilliseconds / Duration.millisecondsPerDay;
  return MetricasEvento(
    verdaderos: verdaderos,
    falsos: falsos,
    perdidos: n - demoras.length,
    precision: verdaderos + falsos == 0 ? 1 : verdaderos / (verdaderos + falsos),
    recall: n == 0 ? 1 : demoras.length / n,
    falsasPorDia: dias <= 0 ? 0 : falsos / dias,
    demoraMediana: demoras.isEmpty
        ? Duration.zero
        : demoras.length.isOdd
            ? demoras[demoras.length ~/ 2]
            : (demoras[demoras.length ~/ 2 - 1] + demoras[demoras.length ~/ 2]) ~/ 2,
    falsasPorId: falsasPorId,
    demoras: detectado,
    episodios: lista..sort((x, y) => x.$2.compareTo(y.$2)),
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// Grabación

/// Graba [mapas] (formato del lector) en [datos] como lo hace el lector: `agregar` en cada tick y `volcar` cada
/// U.bloqueTicks. La retención usa la hora de la primera muestra, así no borra lo que se está grabando.
void grabar(Directory datos, Iterable<Map<String, Object?>> mapas) {
  Almacen? a;
  var k = 0;
  for (final m in mapas) {
    a ??= Almacen(datos, reloj: () => DateTime.fromMillisecondsSinceEpoch(m['t'] as int), monotono: () => Duration.zero);
    a.agregar(m);
    if (++k % U.bloqueTicks == 0) a.volcar();
  }
  a?.cerrar();
}

// ---------------------------------------------------------------------------------------------------------------------
// Días sintéticos

/// Muestras con el formato del lector, cada 2 s desde [desde] durante [duracion], reproducibles con [semilla]: ciclo
/// diario (uso de 8:30 a 12:30 y de 13:30 a 19 los días hábiles, de 10 a 13 el fin de semana), ruido, deriva lenta,
/// picos de fondo cortos (indexador, antivirus), ráfagas de trabajo de 1 a 4 min con el usuario presente, la
/// tarea de mantenimiento de las 3 y [apps] apps que se reparten la CPU.
Iterable<Map<String, Object?>> diasSinteticos(DateTime desde, Duration duracion, {int semilla = 1, int apps = 12}) sync* {
  final r = math.Random(semilla);
  double gauss() {
    final u = 1 - r.nextDouble(), v = r.nextDouble();
    return math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * v);
  }

  const nucleos = 8;
  const ramTotal = 16 * _gb, comTotal = 24 * _gb, discoTotal = 512 * _gb;
  final claves = [for (var i = 0; i < apps; i++) 'app$i|${(0x1000 + i).toRadixString(16).padLeft(8, '0')}'];
  final pesos = [for (var i = 0; i < apps; i++) 1 / (i + 1.5)];
  final sumaPesos = pesos.reduce((a, b) => a + b);
  final privMB = [for (var i = 0; i < apps; i++) 150.0 + 2400 / (i + 1)];
  var deriva = 0.0, derivaMem = 0.0, tempSuave = 45.0, usadoGB = 280.0, escritoGB = 12000.0;
  var picoHasta = -1, picoExtra = 0.0, rafagaHasta = -1, rafagaExtra = 0.0;
  final n = duracion.inSeconds ~/ 2;
  for (var k = 0; k < n; k++) {
    final t = desde.add(Duration(seconds: 2 * k));
    final h = t.hour + t.minute / 60;
    final finde = t.weekday >= DateTime.saturday;
    final activo = finde ? h >= 10 && h < 13 : (h >= 8.5 && h < 12.5) || (h >= 13.5 && h < 19);
    deriva = deriva * 0.999 + gauss() * 0.15;
    derivaMem = derivaMem * 0.9995 + gauss() * 0.02;
    // Picos de fondo: uno por hora en promedio, de 10 a 60 s y de 20 a 45 puntos.
    if (k > picoHasta && r.nextDouble() < 1 / 1800) {
      picoHasta = k + 5 + r.nextInt(26);
      picoExtra = 20 + r.nextDouble() * 25;
    }
    // Ráfagas de trabajo (compilar, exportar): una cada ~2 h de uso, de 1 a 4 min y de 15 a 35 puntos.
    if (activo && k > rafagaHasta && r.nextDouble() < 1 / 3600) {
      rafagaHasta = k + 30 + r.nextInt(91);
      rafagaExtra = 15 + r.nextDouble() * 20;
    }
    final mantenimiento = t.hour == 3 && t.minute < 10;
    var cpu = (activo ? 18.0 : 4.0) + deriva + gauss() * (activo ? 3 : 1);
    if (k <= picoHasta) cpu += picoExtra;
    if (k <= rafagaHasta) cpu += rafagaExtra;
    if (mantenimiento) cpu += 20;
    cpu = cpu.clamp(0.5, 100.0);
    tempSuave += (42 + 0.35 * cpu - tempSuave) * (1 - math.exp(-2 / 30));
    final logicos = [for (var i = 0; i < nucleos; i++) (cpu + gauss() * 6).clamp(0.0, 100.0).toDouble()];
    final ramPct = (activo ? 58.0 : 50.0) + derivaMem * 10 + gauss() * 0.3;
    final commitPct = (activo ? 55.0 : 46.0) + derivaMem * 10 + gauss() * 0.3;
    final hard = math.max(0.0, 8 + gauss().abs() * 12 + (k <= picoHasta ? 60 : 0));
    if (activo && k % 30 == 0) {
      usadoGB += 0.004;
      escritoGB += 0.02;
    }
    final appsTick = <List<Object?>>[
      for (var i = 0; i < apps; i++)
        [
          claves[i],
          'app$i',
          i == 3 ? 'app0' : null,
          1 + i % 4,
          ((privMB[i] + 20 * math.sin(k / 900 + i) + (activo && i == 0 ? 400 : 0)) * _mb).round(),
          ((privMB[i] * 0.7) * _mb).round(),
          math.max(0.0, cpu * pesos[i] / sumaPesos + gauss() * 0.3),
          math.max(0.0, hard * pesos[i] / sumaPesos),
          100.0,
          1024.0 * (10 + i),
          0.0,
          activo && i == 0,
        ]
    ];
    yield {
      't': t.millisecondsSinceEpoch,
      'remoto': false,
      'cpu': cpu,
      'logicos': logicos,
      'nucleosLogicos': nucleos,
      'ram': [(ramTotal * ramPct / 100).round(), ramTotal],
      'com': [(comTotal * commitPct / 100).round(), comTotal],
      'wsl': 0,
      'topCpu': const <List<Object>>[],
      'topMem': const <List<Object>>[],
      'energia': [true, 100, 0],
      'discos': [
        {
          'nombre': 'Disco 0',
          'letras': ['C'],
          'libre': ((discoTotal / _gb - usadoGB) * _gb).round(),
          'total': discoTotal,
          'temp': 38 + cpu / 20,
          'vida': 97.0,
          'escritoGB': escritoGB,
          'actividad': (cpu / 8 + gauss().abs()).clamp(0.0, 100.0),
          'latenciaMs': 0.08 + gauss().abs() * 0.02,
          'bus': 'nvme',
          'numero': 0,
          'fallo': false,
          'adv': false,
        }
      ],
      'hw': {'ok': true, 'cpuTemp': tempSuave + gauss() * 0.8, 'nucleos': const <List<Object?>>[]},
      'sen': {
        'presion': 'normal',
        'limiteRend': 100.0,
        'potencia': 4 + 0.35 * cpu + gauss() * 0.5,
        'mhzEfectivo': 2400 + 12 * cpu,
        'hardRate': hard,
        'softRate': 1500 + gauss() * 300,
        'cola': math.max(0.0, cpu / 25 + gauss() * 0.5).roundToDouble(),
        'zonaTermica': 40 + cpu / 10,
        'bat': {'disenoWh': 50.0, 'desgaste': 6.0, 'tasaCarga': 0.0, 'tasaDescarga': 0.0},
      },
      'memx': {'comprimida': ((300 + derivaMem * 50) * _mb).round()},
      'gpus': const <Map<String, Object?>>[],
      'apps': appsTick,
      'ctx': {'activo': activo, 'pantallaCompleta': false},
    };
  }
}
