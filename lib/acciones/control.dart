// Las acciones del lado de la interfaz: qué está en curso, sobre qué se puede actuar y qué se ignora. No toca procesos ni
// archivos: todo lo pide por [CanalAcciones].
import 'dart:async';

import 'package:flutter/foundation.dart' show ChangeNotifier, setEquals;

import '../historial/apps_guardadas.dart' show nombreDeClave;
import '../incidentes_base.dart';
import '../inteligencia/cargas_conocidas.dart' show nombreVisible;
import '../inteligencia/umbrales.dart';
import '../modelo.dart';
import '../registro_local.dart';
import 'canal.dart';
import 'modelo.dart';

/// Una acción puesta y sin deshacer. Conserva su [id] mientras siga siendo la misma acción sobre ese programa.
class EnCurso {
  const EnCurso({required this.id, required this.clave, required this.nombre, required this.tipo, required this.origen, required this.desde});
  final String id, clave, nombre;
  final TipoAccion tipo;
  final Origen origen;
  final DateTime desde;
}

enum EstadoCierre { cerrado, sigueAbierto, sinVentanas, error }

/// `error` sólo viene con [EstadoCierre.error].
typedef CierrePedido = ({EstadoCierre estado, Resultado? error});

/// Lo último que se pidió para un programa: el canal sólo conoce su clave.
class _Intento {
  _Intento(this.nombre, this.origen);
  final String nombre;
  final Origen origen;
  bool enVuelo = true;
}

class _Averiguado {
  Tocable? valor;
  DateTime? cuando;
  bool pidiendo = false;
}

typedef _Ignorado = ({TipoIncidente tipo, String? clave, String id, DateTime desde, DateTime cuando});

class ControlAcciones extends ChangeNotifier {
  /// [alCambiarProgramas] recibe las claves con una acción en curso cada vez que cambian (líneas base del motor).
  ControlAcciones(this._canal, {DateTime Function()? reloj, this.alCambiarProgramas}) : _reloj = reloj ?? DateTime.now {
    _canal.alCambiar = _conciliar;
    _conciliar();
  }

  final CanalAcciones _canal;
  final DateTime Function() _reloj;
  final void Function(Set<String> claves)? alCambiarProgramas;

  final _curso = <String, EnCurso>{};
  final _intentos = <String, _Intento>{};
  final _tocables = <String, _Averiguado>{};
  final _ignorados = <_Ignorado>[];
  final _conteo = <(String, Origen), Map<String, int>>{};
  bool _puedePausar = false, _saliendo = false, _cerrado = false;
  int _n = 0;

  List<EnCurso> get enCurso => List.unmodifiable(_curso.values);

  /// false si Windows no trae cómo pausar, o si todavía no se sabe.
  bool get puedePausar => _puedePausar;

  /// Cuántas hubo en esta sesión, para «Crear reporte». Sin programas.
  List<ConteoAccion> get conteo =>
      [for (final MapEntry(key: (que, origen), :value) in _conteo.entries) (que: que, origen: origen, resultados: {...value})];

  /// Si se puede actuar sobre el programa de un incidente abierto; null mientras se averigua.
  Tocable? tocable(String clave) => _tocables[clave]?.valor;

  // ---------- Acciones que se deshacen ----------

  /// La elige el dueño. Si ya estaba puesta por el modo automático, pasa a ser suya.
  Future<Resultado> elegir(Objetivo o, TipoAccion t) => actuar(o, t, Origen.elegida);

  /// Una automática nunca reemplaza a la que eligió el dueño: da `fallo`.
  Future<Resultado> actuar(Objetivo o, TipoAccion t, Origen origen) async {
    if (_saliendo) return Resultado.fallo;
    final previo = _intentos[o.clave];
    final delDuenio = _curso[o.clave]?.origen == Origen.elegida || (previo != null && previo.enVuelo && previo.origen == Origen.elegida);
    if (origen == Origen.automatica && delDuenio) return Resultado.fallo;
    final intento = _intentos[o.clave] = _Intento(o.nombre, origen);
    final r = await _canal.aplicar(o.clave, t);
    intento.enVuelo = false;
    final a = _curso[o.clave];
    if (origen == Origen.elegida && a != null && a.tipo == t && a.origen == Origen.automatica) {
      _curso[o.clave] = EnCurso(id: a.id, clave: a.clave, nombre: a.nombre, tipo: a.tipo, origen: origen, desde: a.desde);
      _avisar();
    }
    _anotar(t.name, origen, r.name);
    return r;
  }

  /// `terminado` si esa acción ya no está en curso. Con `parcial` o `fallo` quedó algo sin deshacer, que se sigue
  /// intentando; si el isolate no llegó a contestar, la acción sigue en [enCurso].
  Future<Resultado> deshacer(String id) async {
    final a = _curso.values.where((x) => x.id == id).firstOrNull;
    if (a == null) return Resultado.terminado;
    final r = await _canal.revertir(a.clave);
    _anotar('deshacer ${a.tipo.name}', a.origen, r.name);
    return r;
  }

  Future<void> deshacerTodo() async {
    final eran = enCurso;
    await _canal.revertirTodo();
    for (final a in eran) {
      // «pedido» y no «bien»: los procesos que no se pudieron restaurar los anota el isolate.
      _anotar('deshacer ${a.tipo.name}', a.origen, _curso[a.clave]?.id == a.id ? Resultado.fallo.name : 'pedido');
    }
  }

  // ---------- Cerrar ----------

  /// Pide el cierre y espera hasta [U.esperaCierre] a que el programa termine.
  Future<CierrePedido> cerrar(Objetivo o) async {
    final r = await _cerrar(o.clave);
    _anotar('cerrar', Origen.elegida, r.error?.name ?? r.estado.name);
    return r;
  }

  Future<CierrePedido> _cerrar(String clave) async {
    if (_saliendo) return (estado: EstadoCierre.error, error: Resultado.fallo);
    final r = await _canal.cerrar(clave);
    if (r.resultado == Resultado.terminado) return (estado: EstadoCierre.cerrado, error: null);
    if (r.resultado != Resultado.bien) return (estado: EstadoCierre.error, error: r.resultado);
    if (r.ventanas == 0) return (estado: EstadoCierre.sinVentanas, error: null);
    final vence = Completer<void>();
    final plazo = Timer(U.esperaCierre, vence.complete);
    try {
      while (true) {
        final sigue = await Future.any([_canal.sigueAbierto(clave), vence.future.then((_) => true)]);
        if (!sigue) {
          _canal.extender(); // si estaba en curso, que salga ya
          return (estado: EstadoCierre.cerrado, error: null);
        }
        if (vence.isCompleted) return (estado: EstadoCierre.sigueAbierto, error: null);
        await Future.any([Future<void>.delayed(U.sondeoCierre), vence.future]);
      }
    } finally {
      plazo.cancel();
    }
  }

  /// Termina el programa sin avisarle. `terminado` si ya se había cerrado.
  Future<Resultado> forzarCierre(Objetivo o) async {
    if (_saliendo) return Resultado.fallo;
    final r = await _canal.forzar(o.clave);
    _anotar('forzar cierre', Origen.elegida, r.name);
    _canal.extender();
    return r;
  }

  // ---------- Ignorar ----------

  /// Calla [U.ignorarDurante] ese tipo de incidente en ese programa; sin programa, el tipo entero.
  void ignorar(Incidente i) {
    final clave = i.objetivo?.clave;
    _ignorados
      ..removeWhere((g) => g.tipo == i.tipo && g.clave == clave)
      ..add((tipo: i.tipo, clave: clave, id: i.id, desde: i.desde, cuando: _reloj()));
    _anotar('ignorar', Origen.elegida, i.tipo.name);
    _avisar();
  }

  bool ignorado(Incidente i) => _ignorados.any((g) {
        if (!_dentroDe(U.ignorarDurante, g.cuando) || g.tipo != i.tipo) return false;
        if (g.clave == null || g.clave == i.objetivo?.clave) return true;
        // El mismo incidente puede quedarse un rato sin causa clara: eso no es otra causa.
        return i.objetivo == null && g.id == i.id && g.desde == i.desde;
      });

  /// false también si el reloj del equipo se atrasó: mejor repetir algo que esperar de más.
  bool _dentroDe(Duration d, DateTime desde) {
    final paso = _reloj().difference(desde);
    return !paso.isNegative && paso < d;
  }

  // ---------- Ciclo de la app ----------

  /// En cada muestra, con los incidentes abiertos de verdad (aunque la ventana esté en pausa).
  void alRecibir(Muestra m, List<Incidente> vivos) {
    if (_saliendo) return;
    _canal.extender();
    final claves = {for (final i in vivos) ?i.objetivo?.clave};
    _tocables.removeWhere((clave, _) => !claves.contains(clave));
    claves.forEach(_averiguar);
    final antes = _ignorados.length;
    _ignorados.removeWhere((g) => !_dentroDe(U.ignorarDurante, g.cuando));
    if (_ignorados.length != antes) _avisar();
  }

  void _averiguar(String clave) {
    final a = _tocables.putIfAbsent(clave, _Averiguado.new);
    final cuando = a.cuando;
    if (a.pidiendo || (cuando != null && _dentroDe(U.reevaluarTocable, cuando))) return;
    a.pidiendo = true;
    unawaited(_canal.evaluar(clave).then((t) {
      a
        ..pidiendo = false
        ..cuando = _reloj();
      if (a.valor == t) return;
      a.valor = t;
      if (identical(_tocables[clave], a)) _avisar();
    }));
  }

  /// «Borrar historial»: la memoria por programa del isolate y el conteo del reporte. Lo que está en curso sigue.
  void olvidar() {
    _conteo.clear();
    _canal.olvidar();
  }

  /// Revierte todo, como mucho [espera]; nunca lanza. El pedido sale antes de volver de esta llamada. Desde acá no se
  /// empieza ninguna acción.
  Future<void> alSalir(Duration espera) async {
    _saliendo = true;
    try {
      await _canal.revertirTodo().timeout(espera);
    } catch (e) {
      anotar('al salir no se pudo confirmar que se deshicieron las acciones: ${describir(e)}', name: 'salida');
    }
  }

  // ---------- Piezas ----------

  /// Pone [enCurso] al día con lo que informa el isolate, que es quien sabe qué está puesto.
  void _conciliar() {
    if (_cerrado) return;
    final estado = _canal.estado, antes = {..._curso.keys};
    var cambio = _puedePausar != _canal.puedePausar;
    _puedePausar = _canal.puedePausar;
    _curso.removeWhere((clave, a) {
      if (estado[clave]?.tipo == a.tipo) return false;
      return cambio = true;
    });
    for (final MapEntry(key: clave, value: (:tipo, pausas: _)) in estado.entries) {
      if (_curso.containsKey(clave)) continue;
      final i = _intentos[clave], t = _reloj();
      _curso[clave] = EnCurso(
        id: '${t.millisecondsSinceEpoch}-${++_n}', // único también entre sesiones: queda en avisos viejos
        clave: clave,
        nombre: i?.nombre ?? nombreVisible(nombreDeClave(clave)),
        tipo: tipo,
        origen: i?.origen ?? Origen.elegida,
        desde: t,
      );
      cambio = true;
    }
    if (!cambio) return;
    final ahora = {..._curso.keys};
    if (!setEquals(antes, ahora)) alCambiarProgramas?.call(ahora);
    _avisar();
  }

  /// Al registro y al reporte: qué, origen y resultado; nunca el programa.
  void _anotar(String que, Origen origen, String resultado) {
    anotar('$que (${origen.name}): $resultado', name: 'acciones');
    (_conteo[(que, origen)] ??= {}).update(resultado, (n) => n + 1, ifAbsent: () => 1);
  }

  void _avisar() {
    if (!_cerrado) notifyListeners();
  }

  @override
  void dispose() {
    _cerrado = true;
    _canal.alCambiar = null;
    super.dispose();
  }
}
