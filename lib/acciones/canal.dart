// Lo que la interfaz le puede pedir al isolate de acciones, y una versión simulada que no toca ningún proceso.
import 'modelo.dart';

/// Con [resultado] distinto de `bien` no se le pidió nada a nadie. `ventanas`: cuántas recibieron el pedido de cierre.
typedef RespuestaCierre = ({Resultado resultado, int ventanas, int procesos});

/// Ningún pedido lanza ni queda sin contestar: si el isolate no responde a tiempo, vuelve `fallo`, o lo que menos promete
/// (no se puede tocar, sigue abierto).
abstract interface class CanalAcciones {
  Future<Resultado> aplicar(String clave, TipoAccion t);
  Future<Resultado> revertir(String clave);
  Future<void> revertirTodo();
  Future<Tocable> evaluar(String clave);

  /// Pide el cierre a las ventanas del programa; si estaba en pausa, antes lo reanuda.
  Future<RespuestaCierre> cerrar(String clave);
  Future<Resultado> forzar(String clave);
  Future<bool> sigueAbierto(String clave);

  /// En cada muestra. No se acumula: con uno sin contestar no se manda otro.
  void extender();

  /// «Borrar historial»: tope y «Deshacer» del día. Lo que falte deshacer queda.
  void olvidar();

  /// false mientras no se sabe.
  bool get puedePausar;

  /// Lo que está en curso, según lo último que avisó el isolate.
  EstadoEjecutor get estado;

  /// Se llama cuando pudo cambiar [estado] o [puedePausar], antes de contestar el pedido que lo causó.
  set alCambiar(void Function()? f);
}

/// Con MONITOR_SIMULAR: nunca actúa sobre un programa, pero contesta y recuerda como si lo hiciera.
class CanalSimulado implements CanalAcciones {
  final EstadoEjecutor _estado = {};
  void Function()? _alCambiar;

  @override
  set alCambiar(void Function()? f) => _alCambiar = f;

  @override
  EstadoEjecutor get estado => {..._estado};

  @override
  bool get puedePausar => true;

  @override
  Future<Resultado> aplicar(String clave, TipoAccion t) async {
    _estado[clave] = (tipo: t, pausas: const []);
    _alCambiar?.call();
    return Resultado.bien;
  }

  bool _quitar(String clave) {
    final estaba = _estado.remove(clave) != null;
    if (estaba) _alCambiar?.call();
    return estaba;
  }

  @override
  Future<Resultado> revertir(String clave) async => _quitar(clave) ? Resultado.bien : Resultado.terminado;

  @override
  Future<void> revertirTodo() async {
    _estado.clear();
    _alCambiar?.call();
  }

  @override
  Future<Tocable> evaluar(String clave) async => Tocable.si;

  @override
  Future<RespuestaCierre> cerrar(String clave) async {
    _quitar(clave);
    return (resultado: Resultado.bien, ventanas: 1, procesos: 1);
  }

  @override
  Future<Resultado> forzar(String clave) async {
    _quitar(clave);
    return Resultado.bien;
  }

  @override
  Future<bool> sigueAbierto(String clave) async => false;

  @override
  void extender() {}

  @override
  void olvidar() {}
}
