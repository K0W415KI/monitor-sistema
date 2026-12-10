// Tipos de las acciones sobre programas. Sólo datos: cruzan entre el isolate de la interfaz y el de acciones.

/// Un proceso concreto: Windows reutiliza los `pid`, así que solo no identifica a nadie.
/// `creado` es el FILETIME de creación, como `Proc.creado`.
typedef IdProceso = ({int pid, int creado});

enum TipoAccion { eficiencia, pausa }

enum Origen { elegida, automatica }

/// Si se puede actuar sobre un proceso.
enum Tocable { si, nunca, requiereAdmin, terminado }

enum Resultado { bien, parcial, requiereAdmin, nunca, terminado, noSePudoAnotar, fallo }

/// Estado de EcoQoS de un proceso: el bit de velocidad de ejecución (0 o 1) de `ControlMask` y de `StateMask`.
/// (0, 0): decide Windows. (1, 1): modo eficiencia. (1, 0): el programa pidió no entrar nunca en ese modo.
typedef EstadoEco = ({int control, int estado});

/// Un proceso pausado y el handle que sostiene su pausa. Los handles son del programa, no del isolate: siguen valiendo
/// si el isolate de acciones se relanza.
typedef Pausa = ({IdProceso id, int handle});

/// Cuántas veces se hizo algo y cómo terminó (resultado → veces), para el reporte. Nunca dice sobre qué programa.
typedef ConteoAccion = ({String que, Origen origen, Map<String, int> resultados});

/// Lo que está en curso, por clave de programa. `pausas` queda vacía en modo eficiencia.
typedef EstadoEjecutor = Map<String, ({TipoAccion tipo, List<Pausa> pausas})>;
