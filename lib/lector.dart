// Lector de datos: corre en su propio isolate y manda una muestra por intervalo.
// La interfaz sólo recibe mapas simples; nunca toca FFI.
// Los sensores son nativos (PDH, DXGI/D3DKMT, IOCTL de batería y discos). HWiNFO es una fuente opcional: si el usuario
// ya lo tiene abierto con memoria compartida, se toman sólo sus grados del procesador. La app nunca lo abre.
// PawnIO es la otra fuente opcional (y la preferida): el helper elevado publica los grados en memoria compartida.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'historial/almacen.dart';
import 'historial/privacidad_datos.dart' show borrarHistorial;
import 'inteligencia/umbrales.dart';
import 'modelo.dart' show App, EventoProc;
import 'nativo.dart';
import 'registro_local.dart';
import 'sensores/apps.dart';
import 'sensores/bateria.dart';
import 'sensores/discos.dart';
import 'sensores/gpu.dart';
import 'sensores/pawnio.dart';
import 'sensores/pdh.dart';
import 'sensores/presion.dart';
import 'textos.dart';

/// Reparte las rutas PDH entre tres consultas con distinta cadencia: la principal (cada tick), la de `GPU Engine`
/// (una instancia por proceso y motor: la más cara de formatear; cada 5 ticks con la ventana oculta) y la de
/// `\System\Processor Queue Length` (el objeto System cuesta unos 4 ms por recolección; cada 5 ticks).
class _PdhUnida implements FuentePdh {
  _PdhUnida(this.principal, this.motores, this.lenta);
  final FuentePdh principal, motores, lenta;

  FuentePdh _de(String ruta) => ruta == RutasGpu.motores ? motores : (ruta == RutasPdh.cola ? lenta : principal);

  @override
  void recolectar() => principal.recolectar();

  @override
  double? valor(String ruta) => _de(ruta).valor(ruta);

  @override
  Map<String, double> instancias(String rutaComodin) => _de(rutaComodin).instancias(rutaComodin);

  @override
  void cerrar() {
    principal.cerrar();
    motores.cerrar();
    lenta.cerrar();
  }
}

class Lector {
  Tiempos? _sis;
  List<Tiempos> _nuc = const [];
  Map<int, int> _procPrev = {};
  DateTime _tPrev = DateTime.now();

  final FuentePdh _pdh;

  /// Consultas aparte de `GPU Engine` y de la cola del procesador; null si la fuente PDH vino de afuera (pruebas).
  final FuentePdh? _motores, _lenta;
  final LectorGpu _gpu;
  final LectorDiscos _discos;
  final Agrupador _agrupador;
  final LectorBateria _bateria;
  final LectorPawnio _pawnio;

  /// Núcleos físicos (para nombrar y emparejar los grados por núcleo de PawnIO); se piden una vez, la primera vez que
  /// el helper publica.
  List<NucleoFisico>? _topologia;
  final List<NucleoFisico> Function() _leerTopologia;
  DateTime _ultimaTopologia = DateTime(2000);
  /// Cada cuánto se reintenta una topología vacía (las pruebas lo acortan).
  Duration reintentoTopologia = const Duration(seconds: 60);

  /// `GPU Engine` se lee cada 2 ticks con la ventana visible y cada 5 con la ventana oculta.
  bool oculta = false;
  int _tick = 0;
  final _maxDiscoT = <int, double>{};

  /// La batería se consulta cada 5 ticks (10 s): su IOCTL de estado cuesta varios ms (el firmware evalúa el método ACPI)
  /// y la carga, la tasa y la capacidad cambian lento. Enchufada y porcentaje salen de `energia()` en cada tick.
  BateriaLeida? _bat;

  /// Una falta momentánea de potencia (Energy Meter sin instancia en un tick) no se muestra como «no informa»: se
  /// sostiene el último valor hasta [_potenciaSostenida] ticks.
  static const _potenciaSostenida = 2;
  double? _potencia;
  final _evaluadorPresion = EvaluadorPresion();
  int _sinPotencia = 0;

  /// Un sensor que lanza no corta la lectura: se usa un valor de reemplazo y se anota una vez por fuente.
  final void Function(String fuente, Object error) _anotar;
  final _fuentesFallidas = <String>{};

  // HWiNFO (opcional): sólo grados del procesador y por núcleo.
  final hw = HwInfo();
  int _indN = -1;
  DateTime _ultimoIntentoHw = DateTime(2000);
  int? _offCpuTemp;
  List<(String, int)> _offNucleos = const [];

  Lector._(this._pdh, this._motores, this._lenta, LectorGpu? gpu, LectorDiscos? discos, Agrupador? agrupador, LectorBateria? bateria,
      void Function(String, Object)? anotar, LectorPawnio? pawnio, this._topologia, this._leerTopologia)
      : _anotar = anotar ?? _anotarLog,
        _pawnio = pawnio ?? LectorPawnio(),
        _gpu = gpu ?? LectorGpu(_pdh),
        _discos = discos ?? LectorDiscos(),
        _agrupador = agrupador ?? Agrupador(nucleos: Platform.numberOfProcessors),
        _bateria = bateria ?? LectorBateria();

  factory Lector(
      {FuentePdh? pdh,
      LectorGpu? gpu,
      LectorDiscos? discos,
      Agrupador? agrupador,
      LectorBateria? bateria,
      void Function(String fuente, Object error)? anotar,
      LectorPawnio? pawnio,
      List<NucleoFisico>? topologia,
      List<NucleoFisico> Function()? leerTopologia}) {
    if (pdh != null) return Lector._(pdh, null, null, gpu, discos, agrupador, bateria, anotar, pawnio, topologia, leerTopologia ?? topologiaNucleos);
    final motores = Pdh(const [RutasGpu.motores]), lenta = Pdh(const [RutasPdh.cola]);
    final principales = [for (final r in [...RutasPdh.todas, RutasGpu.dedicada, RutasGpu.compartida]) if (r != RutasPdh.cola) r];
    return Lector._(_PdhUnida(Pdh(principales), motores, lenta), motores, lenta, gpu, discos, agrupador, bateria, anotar, pawnio, topologia, leerTopologia ?? topologiaNucleos);
  }

  static void _anotarLog(String fuente, Object error) => anotar('falló la fuente $fuente: ${describir(error)}', name: 'lector');

  /// Corre una fuente; si lanza, devuelve [reemplazo] y lo anota la primera vez.
  T _seguro<T>(String fuente, T Function() f, T reemplazo) {
    try {
      return f();
    } catch (e) {
      if (_fuentesFallidas.add(fuente)) _anotar(fuente, e);
      return reemplazo;
    }
  }

  static final _rxCpuTemp = RegExp(r'^(CPU Entera|CPU Package)$');
  static final _rxNucleo = RegExp(r'^((?:[PE]-core|Core) \d+)$');

  void _indexar() {
    _indN = hw.nR;
    _offCpuTemp = null;
    final nucleos = <(String, int)>[];
    for (final l in hw.indice()) {
      // Grados del sensor DTS del procesador (paquete y por núcleo).
      if (!l.sensor.endsWith('DTS')) continue;
      if (_rxNucleo.hasMatch(l.etiqueta)) nucleos.add((l.etiqueta, l.offValor));
      if (_offCpuTemp == null && _rxCpuTemp.hasMatch(l.etiqueta)) _offCpuTemp = l.offValor;
    }
    _offNucleos = nucleos;
  }

  /// Grados de HWiNFO si ya está abierto con memoria compartida: nunca se lo abre ni se lo lanza.
  Map<String, Object?> _hw() {
    if (!hw.abierto) {
      if (DateTime.now().difference(_ultimoIntentoHw).inSeconds < 5) return const {'ok': false};
      _ultimoIntentoHw = DateTime.now();
      if (!hw.abrir()) return const {'ok': false};
    }
    if (hw.congelado) {
      hw.cerrar();
      _indN = -1;
      return const {'ok': false};
    }
    if (hw.nR != _indN) _indexar();
    final o = _offCpuTemp;
    final cpuTemp = o == null ? null : hw.valor(o);
    final nucleos = [for (final (n, off) in _offNucleos) [n, hw.valor(off)]];
    return {'ok': cpuTemp != null || nucleos.isNotEmpty, 'fuente': 'hwinfo', 'cpuTemp': cpuTemp, 'nucleos': nucleos};
  }

  static double _pct(Tiempos a, Tiempos b) {
    final tot = b.total - a.total;
    return tot <= 0 ? 0 : (100 * (1 - (b.idle - a.idle) / tot)).clamp(0, 100).toDouble();
  }

  Map<String, Object?> leer() {
    final ahora = DateTime.now();
    final intervalo = ahora.difference(_tPrev);
    final dt = intervalo.inMicroseconds * 10; // en unidades de 100 ns
    _tPrev = ahora;

    var cpu = 0.0;
    final s = _seguro<Tiempos?>('cpu', tiemposSistema, null);
    if (s != null) {
      if (_sis != null) cpu = _pct(_sis!, s);
      _sis = s;
    }

    final nuc = _seguro<List<Tiempos>>('nucleos', tiemposNucleos, const []);
    final usoLogicos = [for (var i = 0; i < nuc.length; i++) i < _nuc.length ? _pct(_nuc[i], nuc[i]) : 0.0];
    _nuc = nuc;

    final m = _seguro<Memoria?>('memoria', memoria, null);
    final procs = _seguro<List<Proc>>('procesos', procesos, const []);
    final nLog = nuc.isEmpty ? Platform.numberOfProcessors : nuc.length;
    final topCpu = <List<Object>>[];
    final porNombre = <String, List<int>>{};
    final nuevo = <int, int>{};
    var wsl = 0, comprimida = 0;
    final pidAdelante = _seguro<int?>('primerPlano', pidPrimerPlano, null);
    String? appAdelante;
    for (final p in procs) {
      nuevo[p.pid] = p.cpu100ns;
      final prev = _procPrev[p.pid];
      if (p.pid != 0 && prev != null && dt > 0 && p.cpu100ns > prev) {
        topCpu.add([p.nombre, p.pid, (p.cpu100ns - prev) / dt / nLog * 100]);
      }
      if (p.pid == 0) continue;
      if (p.pid == pidAdelante) appAdelante = p.nombre;
      final g = porNombre.putIfAbsent(p.nombre, () => [0, 0]);
      g[0]++;
      g[1] += p.workingSet;
      if (p.nombre.startsWith('vmmem')) wsl += p.workingSet;
      if (p.nombre == 'Memory Compression') comprimida += p.workingSet;
    }
    if (procs.isNotEmpty) _procPrev = nuevo; // una lectura fallida no borra la referencia de CPU por proceso
    topCpu.sort((a, b) => (b[2] as double).compareTo(a[2] as double));
    final topMem = porNombre.entries.toList()..sort((a, b) => b.value[1].compareTo(a.value[1]));
    final (apps, eventos) =
        _seguro('apps', () => _agrupador.agrupar(procs, intervalo, pidPrimerPlano: pidAdelante), (const <App>[], const <EventoProc>[]));
    // Si la lectura de procesos falló, no hay datos de fin: nada termina por eso.
    final appsFin = procs.isEmpty ? const <String>[] : _agrupador.terminadas;

    // Sensores nativos. Las consultas lentas se reparten en ticks distintos: batería en 1 y cola en 3 (de cada 5);
    // GPU Engine en los pares con la ventana visible y en 0 con la ventana oculta.
    _tick++;
    final completo = oculta ? _tick % 5 == 0 : _tick.isEven || _tick == 1;
    final pdh = _seguro('pdh', () {
      _pdh.recolectar();
      if (completo) _motores?.recolectar();
      if (_tick % 5 == 3 || _tick == 1) _lenta?.recolectar();
      return leerPdh(_pdh);
    }, const LecturaPdh());
    final gpus = _seguro('gpu', () => _gpu.leer(completo: completo), const <GpuLeida>[]);
    if (_tick % 5 == 1) _bat = _seguro('bateria', _bateria.leer, null);
    final bat = _bat;
    // Letras fijas una sola vez por tick: las usan el lector de discos y el armado de las unidades.
    final unidades = _seguro('unidadesFijas', unidadesFijas, const <String>[]);
    final fisicos = _seguro('discos', () => _discos.leer(ahora, unidades: unidades), const <DiscoFisico>[]);
    final discos = _seguro('unidades', () => _armarDiscos(fisicos, unidades), const <Map<String, Object?>>[]);
    final e = _seguro<Energia?>('energia', energia, null);
    final tasa = bat?.tasaW;
    final potencia = _sostenerPotencia(pdh.potenciaCpuW);
    // Grados del procesador: PawnIO si el helper publica; si no, HWiNFO (si está abierto).
    final pawnio = _seguro<LecturaPawnio?>('pawnio', _pawnio.leer, null);
    final hw = combinarTemperaturas(pawnio, _seguro('hwinfo', _hw, const <String, Object?>{'ok': false}),
        pawnio == null ? const [] : _nucleosFisicos());
    // TjMax real del helper (si publica); sin él, el supuesto. El mismo límite usa la proyección del freno.
    final tjMax = pawnio?.util == true ? pawnio!.tjMaxC : null;
    final presion = _evaluadorPresion.agregar(
        cpu: cpu,
        limiteRend: pdh.limiteRendPct,
        flags: pdh.limiteFlags,
        cpuTemp: hw['ok'] == true ? (hw['cpuTemp'] as num?)?.toDouble() : null,
        tjMax: tjMax,
        zonaC: pdh.zonaTermicaC);

    return {
      't': ahora.millisecondsSinceEpoch,
      'remoto': _seguro('remoto', sesionRemota, false),
      'cpu': cpu,
      'logicos': usoLogicos,
      'nucleosLogicos': nLog,
      'ram': m == null ? [0, 0] : [m.total - m.libre, m.total],
      'com': m == null ? [0, 0] : [m.comTotal - m.comLibre, m.comTotal],
      'wsl': wsl,
      'topCpu': topCpu.take(5).toList(),
      'topMem': [for (final x in topMem.take(5)) [x.key, x.value[0], x.value[1]]],
      'energia': e == null ? [true, 255, -1] : [e.enchufada, e.porcentaje, e.segundosRestantes],
      'discos': discos,
      'hw': hw,
      'pawnio': pawnio?.aMapa(),
      'sen': {
        'presion': presion.name,
        'potencia': potencia,
        'limiteRend': pdh.limiteRendPct,
        'limiteFlags': pdh.limiteFlags,
        'mhzEfectivo': pdh.mhzEfectivo,
        'hardRate': pdh.paginasLeidasSeg,
        'softRate': pdh.fallosTransicionSeg,
        'cola': pdh.cola,
        'zonaTermica': pdh.zonaTermicaC,
        'tjMax': tjMax,
        'bat': bat == null
            ? null
            : {
                'desgaste': bat.desgastePct?.clamp(0, 100).toDouble(),
                'wh': bat.restanteWh,
                'tasaCarga': tasa == null ? null : (tasa > 0 ? tasa : 0.0),
                'tasaDescarga': tasa == null ? null : (tasa < 0 ? -tasa : 0.0),
                'ciclos': bat.ciclos,
                'disenoWh': bat.disenoWh,
              },
      },
      'memx': {'comprimida': comprimida},
      'gpus': [
        for (final g in gpus)
          {
            'nombre': g.nombre,
            'integrada': g.integrada,
            'carga': g.cargaPct,
            'memUsadaMB': g.memUsadaMB,
            'memTotalMB': g.memTotalMB,
            'relojMHz': g.mhz,
            'temp': g.tempC,
            'ventiladorRpm': g.ventiladorRpm,
          },
      ],
      'apps': [for (final a in apps) a.toList()],
      'eventos': [for (final ev in eventos) ev.toList()],
      // Claves de las apps cuyo último proceso terminó en este tick (para el historial persistente).
      'appsFin': appsFin,
      'ctx': {
        'activo': _seguro('entrada', () => segundosSinEntrada() < 300, true),
        'pantallaCompleta': _seguro('pantallaCompleta', pantallaCompletaActiva, false),
        'app': appAdelante,
        // Sólo para actuar en vivo: `Almacen` no la guarda.
        'clave': _agrupador.claveAdelante,
      },
    };
  }

  double? _sostenerPotencia(double? w) {
    if (w != null) {
      _potencia = w;
      _sinPotencia = 0;
      return w;
    }
    if (_potencia != null && ++_sinPotencia <= _potenciaSostenida) return _potencia;
    _potencia = null;
    return null;
  }

  /// Une las unidades de Windows (espacio libre) con los discos físicos (salud y rendimiento).
  /// Una unidad que no se pudo asociar a ningún disco físico aparece sola, sin salud.
  List<Map<String, Object?>> _armarDiscos(List<DiscoFisico> fisicos, List<String> unidades) {
    final espacios = {for (final l in unidades) l: espacio('$l:\\')};
    final usadas = <String>{};
    final out = <Map<String, Object?>>[];
    final modelos = <String, int>{};
    for (final f in fisicos) {
      modelos[f.modelo] = (modelos[f.modelo] ?? 0) + 1;
    }
    for (final f in fisicos) {
      final letras = [for (final l in f.letras) if (espacios.containsKey(l)) l];
      usadas.addAll(letras);
      var libre = 0, total = 0;
      for (final l in letras) {
        libre += espacios[l]!.$1;
        total += espacios[l]!.$2;
      }
      final s = f.salud;
      final t = f.tempC ?? s?.tempC;
      if (t != null && t > (_maxDiscoT[f.numero] ?? 0)) _maxDiscoT[f.numero] = t;
      // El nombre identifica al disco en la interfaz: dos discos del mismo modelo llevan su número.
      final modelo = f.modelo.isEmpty ? Tx.discoN(f.numero) : f.modelo;
      out.add({
        'nombre': (modelos[f.modelo] ?? 0) > 1 ? '$modelo #${f.numero}' : modelo,
        'numero': f.numero,
        'letras': letras,
        'libre': libre,
        'total': total,
        'bus': f.bus,
        'temp': t,
        'tempMax': _maxDiscoT[f.numero],
        'vida': s == null ? null : (100 - s.usadoPct).clamp(0, 100).toDouble(),
        'reserva': s?.reservaPct.toDouble(),
        'escritoGB': s?.escritoGB,
        'leidoGB': s?.leidoGB,
        'fallo': s?.fallo ?? false,
        'adv': s?.adv ?? false,
        'actividad': f.rend?.activoPct,
        'latenciaMs': f.rend?.latenciaMs,
        'cola': f.rend?.cola,
      });
    }
    _maxDiscoT.removeWhere((n, _) => !fisicos.any((f) => f.numero == n));
    for (final MapEntry(key: l, value: (libre, total)) in espacios.entries) {
      if (usadas.contains(l) || total == 0) continue;
      out.add({'nombre': Tx.unidadSuelta(l), 'letras': [l], 'libre': libre, 'total': total});
    }
    // Primero el disco del sistema, después por letra; los discos sin letra (sin particiones visibles) al final.
    int orden(Map<String, Object?> d) {
      final ls = (d['letras'] as List).cast<String>();
      if (ls.contains('C')) return -1;
      return ls.isEmpty ? 99 : ls.first.codeUnitAt(0);
    }

    out.sort((a, b) => orden(a).compareTo(orden(b)));
    return out;
  }

  void cerrar() {
    _gpu.cerrar();
    _pdh.cerrar();
    hw.cerrar();
    _pawnio.cerrar();
  }

  /// Una topología vacía (falló o aún no está) no se guarda: se vuelve a pedir como mucho cada [reintentoTopologia].
  List<NucleoFisico> _nucleosFisicos() {
    final t = _topologia;
    if (t != null && t.isNotEmpty) return t;
    final ahora = DateTime.now();
    if (t != null && ahora.difference(_ultimaTopologia) < reintentoTopologia) return t;
    _ultimaTopologia = ahora;
    return _topologia = _seguro<List<NucleoFisico>>('topologia', _leerTopologia, const <NucleoFisico>[]);
  }

  /// Tras instalar o quitar el helper: deja de leer la sección vieja y la vuelve a buscar en la próxima lectura.
  void reintentarPawnio() => _pawnio.reintentarYa();
}

/// Lee cada 2 s, con la ventana visible u oculta (spec §9). Mensajes de la interfaz al lector: `'visible'` y `'oculta'`
/// (GPU Engine cada 2 ticks visible y cada 5 oculta); `'pawnio:instalar'` y `'pawnio:quitar'` (corre el helper con UAC y
/// responde por el stream de datos `{'evento': 'pawnio', 'accion': …, 'codigo': n}`); `'pawnio:revisar'` (y el
/// arranque) responde `{'evento': 'pawnioDisponible', …}` ([ServicioPawnio]); `'borrarHistorial'` (cierra el escritor, borra el historial y responde `{'evento': 'historialBorrado', 'ok': bool}`); `'salir'` (vuelca y cierra el historial y
/// contesta [historialCerrado] por el tercer stream); otro String con ':' = URI a abrir. Con [datos], cada muestra se
/// guarda en el historial persistente de esa carpeta.
///
/// Si el isolate del lector termina (un error fatal que se escapó), se vuelve a lanzar a los [relanzarTras]: el
/// [SendPort] devuelto sigue sirviendo (reenvía al lector vigente; lo que llega mientras no hay uno se guarda).
/// [principal] sólo se reemplaza en pruebas (función de nivel superior).
Future<(Stream<Map<String, Object?>>, SendPort, Stream<String>)> iniciarLector(
    {Directory? datos, void Function((SendPort, String?))? principal, Duration relanzarTras = const Duration(seconds: 2)}) async {
  final entrada = ReceivePort();
  // Un error que escape del isolate (no debería: cada fuente y cada tick lo atrapan) se anota en vez de perderse.
  final errores = ReceivePort()
    ..listen((e) {
      // Isolate.onError manda [error, pila], los dos como texto.
      final (error, pila) = e is List && e.length == 2 ? (e[0], e[1]) : (e, null);
      anotar('error en el isolate del lector: ${'$error'.split('\n').first}', name: 'lector', stackTrace: pila == null ? null : StackTrace.fromString('$pila'));
    });
  final fin = ReceivePort();
  final entrar = principal ?? _principal;
  Future<void> lanzar() => Isolate.spawn(entrar, (entrada.sendPort, datos?.path),
      debugName: 'lector', onError: errores.sendPort, onExit: fin.sendPort, errorsAreFatal: false);
  final c = StreamController<Map<String, Object?>>();
  final avisos = StreamController<String>.broadcast();
  final primero = Completer<void>();
  // Control estable para la interfaz: reenvía al lector vigente.
  final control = ReceivePort();
  SendPort? destino;
  final enEspera = <Object?>[];
  control.listen((m) {
    final d = destino;
    d == null ? enEspera.add(m) : d.send(m);
  });
  // Si muere apenas arranca, la espera se duplica hasta un minuto; tras un rato andando bien vuelve a [relanzarTras].
  var espera = relanzarTras;
  var lanzado = DateTime.now();
  fin.listen((_) {
    destino = null;
    if (DateTime.now().difference(lanzado) > const Duration(minutes: 5)) espera = relanzarTras;
    final esta = espera;
    espera = espera * 2 > const Duration(minutes: 1) ? const Duration(minutes: 1) : espera * 2;
    anotar('el isolate del lector terminó: se vuelve a lanzar', name: 'lector');
    Timer(esta, () {
      lanzado = DateTime.now();
      lanzar().catchError((Object e) => anotar('no se pudo relanzar el lector: ${describir(e)}', name: 'lector'));
    });
  });
  entrada.listen((m) {
    if (m is SendPort) {
      destino = m;
      for (final x in enEspera) {
        m.send(x);
      }
      enEspera.clear();
      if (!primero.isCompleted) primero.complete();
    } else if (m is Map<String, Object?>) {
      c.add(m);
    } else if (m is String) {
      avisos.add(m);
    }
  });
  await lanzar();
  await primero.future;
  return (c.stream, control.sendPort, avisos.stream);
}

/// Aviso del lector: el historial quedó volcado y cerrado.
const historialCerrado = 'historialCerrado';

/// Le pide al lector que vuelque el historial ([control] ← `'salir'`) y espera su aviso por [avisos] hasta [espera].
/// Devuelve false si no contestó a tiempo (se sale igual).
Future<bool> volcarHistorial(SendPort control, Stream<String> avisos, {Duration espera = const Duration(milliseconds: 600)}) async {
  final listo = avisos.firstWhere((m) => m == historialCerrado);
  control.send('salir');
  try {
    await listo.timeout(espera);
    return true;
  } on TimeoutException {
    return false;
  } on StateError {
    return false; // el stream se cerró sin aviso
  }
}

/// Guarda las muestras en el historial persistente sin poner en riesgo la lectura: cada operación que lanza se anota una
/// vez y se sigue; el lector nunca espera más que la escritura de un bloque (una vez por minuto, sin fsync).
class Guardador {
  Guardador(this._crear, {void Function(String op, Object error)? anotar, this.carpeta}) : _anotar = anotar ?? _anotarLog;

  final Almacen Function() _crear;

  /// Carpeta del historial, para [borrar].
  final Directory? carpeta;
  bool _pausado = false, _salio = false;
  final void Function(String op, Object error) _anotar;
  final _fallidas = <String>{};
  Almacen? _almacen;
  bool _sinAlmacen = false;
  int _ticks = 0;

  static void _anotarLog(String op, Object error) => anotar('falló el historial ($op): ${describir(error)}', name: 'lector');

  void _seguro(String op, void Function(Almacen a) f) {
    if (_sinAlmacen) return;
    try {
      _almacen ??= _crear();
    } catch (e) {
      _sinAlmacen = true; // sin carpeta de datos: la app sigue sin historial persistente
      if (_fallidas.add('abrir')) _anotar('abrir', e);
      return;
    }
    try {
      f(_almacen!);
    } catch (e) {
      if (_fallidas.add(op)) _anotar(op, e);
    }
  }

  /// Una muestra por tick; cada [U.bloqueTicks] se vuelca.
  void agregar(Map<String, Object?> muestra) {
    if (_pausado) return; // se está borrando: no se escribe nada (ni se reabre un archivo que se va a borrar)
    _seguro('agregar', (a) => a.agregar(muestra));
    if (++_ticks % U.bloqueTicks == 0) _seguro('volcar', (a) => a.volcar());
  }

  /// Borra todo el historial: cierra el escritor (nadie conserva archivos abiertos), pausa las escrituras, borra y deja
  /// que el próximo tick abra uno nuevo. Devuelve false si no pudo borrar todo; nunca lanza.
  Future<bool> borrar() async {
    final dir = carpeta;
    if (dir == null || _pausado || _salio) return false;
    _pausado = true;
    try {
      if (_almacen != null) {
        try {
          _almacen!.cerrar();
        } catch (e) {
          if (_fallidas.add('cerrar')) _anotar('cerrar', e);
        }
      }
      _almacen = null;
      await borrarHistorial(dir);
      return true;
    } catch (e) {
      _anotar('borrar', e);
      return false;
    } finally {
      _almacen = null;
      _sinAlmacen = _salio; // el próximo tick reabre, salvo que la app esté saliendo
      _ticks = 0;
      _pausado = false;
    }
  }

  void cerrar() {
    final a = _almacen;
    _almacen = null;
    _salio = true;
    _sinAlmacen = true; // tras cerrar ya no se escribe (la app está saliendo), aunque haya un borrado en curso
    if (a == null) return;
    try {
      a.cerrar();
    } catch (e) {
      if (_fallidas.add('cerrar')) _anotar('cerrar', e);
    }
  }
}

void _principal((SendPort, String?) args) {
  final (salida, datos) = args;
  if (datos != null) iniciarRegistro(Directory(datos), archivoRegistroLector);
  final comandos = ReceivePort();
  salida.send(comandos.sendPort);
  // El lector vive lo que vive la app: no se cierra. Sus handles (PDH, D3DKMT, vista de HWiNFO) y la memoria nativa los
  // libera Windows al terminar el proceso.
  final lector = Lector();
  final historial = datos == null ? null : Guardador(() => Almacen(Directory(datos)), carpeta: Directory(datos));
  void tick() {
    try {
      final m = lector.leer();
      salida.send(m);
      historial?.agregar(m);
    } catch (e, pila) {
      anotar('falló una lectura: ${describir(e)}', name: 'lector', error: e, stackTrace: pila);
    }
  }

  try {
    lector.leer(); // primera lectura: inicializa los acumulados y las consultas PDH de tasa
  } catch (e) {
    anotar('falló la primera lectura: ${describir(e)}', name: 'lector');
  }
  Timer(const Duration(milliseconds: 400), tick);
  Timer.periodic(const Duration(seconds: 2), (_) => tick());
  // PawnIO: registro, módulos y SHA-256 se miran acá, nunca en el isolate de la interfaz.
  final pawnio = ServicioPawnio(enviar: salida.send, alTerminar: lector.reintentarPawnio)..anunciar();
  comandos.listen((m) {
    if (pawnio.atender(m)) {
      return; // `pawnio:*` (una acción desconocida tampoco es una URI)
    } else if (m == 'visible') {
      lector.oculta = false;
    } else if (m == 'oculta') {
      lector.oculta = true;
    } else if (m == 'salir') {
      historial?.cerrar();
      salida.send(historialCerrado); // aunque no haya historial: quien espera no tiene que agotar el tiempo
    } else if (m == 'borrarHistorial') {
      // El borrado es asíncrono: los ticks siguen y se descartan hasta que termina.
      (historial?.borrar() ?? Future.value(true)).then((ok) => salida.send({'evento': 'historialBorrado', 'ok': ok}));
    } else if (m is String && m.contains(':')) {
      // ShellExecute puede tardar segundos: fuera del isolate del lector, que no pierde ticks.
      abrirUriAparte(m).catchError((Object e) {
        anotar('no se pudo abrir $m: ${describir(e)}', name: 'lector');
        return false;
      });
    }
  });
}

bool _abrirConShell(String uri) => abrir(uri, mostrar: 1);

/// Abre [uri] con ShellExecute en un isolate aparte, porque puede tardar segundos.
///
/// Es de nivel superior a propósito: un cierre creado dentro del lector arrastra su
/// contexto (el historial abierto, con un `RandomAccessFile`) y `Isolate.run` no lo
/// puede mandar. Acá el cierre sólo captura [uri] y [con], que debe ser de nivel superior.
Future<bool> abrirUriAparte(String uri, {bool Function(String) con = _abrirConShell}) =>
    Isolate.run(() => con(uri));
