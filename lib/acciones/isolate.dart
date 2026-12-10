// El isolate `acciones`: es el único que cambia procesos y que escribe `acciones.json`. La interfaz le manda pedidos por
// [CanalIsolate], que lo vuelve a lanzar si termina y le devuelve lo que estaba en curso.
//
// Mensajes hacia el isolate: [_Pedido]. Hacia la interfaz: [_Listo] al arrancar, [_AvisoPausa] apenas se abre o se suelta
// cada pausa y una [_Respuesta] por pedido, siempre con el estado completo.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../inteligencia/umbrales.dart';
import '../registro_local.dart';
import 'canal.dart';
import 'cierre.dart';
import 'diario.dart';
import 'ejecutor.dart';
import 'modelo.dart';
import 'procesos.dart';

/// Con qué se lanza el isolate. [previo] null: arranca la app, y se revierte lo que dejó la sesión anterior; si no, se
/// relanzó con la app abierta y sigue con eso.
class ArranqueAcciones {
  const ArranqueAcciones(this.salida, this.datos, this.previo, {this.pendientes = const {}});
  final SendPort salida;
  final String datos;
  final EstadoEjecutor? previo;
  final Set<String> pendientes;
}

enum _Que { aplicar, revertir, revertirTodo, evaluar, cerrar, forzar, sigueAbierto, extender, olvidar }

class _Pedido {
  const _Pedido(this.n, this.que, {this.clave = '', this.tipo, this.accion, this.venceMs});
  final int n;
  final _Que que;
  final String clave;
  final TipoAccion? tipo;

  /// Cuál deshacer.
  final int? accion;

  /// Pasada esta hora no se hace: a la interfaz ya se le dijo que falló. Sólo en lo que cambia o cierra un programa;
  /// deshacer vale siempre.
  final int? venceMs;
}

class _Listo {
  const _Listo(this.puerto, this.estado, this.pendientes, {required this.puedePausar});
  final SendPort puerto;
  final EstadoEjecutor estado;
  final Set<String> pendientes;
  final bool puedePausar;
}

class _AvisoPausa {
  const _AvisoPausa(this.clave, this.accion, this.pausa, {required this.abierta});
  final String clave;

  /// null al soltarla, si el programa ya salió de lo que está en curso.
  final int? accion;
  final Pausa pausa;
  final bool abierta;
}

class _Respuesta {
  const _Respuesta(this.n, this.valor, this.estado, this.pendientes);
  final int n;

  /// null: venció o falló.
  final Object? valor;
  final EstadoEjecutor estado;
  final Set<String> pendientes;
}

// ---------- Adentro del isolate ----------

void _principal(ArranqueAcciones a) {
  iniciarRegistro(Directory(a.datos), archivoRegistroAcciones);
  atenderAcciones(a, const ProcesosWindows());
}

/// Atiende los pedidos de a uno, sobre [procesos] (en las pruebas, falsos).
void atenderAcciones(ArranqueAcciones a, ControlProcesos procesos) {
  late final Ejecutor ejecutor;
  ejecutor = Ejecutor(procesos, Diario(Directory(a.datos)),
      alCambiarPausa: (clave, p, {required abierta}) => a.salida.send(_AvisoPausa(clave, ejecutor.estado[clave]?.accion, p, abierta: abierta)));
  final cierre = Cierre(procesos, ejecutor);

  T? seguro<T>(String que, T Function() f) {
    try {
      return f();
    } catch (e, pila) {
      anotar('Falló $que: ${describir(e)}', name: 'acciones', stackTrace: pila);
      return null;
    }
  }

  Object? atender(_Pedido p) {
    final vence = p.venceMs;
    if (vence != null && DateTime.now().millisecondsSinceEpoch > vence) return null;
    ejecutor.codigo = null;
    Hecho hecho(Resultado r) => (resultado: r, codigo: ejecutor.codigo);
    switch (p.que) {
      case _Que.aplicar:
        return hecho(ejecutor.aplicar(p.clave, p.tipo!));
      case _Que.revertir:
        return hecho(ejecutor.revertir(p.clave, accion: p.accion));
      case _Que.evaluar:
        return ejecutor.evaluar(p.clave);
      case _Que.cerrar:
        return cierre.pedir(p.clave);
      case _Que.forzar:
        return hecho(cierre.forzar(p.clave));
      case _Que.sigueAbierto:
        return cierre.sigueAbierto(p.clave);
      case _Que.revertirTodo:
        ejecutor.revertirTodo();
        final HechoTodo r = (sinDeshacer: ejecutor.pendientes, codigo: ejecutor.codigo);
        return r;
      case _Que.extender:
        ejecutor.extender();
      case _Que.olvidar:
        ejecutor.olvidar();
    }
    return true;
  }

  final previo = a.previo;
  seguro('el arranque', () => previo == null ? ejecutor.recuperar() : ejecutor.adoptar(previo, pendientes: a.pendientes));
  final pedidos = ReceivePort();
  a.salida.send(_Listo(pedidos.sendPort, ejecutor.estado, ejecutor.pendientes, puedePausar: seguro('puedePausar', () => procesos.puedePausar) ?? false));
  pedidos.listen((p) {
    if (p is! _Pedido) return;
    final valor = seguro(p.que.name, () => atender(p));
    a.salida.send(_Respuesta(p.n, valor, ejecutor.estado, ejecutor.pendientes));
  });
}

// ---------- Del lado de la interfaz ----------

/// Lanza el isolate y espera a que revierta lo que dejó la sesión anterior, como mucho [arranque]: después sigue solo y
/// los pedidos esperan su turno. [principal] (función de nivel superior) se cambia sólo en las pruebas.
Future<CanalIsolate> iniciarAcciones(Directory datos,
    {void Function(ArranqueAcciones) principal = _principal,
    Duration limite = U.esperaAccion,
    Duration relanzarTras = U.relanzarAcciones,
    Duration arranque = U.esperaArranqueAcciones}) async {
  final c = CanalIsolate._(datos.path, principal, limite, relanzarTras);
  unawaited(c._lanzar(null));
  await c._primero.future
      .timeout(arranque, onTimeout: () => anotar('El isolate de acciones tarda en arrancar: se sigue sin esperarlo', name: 'acciones'));
  return c;
}

class CanalIsolate implements CanalAcciones {
  CanalIsolate._(this._datos, this._principal, this._limite, this._relanzarTras) : _espera = _relanzarTras {
    _entrada.listen(_recibir);
    _fin.listen((_) => _termino());
    _errores.listen((e) {
      // Isolate.onError manda [error, pila], los dos como texto.
      final (error, pila) = e is List && e.length == 2 ? (e[0], e[1]) : (e, null);
      anotar('error en el isolate de acciones: ${'$error'.split('\n').first}',
          name: 'acciones', stackTrace: pila == null ? null : StackTrace.fromString('$pila'));
    });
  }

  static const _esperaMax = Duration(minutes: 1);

  final String _datos;
  final void Function(ArranqueAcciones) _principal;
  final Duration _limite, _relanzarTras;
  final _entrada = ReceivePort(), _fin = ReceivePort(), _errores = ReceivePort();
  final _primero = Completer<void>();

  Isolate? _isolate;

  /// null mientras no hay un isolate listo: lo que se pide espera en [_enEspera].
  SendPort? _puerto;
  final _enEspera = <_Pedido>[];
  final _sinContestar = <int, Completer<Object?>>{};
  int _n = 0;

  /// Claves de los `aplicar` mandados y sin contestar, también los que ya vencieron: ver [sinConfirmar].
  final _aplicando = <int, String>{};
  bool _extendiendo = false;

  /// Un pedido venció y desde entonces no llegó nada: no se le amontonan consultas.
  bool _trabado = false;

  /// Se pidió olvidar y no se confirmó: si el isolate termina, se le vuelve a pedir al que lo reemplaza.
  bool _olvidar = false;

  /// Si muere apenas arranca, la espera se duplica hasta [_esperaMax]; tras un rato andando bien vuelve a [_relanzarTras].
  Duration _espera;
  DateTime _lanzado = DateTime.now();
  Timer? _relanzar;
  bool _detenido = false;

  EstadoEjecutor _estado = {};
  Set<String> _pendientes = const {};
  bool _puedePausar = false;
  void Function()? _alCambiar;

  @override
  set alCambiar(void Function()? f) => _alCambiar = f;

  @override
  EstadoEjecutor get estado => _estado;

  @override
  Set<String> get pendientes => _pendientes;

  @override
  bool sinConfirmar(String clave) => _aplicando.containsValue(clave);

  @override
  bool get puedePausar => _puedePausar;

  Future<void> _lanzar(EstadoEjecutor? previo) async {
    _lanzado = DateTime.now();
    try {
      _isolate = await Isolate.spawn(_principal, ArranqueAcciones(_entrada.sendPort, _datos, previo, pendientes: _pendientes),
          debugName: 'acciones', onError: _errores.sendPort, onExit: _fin.sendPort, errorsAreFatal: false);
    } catch (e) {
      anotar('no se pudo lanzar el isolate de acciones: ${describir(e)}', name: 'acciones');
      _programar();
    }
  }

  void _programar() {
    if (_detenido) return;
    if (DateTime.now().difference(_lanzado) > const Duration(minutes: 5)) _espera = _relanzarTras;
    _relanzar = Timer(_espera, _relanzarYa);
    _espera = _espera * 2 < _esperaMax ? _espera * 2 : _esperaMax;
  }

  void _relanzarYa() {
    _relanzar?.cancel();
    _relanzar = null;
    // Nunca con null: con la app abierta no se recupera, se sigue con lo que estaba en curso.
    unawaited(_lanzar(_estado));
  }

  void _termino() {
    if (_detenido) return;
    _isolate = null;
    _puerto = null;
    _trabado = false;
    anotar('el isolate de acciones terminó: se vuelve a lanzar', name: 'acciones');
    _programar();
    // Lo que todavía no se le había mandado espera al próximo.
    final esperan = {for (final p in _enEspera) p.n};
    for (final n in _sinContestar.keys.where((n) => !esperan.contains(n)).toList()) {
      _sinContestar.remove(n)!.complete(null);
    }
  }

  void _recibir(Object? m) {
    _trabado = false;
    switch (m) {
      case _Listo():
        _puerto = m.puerto;
        _puedePausar = m.puedePausar;
        _estado = m.estado;
        _pendientes = m.pendientes;
        _aplicando.clear(); // los del isolate anterior: este estado ya dice en qué terminaron
        _enEspera
          ..forEach(_mandar)
          ..clear();
        if (_olvidar) _mandarOlvido();
        if (!_primero.isCompleted) _primero.complete();
        _alCambiar?.call();
      case _AvisoPausa():
        // Sólo se anota: el estado completo llega con la respuesta. Sirve si el isolate termina antes de mandarla.
        final actual = _estado[m.clave];
        final pausas = [
          if (actual?.tipo == TipoAccion.pausa)
            for (final x in actual!.pausas)
              if (x != m.pausa) x,
          if (m.abierta) m.pausa,
        ];
        if (pausas.isNotEmpty) {
          _estado = {..._estado, m.clave: (tipo: TipoAccion.pausa, accion: m.accion ?? actual!.accion, pausas: pausas)};
        } else if (actual?.tipo == TipoAccion.pausa) {
          _estado = {..._estado}..remove(m.clave);
        }
      case _Respuesta():
        _estado = m.estado;
        _pendientes = m.pendientes;
        _aplicando.remove(m.n);
        _alCambiar?.call();
        _sinContestar.remove(m.n)?.complete(m.valor);
    }
  }

  void _mandar(_Pedido p) {
    if (p.que == _Que.aplicar) _aplicando[p.n] = p.clave;
    _puerto!.send(p);
  }

  /// [siFalla] es lo que se contesta si el isolate termina, falla o no responde a tiempo.
  Future<T> _pedir<T extends Object>(_Que que, T siFalla, {String clave = '', TipoAccion? tipo, int? accion, bool vence = false}) async {
    if (_detenido) return siFalla;
    final p = _Pedido(++_n, que,
        clave: clave, tipo: tipo, accion: accion, venceMs: vence ? DateTime.now().add(_limite).millisecondsSinceEpoch : null);
    final c = _sinContestar[p.n] = Completer<Object?>();
    final plazo = Timer(_limite, () {
      anotar('El isolate de acciones no contestó a tiempo: ${que.name}', name: 'acciones');
      if (_puerto != null) _trabado = true;
      _enEspera.remove(p);
      _sinContestar.remove(p.n)?.complete(null);
    });
    _puerto == null ? _enEspera.add(p) : _mandar(p);
    final v = await c.future;
    plazo.cancel();
    return v is T ? v : siFalla;
  }

  static const Hecho _fallo = (resultado: Resultado.fallo, codigo: null);

  @override
  Future<Hecho> aplicar(String clave, TipoAccion t) => _pedir(_Que.aplicar, _fallo, clave: clave, tipo: t, vence: true);

  @override
  Future<Hecho> revertir(String clave, {int? accion}) => _pedir(_Que.revertir, _fallo, clave: clave, accion: accion);

  @override
  Future<HechoTodo> revertirTodo() {
    // Lo usa la salida: no hay tiempo de esperar el relanzamiento programado.
    if (_relanzar != null) _relanzarYa();
    return _pedir(_Que.revertirTodo, (sinDeshacer: {..._estado.keys, ..._pendientes}, codigo: null));
  }

  @override
  Future<Tocable> evaluar(String clave) async => _trabado ? Tocable.nunca : await _pedir(_Que.evaluar, Tocable.nunca, clave: clave);

  @override
  Future<RespuestaCierre> cerrar(String clave) =>
      _pedir(_Que.cerrar, (resultado: Resultado.fallo, ventanas: 0, procesos: 0, reanudado: false), clave: clave, vence: true);

  @override
  Future<Hecho> forzar(String clave) => _pedir(_Que.forzar, _fallo, clave: clave, vence: true);

  @override
  Future<bool> sigueAbierto(String clave) async => _trabado || await _pedir(_Que.sigueAbierto, true, clave: clave);

  @override
  void extender() {
    if (_extendiendo || _puerto == null) return;
    _extendiendo = true;
    // Sin plazo: hasta que conteste (o termine) no se le manda otro.
    final n = ++_n, c = _sinContestar[n] = Completer<Object?>();
    unawaited(c.future.then((_) => _extendiendo = false));
    _mandar(_Pedido(n, _Que.extender));
  }

  @override
  void olvidar() {
    _olvidar = true;
    if (_puerto != null) _mandarOlvido(); // si no, al quedar listo el próximo
  }

  void _mandarOlvido() => unawaited(_pedir(_Que.olvidar, false).then((ok) {
        if (ok) _olvidar = false;
      }));

  /// Termina el isolate sin relanzarlo (pruebas). La app no lo llama: vive lo que vive ella.
  Future<void> detener() async {
    _detenido = true;
    _relanzar?.cancel();
    final i = _isolate;
    if (i != null) {
      final fin = ReceivePort();
      i.addOnExitListener(fin.sendPort);
      i.kill(priority: Isolate.immediate);
      await fin.first.timeout(const Duration(seconds: 5), onTimeout: () => null);
    }
    for (final c in _sinContestar.values) {
      c.complete(null);
    }
    _sinContestar.clear();
    _entrada.close();
    _fin.close();
    _errores.close();
  }
}
