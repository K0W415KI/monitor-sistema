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
