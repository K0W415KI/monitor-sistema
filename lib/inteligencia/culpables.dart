// Culpables y explicación (tarea 1.14; 09-ranking-atribucion §1, §3 y §6; 08-paginacion «Culpable y víctima»).
//
// Por tick: puntaje por cuota de cada recurso (CPU y memoria) suavizado con EWMA, top-k con histéresis, víctimas,
// cruces de la base + 2σ (adelanto) y apps en aumento. Al pedir la atribución de un incidente: la app con más cuota,
// su contrafactual, el adelanto y la confianza; con evidencia débil, «carga repartida» sin nombrar a nadie.
//
// El motor le pasa las apps tal como las guarda el historial crudo (`AppsComoGuardadas`): CPU, privados, fallos duros
// y E/S cuantizados, working set de la última instantánea, nombre de la clave, padre del diccionario y primer plano
// del tick. Así reprocesar lo grabado da la misma atribución. Los procesos sólo se muestran.
import 'dart:math' as math;

import '../formato_base.dart';
import '../incidentes_base.dart';
import '../modelo.dart';
import '../textos.dart';
import 'cargas_conocidas.dart';
import 'lineas_base.dart';
import 'senales.dart';
import 'umbrales.dart';

const _mb = 1 << 20;
const _tickMs = 2000;

/// Recursos con puntaje propio: CPU (también temperatura y potencia) y memoria.
const _cpu = 0, _mem = 1;

int? _recurso(TipoIncidente t) => switch (t) {
      TipoIncidente.cpu || TipoIncidente.temperatura => _cpu,
      TipoIncidente.memoria || TipoIncidente.fuga => _mem,
      TipoIncidente.espacio || TipoIncidente.saludDisco => null,
    };

/// Resultado de atribuir un incidente: la causa (o «carga repartida», o una carga esperada) y los involucrados.
class Atribucion {
  /// Nombre visible de la causa; null si no se nombra a nadie (repartida, esperada, primer plano o sin datos).
  final String? app;
  final int procesos;

  /// Cuota de la app candidata en el recurso (0–1) y su aumento (puntos de CPU o bytes de privados).
  final double cuota, aumento;

  /// Cómo estaría el recurso sin la app: % de CPU, de RAM en uso o de memoria comprometida.
  final double? contrafactual;

  /// Cuánto antes que el sistema pasó la app su base + 2σ (2–6 ticks); null si no hay.
  final Duration? adelanto;
  final Confianza confianza;
  final bool repartida;

  /// Nombre de la carga conocida que encabeza el consumo (se muestra «esperado: …»).
  final String? esperado;

  /// Aclaración para el dato cuando no se culpa a ninguna app por algo del sistema («base del sistema»).
  final String? motivo;
  final List<Involucrado> involucrados;

  /// Consumo actual de la candidata (% de CPU o bytes de privados), su parte del aumento (memoria) o de la CPU en este
  /// tick, y la ventana sobre la que se midió el aumento.
  final double consumo, parte;
  final Duration ventana;

  /// Programa sobre el que se puede actuar (no siempre el que se muestra); null si no hay ninguno seguro. En las fugas lo
  /// pone el motor, que conoce el id.
  final Objetivo? objetivo;

  const Atribucion({
    this.app,
    this.procesos = 0,
    this.cuota = 0,
    this.aumento = 0,
    this.contrafactual,
    this.adelanto,
    this.confianza = Confianza.baja,
    this.repartida = false,
    this.esperado,
    this.motivo,
    this.involucrados = const [],
    this.consumo = 0,
    this.parte = 0,
    this.ventana = Duration.zero,
    this.objetivo,
  });

  /// Sin datos de apps: nada que decir.
  static const vacia = Atribucion();

  /// Causa con la explicación en filas; null si no se nombra a nadie.
  Causa? causa(TipoIncidente t, {bool commit = false}) {
    final a = app;
    if (a == null) return null;
    final memoria = _recurso(t) == _mem;
    final minutos = Tx.enMinutos(math.max(1, (ventana.inSeconds / 60).round()));
    final filas = <(String, String)>[
      if (memoria) ...[
        if (aumento > 0) (Tx.aumento, Tx.aumentoEn(gb(aumento), minutos)),
        (Tx.parteDelAumento, pct(parte * 100)),
        if (contrafactual != null) (commit ? Tx.sinAppCommit(a) : Tx.sinApp(a), Tx.aproximado(pct(contrafactual!))),
      ] else ...[
        (Tx.parteDeLaCpu, pct(parte * 100)),
        if (aumento >= 1) (Tx.aumento, Tx.aumentoEn(pct(aumento), minutos)),
        if (contrafactual != null) (Tx.sinAppCpu(a), Tx.aproximado(pct(contrafactual!))),
      ],
      if (adelanto != null) (Tx.empezo, Tx.antesQueElResto(segundos(adelanto!.inSeconds))),
    ];
    return Causa(a, procesos, memoria ? gb(consumo) : pct(consumo), filas);
  }
}

/// Estado por app (por clave) entre ticks.
class _Estado {
  final String clave;
  final int privInicial;
  App _app;
  int priv;
  double cpu = 0, cpuSuave = 0;
  final puntaje = [0.0, 0.0];
  final entrar = [0, 0], salir = [0, 0];

  /// z sobre su propia base (0 sin base madura) y primer tick de la excursión sobre base + 2σ, por recurso.
  final z = [0.0, 0.0];
  final cruce = <DateTime?>[null, null];
  final adelanto = <Duration?>[null, null];

  /// R_i = S / L_i en la ventana (> 1: espera páginas más de lo que computa).
  double r = 0;

  /// Lo que depende sólo del nombre y del padre: se calcula al cambiar, no en cada tick.
  final bool nunca;
  final String visible;
  String? carga;

  /// Nombres de sus series en LineasBase (se arman una sola vez).
  final String serieCpu, seriePriv;
  _Estado(this.clave, App a)
      : _app = a,
        priv = a.privBytes,
        privInicial = a.privBytes,
        nunca = nuncaCulpable(a),
        visible = nombreVisible(a.nombre),
        carga = cargaConocida(a),
        serieCpu = 'app:$clave:cpu',
        seriePriv = 'app:$clave:priv';

  App get app => _app;
  set app(App a) {
    if (a.padre != _app.padre) carga = cargaConocida(a);
    _app = a;
  }
}

/// Instantánea por minuto: privados y CPU suavizada de cada app.
class _Foto {
  final DateTime t;
  final Map<String, (int, double)> v;
  const _Foto(this.t, this.v);
}

/// Una app candidata con sus números para un incidente.
class _Cand {
  final _Estado e;
  final double cuota, aumento, parte;
  final bool victima;
  const _Cand(this.e, this.cuota, this.aumento, this.parte, this.victima);
}

class DetectorCulpables {
  final _apps = <String, _Estado>{};
  final _fotos = <_Foto>[];
  final _miembros = [<String>[], <String>[]];
  final _cruceSistema = <DateTime?>[null, null];
  final _causaPrevia = <String?>[null, null];

  /// Ventana de R_i: por tick, (CPU en s, fallos duros) de cada app; y las sumas.
  final _ventanaR = <Map<String, (double, double)>>[];
  final _sumaCpuSeg = <String, double>{}, _sumaDuros = <String, double>{};
  Muestra? _m;
  DateTime? _anterior;

  /// z de la CPU total sobre su base antes de esta muestra (0 sin base madura) y si la base está madura.
  double _zCpu = 0;
  bool _cpuMadura = false;
  Set<String> _enAumento = const {};

  /// Claves de las apps con z ≥ U.zAumento en CPU o privados sobre su propia base (base madura).
  Set<String> get enAumento => _enAumento;

  /// Si el programa sigue abierto, por lo visto hasta el último [agregar]. Sin datos de apps no se sabe: true.
  bool sigueAbierto(String clave) => _apps.isEmpty || _apps.containsKey(clave);

  static double _fin(double x) => x.isFinite && x > 0 ? x : 0;

  void agregar(Muestra m, Senales s, LineasBase b) {
    final t = m.hora;
    final ant = _anterior;
    _anterior = t;
    _m = m;
    final presentes = <String>{};
    for (final a in m.apps) {
      presentes.add(a.clave);
      final e = _apps.putIfAbsent(a.clave, () => _Estado(a.clave, a));
      e.app = a;
      e.priv = a.privBytes;
      e.cpu = _fin(a.cpuPct);
      e.cpuSuave += U.alfaPuntaje * (e.cpu - e.cpuSuave);
    }
    // La vista de apps ya arrastra lo que corresponde: la que no viene, terminó o salió de la instantánea.
    _apps.removeWhere((k, _) => !presentes.contains(k));
    for (final l in _miembros) {
      l.removeWhere((c) => !_apps.containsKey(c));
    }

    if (_fotos.isNotEmpty && t.isBefore(_fotos.last.t)) _fotos.clear();
    if (_fotos.isEmpty || t.difference(_fotos.last.t) >= const Duration(minutes: 1)) {
      _fotos.add(_Foto(t, {for (final e in _apps.values) e.clave: (e.priv, e.cpuSuave)}));
      while (_fotos.length > 1 && t.difference(_fotos.first.t) > U.ventanaAumentoMax) {
        _fotos.removeAt(0);
      }
    }

    _ventana(m, ant);

    // Puntajes crudos y EWMA.
    final denom = _denominadorCpu(m);
    final mem = _candidatosMemoria(t.subtract(U.ventanaAumento));
    for (final e in _apps.values) {
      final rc = denom > 0 && !e.nunca ? e.cpu / denom : 0.0;
      final rm = mem[e.clave]?.cuota ?? 0.0;
      e.puntaje[_cpu] += U.alfaPuntaje * (rc - e.puntaje[_cpu]);
      e.puntaje[_mem] += U.alfaPuntaje * (rm - e.puntaje[_mem]);
    }
    _topK(_cpu);
    _topK(_mem);
    _cruces(m, s, b);
  }

  /// CPU total contra la que se mide la cuota: la suma de las apps (sin las del sistema) o la total de la máquina, la
  /// mayor (una tormenta de interrupciones no cuenta para nadie).
  double _denominadorCpu(Muestra m) {
    var suma = 0.0;
    for (final e in _apps.values) {
      if (!e.nunca) suma += e.cpu;
    }
    return math.max(suma, m.cpu.isFinite ? m.cpu : 0);
  }

  /// R_i = S / L_i, con L_i = Σ CPU_i / Σ fallos duros_i en la ventana de U.ventanaSenales ticks (CPU en s a partir del
  /// % guardado, el intervalo real y los procesadores lógicos).
  void _ventana(Muestra m, DateTime? ant) {
    var dtCrudo = ant == null ? U.intervaloDefecto : m.hora.difference(ant).inMilliseconds / 1000;
    // Tras un hueco o un reloj que volvió atrás, la ventana vuelve a empezar (sus fallos no son de este intervalo).
    if (ant != null && (m.hora.isBefore(ant) || m.hora.difference(ant) > U.huecoDeteccion)) {
      _ventanaR.clear();
      _sumaCpuSeg.clear();
      _sumaDuros.clear();
      dtCrudo = U.intervaloDefecto;
    }
    final tick = <String, (double, double)>{};
    if (dtCrudo > 0) {
      final dt = dtCrudo;
      final n = math.max(1, m.nucleosLogicos);
      for (final e in _apps.values) {
        final duros = e.app.fallosDurosSeg.isFinite ? e.app.fallosDurosSeg * dt : 0.0;
        tick[e.clave] = (e.cpu / 100 * dt * n, duros);
      }
    }
    _ventanaR.add(tick);
    tick.forEach((k, v) {
      _sumaCpuSeg[k] = (_sumaCpuSeg[k] ?? 0) + v.$1;
      _sumaDuros[k] = (_sumaDuros[k] ?? 0) + v.$2;
    });
    if (_ventanaR.length > U.ventanaSenales) {
      _ventanaR.removeAt(0).forEach((k, v) {
        _sumaCpuSeg[k] = _sumaCpuSeg[k]! - v.$1;
        _sumaDuros[k] = _sumaDuros[k]! - v.$2;
      });
    }
    _sumaCpuSeg.removeWhere((k, _) => !_apps.containsKey(k) && !_ventanaR.any((x) => x.containsKey(k)));
    _sumaDuros.removeWhere((k, _) => !_sumaCpuSeg.containsKey(k));
    var s = CalculadorSenales.latenciaS(m);
    if (!s.isFinite || s < 0) s = 0;
    for (final e in _apps.values) {
      final d = _sumaDuros[e.clave] ?? 0, c = _sumaCpuSeg[e.clave] ?? 0;
      e.r = d <= 1e-9 ? 0 : c <= 1e-9 ? (s > 0 ? U.rMax : 0) : (s / (c / d)).clamp(0.0, U.rMax).toDouble();
    }
  }

  /// Top-k con histéresis: entra quien supera al k-ésimo por δ durante 2 ticks (o directo si hay lugar), sale quien
  /// queda fuera del top-k crudo 3 ticks seguidos; el orden sólo cambia si el de abajo supera al de arriba por δ.
  void _topK(int r) {
    final miembros = _miembros[r];
    final orden = [for (final e in _apps.values) if (e.puntaje[r] > 0) e]
      ..sort((a, b) {
        final c = b.puntaje[r].compareTo(a.puntaje[r]);
        return c != 0 ? c : a.clave.compareTo(b.clave);
      });
    final crudo = {for (final e in orden.take(U.topKCulpables)) e.clave};
    for (final c in miembros) {
      final e = _apps[c]!;
      e.salir[r] = crudo.contains(c) ? 0 : e.salir[r] + 1;
      e.entrar[r] = 0;
    }
    miembros.removeWhere((c) => _apps[c]!.salir[r] >= U.ticksSalirTopK);
    final kesimo = miembros.length < U.topKCulpables ? 0.0 : miembros.map((c) => _apps[c]!.puntaje[r]).reduce(math.min);
    final umbral = kesimo + U.deltaTopK;
    for (final e in orden) {
      if (miembros.contains(e.clave)) continue;
      e.entrar[r] = e.puntaje[r] > umbral ? e.entrar[r] + 1 : 0;
    }
    for (final e in orden) {
      if (miembros.contains(e.clave)) continue;
      if (miembros.length < U.topKCulpables) {
        if (crudo.contains(e.clave) || e.entrar[r] >= U.ticksEntrarTopK) miembros.add(e.clave);
      } else if (e.entrar[r] >= U.ticksEntrarTopK) {
        final peor = miembros.reduce((a, b) => _apps[b]!.puntaje[r] < _apps[a]!.puntaje[r] ? b : a);
        if (e.puntaje[r] > _apps[peor]!.puntaje[r] + U.deltaTopK) {
          miembros.remove(peor);
          miembros.add(e.clave);
        }
      }
    }
    for (final c in miembros) {
      _apps[c]!.entrar[r] = 0;
    }
    for (var cambio = true; cambio;) {
      cambio = false;
      for (var i = 0; i + 1 < miembros.length; i++) {
        if (_apps[miembros[i + 1]]!.puntaje[r] > _apps[miembros[i]]!.puntaje[r] + U.deltaTopK) {
          final x = miembros[i];
          miembros[i] = miembros[i + 1];
          miembros[i + 1] = x;
          cambio = true;
        }
      }
    }
  }

  /// z de cada app sobre su base, «en aumento», cruces de base + 2σ y adelanto respecto del sistema.
  void _cruces(Muestra m, Senales s, LineasBase b) {
    final t = m.hora;
    final aumento = <String>{};
    bool madura(String serie) => (b.minutos(serie) ?? 0) >= U.calentamientoBase.inMinutes;
    final conBase = b.apps.toSet();
    for (final e in _apps.values) {
      final base = conBase.contains(e.clave);
      e.z[_cpu] = base && e.cpu > U.appActivaCpu && madura(e.serieCpu) ? b.z(e.serieCpu, e.cpu) : 0;
      e.z[_mem] = base && madura(e.seriePriv) ? b.z(e.seriePriv, e.priv / _mb) : 0;
      for (final r in const [_cpu, _mem]) {
        if (e.z[r] >= U.zAdelanto) {
          e.cruce[r] ??= t;
        } else {
          e.cruce[r] = null;
          e.adelanto[r] = null;
        }
      }
      if (e.z[_cpu] >= U.zAumento || e.z[_mem] >= U.zAumento) aumento.add(e.clave);
    }
    _enAumento = aumento;
    _cpuMadura = madura('cpu');
    _zCpu = _cpuMadura && m.cpu.isFinite ? b.z('cpu', m.cpu) : 0;
    for (final (r, serie) in const [(_cpu, 'cpu'), (_mem, 'commit')]) {
      final x = LineasBase.valor(serie, m, s);
      final arriba = x != null && madura(serie) && b.z(serie, x) >= U.zAdelanto;
      if (!arriba) {
        _cruceSistema[r] = null;
        continue;
      }
      if (_cruceSistema[r] != null) continue;
      _cruceSistema[r] = t;
      for (final e in _apps.values) {
        final c = e.cruce[r];
        if (c == null) continue;
        final ticks = (t.difference(c).inMilliseconds / _tickMs).round();
        e.adelanto[r] = ticks >= U.adelantoMinTicks && ticks <= U.adelantoMaxTicks ? Duration(milliseconds: ticks * _tickMs) : null;
      }
    }
  }

  _Foto? _foto(DateTime cuando) {
    if (_fotos.isEmpty) return null;
    _Foto? r;
    for (final f in _fotos) {
      if (f.t.isAfter(cuando)) break;
      r = f;
    }
    return r ?? _fotos.first;
  }

  /// Cuota de memoria de cada app: parte del aumento de privados desde [ref] × cuota de privados, × 0,5 si es víctima.
  /// Un aumento de hasta el piso de σ de los privados es ruido (cuenta 0) y las apps del sistema no entran en las sumas.
  Map<String, _Cand> _candidatosMemoria(DateTime ref) {
    final f = _foto(ref);
    final piso = U.pisoSigma['priv']! * _mb;
    var suma = 0.0, sumaAumento = 0.0;
    final apps = _apps.values.toList(growable: false);
    final delta = List<double>.filled(apps.length, 0);
    for (var i = 0; i < apps.length; i++) {
      final e = apps[i];
      final d = delta[i] = (e.priv - (f?.v[e.clave]?.$1 ?? e.privInicial)).toDouble();
      if (e.nunca) continue;
      suma += e.priv;
      if (d > piso) sumaAumento += d;
    }
    final out = <String, _Cand>{};
    for (var i = 0; i < apps.length; i++) {
      final e = apps[i], d = delta[i];
      final g = !e.nunca && sumaAumento > 0 && d > piso ? d / sumaAumento : 0.0;
      final p = !e.nunca && suma > 0 ? e.priv / suma : 0.0;
      final victima = e.r > 1 && d <= piso;
      out[e.clave] = _Cand(e, g * p * (victima ? U.penalVictima : 1), d, g, victima);
    }
    return out;
  }

  Map<String, _Cand> _candidatosCpu(DateTime ref, double denom) {
    final f = _foto(ref);
    return {
      for (final e in _apps.values)
        e.clave: _Cand(e, e.nunca ? 0 : e.puntaje[_cpu], e.cpuSuave - (f?.v[e.clave]?.$2 ?? 0), denom > 0 && !e.nunca ? e.cpu / denom : 0, false),
    };
  }

  /// Atribución del incidente [tipo] abierto desde [desde], con lo visto hasta el último [agregar]. [commit]: el
  /// incidente de memoria es por memoria comprometida (el contrafactual se mide contra el límite de commit).
  Atribucion atribuir(TipoIncidente tipo, DateTime desde, {bool commit = false}) {
    final r = _recurso(tipo);
    final m = _m;
    if (r == null || m == null || _apps.isEmpty) return Atribucion.vacia;
    final ref = desde.subtract(U.ventanaAumento);
    final denom = _denominadorCpu(m);
    final cands = r == _mem ? _candidatosMemoria(ref) : _candidatosCpu(ref, denom);
    final fotoRef = _foto(ref);
    final ventana = fotoRef == null ? Duration.zero : m.hora.difference(fotoRef.t);

    // Calor sin CPU fuera de lo normal: es del sistema (base, ambiente, otra pieza), no de una app.
    if (tipo == TipoIncidente.temperatura && !(m.cpu >= U.cpuCalorAtribuible && (!_cpuMadura || _zCpu >= U.zAdelanto))) {
      _causaPrevia[r] = null;
      return Atribucion(repartida: true, motivo: Tx.baseDelSistema, involucrados: _involucrados(r, cands, null, null, evidencia: false));
    }

    // La de más cuota (sin las que nunca son culpables); la anterior se queda salvo que otra la supere por δ.
    _Cand? mejor;
    for (final c in cands.values) {
      if (c.e.nunca) continue;
      if (mejor == null || c.cuota > mejor.cuota || (c.cuota == mejor.cuota && c.e.clave.compareTo(mejor.e.clave) < 0)) mejor = c;
    }
    final previa = cands[_causaPrevia[r]];
    if (mejor != null && previa != null && previa != mejor && !previa.e.nunca && previa.cuota > 0 && mejor.cuota <= previa.cuota + U.deltaTopK) {
      mejor = previa;
    }
    if (mejor == null || mejor.cuota <= 0) {
      _causaPrevia[r] = null;
      return Atribucion(repartida: true, involucrados: _involucrados(r, cands, null, null, evidencia: false));
    }
    var segunda = 0.0;
    for (final c in cands.values) {
      if (c != mejor && c.cuota > segunda) segunda = c.cuota;
    }
    final e = mejor.e;
    final adelanto = e.adelanto[r];
    final confianza = mejor.cuota >= U.cuotaAlta && mejor.cuota >= U.margenAlta * segunda && (adelanto != null || mejor.cuota >= U.cuotaMuyAlta)
        ? Confianza.alta
        : mejor.cuota >= U.cuotaMedia
            ? Confianza.media
            : Confianza.baja;
    final double? contrafactual;
    if (r == _cpu) {
      contrafactual = math.max(0.0, m.cpu - e.cpu);
    } else if (commit) {
      contrafactual = m.comTotal > 0 ? math.max(0.0, (m.comUsada - e.priv) / m.comTotal * 100) : null;
    } else {
      // En RAM sólo pesa lo residente: el mínimo entre privados y working set privado.
      contrafactual = m.ramTotal > 0 ? math.max(0.0, (m.ramUsada - math.min(e.priv, e.app.wsPrivBytes)) / m.ramTotal * 100) : null;
    }

    // Evidencia: cuota suficiente y confianza no baja; si no, nadie (tampoco una carga conocida).
    final evidencia = mejor.cuota >= U.repartida && confianza != Confianza.baja;
    final esperado = evidencia ? e.carga : null;
    // La app en primer plano sin anomalía clara no se culpa ni se reparte: va primera, como consumo del usuario.
    final primerPlano = evidencia && esperado == null && e.app.primerPlano && !(mejor.cuota >= U.cuotaPrimerPlano && e.z[r] >= U.zPrimerPlano);
    final causa = evidencia && esperado == null && !primerPlano ? e.clave : null;
    _causaPrevia[r] = causa;
    return Atribucion(
      app: causa == null ? null : e.visible,
      procesos: e.app.procesos,
      cuota: mejor.cuota,
      aumento: mejor.aumento,
      contrafactual: contrafactual,
      adelanto: adelanto,
      // Sin causa por ser la app del usuario: no hay atribución en la que confiar.
      confianza: evidencia && !primerPlano ? confianza : Confianza.baja,
      repartida: !evidencia,
      esperado: esperado,
      involucrados: _involucrados(r, cands, causa, esperado != null || primerPlano ? e.clave : null, evidencia: evidencia),
      consumo: r == _cpu ? e.cpu : e.priv.toDouble(),
      parte: mejor.parte,
      ventana: ventana,
      objetivo: tipo == TipoIncidente.fuga ? null : _objetivo(r, m, mejor, causa: causa != null, primerPlano: primerPlano, esperado: esperado != null),
    );
  }

  /// Sobre qué programa actúan las acciones (§3 del diseño de acciones). Ante la duda, ninguno.
  /// En CPU cuenta el consumo de esta muestra: la cuota es relativa y suavizada, y con el equipo ya tranquilo señala a
  /// cualquiera. En memoria, el motor comprueba además que la medida del incidente siga alta.
  Objetivo? _objetivo(int r, Muestra m, _Cand c, {required bool causa, required bool primerPlano, required bool esperado}) {
    final e = c.e;
    if (nuncaObjetivo(e.clave)) return null;
    // e.cpu es el de la última fila guardada (AppsComoGuardadas): una app que se calma y sale de las U.appsTopHistorial de
    // más CPU lo conserva hasta la instantánea del minuto. Quien actúe solo tiene que mirar antes el consumo en vivo.
    if (r == _cpu && !(m.cpu >= U.cpuCalorAtribuible && e.cpu >= U.cpuObjetivo)) return null;
    if (causa) {
      if (r == _mem && c.aumento < U.aumentoObjetivoMB * _mb) return null;
      return Objetivo(e.clave, e.visible, enAviso: true, automatico: true);
    }
    final soloEnLaApp = primerPlano ? _mitadDelConsumo(r, c) : esperado && esCompilacion(e.app);
    return soloEnLaApp ? Objetivo(e.clave, e.visible) : null;
  }

  /// La app tiene al menos U.cuotaObjetivo del recurso: en memoria, de los privados de todas las apps (la cuota mide
  /// también el crecimiento); en CPU, su cuota (la EWMA se acerca a la mitad justa sin llegar: de ahí el margen).
  bool _mitadDelConsumo(int r, _Cand c) {
    if (r == _cpu) return c.cuota >= U.cuotaObjetivo - 1e-9;
    final total = _apps.values.fold(0, (s, e) => s + e.priv);
    return total > 0 && c.e.priv / total >= U.cuotaObjetivo;
  }

  /// Causa (o carga esperada, o app en primer plano) primero; después los del top-k en su orden estable, sin poner
  /// delante a uno dominado por δ en cuota y en aumento (frente de Pareto); al final, en memoria, las víctimas. Sin
  /// [evidencia] (carga repartida) ninguna carga conocida lleva el papel «esperado».
  List<Involucrado> _involucrados(int r, Map<String, _Cand> cands, String? causa, String? delante, {required bool evidencia}) {
    final primero = causa ?? delante;
    final orden = [for (final c in _miembros[r]) if (c != primero && cands.containsKey(c)) cands[c]!];
    bool domina(_Cand a, _Cand b) => a.cuota >= b.cuota + U.deltaTopK && a.aumento >= b.aumento;
    for (var cambio = true, vueltas = 0; cambio && vueltas < 10; vueltas++) {
      cambio = false;
      for (var i = 0; i < orden.length && !cambio; i++) {
        for (var j = i + 1; j < orden.length; j++) {
          if (domina(orden[j], orden[i])) {
            orden.insert(i, orden.removeAt(j));
            cambio = true;
            break;
          }
        }
      }
    }
    final lista = [if (primero != null) cands[primero]!, ...orden];
    if (r == _mem) {
      final victimas = [for (final c in cands.values) if (c.victima && !lista.contains(c)) c]..sort((a, b) => a.e.clave.compareTo(b.e.clave));
      lista.addAll(victimas.take(U.topKCulpables));
    }
    Involucrado fila(_Cand c) {
      final papel = c.e.clave == causa
          ? Papel.causa
          : evidencia && c.e.carga != null
              ? Papel.esperado
              : r == _mem && c.victima
                  ? Papel.afectado
                  : Papel.estable;
      return Involucrado(c.e.visible, c.e.app.procesos, r == _mem ? gb(c.e.priv) : pct(c.e.cpu), papel);
    }

    return [for (final c in lista) fila(c)];
  }
}
