// Motor de detección (tarea 1.13): reglas de piso como mínimo, presión de memoria y sobrecarga de CPU absolutas, y un
// detector estadístico (CUSUM + histéresis sobre las líneas base) por serie del sistema cuando ya aprendió lo normal.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../formato_base.dart';
import '../incidentes_base.dart';
import '../modelo.dart';
import '../reglas.dart';
import '../textos.dart';
import '../historial/apps_guardadas.dart';
import '../registro_local.dart';
import 'autoevaluacion.dart';
import 'cargas_conocidas.dart';
import 'costo_tick.dart';
import 'culpables.dart';
import 'deteccion.dart';
import 'lineas_base.dart';
import 'pronostico.dart';
import 'proyecciones.dart';
import 'senales.dart';
import 'umbrales.dart';

/// Nombre del archivo de las líneas base dentro de la carpeta de datos.
const archivoLineasBase = 'lineas-base.bin';

/// Estado del motor que sobrevive a un reinicio: cierres recientes (enfriamiento y agrupación), avisos de la última hora
/// y series adoptando un nivel nuevo.
const archivoEstadoMotor = 'motor.json';

const _nominal = Duration(milliseconds: 2000);

/// Últimos valores de una serie, para el gráfico del incidente.
class _Rastro {
  final _v = <double>[];
  void agregar(double? x) {
    if (x == null || !x.isFinite) return;
    _v.add(x);
    if (_v.length > U.puntosSerieIncidente) _v.removeAt(0);
  }

  List<double> get lista => List.unmodifiable(_v);

  void limpiar() => _v.clear();
}

/// Una condición abierta del motor, antes de juntarse por id.
class _Fuente {
  final String id, titulo, dato, rastro;
  final TipoIncidente tipo;
  final Nivel nivel;
  final DateTime desde;
  final double? limite;

  /// Desempate entre fuentes del mismo id y nivel: la regla específica antes que el detector estadístico.
  final int prioridad;
  const _Fuente(this.id, this.tipo, this.nivel, this.desde, this.titulo, this.dato, this.rastro, {this.limite, this.prioridad = 0});
}

Incidente _copia(Incidente i,
        {Nivel? nivel, DateTime? desde, String? titulo, String? dato, String? unidad, List<double>? serie, double? limite, MedidaSerie? medida, Objetivo? objetivo}) =>
    Incidente(
      id: i.id,
      tipo: i.tipo,
      nivel: nivel ?? i.nivel,
      desde: desde ?? i.desde,
      titulo: titulo ?? i.titulo,
      dato: dato ?? i.dato,
      confianza: i.confianza,
      causa: i.causa,
      cargaRepartida: i.cargaRepartida,
      involucrados: i.involucrados,
      unidad: unidad ?? i.unidad,
      serie: serie ?? i.serie,
      limite: serie != null ? limite : i.limite,
      medida: serie != null ? medida : i.medida,
      objetivo: objetivo ?? i.objetivo,
    );

/// Programa de una fuga: siempre el del id (`fuga:<clave>`), nunca el que encabeza el crecimiento. Null si el id no trae
/// una clave (imagen|huella), el programa ya no está abierto o es uno sobre el que no se actúa.
Objetivo? _objetivoDeFuga(String id, bool Function(String clave) sigueAbierto) {
  const prefijo = 'fuga:';
  if (!id.startsWith(prefijo)) return null;
  final clave = id.substring(prefijo.length);
  if (clave.indexOf('|') <= 0 || nuncaObjetivo(clave) || !sigueAbierto(clave)) return null;
  return Objetivo(clave, nombreVisible(nombreDeClave(clave)));
}

/// Proveedor de incidentes con inteligencia. Las reglas de piso siempre corren y ninguno de sus incidentes se pierde;
/// durante «aprendiendo» sólo avisan el piso y las reglas absolutas (presión de memoria, sobrecarga de CPU).
class MotorInteligente implements ProveedorIncidentes, TendenciasApps, ConPisoDeRespaldo {
  /// [leer] lee un archivo de la carpeta de datos (null si no existe); por omisión, en otro isolate.
  ///
  /// [appsReproducidas]: las apps de cada muestra ya son la vista que guarda el historial (al reprocesar lo grabado);
  /// en vivo (por omisión) el motor arma esa vista él mismo, para atribuir sólo con lo que se guarda.
  /// [fuente]: análisis de las series horarias para las proyecciones; por omisión, uno que lee [datos] (sin [datos],
  /// sólo se proyecta con las muestras recientes).
  /// [evaluador]: autoevaluación nocturna (ruta de [datos], hora de la muestra, escalas de ACI); por omisión,
  /// [evaluarCarpeta] en otro isolate. Null o un error: se conserva la evaluación anterior.
  /// [guardarEvaluacion]: false en el replay (reprocesa una carpeta ajena: no se pisa su evaluacion.json).
  MotorInteligente(
      {ReglasDePiso? piso,
      this.datos,
      this.reloj = DateTime.now,
      Future<Uint8List?> Function(String ruta)? leer,
      this.appsReproducidas = false,
      FuenteProyecciones? fuente,
      Evaluador? evaluador,
      this.guardarEvaluacion = true})
      : piso = piso ?? ReglasDePiso(),
        _lector = leer ?? _leerAparte,
        _lb = LineasBase(reloj: reloj),
        _fuente = fuente ?? (datos == null ? null : FuenteProyecciones()),
        _evaluador = evaluador ?? _evaluarAparte;

  final Future<Uint8List?> Function(String ruta) _lector;
  final Evaluador _evaluador;
  final bool appsReproducidas;
  final bool guardarEvaluacion;
  final _guardadas = AppsComoGuardadas();

  /// Serie que mostró cada incidente del motor en el último tick (para saber si uno de memoria es por commit).
  final _rastroDe = <String, String>{};

  final ReglasDePiso piso;

  /// Carpeta de datos (`lineas-base.bin`); null: no se guarda ni se carga nada.
  final Directory? datos;
  final DateTime Function() reloj;
  final LineasBase _lb;
  CalculadorSenales? _calc;
  var _presion = PresionMemoria();
  var _sobrecarga = SobrecargaCpu();
  var _culpables = DetectorCulpables();
  final _detectores = [for (final s in const ['cpu', 'commit', 'memStall', 'potencia', 'temp']) DetectorSerie(s)];
  final _rastros = {for (final s in const ['cpu', 'commit', 'memStall', 'potencia', 'temp', 'ram']) s: _Rastro()};

  /// Piso absoluto del detector estadístico, en las unidades de LineasBase.valor (la potencia no tiene).
  static bool _sobrePiso(String serie, double x, Senales s) => switch (serie) {
        'cpu' => x >= U.pisoCpuEstadistico,
        'commit' => x >= U.pisoCommitEstadistico * 100,
        'memStall' => x >= U.pisoMemStallEstadistico && s.hardRate > U.hardRatePresion,
        'temp' => x >= U.pisoTempEstadistico,
        _ => true,
      };
  Future<void>? _guardando;

  DateTime? _ultima;
  List<Incidente> _crudos = const [];

  /// Incidentes que salieron en el último tick (id → desde vigente), cierres recientes (id → (desde, cierre)) y
  /// advertencias nuevas admitidas en la última hora.
  final _mostrados = <String, DateTime>{};
  final _cierres = <String, (DateTime, DateTime)>{};
  final _avisosHora = <DateTime>[];
  Set<String> _enAumento = const {};
  Duration _ultimoTick = Duration.zero;

  /// Lo que abrió el incidente de memoria sigue alto en la última muestra. Los incidentes tardan en cerrar: mientras
  /// tanto, el programa que lo causó puede haber terminado y la atribución señalar a otro.
  bool _memoriaAlta = false;

  /// Líneas base (para pruebas y diagnóstico).
  LineasBase get lineasBase => _lb;

  /// Programas con una acción en curso: sus líneas base no aprenden. Vale hasta la próxima llamada, también si se recarga o
  /// se borra la base. El replay no la usa.
  void congelarApps(Set<String> claves) => _lb.congelarApps(claves);

  /// Duración del último [actualizar].
  Duration get ultimoTick => _ultimoTick;

  /// Duración de cada [actualizar] (los últimos 256), para el diagnóstico MONITOR_PERF=1.
  final costos = CostosTick();

  /// Series cuyo detector estadístico tiene la alarma abierta (para el replay: recall del detector solo).
  Set<String> get seriesAbiertas => {for (final d in _detectores) if (d.abierta) d.serie};

  /// Proyecciones (tarea 15): se recalculan cada U.proyeccionCada de tiempo de las muestras (la térmica, cada
  /// U.termicaCada) y cuando llega un análisis horario nuevo.
  final FuenteProyecciones? _fuente;
  final _recientes = MuestrasRecientes();
  List<Proyeccion> _proyecciones = const [];
  List<Incidente> _deProyecciones = const [];
  DateTime? _tProyeccion, _tTermica, _tRecarga;
  int _versionAnalisis = -1;

  /// Hora (de las muestras) de la última emisión de bandas del disco; se guarda en motor.json.
  DateTime? _tBandasDisco;

  /// Bandas pendientes de verificar para [clave] (para pruebas y diagnóstico).
  int pendientesAci(String clave) => _pendientesAci[clave]?.length ?? 0;
  bool _recargada = false;

  /// Autoevaluación por id de proyección (tarea 16): con MASE >= 1 la proyección no se muestra.
  Map<String, ResultadoEvaluacion> evaluaciones = const {};

  /// Hora (de las muestras) de la última autoevaluación hecha, la que está en curso y la lista para aplicar (con la hora
  /// para la que se pidió: se aplica en el primer tick con hora >= esa + U.aplicarAnalisisTras, así el replay es
  /// determinista). Tras un fallo no se reintenta antes de [_noAntesDe]. [_generacion] sube con [olvidarEvaluacion]: un
  /// resultado pedido en una generación anterior no se aplica ni se escribe.
  DateTime? _ultimaEvaluacion, _noAntesDe;
  Future<void>? _evaluando, _escribiendoEvaluacion;
  (Map<String, ResultadoEvaluacion>, DateTime)? _evaluacionLista;
  int _generacion = 0;

  /// ACI por clave de banda (`commit`, `espacio:<letra>@<días>`), entre llamadas: cada banda emitida se verifica
  /// cuando vence su horizonte (la tarea 16 puede ajustarlos).
  final aci = <String, Aci>{};
  /// Bandas pendientes por clave (en orden de vencimiento). Se guardan en motor.json, así los
  /// horizontes largos (hasta 30 días) sobreviven a un reinicio.
  final _pendientesAci = <String, List<(DateTime, double, double)>>{};

  /// Ids de los incidentes que vienen de una proyección (con el piso, empatando en nivel, gana el texto del piso).
  Set<String> _idsProyeccion = const {};

  @override
  List<Proyeccion> get proyecciones => _proyecciones;

  /// Incidentes de las reglas de piso de la última muestra (se evalúan antes que todo lo demás).
  @override
  List<Incidente> get ultimoPiso => _ultimoPiso;
  List<Incidente> _ultimoPiso = const [];

  @override
  (int, int)? get aprendiendo => _lb.aprendiendo;

  @override
  Set<String> get enAumento => _enAumento;

  @override
  List<Incidente> actualizar(Muestra m) {
    final sw = Stopwatch()..start();
    try {
      return _procesar(m);
    } finally {
      _ultimoTick = sw.elapsed;
      costos.anotar(_ultimoTick);
    }
  }

  List<Incidente> _procesar(Muestra vivo) {
    final dePiso = _ultimoPiso = piso.actualizar(vivo);
    // Apps tal como las guarda el historial (cuantizadas, con arrastre): líneas base y culpables dan lo mismo al
    // reprocesar lo grabado.
    final m = appsReproducidas ? vivo : _guardadas.aplicar(vivo);
    final t = m.hora;
    final ult = _ultima;
    final delta = ult == null ? _nominal : t.difference(ult);
    if (ult != null && delta == Duration.zero) return _mezclar(dePiso, _crudos, t); // muestra repetida
    // Más de 10 s (lector atrasado, suspensión) o hacia atrás: CUSUM e histéresis vuelven a empezar y el delta no
    // alimenta nada. Las reglas absolutas cuentan muestras: sólo se reinician con un hueco real (suspensión, cierre)
    // o un cambio de hora.
    final corte = ult != null && (delta.isNegative || delta > U.huecoDeteccion);
    final dt = corte ? _nominal : delta;
    _ultima = t;
    final s = (_calc ??= CalculadorSenales(nucleos: math.max(1, m.nucleosLogicos))).calcular(m);
    if (corte && (delta.isNegative || delta > U.huecoMaxBase)) {
      _presion.reiniciar();
      _sobrecarga.reiniciar();
    }
    if (corte) {
      for (final d in _detectores) {
        d.reiniciar();
      }
    }
    for (final e in _rastros.entries) {
      e.value.agregar(e.key == 'ram' ? m.ramPct : LineasBase.valor(e.key, m, s));
    }

    final fuentes = <_Fuente>[];
    final nm = _presion.agregar(s, m.ramTotal, t: t);
    if (nm != null) {
      // Texto, gráfico y límite de lo que la dispara: el commit o la RAM disponible.
      final c = s.commitRatio;
      final porCommit = _presion.porCommit && c != null;
      fuentes.add(porCommit
          ? _Fuente('memoria:', TipoIncidente.memoria, nm, _presion.desde ?? t, Tx.presionMemoria, Tx.comprometida(pct(c * 100)), 'commit',
              limite: U.commitCritico * 100, prioridad: 2)
          : _Fuente('memoria:', TipoIncidente.memoria, nm, _presion.desde ?? t, Tx.presionMemoria, Tx.enUso(pct(m.ramPct)), 'ram',
              limite: limiteRamPresion(m.ramTotal), prioridad: 2));
    }
    final nc = _sobrecarga.agregar(m.cpu, m.enchufada || !m.tieneBateria, s.saturacionCpu, t: t);
    if (nc != null) {
      fuentes.add(_Fuente('cpu:', TipoIncidente.cpu, nc, _sobrecarga.desde ?? t, Tx.cpuAlta, Tx.sostenido(pct(_sobrecarga.ewma ?? m.cpu)), 'cpu',
          prioridad: 2));
    }

    // Detector estadístico: sólo con lo normal aprendido y la serie madura; z contra la base antes de esta muestra.
    final aprendido = _lb.aprendiendo == null;
    final ctx = ContextoBase.de(m);
    final fr = franja(t);
    for (final d in _detectores) {
      final x = LineasBase.valor(d.serie, m, s);
      // Una serie nacida después del aprendizaje global (un sensor nuevo) necesita además min(24 h, lo observado) de
      // base propia: con sólo el calentamiento avisaría de su primer pico a los 30 min.
      final min = _lb.minutos(d.serie) ?? 0;
      final maduro = min >= U.calentamientoBase.inMinutes &&
          (!_lb.nacioTarde(d.serie) || min >= math.min(U.aprendizajeMinHoras * 60.0, _lb.horasObservadas * 60));
      if (aprendido && maduro) {
        d.agregar(x == null ? 0 : _lb.z(d.serie, x), sobrePiso: x != null && _sobrePiso(d.serie, x, s), dt: dt, t: t);
      } else {
        d.restaurada = false;
        d.adoptando = false;
        d.silenciada = false;
        d.abierta ? d.agregar(0, sobrePiso: false, dt: dt, t: t) : d.reiniciar();
      }
      if (d.congela != _lb.congelada(d.serie)) _lb.congelar(d.serie, d.congela);
      if (d.abierta) fuentes.add(_estadistica(d, x, m, _lb.esperado(d.serie, ctx, fr), t));
    }
    // Culpables antes de que la base aprenda esta muestra: z y cruces contra lo normal de antes.
    _culpables.agregar(m, s, _lb);
    // La primera muestra de la sesión cuenta como un intervalo nominal (no el tiempo desde lo guardado).
    _lb.agregar(m, s, corte: corte || ult == null);
    _enAumento = aprendido ? _culpables.enAumento : const {};
    _recientes.agregar(m);
    _autoevaluar(t);
    _proyectar(t);
    _crudos = _conProyecciones(_juntar(fuentes));
    _memoriaAlta = _sigueAltaLaMemoria(m, s, dePiso);
    return _mezclar(dePiso, _crudos, t);
  }

  /// Alguna fuente abierta del incidente de memoria tiene su propia medida en el nivel con que abre (no el de cierre, que
  /// es más bajo): el piso, la RAM en uso crítica; la presión, el commit o la RAM disponible, lo que la disparó; el
  /// detector estadístico, su piso absoluto; la proyección, el commit de la presión.
  bool _sigueAltaLaMemoria(Muestra m, Senales s, List<Incidente> dePiso) {
    final commitAlto = (s.commitRatio ?? 0) >= U.commitPresion;
    if (dePiso.any((i) => i.tipo == TipoIncidente.memoria) && nivelDe(Metrica.memoria, m.ramPct) == Nivel.critico) return true;
    if (_presion.desde != null && (_presion.porCommit ? commitAlto : m.ramPct > limiteRamPresion(m.ramTotal))) return true;
    for (final d in _detectores) {
      if (!d.abierta || (d.serie != 'commit' && d.serie != 'memStall')) continue;
      final x = LineasBase.valor(d.serie, m, s);
      if (x != null && _sobrePiso(d.serie, x, s)) return true;
    }
    return commitAlto && _idsProyeccion.contains('memoria:');
  }

  /// Recalcula las proyecciones si toca (por tiempo de las muestras o por un análisis horario nuevo) y relee las series
  /// horarias cada U.recargaHorarias, en otro isolate y sin esperar.
  void _proyectar(DateTime t) {
    final f = _fuente, d = datos;
    bool vencido(DateTime? desde, Duration cada) => desde == null || t.isBefore(desde) || t.difference(desde) >= cada;
    if (f != null && d != null && vencido(_tRecarga, U.recargaHorarias)) {
      if (f.leyendo) {
        // Una lectura sigue en curso: no se avanza; se reintenta en un minuto (de tiempo de las muestras).
        _tRecarga = t.subtract(U.recargaHorarias).add(U.reintentoRecarga);
      } else {
        if (!(_tRecarga == null && _recargada)) unawaited(f.recargar(d, ahora: t));
        _tRecarga = t;
      }
    }
    // El análisis leído se aplica en un tick que depende sólo de la hora de las muestras.
    final analisis = f?.tomar(t) ?? const AnalisisHorario();
    final version = f?.version ?? 0;
    // La lista de recientes se arma sólo en los ticks que proyectan (cada 10 s), no en todos.
    late final recientes = _recientes.lista;
    if (vencido(_tProyeccion, U.proyeccionCada) || version != _versionAnalisis) {
      final versionAnterior = _versionAnalisis;
      _tProyeccion = _tTermica = t;
      _versionAnalisis = version;
      _verificarBandas(t, recientes.last);
      final escalas = {for (final e in aci.entries) e.key: e.value.escala};
      _proyecciones = proyectar(DatosProyeccion(recientes: recientes, analisis: analisis, escalas: escalas), evaluaciones);
      // Bandas del disco: una vez por análisis horario. El número de versión es de este proceso; para que un reinicio
      // (que vuelve a leer el mismo historial) no las emita de nuevo, se guarda la hora de la última emisión.
      final ultima = _tBandasDisco;
      final discos = version != versionAnterior &&
          (ultima == null || t.isBefore(ultima) || t.difference(ultima) >= U.recargaHorarias - U.proyeccionCada);
      if (discos) _tBandasDisco = t;
      _emitirBandas(t, recientes, analisis, escalas, discos: discos);
    } else if (vencido(_tTermica, U.termicaCada)) {
      _tTermica = t;
      final ev = evaluaciones;
      final fr = proyeccionFreno(recientes, analisis, mostrar: (id) => !(ev[id]?.oculta ?? false));
      _proyecciones = [for (final p in _proyecciones) if (p.id != 'freno') p, ?fr];
    } else {
      return;
    }
    _deProyecciones = incidentesDe(_proyecciones, t, recientes);
  }

  /// Registra en ACI las bandas cuyo horizonte ya venció, contra el valor de esta muestra.
  void _verificarBandas(DateTime t, Muestra m) {
    _pendientesAci.forEach((clave, l) {
      final real = valorParaAci(clave, m);
      l.removeWhere((p) {
        if (t.isBefore(p.$1)) return false;
        // Vencida hace más de la tolerancia (reinicio, suspensión): el valor de ahora no es el del horizonte; se descarta.
        if (real != null && t.difference(p.$1) <= U.toleranciaHorizonte) aci.putIfAbsent(clave, Aci.new).registrar(real, p.$2, p.$3);
        return true;
      });
    });
    _pendientesAci.removeWhere((_, l) => l.isEmpty);
  }

  /// Guarda las bandas a verificar: el commit a U.proyeccionCada en cada recálculo y el disco a cada horizonte
  /// calibrado una vez por análisis horario nuevo (no más seguido: bandas casi iguales darían actualizaciones de ACI
  /// autocorrelacionadas). Nunca más de U.pendientesPorClave por clave: si sobran, se conservan las que vencen antes.
  void _emitirBandas(DateTime t, List<Muestra> recientes, AnalisisHorario a, Map<String, double> escalas, {required bool discos}) {
    void emitir(String clave, Duration h, double lo, double hi) {
      if (!lo.isFinite || !hi.isFinite) return; // no se puede verificar ni guardar en JSON
      final l = _pendientesAci.putIfAbsent(clave, () => []);
      if (l.length >= U.pendientesPorClave) return;
      l.add((t.add(h), lo, hi));
      l.sort((x, y) => x.$1.compareTo(y.$1));
    }

    final c = bandaCommit(recientes, U.proyeccionCada.inMinutes, escalas);
    if (c != null) emitir('commit', U.proyeccionCada, c.$1, c.$2);
    if (!discos || recientes.isEmpty) return;
    for (final (clave, h, lo, hi) in bandasDisco(a, recientes.last, escalas)) {
      emitir(clave, h, lo, hi);
    }
  }

  /// Espera la lectura horaria, la autoevaluación y su escritura en curso (para el replay: así quedan listas antes del
  /// tick en que se aplican).
  Future<void> esperarAnalisis() async {
    await _fuente?.esperarAnalisis();
    await _evaluando;
    await _escribiendoEvaluacion;
  }

  /// Olvida la autoevaluación («Borrar historial»): resultados, fecha (se vuelve a evaluar) y lo pedido o listo para
  /// aplicar. Devuelve la escritura de evaluacion.json en curso, para esperarla antes de borrar el archivo.
  Future<void> olvidarEvaluacion() {
    _generacion++;
    evaluaciones = const {};
    _ultimaEvaluacion = null;
    _noAntesDe = null;
    _evaluacionLista = null;
    _tProyeccion = null;
    return _escribiendoEvaluacion ?? Future.value();
  }

  /// Aplica la autoevaluación lista si ya toca y lanza otra si corresponde (después de las 03:00, más de 20 h desde la
  /// anterior, ninguna en curso y, tras un fallo, pasada U.reintentoEvaluacion). Corre en otro isolate y no se espera.
  void _autoevaluar(DateTime t) {
    final lista = _evaluacionLista;
    if (lista != null && !t.isBefore(lista.$2.add(U.aplicarAnalisisTras))) {
      _evaluacionLista = null;
      _aplicarEvaluacion(lista.$1, lista.$2);
      _tProyeccion = null; // se recalculan las proyecciones en este tick
    }
    final d = datos;
    if (d == null || _evaluando != null || _evaluacionLista != null || !debeEvaluar(_ultimaEvaluacion, t)) return;
    final no = _noAntesDe;
    if (no != null && t.isBefore(no) && no.difference(t) <= U.reintentoEvaluacion) return;
    final g = _generacion;
    final escalas = {for (final e in aci.entries) e.key: e.value.escala};
    void fallo(Object? e) {
      if (g != _generacion) return;
      if (e != null) anotar('No se pudo hacer la autoevaluación: ${describir(e)}', name: 'motor');
      _noAntesDe = t.add(U.reintentoEvaluacion);
    }

    // Future.sync: una excepción sincrónica del evaluador también termina en el futuro (nunca queda en curso para siempre).
    _evaluando = Future.sync(() => _evaluador(d.path, t, escalas)).then((r) {
      if (r == null) return fallo(null);
      if (g != _generacion) return;
      _ultimaEvaluacion = t;
      _noAntesDe = null;
      _evaluacionLista = (r, t);
    }, onError: fallo).whenComplete(() => _evaluando = null);
  }

  /// Aplica los resultados con histéresis (MASE >= 1 oculta; vuelve con <= 0,9), guarda evaluacion.json (en otro
  /// isolate, si no se olvidó antes) y da un empujón acotado a cada ACI cuya cobertura medida en su propio buffer (las
  /// bandas mostradas ya verificadas, al menos U.minCoberturaNudge) sale de U.coberturaMin–U.coberturaMax. La cobertura
  /// de la banda del pronosticador de la evaluación queda sólo como diagnóstico.
  void _aplicarEvaluacion(Map<String, ResultadoEvaluacion> r, DateTime fecha) {
    final previas = evaluaciones;
    final nuevas = {for (final e in r.entries) e.key: e.value.conHisteresis(previas[e.key])};
    evaluaciones = Map.unmodifiable(nuevas);
    aci.forEach((_, a) {
      // Sólo con registros nuevos desde el último empujón (la marca va en el JSON del ACI, dentro de motor.json).
      if (a.nuevos < U.minCoberturaNudge) return;
      final c = a.coberturaUltimos(a.nuevos);
      if (c == null || (c >= U.coberturaMin && c <= U.coberturaMax)) return;
      a.empujar(c);
    });
    final d = datos;
    if (d == null || !guardarEvaluacion) return;
    final g = _generacion;
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(evaluacionJson(fecha, nuevas))));
    final anterior = _escribiendoEvaluacion;
    late final Future<void> esta;
    esta = () async {
      try {
        await anterior;
        if (g == _generacion) await _escribirSiExisteAparte(d.path, archivoEvaluacion, bytes);
      } catch (e) {
        anotar('No se pudo guardar la autoevaluación: ${describir(e)}', name: 'motor');
      } finally {
        if (identical(_escribiendoEvaluacion, esta)) _escribiendoEvaluacion = null;
      }
    }();
    _escribiendoEvaluacion = esta;
  }

  /// Los incidentes de las proyecciones se suman a los del motor; con el mismo id gana el del motor (nunca es de menos
  /// nivel: las proyecciones sólo abren advertencias).
  List<Incidente> _conProyecciones(List<Incidente> crudos) {
    final ids = {for (final i in crudos) i.id};
    final agregados = [for (final i in _deProyecciones) if (!ids.contains(i.id)) i];
    _idsProyeccion = {for (final i in agregados) i.id};
    return agregados.isEmpty ? crudos : [...crudos, ...agregados];
  }

  _Fuente _estadistica(DetectorSerie d, double? x, Muestra m, double? esperado, DateTime t) {
    String conHabitual(String Function(num) f, String Function(String) dato) {
      if (x == null) return '';
      final v = dato(f(x));
      return esperado == null ? v : '$v$sepPunto${Tx.habitual(f(esperado))}';
    }

    final desde = d.hist.desde ?? t;
    return switch (d.serie) {
      'cpu' => _Fuente('cpu:', TipoIncidente.cpu, Nivel.advertencia, desde, Tx.cpuAlta, conHabitual(pct, Tx.sostenido), 'cpu', prioridad: 1),
      'commit' => _Fuente('memoria:', TipoIncidente.memoria, Nivel.advertencia, desde, Tx.memoriaAlta, conHabitual(pct, Tx.comprometida), 'commit',
          prioridad: 1),
      'memStall' =>
        _Fuente('memoria:', TipoIncidente.memoria, Nivel.advertencia, desde, Tx.esperasMemoria, conHabitual(pct, Tx.esperandoPaginas), 'memStall'),
      // Un pico que sube CPU y potencia es un solo incidente: la potencia se junta con la CPU (gana el texto de la CPU
      // si están las dos; «Potencia alta» si sólo está la potencia).
      'potencia' => _Fuente('cpu:', TipoIncidente.cpu, Nivel.advertencia, desde, Tx.potenciaAlta, conHabitual(vatios, (v) => v), 'potencia'),
      _ => _Fuente('temperatura:', TipoIncidente.temperatura, Nivel.advertencia, desde, Tx.temperaturaAlta, conHabitual(grados, (v) => v), 'temp',
          prioridad: 1),
    };
  }

  /// Medida del gráfico según la serie que lo dibuja (null: la del tipo, % o °C).
  static MedidaSerie? _medidaRastro(String rastro) => rastro == 'potencia' ? MedidaSerie.vatios : null;

  /// Un incidente por id: nivel máximo, desde más temprano; título y dato de la fuente de más nivel y prioridad.
  List<Incidente> _juntar(List<_Fuente> fuentes) {
    _rastroDe.clear();
    final porId = <String, List<_Fuente>>{};
    for (final f in fuentes) {
      porId.putIfAbsent(f.id, () => []).add(f);
    }
    return [
      for (final l in porId.values)
        () {
          final p = l.reduce((a, b) => b.nivel.index > a.nivel.index || (b.nivel == a.nivel && b.prioridad > a.prioridad) ? b : a);
          _rastroDe[p.id] = p.rastro;
          final desde = l.map((f) => f.desde).reduce((a, b) => b.isBefore(a) ? b : a);
          return Incidente(
            id: p.id,
            tipo: p.tipo,
            nivel: p.nivel,
            desde: desde,
            titulo: p.titulo,
            dato: p.dato,
            serie: _rastros[p.rastro]!.lista,
            limite: p.limite,
            medida: _medidaRastro(p.rastro),
          );
        }(),
    ];
  }

  /// Mezcla con el piso: por id gana el del motor con el nivel máximo (título y dato del de más nivel); los del piso
  /// salen siempre. Los del motor solos pasan por agrupación, enfriamiento y tope por hora.
  List<Incidente> _mezclar(List<Incidente> dePiso, List<Incidente> crudos, DateTime t) {
    // Fuera de la ventana o en el futuro (el reloj volvió atrás): se descartan.
    _avisosHora.removeWhere((x) => t.difference(x) >= const Duration(hours: 1) || x.isAfter(t));
    final olvido = U.enfriamiento > U.agrupar ? U.enfriamiento : U.agrupar;
    _cierres.removeWhere((_, c) => t.difference(c.$2) >= olvido || c.$2.isAfter(t));
    final motor = {for (final i in crudos) i.id: i};
    final out = <Incidente>[];
    final vistos = <String>{};
    for (final p in dePiso) {
      final mo = motor[p.id];
      out.add(_vigente(mo == null ? p : _fusion(mo, p), t));
      vistos.add(p.id);
    }
    for (final mo in crudos) {
      if (vistos.contains(mo.id)) continue;
      if (!_mostrados.containsKey(mo.id) && !_admitir(mo, t)) continue;
      out.add(_vigente(mo, t));
      vistos.add(mo.id);
    }
    for (final id in _mostrados.keys.where((k) => !vistos.contains(k)).toList()) {
      _cierres[id] = (_mostrados.remove(id)!, t);
    }
    return [for (final i in out) _atribuido(i)];
  }

  /// Completa el incidente (propio o del piso) con la atribución: confianza, causa o «carga repartida», involucrados y,
  /// si lo encabeza una carga conocida, «esperado: …» en el dato. También mientras aprende: la cuota no depende de la base.
  /// El objetivo de las acciones sale de la misma atribución (en memoria, sólo mientras siga alta), salvo en las fugas,
  /// que lo llevan en el id.
  Incidente _atribuido(Incidente i) {
    final commit = _rastroDe[i.id] == 'commit';
    final a = _culpables.atribuir(i.tipo, i.desde, commit: commit);
    final esFuga = i.tipo == TipoIncidente.fuga;
    final objetivo = switch (i.tipo) {
      TipoIncidente.fuga => _objetivoDeFuga(i.id, _culpables.sigueAbierto),
      TipoIncidente.memoria => _memoriaAlta ? a.objetivo : null,
      _ => a.objetivo,
    };
    if (identical(a, Atribucion.vacia)) return esFuga ? _copia(i, objetivo: objetivo) : i;
    final extra = a.esperado != null ? Tx.esperado(a.esperado!) : a.motivo;
    return Incidente(
      id: i.id,
      tipo: i.tipo,
      nivel: i.nivel,
      desde: i.desde,
      titulo: i.titulo,
      dato: extra == null ? i.dato : (i.dato.isEmpty ? extra : '${i.dato}$sepPunto$extra'),
      confianza: a.confianza,
      causa: a.causa(i.tipo, commit: commit),
      cargaRepartida: a.repartida,
      involucrados: a.involucrados,
      unidad: i.unidad,
      serie: i.serie,
      limite: i.limite,
      medida: i.medida,
      objetivo: objetivo,
    );
  }

  /// Título, dato, gráfico y límite salen juntos del que gana (el de más nivel; empate, el motor, salvo que el del motor
  /// venga de una proyección: entonces el piso).
  Incidente _fusion(Incidente mo, Incidente p) {
    final gana = p.nivel.index > mo.nivel.index || (p.nivel == mo.nivel && _idsProyeccion.contains(mo.id)) ? p : mo;
    return _copia(mo,
        nivel: gana.nivel,
        titulo: gana.titulo,
        dato: gana.dato,
        unidad: mo.unidad ?? p.unidad,
        serie: gana.serie,
        limite: gana.limite,
        medida: gana.medida,
        objetivo: mo.objetivo ?? p.objetivo);
  }

  /// Un incidente nuevo reabre el anterior del mismo id si se cerró hace menos de U.agrupar (mismo desde); mientras
  /// sigue abierto conserva su desde.
  Incidente _vigente(Incidente i, DateTime t) {
    var d = _mostrados[i.id];
    if (d == null) {
      final c = _cierres.remove(i.id);
      d = c != null && t.difference(c.$2) < U.agrupar ? c.$1 : i.desde;
      _mostrados[i.id] = d;
    }
    return d == i.desde ? i : _copia(i, desde: d);
  }

  bool _admitir(Incidente i, DateTime t) {
    final c = _cierres[i.id];
    if (c != null && t.difference(c.$2) < U.agrupar) return true;
    if (i.nivel == Nivel.critico) return true;
    if (c != null && t.difference(c.$2) < U.enfriamiento) return false;
    if (_avisosHora.length >= U.topeAvisosHora) return false;
    _avisosHora.add(t);
    return true;
  }

  /// Olvida todo lo aprendido y vuelve a «aprendiendo» (Ajustes → Borrar historial): líneas base, detectores, cierres y
  /// avisos recientes, ACI (escalas, bandas pendientes y la marca de emisión del disco) y la autoevaluación
  /// ([olvidarEvaluacion]: una en curso no se aplica ni se escribe). De inmediato en memoria; el futuro termina cuando se quitó también lo guardado (espera a que termine un guardado o una escritura
  /// de evaluacion.json en curso, para que no reaparezcan) y no lanza.
  Future<void> reiniciar() {
    final escribiendo = olvidarEvaluacion();
    _lb.cargar(Uint8List(0));
    _presion = PresionMemoria();
    _sobrecarga = SobrecargaCpu();
    _culpables = DetectorCulpables();
    _detectores.replaceRange(0, _detectores.length, [for (final d in _detectores) DetectorSerie(d.serie)]);
    for (final r in _rastros.values) {
      r.limpiar();
    }
    _calc = null;
    _ultima = null;
    _crudos = const [];
    _memoriaAlta = false;
    _mostrados.clear();
    _cierres.clear();
    _avisosHora.clear();
    _enAumento = const {};
    // Calibración de las bandas: sin esto, el próximo guardado volvería a escribir en motor.json lo de antes de borrar.
    aci.clear();
    _pendientesAci.clear();
    _tBandasDisco = null;
    // Proyecciones: nada del análisis horario ni de las muestras de antes de borrar (una lectura en curso no aterriza).
    _fuente?.olvidar();
    _recientes.vaciar();
    _proyecciones = const [];
    _deProyecciones = const [];
    _idsProyeccion = const {};
    _tRecarga = null;
    _tTermica = null;
    _recargada = false;
    _versionAnalisis = -1;
    final d = datos;
    final espera = _guardando;
    return () async {
      try {
        await escribiendo;
        await espera;
        if (d != null) await _borrarGuardado(d.path);
      } catch (e) {
        anotar('No se pudo borrar el estado guardado del motor: ${describir(e)}', name: 'motor');
      }
    }();
  }

  /// Lee las líneas base y el estado del motor guardados (fuera del isolate de la interfaz). Sin archivo, o con uno
  /// roto o ilegible, aprende de cero.
  Future<void> cargar() async {
    final d = datos;
    if (d == null) return;
    final sep = Platform.pathSeparator;
    try {
      final bytes = await _lector('${d.path}$sep$archivoLineasBase');
      if (bytes != null) _lb.cargar(bytes);
    } catch (e) {
      anotar('No se pudieron leer las líneas base: ${describir(e)}', name: 'motor');
      _lb.cargar(Uint8List(0)); // vacía: aprende de cero
    }
    for (final det in _detectores) {
      det.restaurada = _lb.congelada(det.serie);
    }
    final f = _fuente;
    if (f != null) {
      await f.recargar(d, ahora: reloj(), inmediato: true);
      _recargada = true;
    }
    try {
      // Autoevaluación anterior: roto o ilegible → se ignora y se vuelve a evaluar.
      final bytes = await _lector('${d.path}$sep$archivoEvaluacion');
      final ev = bytes == null ? null : leerEvaluacion(bytes);
      if (ev != null) {
        _ultimaEvaluacion = ev.$1;
        evaluaciones = Map.unmodifiable(ev.$2);
      }
    } catch (e) {
      anotar('No se pudo leer la autoevaluación: ${describir(e)}', name: 'motor');
    }
    try {
      final bytes = await _lector('${d.path}$sep$archivoEstadoMotor');
      if (bytes != null) _cargarEstado(jsonDecode(utf8.decode(bytes)));
    } catch (e) {
      anotar('No se pudo leer el estado del motor: ${describir(e)}', name: 'motor');
    }
  }

  /// Cierres recientes (los incidentes abiertos cuentan como cerrados en la última muestra), avisos de la última hora y
  /// series adoptando un nivel nuevo. Horas de las muestras, en ms.
  Map<String, Object?> _estado() {
    final cierres = {..._cierres};
    final t = _ultima;
    if (t != null) {
      _mostrados.forEach((id, desde) => cierres[id] = (desde, t));
    }
    return {
      'v': 1,
      'cierres': {for (final e in cierres.entries) e.key: [e.value.$1.millisecondsSinceEpoch, e.value.$2.millisecondsSinceEpoch]},
      'avisos': [for (final a in _avisosHora) a.millisecondsSinceEpoch],
      'adoptando': [for (final d in _detectores) if (d.adoptando || d.silenciada) d.serie],
      'aci': {for (final e in aci.entries) e.key: e.value.toJson()},
      if (_tBandasDisco != null) 'bandasDisco': _tBandasDisco!.millisecondsSinceEpoch,
      'pendientes': {
        for (final e in _pendientesAci.entries) e.key: [for (final p in e.value) [p.$1.millisecondsSinceEpoch, p.$2, p.$3]]
      },
    };
  }

  void _cargarEstado(Object? j) {
    if (j is! Map || j['v'] != 1) return;
    DateTime ms(Object? x) => DateTime.fromMillisecondsSinceEpoch((x as num).toInt());
    final cierres = <String, (DateTime, DateTime)>{};
    (j['cierres'] as Map).forEach((k, v) => cierres[k as String] = (ms((v as List)[0]), ms(v[1])));
    final avisos = [for (final a in j['avisos'] as List) ms(a)];
    final adoptando = {for (final a in j['adoptando'] as List) a as String};
    _cierres.addAll(cierres);
    _avisosHora.addAll(avisos.length > U.topeAvisosHora ? avisos.sublist(avisos.length - U.topeAvisosHora) : avisos);
    for (final d in _detectores) {
      if (adoptando.contains(d.serie)) d.silenciar();
    }
    // Proyecciones (opcionales: un motor.json anterior no los tiene).
    final bd = j['bandasDisco'];
    if (bd is num) _tBandasDisco = ms(bd);
    final a = j['aci'];
    if (a is Map) {
      a.forEach((k, v) {
        final x = Aci.deJson(v);
        if (x != null) aci[k as String] = x;
      });
    }
    final p = j['pendientes'];
    if (p is Map) {
      p.forEach((k, v) {
        if (v is! List) return;
        final l = [
          for (final x in v)
            if (x is List && x.length == 3 && x[0] is num && x[1] is num && x[2] is num) (ms(x[0]), (x[1] as num).toDouble(), (x[2] as num).toDouble())
        ]..sort((x, y) => x.$1.compareTo(y.$1));
        if (l.isNotEmpty) _pendientesAci[k as String] = l.length > U.pendientesPorClave ? l.sublist(0, U.pendientesPorClave) : l;
      });
    }
  }

  /// Serializa en este isolate y escribe en otro (archivo temporal + renombrar). Cada hora y al salir; nunca lanza.
  /// Una sola escritura a la vez: si ya hay una en curso, se espera esa.
  Future<void> guardar() => _guardando ??= _guardar().whenComplete(() => _guardando = null);

  Future<void> _guardar() async {
    final d = datos;
    if (d == null) return;
    // Cada archivo se serializa por su lado: un valor que no se puede pasar a JSON no se lleva las líneas base.
    final archivos = <String, Uint8List>{};
    try {
      archivos[archivoLineasBase] = _lb.guardar();
    } catch (e) {
      anotar('No se pudieron serializar las líneas base: ${describir(e)}', name: 'motor');
    }
    try {
      archivos[archivoEstadoMotor] = Uint8List.fromList(utf8.encode(jsonEncode(_estado())));
    } catch (e) {
      anotar('No se pudo serializar el estado del motor: ${describir(e)}', name: 'motor');
    }
    if (archivos.isEmpty) return;
    try {
      await _escribirAparte(d.path, archivos);
    } catch (e) {
      anotar('No se pudo guardar el estado del motor: ${describir(e)}', name: 'motor');
    }
  }
}

/// Autoevaluación nocturna: (carpeta de datos, hora de la muestra, escalas de ACI) → resultados por id (null: nada).
typedef Evaluador = Future<Map<String, ResultadoEvaluacion>?> Function(String ruta, DateTime ahora, Map<String, double> escalas);

// Funciones de nivel superior: el cierre que viaja al isolate captura sólo sus argumentos.
Future<Map<String, ResultadoEvaluacion>?> _evaluarAparte(String ruta, DateTime ahora, Map<String, double> escalas) =>
    Isolate.run(() => evaluarCarpeta(ruta, ahora: ahora, escalas: escalas));

Future<Uint8List?> _leerAparte(String ruta) => Isolate.run(() => _leer(ruta));

Uint8List? _leer(String ruta) {
  try {
    final f = File(ruta);
    return f.existsSync() ? f.readAsBytesSync() : null;
  } on FileSystemException {
    return null;
  }
}

Future<void> _borrarGuardado(String dir) => Isolate.run(() {
  for (final n in const [archivoLineasBase, archivoEstadoMotor, archivoEvaluacion]) {
    for (final sufijo in const ['', '.tmp']) {
      final f = File('$dir${Platform.pathSeparator}$n$sufijo');
      if (f.existsSync()) f.deleteSync();
    }
  }
});

Future<void> _escribirAparte(String dir, Map<String, Uint8List> archivos) => Isolate.run(() => _escribir(dir, archivos));

/// Como [_escribir] pero sin crear la carpeta: si ya no existe (se borró el historial), no escribe.
Future<void> _escribirSiExisteAparte(String dir, String nombre, Uint8List b) => Isolate.run(() {
      if (!Directory(dir).existsSync()) return;
      _escribir(dir, {nombre: b}, crear: false);
    });

void _escribir(String dir, Map<String, Uint8List> archivos, {bool crear = true}) {
  if (crear) Directory(dir).createSync(recursive: true);
  final sep = Platform.pathSeparator;
  archivos.forEach((nombre, b) {
    final tmp = File('$dir$sep$nombre.tmp');
    tmp.writeAsBytesSync(b, flush: true);
    tmp.renameSync('$dir$sep$nombre');
  });
}
