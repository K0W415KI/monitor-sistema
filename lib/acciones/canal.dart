// Lo que la interfaz le puede pedir al isolate de acciones, y una versión simulada que no toca ningún proceso.
import 'modelo.dart';

/// Con [resultado] distinto de `bien` no se le pidió nada a nadie. `ventanas`: cuántas recibieron el pedido de cierre.
/// `reanudado`: estaba en pausa, y hubo que reanudarlo para que lo atienda.
typedef RespuestaCierre = ({Resultado resultado, int ventanas, int procesos, bool reanudado});

/// `sinDeshacer`: claves de los programas que no quedaron como estaban, o que no se sabe. `codigo`, como en [Hecho].
typedef HechoTodo = ({Set<String> sinDeshacer, int? codigo});

/// Ningún pedido lanza ni queda sin contestar: si el isolate no responde a tiempo, vuelve `fallo`, o lo que menos promete
/// (no se puede tocar, sigue abierto).
abstract interface class CanalAcciones {
  Future<Hecho> aplicar(String clave, TipoAccion t);

  /// Con [accion] (la de [estado]), sólo si sigue siendo esa; si no, `terminado`.
  Future<Hecho> revertir(String clave, {int? accion});
  Future<HechoTodo> revertirTodo();
  Future<Tocable> evaluar(String clave);

  /// Pide el cierre a las ventanas del programa; si estaba en pausa y tiene alguna, antes lo reanuda.
  Future<RespuestaCierre> cerrar(String clave);
  Future<Hecho> forzar(String clave);
  Future<bool> sigueAbierto(String clave);

  /// En cada muestra. No se acumula: con uno sin contestar no se manda otro.
  void extender();

  /// «Borrar historial»: tope y «Deshacer» del día. Lo que falte deshacer queda.
  void olvidar();

  /// false mientras no se sabe.
  bool get puedePausar;

  /// Lo que está en curso, según lo último que avisó el isolate.
  EstadoEjecutor get estado;

  /// Programas que ya no están en curso, con algo que todavía no se pudo deshacer.
  Set<String> get pendientes;

  /// Se mandó aplicar algo a ese programa y todavía no se sabe en qué terminó, aunque el pedido ya se haya dado por
  /// fallido: puede hacerse igual.
  bool sinConfirmar(String clave);

  /// Se llama cuando pudo cambiar [estado] o [puedePausar], antes de contestar el pedido que lo causó.
  set alCambiar(void Function()? f);
}

/// Con MONITOR_SIMULAR: nunca actúa sobre un programa, pero contesta y recuerda como si lo hiciera.
class CanalSimulado implements CanalAcciones {
  final EstadoEjecutor _estado = {};
  int _accion = 0;
  void Function()? _alCambiar;

  @override
  set alCambiar(void Function()? f) => _alCambiar = f;

  @override
  EstadoEjecutor get estado => {..._estado};

  @override
  Set<String> get pendientes => const {};

  @override
  bool sinConfirmar(String clave) => false;

  @override
  bool get puedePausar => true;

  static const Hecho _bien = (resultado: Resultado.bien, codigo: null);

  @override
  Future<Hecho> aplicar(String clave, TipoAccion t) async {
    if (_estado[clave]?.tipo != t) _estado[clave] = (tipo: t, accion: ++_accion, pausas: const []);
    _alCambiar?.call();
    return _bien;
  }

  bool _quitar(String clave) {
    final estaba = _estado.remove(clave) != null;
    if (estaba) _alCambiar?.call();
    return estaba;
  }

  @override
  Future<Hecho> revertir(String clave, {int? accion}) async {
    final esa = accion == null || _estado[clave]?.accion == accion;
    return esa && _quitar(clave) ? _bien : (resultado: Resultado.terminado, codigo: null);
  }

  @override
  Future<HechoTodo> revertirTodo() async {
    _estado.clear();
    _alCambiar?.call();
    return (sinDeshacer: const <String>{}, codigo: null);
  }

  @override
  Future<Tocable> evaluar(String clave) async => Tocable.si;

  @override
  Future<RespuestaCierre> cerrar(String clave) async {
    final enPausa = _estado[clave]?.tipo == TipoAccion.pausa;
    _quitar(clave);
    return (resultado: Resultado.bien, ventanas: 1, procesos: 1, reanudado: enPausa);
  }

  @override
  Future<Hecho> forzar(String clave) async {
    _quitar(clave);
    return _bien;
  }

  @override
  Future<bool> sigueAbierto(String clave) async => false;

  @override
  void extender() {}

  @override
  void olvidar() {}
}
