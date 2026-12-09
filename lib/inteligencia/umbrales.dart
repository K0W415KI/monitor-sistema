// Constantes de umbrales y topes del análisis. Cada tarea agrega las suyas; no se duplican en otros archivos.

abstract final class U {
  /// Apps que se conservan por tick: unión de los mejores por cada criterio, con este tope total.
  static const topKCpu = 20;
  static const topKPriv = 20;
  static const topKDuros = 10;
  static const topKIo = 10;
  static const maxApps = 40;

  /// Un proceso que termina con menos vida que esto genera un evento (procesos efímeros).
  static const vidaCorta = Duration(seconds: 30);

  /// Presión térmica: una muestra está limitada con límite de rendimiento por debajo de este % y carga de CPU desde el otro.
  static const limiteFreno = 95;
  static const cargaFreno = 50;

  /// Muestras de la ventana de presión (30 s a 2 s) y de la de grados sostenidos (20 s).
  static const ventanaPresion = 15;
  static const ventanaTemp = 10;

  /// Grados desde los que la presión es elevada; frenando es TjMax menos el margen (TjMax supuesto si no se conoce).
  static const tempElevada = 85;
  static const tjMaxSupuesto = 100;
  static const margenFreno = 10;

  /// Muestras seguidas con calor de [tempElevada] o más para pasar a elevada.
  static const muestrasTibia = 3;
}
