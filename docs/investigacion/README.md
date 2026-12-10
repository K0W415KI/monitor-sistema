# Investigación

Once investigaciones hechas el 2026-12-08. Las diez primeras, antes de diseñar la versión 2: las cinco primeras exploran
qué se puede hacer en Windows; las cinco siguientes buscan respaldo científico para la capa de inteligencia. La 11 evalúa
cómo leer los sensores sin HWiNFO.

| # | Tema | Para qué tanda |
|---|---|---|
| 01 | [CPU: detección de sobrecarga y acciones](01-cpu.md) | Rendimiento |
| 02 | [Memoria: presión real, culpables y por qué no «liberar RAM»](02-memoria.md) | Rendimiento |
| 03 | [Disco: métricas de rendimiento, análisis de espacio y limpieza](03-disco.md) | Disco |
| 04 | [Bandeja, cerrar = ocultar y notificaciones con botones](04-bandeja-y-notificaciones.md) | Interfaz |
| 05 | [Ideas de papers (probadas y experimentales)](05-ideas-de-papers.md) | Todas |
| 06 | [Estadística en streaming, líneas base y anomalías](06-estadistica-streaming.md) | Inteligencia |
| 07 | [Proyección y tiempo hasta agotarse](07-proyeccion.md) | Inteligencia |
| 08 | [Paginación, gestión de memoria y planificación](08-paginacion-y-planificacion.md) | Inteligencia |
| 09 | [Ranking, atribución, causa raíz y aprendizaje](09-ranking-atribucion-aprendizaje.md) | Inteligencia |
| 10 | [Almacenamiento de series y visualización](10-almacenamiento-y-visualizacion.md) | Inteligencia + Interfaz |
| 11 | [Dejar de depender de HWiNFO](11-sin-hwinfo.md) | Sensores |

## Cómo leer las citas

- Las fuentes con enlace se comprobaron en la web al hacer la investigación.
- **[NV]** = no verificado en esa sesión (dato de memoria o de fuente secundaria). Hay que confirmarlo antes de
  apoyarse en él.
- **[propuesta]** = número o fórmula propuesta para esta app, sin medir todavía. Todos los umbrales se calibran con
  datos reales del equipo (ver la tarea de calibración en el [backlog](../backlog.md)).
- Offsets de estructuras no documentadas (`SYSTEM_PROCESS_INFORMATION`, etc.) son de x64 y salen de Geoff Chappell y
  phnt; se verifican con una prueba antes de usarlos.
