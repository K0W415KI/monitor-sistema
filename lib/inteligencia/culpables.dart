// Culpables y explicación (tarea 1.14; 09-ranking-atribucion §1, §3 y §6; 08-paginacion «Culpable y víctima»).
//
// Por tick: puntaje por cuota de cada recurso (CPU y memoria) suavizado con EWMA, top-k con histéresis, víctimas,
// cruces de la base + 2σ (adelanto) y apps en aumento. Al pedir la atribución de un incidente: la app con más cuota,
// su contrafactual, el adelanto y la confianza; con evidencia débil, «carga repartida» sin nombrar a nadie.
//
// Sólo usa de la muestra la hora y, de cada app, lo que el historial crudo guarda (CPU, privados, fallos duros), salvo
// el nombre, los procesos, el padre y el primer plano, que el lector informa en vivo.
import 'dart:math' as math;

import '../formato.dart';
import '../incidentes.dart';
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
  /// Nombre visible de la causa; null si no se nombra a nadie (repartida, esperada o sin datos).
  final String? app;
  final int procesos;

  /// Cuota de la app candidata en el recurso (0–1) y su aumento (puntos de CPU o bytes de privados).
  final double cuota, aumento;

  /// Cómo estaría el recurso sin la app: % de CPU o % de RAM en uso.
  final double? contrafactual;

  /// Cuánto antes que el sistema pasó la app su base + 2σ (2–6 ticks); null si no hay.
  final Duration? adelanto;
  final Confianza confianza;
  final bool repartida;

  /// Nombre de la carga conocida que encabeza el consumo (se muestra «esperado: …»).
  final String? esperado;
  final List<Involucrado> involucrados;

  /// Consumo actual de la candidata (% de CPU o bytes de privados), su parte del aumento (memoria) o de la CPU, y la
  /// ventana sobre la que se midió el aumento.
  final double consumo, parte;
  final Duration ventana;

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
    this.involucrados = const [],
    this.consumo = 0,
    this.parte = 0,
    this.ventana = Duration.zero,
  });

  /// Sin datos de apps: nada que decir.
  static const vacia = Atribucion();

  /// Causa con la explicación en filas; null si no se nombra a nadie.
  Causa? causa(TipoIncidente t) {
    final a = app;
    if (a == null) return null;
    final memoria = _recurso(t) == _mem;
    final minutos = Tx.enMinutos(math.max(1, (ventana.inSeconds / 60).round()));
    final filas = <(String, String)>[
      if (memoria) ...[
        if (aumento > 0) (Tx.aumento, Tx.aumentoEn(gb(aumento), minutos)),
        (Tx.parteDelAumento, pct(parte * 100)),
        if (contrafactual != null) (Tx.sinApp(a), Tx.aproximado(pct(contrafactual!))),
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
  DateTime visto;

  /// Lo que depende sólo del nombre (y del padre): se calcula al cambiar, no en cada tick.
  final bool nunca;
  final String visible;
  String? carga;
  int priv;
  double cpu = 0, cpuSuave = 0;
  final puntaje = [0.0, 0.0];
  final entrar = [0, 0], salir = [0, 0];

  /// z sobre su propia base (0 sin base madura) y primer tick de la excursión sobre base + 2σ, por recurso.
  final z = [0.0, 0.0];
  final cruce = <DateTime?>[null, null];
  final adelanto = <Duration?>[null, null];

  /// Nombres de sus series en LineasBase (se arman una sola vez).
  final String serieCpu, seriePriv;
  _Estado(this.clave, App a, this.visto)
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

/// Instantánea por minuto: privados y CPU suavizada de cada app (con arrastre de las que no vinieron en el tick).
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
  Muestra? _m;
  Senales? _s;
  Set<String> _enAumento = const {};

  /// Claves de las apps con z ≥ U.zAumento en CPU o privados sobre su propia base (base madura).
  Set<String> get enAumento => _enAumento;

  static double _fin(double x) => x.isFinite && x > 0 ? x : 0;

  void agregar(Muestra m, Senales s, LineasBase b) {
    final t = m.hora;
    _m = m;
    _s = s;
    for (final a in m.apps) {
      final e = _apps.putIfAbsent(a.clave, () => _Estado(a.clave, a, t));
      e.app = a;
      e.visto = t;
      e.priv = a.privBytes;
      e.cpu = -1; // marca de presente; se completa abajo
    }
    _apps.removeWhere((_, e) => e.cpu >= 0 && (t.difference(e.visto) > U.olvidoApp || e.visto.isAfter(t)));
    for (final l in _miembros) {
      l.removeWhere((c) => !_apps.containsKey(c));
    }
    for (final e in _apps.values) {
      e.cpu = e.cpu < 0 ? _fin(e.app.cpuPct) : 0;
      e.cpuSuave += U.alfaPuntaje * (e.cpu - e.cpuSuave);
    }

    // Instantánea por minuto (y nueva si el reloj volvió atrás).
    if (_fotos.isEmpty || t.difference(_fotos.last.t) >= const Duration(minutes: 1) || t.isBefore(_fotos.last.t)) {
      if (_fotos.isNotEmpty && t.isBefore(_fotos.last.t)) _fotos.clear();
      _fotos.add(_Foto(t, {for (final e in _apps.values) e.clave: (e.priv, e.cpuSuave)}));
      while (_fotos.length > 1 && t.difference(_fotos.first.t) > U.ventanaAumentoMax) {
        _fotos.removeAt(0);
      }
    }

    // Puntajes crudos y EWMA.
    var sumaCpu = 0.0;
    for (final e in _apps.values) {
      sumaCpu += e.cpu;
    }
    final mem = _candidatosMemoria(t.subtract(U.ventanaAumento));
    for (final e in _apps.values) {
      final rc = sumaCpu > 0 ? e.cpu / sumaCpu : 0.0;
      final rm = mem[e.clave]?.cuota ?? 0.0;
      e.puntaje[_cpu] += U.alfaPuntaje * (rc - e.puntaje[_cpu]);
      e.puntaje[_mem] += U.alfaPuntaje * (rm - e.puntaje[_mem]);
    }
    _topK(_cpu);
    _topK(_mem);
    _cruces(m, s, b);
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
    double kesimo() => miembros.length < U.topKCulpables ? 0 : miembros.map((c) => _apps[c]!.puntaje[r]).reduce(math.min);
    final umbral = kesimo() + U.deltaTopK;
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
      final presente = e.visto == t && conBase.contains(e.clave);
      e.z[_cpu] = presente && e.cpu > U.appActivaCpu && madura(e.serieCpu) ? b.z(e.serieCpu, e.cpu) : 0;
      e.z[_mem] = presente && madura(e.seriePriv) ? b.z(e.seriePriv, e.priv / _mb) : 0;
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
  Map<String, _Cand> _candidatosMemoria(DateTime ref) {
    final f = _foto(ref);
    final s = _s;
    final estables = U.pisoSigma['priv']! * _mb;
    var suma = 0.0, sumaAumento = 0.0;
    final apps = _apps.values.toList(growable: false);
    final delta = List<double>.filled(apps.length, 0);
    for (var i = 0; i < apps.length; i++) {
      final e = apps[i];
      suma += e.priv;
      final d = delta[i] = (e.priv - (f?.v[e.clave]?.$1 ?? e.privInicial)).toDouble();
      if (d > 0) sumaAumento += d;
    }
    final out = <String, _Cand>{};
    for (var i = 0; i < apps.length; i++) {
      final e = apps[i], d = delta[i];
      final g = sumaAumento > 0 && d > 0 ? d / sumaAumento : 0.0;
      final p = suma > 0 ? e.priv / suma : 0.0;
      final victima = s != null && d <= estables && ((s.rPorApp[e.clave] ?? 0) > 1 || s.churn.contains(e.clave));
      out[e.clave] = _Cand(e, g * p * (victima ? U.penalVictima : 1), d, g, victima);
    }
    return out;
  }

  Map<String, _Cand> _candidatosCpu(DateTime ref) {
    final f = _foto(ref);
    return {
      for (final e in _apps.values) e.clave: _Cand(e, e.puntaje[_cpu], e.cpuSuave - (f?.v[e.clave]?.$2 ?? 0), e.puntaje[_cpu], false),
    };
  }

  /// Atribución del incidente [tipo] abierto desde [desde], con lo visto hasta el último [agregar].
  Atribucion atribuir(TipoIncidente tipo, DateTime desde) {
    final r = _recurso(tipo);
    final m = _m;
    if (r == null || m == null || _apps.isEmpty) return Atribucion.vacia;
    final ref = desde.subtract(U.ventanaAumento);
    final cands = r == _mem ? _candidatosMemoria(ref) : _candidatosCpu(ref);
    final fotoRef = _foto(ref);
    final ventana = fotoRef == null ? Duration.zero : m.hora.difference(fotoRef.t);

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
      return Atribucion(repartida: true, involucrados: _involucrados(r, cands, null, null));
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
    final contrafactual = r == _cpu
        ? math.max(0.0, m.cpu - e.cpu)
        : m.ramTotal > 0
            ? math.max(0.0, (m.ramUsada - e.priv) / m.ramTotal * 100)
            : null;
    final consumo = r == _cpu ? e.cpu : e.priv.toDouble();
    final esperado = e.carga;
    final primerPlanoDudoso = e.app.primerPlano && !(mejor.cuota >= U.cuotaPrimerPlano && e.z[r] >= U.zPrimerPlano);
    final repartida = esperado == null && (mejor.cuota < U.repartida || confianza == Confianza.baja || primerPlanoDudoso);
    _causaPrevia[r] = repartida ? null : e.clave;
    final causa = esperado == null && !repartida ? e.clave : null;
    return Atribucion(
      app: causa == null ? null : e.visible,
      procesos: e.app.procesos,
      cuota: mejor.cuota,
      aumento: mejor.aumento,
      contrafactual: contrafactual,
      adelanto: adelanto,
      confianza: repartida ? Confianza.baja : confianza,
      repartida: repartida,
      esperado: esperado,
      involucrados: _involucrados(r, cands, causa, esperado == null ? null : e.clave),
      consumo: consumo,
      parte: mejor.parte,
      ventana: ventana,
    );
  }

  /// Causa (o carga esperada) primero; después los del top-k en su orden estable, sin poner delante a uno dominado en
  /// cuota y aumento (frente de Pareto); al final, en memoria, las víctimas.
  List<Involucrado> _involucrados(int r, Map<String, _Cand> cands, String? causa, String? esperada) {
    final primero = causa ?? esperada;
    final orden = [for (final c in _miembros[r]) if (c != primero && cands.containsKey(c)) cands[c]!];
    bool domina(_Cand a, _Cand b) => a.cuota >= b.cuota && a.aumento >= b.aumento && (a.cuota > b.cuota || a.aumento > b.aumento);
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
          : c.e.carga != null
              ? Papel.esperado
              : r == _mem && c.victima
                  ? Papel.afectado
                  : Papel.estable;
      return Involucrado(c.e.visible, c.e.app.procesos, r == _mem ? gb(c.e.priv) : pct(c.e.cpu), papel);
    }

    return [for (final c in lista) fila(c)];
  }
}
