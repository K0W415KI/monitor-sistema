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

  /// Líneas base (06-estadistica-streaming): apps con línea base propia (las de más consumo).
  static const appsConBase = 30;

  /// Constante de tiempo de la EWMA robusta [propuesta].
  static const tauBase = Duration(minutes: 30);

  /// Shrinkage por contexto y franja: peso (minutos) de la media global.
  static const shrinkN0 = 30.0;

  /// «Aprendiendo»: mínimo y máximo de horas observadas, franjas cubiertas y minutos para cubrir una franja.
  static const aprendizajeMinHoras = 24;
  static const aprendizajeMaxHoras = 72;
  static const franjasCubiertas = 24;
  static const minutosFranjaCubierta = 30.0;

  /// Horas de DDSketch que se guardan por serie (7 días).
  static const horasSketch = 168;

  /// Pisos de σ por serie (CPU y memoria en puntos, temperatura en °C, potencia en W, fallos duros por s, privados en MB).
  static const pisoSigma = {'cpu': 0.5, 'commit': 0.5, 'memStall': 0.5, 'potencia': 0.5, 'temp': 1.0, 'hardRate': 50.0, 'priv': 16.0};

  /// CPU (%) sobre la que una app cuenta como activa (fracción activa).
  static const appActivaCpu = 0.5;

  /// Un hueco entre muestras mayor que esto (suspensión, cierre) no se cuenta como tiempo observado: vale intervaloDefecto.
  static const huecoMaxBase = Duration(minutes: 5);

  /// Tope de minutos por bin de contexto y franja: al pasarlo, el bin se reescala y olvida lo más viejo.
  static const topeMinutosBin = 600.0;

  /// Calentamiento de la EWMA robusta: hasta juntar estos datos, media de Welford sin recorte.
  static const calentamientoBase = Duration(minutes: 30);

  /// Elección de apps con línea base: constante de la EWMA de consumo, tiempo seguido en el top para entrar, protección
  /// de las ya elegidas (vista hace poco o con base larga) y ventaja en el ranking de las que ya tienen base.
  static const tauSeleccionApps = Duration(minutes: 5);
  static const admisionApp = Duration(minutes: 3);
  static const protegidaVista = Duration(minutes: 30);
  static const protegidaBaseMin = 60.0;
  static const ventajaIncumbente = 1.5;

  /// Cubos máximos por DDSketch horario (techo ~1 KB por hora y serie).
  static const maxCubosSketch = 128;
}
