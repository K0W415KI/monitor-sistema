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
import 'medidas.dart';
import 'modelo.dart';

/// Una acción puesta y sin deshacer. Conserva su [id] mientras siga siendo la misma acción sobre ese programa.
class EnCurso {
  const EnCurso({required this.id, required this.clave, required this.nombre, required this.tipo, required this.origen, required this.desde, this.accion = 0});
  final String id, clave, nombre;
  final TipoAccion tipo;
  final Origen origen;
  final DateTime desde;

  /// Cuál es para el isolate: deshacer ésta no deshace otra que la haya reemplazado.
  final int accion;
}

enum EstadoCierre { cerrado, sigueAbierto, sinVentanas, error }

/// `error` sólo viene con [EstadoCierre.error]. `reanudado`: estaba en pausa y se lo reanudó para pedirle el cierre; si sigue
/// abierto, ya no está en pausa.
typedef CierrePedido = ({EstadoCierre estado, Resultado? error, bool reanudado});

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
  /// [alCambiarProgramas] recibe las claves de los programas alterados cada vez que cambian: con una acción en curso, o con
  /// algo que todavía no se pudo deshacer (líneas base del motor).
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
  final _mirados = <String>[]; // con repetidos: uno por cada quien lo mira
  final _cierres = <String, Future<CierrePedido>>{};
  Set<String> _alterados = const {};
  final _conteo = <(String, Origen), Map<String, int>>{};
  final _medidas = MedidasAcciones();
  bool _puedePausar = false, _saliendo = false, _cerrado = false;
  int _n = 0;

  List<EnCurso> get enCurso => List.unmodifiable(_curso.values);

  /// false si Windows no trae cómo pausar, o si todavía no se sabe.
  bool get puedePausar => _puedePausar;

  /// Cuántas hubo en esta sesión, para «Crear reporte». Sin programas.
  List<ConteoAccion> get conteo =>
      [for (final MapEntry(key: (que, origen), :value) in _conteo.entries) (que: que, origen: origen, resultados: {...value})];

  /// El antes y el después de las últimas, para «Crear reporte».
  List<MedidaAccion> get medidas => _medidas.lista;

  /// Si se puede actuar sobre el programa de un incidente abierto; null mientras se averigua.
  Tocable? tocable(String clave) => _tocables[clave]?.valor;

  /// Alguien muestra ese programa: se averigua si se puede tocar aunque su incidente ya no esté abierto (vista en pausa),
  /// hasta que se llame a [dejarDeMirar], una vez por cada llamada.
  void mirar(String clave) {
    _mirados.add(clave);
    if (!_saliendo) _averiguar(clave);
  }

  void dejarDeMirar(String clave) => _mirados.remove(clave);

  // ---------- Acciones que se deshacen ----------

  /// La elige el dueño. Si ya había una puesta por el modo automático, desde que lo pide es suya, aunque el pedido falle.
  Future<Resultado> elegir(Objetivo o, TipoAccion t) => actuar(o, t, Origen.elegida);

  /// Una automática nunca reemplaza a la que eligió el dueño: da `fallo`.
  Future<Resultado> actuar(Objetivo o, TipoAccion t, Origen origen) async {
    if (_saliendo) return Resultado.fallo;
    final previo = _intentos[o.clave];
    final a = _curso[o.clave];
    // Un pedido del dueño que venció todavía puede hacerse: hasta saberlo, el programa es suyo.
    final pidioElDuenio = previo?.origen == Origen.elegida && (previo!.enVuelo || _canal.sinConfirmar(o.clave));
    if (origen == Origen.automatica && (a?.origen == Origen.elegida || pidioElDuenio)) return Resultado.fallo;
    final intento = _intentos[o.clave] = _Intento(o.nombre, origen);
    if (origen == Origen.elegida && a?.origen == Origen.automatica) {
      _curso[o.clave] = EnCurso(id: a!.id, clave: a.clave, nombre: a.nombre, tipo: a.tipo, origen: origen, desde: a.desde, accion: a.accion);
      _medidas.cambiarOrigen(a.id, origen);
      _avisar();
    }
    final pedido = _reloj();
    final r = await _canal.aplicar(o.clave, t);
    intento.enVuelo = false;
    _anotarHecho(t.name, origen, r);
    if (a != null && a.tipo != t && r.resultado != Resultado.terminado) _medidas.quitar(a.id, FinAccion.reemplazada);
    _medidas.resultado(
        clave: o.clave, nombre: o.nombre, tipo: t, origen: origen, resultado: r.resultado, pedido: pedido, sinConfirmar: _canal.sinConfirmar(o.clave));
    return r.resultado;
  }

  /// `terminado` si esa acción ya no está en curso, también si otra la reemplazó mientras tanto. Con `parcial` o `fallo` quedó algo sin deshacer, que se sigue
  /// intentando; si el isolate no llegó a contestar, la acción sigue en [enCurso].
  Future<Resultado> deshacer(String id) async {
    final a = _curso.values.where((x) => x.id == id).firstOrNull;
    if (a == null) return Resultado.terminado;
    final r = await _canal.revertir(a.clave, accion: a.accion);
    _anotarHecho('deshacer ${a.tipo.name}', a.origen, r);
    _medidas.deshacer(a.id, r.resultado);
    return r.resultado;
  }

  /// Devuelve los programas que no quedaron del todo como estaban (vacía si salió bien), también los que venían de antes.
  /// Si siguen en [enCurso], no se llegó a deshacer; si no, se sigue intentando.
  Future<List<Objetivo>> deshacerTodo() async {
    final eran = enCurso;
    final r = await _canal.revertirTodo();
    for (final a in eran) {
      final falta = r.sinDeshacer.contains(a.clave);
      _anotarHecho('deshacer ${a.tipo.name}', a.origen, (resultado: falta ? Resultado.fallo : Resultado.bien, codigo: r.codigo));
      _medidas.deshacer(a.id, falta ? Resultado.fallo : Resultado.bien);
    }
    return [for (final clave in r.sinDeshacer) Objetivo(clave, _nombre(clave))];
  }

  // ---------- Cerrar ----------

  /// Pide el cierre y espera hasta [U.esperaCierre] a que el programa termine. Con uno ya pedido para ese programa, devuelve
  /// ése y no lo pide otra vez.
  Future<CierrePedido> cerrar(Objetivo o) => _cierres[o.clave] ??= () async {
        final r = await _cerrar(o.clave);
        unawaited(_cierres.remove(o.clave));
        _anotar('cerrar', Origen.elegida, r.error?.name ?? r.estado.name);
        return r;
      }();

  Future<CierrePedido> _cerrar(String clave) async {
    if (_saliendo) return (estado: EstadoCierre.error, error: Resultado.fallo, reanudado: false);
    final a = _curso[clave];
    final r = await _canal.cerrar(clave);
    if (r.reanudado && a != null) _medidas.quitar(a.id, FinAccion.paraCerrar);
    CierrePedido queda(EstadoCierre e) => (estado: e, error: e == EstadoCierre.error ? r.resultado : null, reanudado: r.reanudado);
    if (r.resultado == Resultado.terminado) return queda(EstadoCierre.cerrado);
    if (r.resultado != Resultado.bien) return queda(EstadoCierre.error);
    if (r.ventanas == 0) return queda(EstadoCierre.sinVentanas);
    final vence = Completer<void>();
    final plazo = Timer(U.esperaCierre, vence.complete);
    try {
      while (true) {
        final sigue = await Future.any([_canal.sigueAbierto(clave), vence.future.then((_) => true)]);
        if (!sigue) {
          _canal.extender(); // si estaba en curso, que salga ya
          return queda(EstadoCierre.cerrado);
        }
        if (vence.isCompleted) return queda(EstadoCierre.sigueAbierto);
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
    _anotarHecho('forzar cierre', Origen.elegida, r);
    _canal.extender();
    return r.resultado;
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

  bool ignorado(Incidente i) => _ignorados.any((g) => _calla(g, i));

  /// Hasta cuándo está ignorado; null si no lo está.
  DateTime? ignoradoHasta(Incidente i) {
    DateTime? hasta;
    for (final g in _ignorados.where((g) => _calla(g, i))) {
      final vence = g.cuando.add(U.ignorarDurante);
      if (hasta == null || vence.isAfter(hasta)) hasta = vence;
    }
    return hasta;
  }

  bool _calla(_Ignorado g, Incidente i) {
    if (!_dentroDe(U.ignorarDurante, g.cuando) || g.tipo != i.tipo) return false;
    if (g.clave == null || g.clave == i.objetivo?.clave) return true;
    // El mismo incidente puede quedarse un rato sin causa clara: eso no es otra causa.
    return i.objetivo == null && g.id == i.id && g.desde == i.desde;
  }

  /// false también si el reloj del equipo se atrasó: mejor repetir algo que esperar de más.
  bool _dentroDe(Duration d, DateTime desde) {
    final paso = _reloj().difference(desde);
    return !paso.isNegative && paso < d;
  }

  // ---------- Ciclo de la app ----------

  /// En cada muestra, con los incidentes abiertos de verdad (aunque la ventana esté en pausa).
  void alRecibir(Muestra m, List<Incidente> vivos) {
    if (_saliendo) return;
    _medidas.alRecibir(m);
    _canal.extender();
    final claves = {for (final i in vivos) ?i.objetivo?.clave, ..._mirados};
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

  /// «Borrar historial»: la memoria por programa del isolate, y el conteo y las medidas del reporte. Lo que está en curso sigue.
  void olvidar() {
    _conteo.clear();
    _medidas.olvidar();
    _canal.olvidar();
  }

  /// Revierte todo, como mucho [espera]; nunca lanza. El pedido sale antes de volver de esta llamada. Desde acá no se
  /// empieza ninguna acción.
  Future<void> alSalir(Duration espera) async {
    _saliendo = true;
    try {
      final r = await _canal.revertirTodo().timeout(espera);
      if (r.sinDeshacer.isNotEmpty) {
        anotar('al salir quedaron ${r.sinDeshacer.length} programas sin deshacer (${textoCodigo(r.codigo)}): se hace al volver a abrir la app',
            name: 'salida', cadaVez: true);
      }
    } catch (e) {
      anotar('al salir no se pudo confirmar que se deshicieron las acciones: ${describir(e)}', name: 'salida');
    }
  }

  // ---------- Piezas ----------

  /// Pone [enCurso] al día con lo que informa el isolate, que es quien sabe qué está puesto.
  void _conciliar() {
    if (_cerrado) return;
    final estado = _canal.estado;
    var cambio = _puedePausar != _canal.puedePausar;
    _puedePausar = _canal.puedePausar;
    _curso.removeWhere((clave, a) {
      if (estado[clave]?.accion == a.accion) return false;
      _medidas.terminar(a.id, clave, _reloj());
      return cambio = true;
    });
    for (final MapEntry(key: clave, value: (:tipo, :accion, pausas: _)) in estado.entries) {
      if (_curso.containsKey(clave)) continue;
      final i = _intentos[clave], t = _reloj();
      final e = _curso[clave] = EnCurso(
        id: '${t.millisecondsSinceEpoch}-${++_n}', // único también entre sesiones: queda en avisos viejos
        clave: clave,
        nombre: _nombre(clave),
        tipo: tipo,
        origen: i?.origen ?? Origen.elegida,
        desde: t,
        accion: accion,
      );
      _medidas.empezar(id: e.id, clave: clave, nombre: e.nombre, tipo: tipo, origen: e.origen, desde: t);
      cambio = true;
    }
    final alterados = {..._curso.keys, ..._canal.pendientes};
    if (!setEquals(_alterados, alterados)) alCambiarProgramas?.call(_alterados = alterados);
    if (cambio) _avisar();
  }

  String _nombre(String clave) => _intentos[clave]?.nombre ?? nombreVisible(nombreDeClave(clave));

  void _anotarHecho(String que, Origen origen, Hecho h) {
    final conCodigo = h.resultado == Resultado.fallo || h.resultado == Resultado.parcial;
    _anotar(que, origen, h.resultado.name, detalle: conCodigo ? ' (${textoCodigo(h.codigo)})' : '');
  }

  /// Al registro, cada vez, y al reporte: qué, origen y resultado; nunca el programa.
  void _anotar(String que, Origen origen, String resultado, {String detalle = ''}) {
    anotar('$que (${origen.name}): $resultado$detalle', name: 'acciones', cadaVez: true);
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
