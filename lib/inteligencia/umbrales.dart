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

  /// Muestras que entran en la ventana de las señales derivadas (30 s a 2 s por muestra).
  static const ventanaSenales = 15;

  /// Latencia por operación (s) cuando el disco no la informa, según el bus.
  static const latenciaPorBus = {'nvme': 0.0001, 'sata': 0.0005};
  static const latenciaOtroBus = 0.008;

  /// Cola del procesador por núcleo y utilización p90 (%) sobre las que hay saturación de CPU.
  static const colaPorCpuSatura = 2.0;
  static const cpuP90Satura = 90.0;

  /// Tope de R_i (espera de páginas / cómputo); evita valores infinitos o enormes.
  static const rMax = 1000.0;

  /// Intervalo (s) cuando no se puede medir entre dos muestras.
  static const intervaloDefecto = 2.0;
}
