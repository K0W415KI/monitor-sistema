// Motor de detección (tarea 1.13): reglas de piso como mínimo, presión de memoria y sobrecarga de CPU absolutas, y un
// detector estadístico (CUSUM + histéresis sobre las líneas base) por serie del sistema cuando ya aprendió lo normal.

import 'dart:developer' as dev;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../formato.dart';
import '../incidentes.dart';
import '../modelo.dart';
import '../reglas.dart';
import '../textos.dart';
import 'deteccion.dart';
import 'lineas_base.dart';
import 'senales.dart';
import 'umbrales.dart';

/// Nombre del archivo de las líneas base dentro de la carpeta de datos.
const archivoLineasBase = 'lineas-base.bin';

const _nominal = Duration(milliseconds: 2000);

/// CUSUM + histéresis sobre el z de una serie del sistema, con piso absoluto (en las unidades de LineasBase.valor).
class _Detector {
  final String serie;
  final double? piso;
  final cusum = Cusum();
  final hist = Histeresis();
  final suave = Suavizado()..reiniciar(0);

  /// Venía congelada en lo guardado (había una alarma abierta al guardar): sigue congelada hasta ver 30 s de calma o
  /// hasta que la alarma vuelva a abrir.
  bool restaurada = false;
  DateTime? _calma;
  _Detector(this.serie, this.piso);

  bool get abierta => hist.estado == EstadoAlarma.abierta;
  bool get congela => abierta || restaurada;

  void agregar(double z, double? x, Duration dt, DateTime t) {
    var zz = z.isFinite ? z.clamp(-U.zTope, U.zTope).toDouble() : 0.0;
    // Bajo el piso absoluto (o sin dato) sólo puede bajar: no avisa de un 2 → 15 % y deja cerrar.
    if (x == null || (piso != null && x < piso!)) zz = math.min(zz, 0);
    final zs = suave.agregar(zz, dt);
    hist.agregar(zs, cusum.agregar(zz), t);
    if (!restaurada) return;
    if (abierta) {
      restaurada = false;
    } else if (zs < U.zSalir) {
      final c = _calma ??= t;
      if (t.difference(c) >= U.duracionMinima) {
        restaurada = false;
        _calma = null;
      }
    } else {
      _calma = null;
    }
  }

  /// Hueco en las muestras o serie sin línea base: olvida lo pendiente; una alarma abierta sigue abierta.
  void reiniciar() {
    cusum.reiniciar();
    hist.reiniciar();
    suave.reiniciar(0);
    _calma = null;
  }
}

/// Últimos valores de una serie, para el gráfico del incidente.
class _Rastro {
  final _v = <double>[];
  void agregar(double? x) {
    if (x == null || !x.isFinite) return;
    _v.add(x);
    if (_v.length > U.puntosSerieIncidente) _v.removeAt(0);
  }

  List<double> get lista => List.unmodifiable(_v);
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

Incidente _copia(Incidente i, {Nivel? nivel, DateTime? desde, String? titulo, String? dato, String? unidad, List<double>? serie, double? limite}) =>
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
    );

/// Proveedor de incidentes con inteligencia. Las reglas de piso siempre corren y ninguno de sus incidentes se pierde;
/// durante «aprendiendo» sólo avisan el piso y las reglas absolutas (presión de memoria, sobrecarga de CPU).
class MotorInteligente implements ProveedorIncidentes, TendenciasApps {
  MotorInteligente({ReglasDePiso? piso, this.datos, this.reloj = DateTime.now})
      : piso = piso ?? ReglasDePiso(),
        _lb = LineasBase(reloj: reloj);

  final ReglasDePiso piso;

  /// Carpeta de datos (`lineas-base.bin`); null: no se guarda ni se carga nada.
  final Directory? datos;
  final DateTime Function() reloj;
  final LineasBase _lb;
  CalculadorSenales? _calc;
  final _presion = PresionMemoria();
  final _sobrecarga = SobrecargaCpu();
  final _detectores = [
    _Detector('cpu', U.pisoCpuEstadistico),
    _Detector('commit', U.pisoCommitEstadistico * 100),
    _Detector('memStall', null),
    _Detector('potencia', null),
    _Detector('temp', U.pisoTempEstadistico),
  ];
  final _rastros = {for (final s in const ['cpu', 'commit', 'potencia', 'temp']) s: _Rastro()};

  DateTime? _ultima;
  List<Incidente> _crudos = const [];

  /// Incidentes que salieron en el último tick (id → desde vigente), cierres recientes (id → (desde, cierre)) y
  /// advertencias nuevas admitidas en la última hora.
  final _mostrados = <String, DateTime>{};
  final _cierres = <String, (DateTime, DateTime)>{};
  final _avisosHora = <DateTime>[];
  Set<String> _enAumento = const {};
  Duration _ultimoTick = Duration.zero;

  /// Líneas base (para pruebas y diagnóstico).
  LineasBase get lineasBase => _lb;

  /// Duración del último [actualizar].
  Duration get ultimoTick => _ultimoTick;

  @override
  List<Proyeccion> get proyecciones => const [];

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
    }
  }

  List<Incidente> _procesar(Muestra m) {
    final dePiso = piso.actualizar(m);
    final t = m.hora;
    final ult = _ultima;
    final delta = ult == null ? _nominal : t.difference(ult);
    if (ult != null && delta == Duration.zero) return _mezclar(dePiso, _crudos, t); // muestra repetida
    // Suspensión o cambio de hora: CUSUM e histéresis vuelven a empezar y el delta no alimenta nada.
    final corte = ult != null && (delta.isNegative || delta > U.huecoDeteccion);
    final dt = corte ? _nominal : delta;
    _ultima = t;
    final s = (_calc ??= CalculadorSenales(nucleos: math.max(1, m.logicos.length))).calcular(m);
    if (corte) {
      _presion.reiniciar();
      _sobrecarga.reiniciar();
      for (final d in _detectores) {
        d.reiniciar();
      }
    }
    for (final e in _rastros.entries) {
      e.value.agregar(LineasBase.valor(e.key, m, s));
    }

    final fuentes = <_Fuente>[];
    final nm = _presion.agregar(s, m.ramTotal, t: t);
    if (nm != null) {
      final c = s.commitRatio;
      fuentes.add(_Fuente('memoria:', TipoIncidente.memoria, nm, _presion.desde ?? t, Tx.presionMemoria,
          Tx.enUso(pct(c == null ? m.ramPct : c * 100)), 'commit',
          limite: U.commitCritico * 100, prioridad: 2));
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
      final maduro = (_lb.minutos(d.serie) ?? 0) >= U.calentamientoBase.inMinutes;
      if (aprendido && maduro) {
        d.agregar(x == null ? 0 : _lb.z(d.serie, x), x, dt, t);
      } else {
        d.restaurada = false;
        d.abierta ? d.agregar(0, null, dt, t) : d.reiniciar();
      }
      if (d.congela != _lb.congelada(d.serie)) _lb.congelar(d.serie, d.congela);
      if (d.abierta) fuentes.add(_estadistica(d, x, m, _lb.esperado(d.serie, ctx, fr), t));
    }
    _lb.agregar(m, s, corte: corte);
    _enAumento = aprendido ? _apps(m, s) : const {};
    _crudos = _juntar(fuentes);
    return _mezclar(dePiso, _crudos, t);
  }

  _Fuente _estadistica(_Detector d, double? x, Muestra m, double? esperado, DateTime t) {
    String conHabitual(String Function(num) f, String Function(String) dato) {
      if (x == null) return '';
      final v = dato(f(x));
      return esperado == null ? v : '$v$sepPunto${Tx.habitual(f(esperado))}';
    }

    final desde = d.hist.desde ?? t;
    return switch (d.serie) {
      'cpu' => _Fuente('cpu:', TipoIncidente.cpu, Nivel.advertencia, desde, Tx.cpuAlta, conHabitual(pct, Tx.sostenido), 'cpu', prioridad: 1),
      'commit' =>
        _Fuente('memoria:', TipoIncidente.memoria, Nivel.advertencia, desde, Tx.memoriaAlta, conHabitual(pct, Tx.enUso), 'commit', prioridad: 1),
      'memStall' => _Fuente('memoria:', TipoIncidente.memoria, Nivel.advertencia, desde, Tx.memoriaAlta, Tx.enUso(pct(m.ramPct)), 'commit'),
      'potencia' => _Fuente('potencia:', TipoIncidente.cpu, Nivel.advertencia, desde, Tx.potenciaAlta, conHabitual(vatios, (v) => v), 'potencia',
          prioridad: 1),
      _ => _Fuente('temperatura:', TipoIncidente.temperatura, Nivel.advertencia, desde, Tx.temperaturaAlta, conHabitual(grados, (v) => v), 'temp',
          prioridad: 1),
    };
  }

  /// Apps cuya memoria privada está sobre su línea base (z > U.zEntrar). Provisorio hasta la atribución (tarea 14).
  Set<String> _apps(Muestra m, Senales s) {
    final out = <String>{};
    for (final a in m.apps) {
      final serie = 'app:${a.clave}:priv';
      if ((_lb.minutos(serie) ?? 0) < U.calentamientoBase.inMinutes) continue;
      final x = LineasBase.valor(serie, m, s);
      if (x != null && _lb.z(serie, x) > U.zEntrar) out.add(a.nombre);
    }
    return out;
  }

  /// Un incidente por id: nivel máximo, desde más temprano; título y dato de la fuente de más nivel y prioridad.
  List<Incidente> _juntar(List<_Fuente> fuentes) {
    final porId = <String, List<_Fuente>>{};
    for (final f in fuentes) {
      porId.putIfAbsent(f.id, () => []).add(f);
    }
    return [
      for (final l in porId.values)
        () {
          final p = l.reduce((a, b) => b.nivel.index > a.nivel.index || (b.nivel == a.nivel && b.prioridad > a.prioridad) ? b : a);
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
          );
        }(),
    ];
  }

  /// Mezcla con el piso: por id gana el del motor con el nivel máximo (título y dato del de más nivel); los del piso
  /// salen siempre. Los del motor solos pasan por agrupación, enfriamiento y tope por hora.
  List<Incidente> _mezclar(List<Incidente> dePiso, List<Incidente> crudos, DateTime t) {
    _avisosHora.removeWhere((x) => t.difference(x) >= const Duration(hours: 1));
    final olvido = U.enfriamiento > U.agrupar ? U.enfriamiento : U.agrupar;
    _cierres.removeWhere((_, c) => t.difference(c.$2) >= olvido);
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
    return out;
  }

  Incidente _fusion(Incidente mo, Incidente p) {
    final gana = p.nivel.index > mo.nivel.index ? p : mo;
    final serie = mo.serie.isEmpty ? p.serie : mo.serie;
    return _copia(mo,
        nivel: gana.nivel,
        titulo: gana.titulo,
        dato: gana.dato,
        unidad: mo.unidad ?? p.unidad,
        serie: serie,
        limite: mo.serie.isEmpty ? p.limite : mo.limite);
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

  /// Lee las líneas base guardadas (fuera del isolate de la interfaz). Sin archivo o con uno roto, aprende de cero.
  Future<void> cargar() async {
    final d = datos;
    if (d == null) return;
    final bytes = await _leerAparte('${d.path}${Platform.pathSeparator}$archivoLineasBase');
    if (bytes == null) return;
    _lb.cargar(bytes);
    for (final det in _detectores) {
      det.restaurada = _lb.congelada(det.serie);
    }
  }

  /// Serializa en este isolate y escribe en otro (archivo temporal + renombrar). Cada hora y al salir.
  Future<void> guardar() async {
    final d = datos;
    if (d == null) return;
    try {
      await _escribirAparte(d.path, _lb.guardar());
    } on FileSystemException catch (e) {
      dev.log('No se pudieron guardar las líneas base: $e', name: 'motor');
    }
  }
}

// Funciones de nivel superior: el cierre que viaja al isolate captura sólo sus argumentos.
Future<Uint8List?> _leerAparte(String ruta) => Isolate.run(() => _leer(ruta));

Uint8List? _leer(String ruta) {
  try {
    final f = File(ruta);
    return f.existsSync() ? f.readAsBytesSync() : null;
  } on FileSystemException {
    return null;
  }
}

Future<void> _escribirAparte(String dir, Uint8List b) => Isolate.run(() => _escribir(dir, b));

void _escribir(String dir, Uint8List b) {
  Directory(dir).createSync(recursive: true);
  final sep = Platform.pathSeparator;
  final tmp = File('$dir$sep$archivoLineasBase.tmp');
  tmp.writeAsBytesSync(b, flush: true);
  tmp.renameSync('$dir$sep$archivoLineasBase');
}
