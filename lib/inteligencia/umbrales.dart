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

  /// Historial persistente (investigación 10 §2): retención por nivel y ticks por bloque crudo (60 s, lo que se pierde
  /// en un corte).
  static const retencionCrudo = Duration(hours: 48);
  static const retencionMinuto = Duration(days: 30);
  static const retencionHora = Duration(days: 365);
  static const bloqueTicks = 30;

  /// Apps que se guardan en cada tick del bloque crudo: las de más CPU, más las que cambiaron de memoria privada en
  /// esta cantidad de MB o más desde su última fila guardada.
  static const appsTopHistorial = 10;
  static const cambioPrivHistorialMB = 32;

  /// Más que esto entre dos muestras es un hueco (suspensión, app cerrada).
  static const huecoHistorial = Duration(seconds: 10);
}
