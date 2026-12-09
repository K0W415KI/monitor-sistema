import '../inteligencia/umbrales.dart';
import '../modelo.dart';

/// Presión térmica sin grados: se deduce del límite de rendimiento (`% Performance Limit`) y sus banderas, sólo cuando
/// el procesador está trabajando (con poca carga, un límite bajo es ahorro de energía, no freno). Con grados o zona
/// térmica los usa de refuerzo. Sin ninguna de las tres señales, siempre normal.
class EvaluadorPresion {
  final _limitadas = <bool>[];
  final _calientes = <bool>[];
  Presion _estado = Presion.normal;
  int _tibias = 0;

  Presion agregar({required double cpu, double? limiteRend, int? flags, double? cpuTemp, double? tjMax, double? zonaC}) {
    final hayLimite = limiteRend != null || flags != null;
    final limitada = hayLimite && cpu >= U.cargaFreno && ((limiteRend ?? 100) < U.limiteFreno || (flags ?? 0) != 0);
    final caliente = cpuTemp != null && cpuTemp >= (tjMax ?? U.tjMaxSupuesto) - U.margenFreno;
    _limitadas.add(limitada);
    _calientes.add(caliente);
    if (_limitadas.length > U.ventanaPresion) _limitadas.removeAt(0);
    if (_calientes.length > U.ventanaTemp) _calientes.removeAt(0);

    final fraccion = _limitadas.where((x) => x).length / U.ventanaPresion;
    final sostenida = _calientes.length == U.ventanaTemp && _calientes.every((x) => x);
    final tibia = (cpuTemp != null && cpuTemp >= U.tempElevada) || (zonaC != null && zonaC >= U.tempElevada);
    _tibias = tibia ? _tibias + 1 : 0;

    var nuevo = Presion.normal;
    // Bandas de histéresis: se entra a frenando con 50 % limitada y se sale por debajo de 40 %; el calor de 85 °C o más
    // debe sostenerse tres muestras seguidas para subir a elevada.
    if (fraccion >= 0.5 || sostenida || (_estado == Presion.frenando && fraccion >= 0.4)) {
      nuevo = Presion.frenando;
    } else if (fraccion >= 0.2 || _tibias >= U.muestrasTibia) {
      nuevo = Presion.elevada;
    } else if (_estado != Presion.normal && fraccion >= 0.1) {
      // Histéresis: sólo vuelve a normal con menos de 10 % limitada en toda la ventana.
      nuevo = Presion.elevada;
    }
    return _estado = nuevo;
  }
}
