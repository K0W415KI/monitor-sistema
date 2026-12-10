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
