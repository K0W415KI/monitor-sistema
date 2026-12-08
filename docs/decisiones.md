# Registro de decisiones

Cada entrada: fecha, decisión, motivo. Las más nuevas arriba.

## 2026-12-08 — Sensores

1. **Dejar de depender de HWiNFO.** Todo lo que Windows da sin administrador se lee directo (ver
   [investigación 11](investigacion/11-sin-hwinfo.md)); HWiNFO queda opcional y la app no lo abre sola.
   *Motivo:* pide administrador en cada arranque, es una dependencia externa y la mayoría de sus datos tienen fuente
   nativa.
2. **Los grados del procesador se leen con PawnIO, como opción** (tarea 1.S5). La app no lo empaqueta ni lo instala:
   si el usuario ya lo tiene, lo usa; si no, ofrece el enlace. Esto precisa la decisión 6 de la v2: «sin dependencias
   nativas de terceros» significa sin empaquetarlas; usar un componente que el usuario instaló por su cuenta está
   permitido.
   *Motivo:* ninguna API de usuario da los grados; un driver propio exige un certificado EV y una cuenta de Partner
   Center con costo anual, inviable para un proyecto personal sin presupuesto. El driver propio queda como idea
   (tarea 4.10).

## 2026-12-08 — Diseño visual

Detalle completo en el [documento de diseño](superpowers/specs/2026-12-08-interfaz-v2-design.md).

1. **Menú lateral con nombres** (estructura A, entre tres opciones maquetadas).
2. **Barra inferior de sólo texto, 18 px**, integrada a la ventana; color sólo en lo anómalo.
   *Motivo:* tiene que estar siempre, sin robar atención ni espacio.
3. **Íconos Material Symbols Rounded**, sumando el archivo de la fuente como asset.
4. **Textos en español neutro, sin voseo ni modismos**, todos en un solo archivo.
   *Motivo:* la app la pueden usar personas de cualquier país; el archivo único permite sumar inglés.
5. **Paleta «Grafito y amarillo»**, con tema oscuro y claro que sigue al de Windows.
   *Motivo:* el dueño la usa de día y de noche, de pasada, y quiere una herramienta técnica con grises neutros y color
   sólo cuando algo pide atención. Las advertencias van en naranja para no confundirse con el amarillo principal.

6. **No se publica ninguna versión hasta terminar la tanda 1.**
   *Motivo:* la v1 se actualiza sola con Velopack; una versión intermedia mostraría la ventana nueva a medio terminar.

7. **El documento de diseño queda aprobado** y manda sobre el backlog si alguna vez difieren.

## 2026-12-08 — Rumbo de la versión 2

1. **La app detecta y recomienda; el usuario decide.** Nunca cierra, pausa ni limpia nada por su cuenta.
   *Motivo:* cerrar o pausar un proceso puede hacer perder trabajo; el usuario es quien sabe qué está usando.

2. **No se implementa un «liberador de RAM».** Vaciar working sets o purgar la lista standby baja el número de
   memoria usada pero obliga a recargar páginas y suele empeorar el rendimiento (ver
   [investigación de memoria](investigacion/02-memoria.md)). Lo que se ofrece es detectar la presión real, señalar al
   culpable y dejar que el usuario baje su prioridad, lo pause o lo cierre.

3. **Para el calor y la batería, la acción principal es EcoQoS (modo eficiencia), no la prioridad.** Bajar la prioridad
   hace que el equipo responda, pero la CPU sigue al 100 % y no enfría (ver [investigación de CPU](investigacion/01-cpu.md)).

4. **Cerrar la ventana la oculta junto al reloj.** La app sigue vigilando y avisa con notificaciones de Windows.
   Una sola instancia. Todo en el runner C++, sin plugins de terceros
   (ver [bandeja y notificaciones](investigacion/04-bandeja-y-notificaciones.md)).

5. **Sin permisos de administrador por defecto.** Lo que los necesita (escaneo rápido del disco, limpieza de sistema,
   actuar sobre procesos elevados) se ofrece como «hacerlo como administrador» en el momento.

6. **Sin dependencias nativas de terceros** (se mantiene la política de la v1). Historial en archivos propios, no SQLite.

7. **Orden de trabajo (opción C):** primero el rediseño visual completo pensando en todo; después se construye por
   tandas: **inteligencia → rendimiento (CPU/RAM) → disco**. La inteligencia va primero porque genera las métricas
   que después sostienen las decisiones de las otras tandas. La interfaz nueva y la bandeja se construyen dentro de la
   tanda de inteligencia, porque la inteligencia tiene que verse y seguir vigilando con la app minimizada.

8. **La tanda de inteligencia incluye las capas 1 a 6** (historial, señales derivadas, líneas base, detección,
   culpables con explicación, proyecciones). Quedan para después la batería por proceso (necesita días de historial)
   y el aprendizaje de las decisiones del usuario (necesita las acciones de la tanda de rendimiento).

9. **Interfaz:** una sola ventana redimensionable, sin scroll, con una barra de estadísticas chica siempre visible abajo
   y toda la operación dentro de la ventana. Diseño visual con la skill ui-ux-pro-max.

10. **El proyecto es público.** Todo el trabajo (investigación, decisiones, backlog) queda documentado en el repo.
