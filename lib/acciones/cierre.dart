// Cerrar un programa (§3 del diseño): no se deshace, así que se evalúan todos sus procesos antes de tocar alguno, y sólo
// se actúa sobre los que están vivos en ese momento. Corre en el isolate de acciones.
import 'canal.dart' show RespuestaCierre;
import 'ejecutor.dart';
import 'modelo.dart';
import 'procesos.dart';

class Cierre {
  Cierre(this.procesos, this.ejecutor);
  final ControlProcesos procesos;
  final Ejecutor ejecutor;

  /// A quiénes se les pidió cerrar, por clave, hasta ver que terminaron.
  final _pedidos = <String, List<IdProceso>>{};

  /// WM_CLOSE a las ventanas visibles. Un programa en pausa no lo atendería: antes se lo reanuda, y ya no vuelve a la pausa.
  /// Si no tiene ventanas no hay qué pedirle, y queda en pausa.
  RespuestaCierre pedir(String clave) {
    final (resultado, vivos) = _vivos(clave);
    if (resultado != Resultado.bien) return (resultado: resultado, ventanas: 0, procesos: 0, reanudado: false);
    final enPausa = ejecutor.estado[clave]?.tipo == TipoAccion.pausa;
    if (enPausa) {
      if (procesos.ventanas(vivos) == 0) return (resultado: Resultado.bien, ventanas: 0, procesos: vivos.length, reanudado: false);
      ejecutor.revertir(clave);
    }
    return (resultado: Resultado.bien, ventanas: procesos.pedirCierre(vivos), procesos: vivos.length, reanudado: enPausa);
  }

  /// Termina los procesos sin avisarles. El que se cerró solo en el medio no cuenta como falla.
  Resultado forzar(String clave) {
    final (resultado, vivos) = _vivos(clave);
    if (resultado != Resultado.bien) return resultado;
    var mal = 0;
    for (final p in vivos) {
      if (procesos.terminar(p)) continue;
      final codigo = procesos.ultimoError;
      if (procesos.evaluar(p) == Tocable.terminado) continue;
      ejecutor.anotarCodigo(codigo);
      mal++;
    }
    if (mal == 0) return Resultado.bien;
    return mal == vivos.length ? Resultado.fallo : Resultado.parcial;
  }

  /// true también si no se puede saber.
  bool sigueAbierto(String clave) {
    final ids = procesos.deClave(clave);
    if (ids == null) return true;
    // Que falte en la lista no prueba que terminó: puede no haberse leído su ruta.
    final sigue = {...ids, ...?_pedidos[clave]}.any((p) => procesos.evaluar(p) != Tocable.terminado);
    if (!sigue) _pedidos.remove(clave);
    return sigue;
  }

  (Resultado, List<IdProceso>) _vivos(String clave) {
    final examen = ejecutor.examinar(clave);
    if (examen == null) return (Resultado.fallo, const []);
    final (tocable, vivos) = examen;
    if (tocable == Tocable.si) _pedidos[clave] = vivos;
    final resultado = switch (tocable) {
      Tocable.si => Resultado.bien,
      Tocable.nunca => Resultado.nunca,
      Tocable.requiereAdmin => Resultado.requiereAdmin,
      Tocable.terminado => Resultado.terminado,
    };
    return (resultado, vivos);
  }
}
