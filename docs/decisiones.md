# Registro de decisiones

Cada entrada: fecha, decisión, motivo. Las más nuevas arriba.

## 2026-12-14 — Versión 2.3.0

1. **El celular lee el estado desde una API local de sólo lectura, apagada de fábrica.** Un `HttpServer` de Dart en el
   puerto 47811 con una clave aleatoria que viaja en el QR de vinculación.
   *Motivo:* no hace falta cuenta, nube ni servidor propio; los datos no salen de la red de la casa. Afuera de casa se
   llega con una VPN (Tailscale), que ya está permitida.
2. **Sin acciones desde el celular en esta versión.** Modo eficiencia, cerrar, apagar y suspender quedan en el backlog (7.1).
   *Motivo:* empezar con lo que no puede romper nada; las acciones necesitan confirmación y registro propios.
3. **Sólo direcciones privadas, de Tailscale y locales de IPv6, y un límite de 10 claves equivocadas por minuto.**
   *Motivo:* aunque alguien abra el puerto en el router por error, la app no responde a internet.
4. **Sin HTTPS.** *Motivo:* un certificado propio no lo valida ningún celular sin pasos extra; la red es local y la API
   no permite cambiar nada. Revisar si llegan las acciones (7.1).
5. **Dependencia nueva: `qr`** (Dart puro, BSD-3) para dibujar el código. La regla de firewall la crea Windows al
   preguntar; una regla automática queda en el backlog (7.3).

## 2026-12-13 — Versión 2.2.0

1. **La tarjeta gráfica tiene su propio umbral de grados: advertencia a 83 °C y crítico a 92 °C** [propuesta], en vez de los 75 /
   90 °C del procesador. Nunca se pinta de rojo, porque no hay un incidente de temperatura de GPU que lo respalde (spec §8).
   *Motivo:* una placa de video trabaja normal bastante más caliente que un procesador; con 75 °C cualquier juego la
   pondría en amarillo.
2. **En «Últimos 15 minutos» la GPU reemplaza a la CPU como segunda línea sólo si llegó al 20 % y superó a la CPU por 10
   puntos en la ventana.** El gráfico admite dos líneas y suma una leyenda.
   *Motivo:* tres líneas no se leen en ese tamaño, y el margen evita que la línea cambie de una lectura a otra.

## 2026-12-10 — Versión 2.1.0

Diseño completo: [acciones sobre programas](superpowers/specs/2026-12-10-acciones-design.md).

1. **La app actúa ella misma y anota cada cambio en un archivo** (`acciones.json`), antes de hacerlo. Al salir deshace todo; si
   falla, Windows reanuda lo pausado y el modo eficiencia se quita al volver a abrirla.
   *Motivo:* un proceso vigilante lo desharía al instante, pero estaría siempre abierto para un caso raro y leve. Con un tope de
   CPU por Job object, Windows no deja sacar al programa del job.
2. **El programa sobre el que se actúa es un dato aparte de la causa que se muestra.** En una fuga es siempre el que la tiene, y
   si la carga es repartida o de Windows no hay ninguno.
   *Motivo:* la causa explica y puede ser dudosa; frenar o cerrar a un programa que no corresponde es peor que no ofrecer nada.
3. **El modo automático no se incluye por ahora: la medición del modo eficiencia no fue concluyente y cuenta como «no
   alcanza».** La 2.1.0 sólo actúa con un clic, y sus textos no prometen menos calor, consumo ni más velocidad.
   Se midió el 2026-12-10 con `tool/medir_eficiencia.ps1` en un portátil Intel híbrido de 12 hilos, enchufado.
   Ninguna de las 12 repeticiones vale: los demás programas usaron entre 22 % y 55 % de la CPU, y el límite es 15 %.
   *Motivo:* el criterio pide 3 repeticiones válidas que coincidan. Hay que repetirla con el equipo desocupado.

   Normal → eficiencia, 60 s cada una (sólo orientativo, ninguna vale):

   | Carga | Rep. | Potencia (W) | Grados (°C) | Trabajo propio/s | Trabajo del otro/s | CPU de los demás (%) |
   |---|---|---|---|---|---|---|
   | media | 1 | 16,90 → 16,88 | 63,3 → 62,5 | 85.204 → 50.461 | — | 28 → 48 |
   | media | 2 | 16,74 → 16,79 | 60,7 → 61,5 | 65.801 → 46.736 | — | 53 → 54 |
   | media | 3 | 16,58 → 16,55 | 61,3 → 63,5 | 65.751 → 48.742 | — | 51 → 49 |
   | media | 4 | 16,29 → 16,43 | 59,9 → 61,8 | 67.504 → 47.671 | — | 51 → 52 |
   | media | 5 | 16,26 → 16,42 | 60,3 → 60,0 | 68.948 → 48.917 | — | 48 → 44 |
   | media | 6 | 16,20 → 16,27 | 58,9 → 59,9 | 69.476 → 44.996 | — | 46 → 55 |
   | llena | 1 | 16,24 → 15,97 | 59,3 → 58,5 | 94.569 → 49.277 | 8.420 → 9.666 | 27 → 53 |
   | llena | 2 | 16,12 → 16,14 | 59,2 → 58,3 | 94.625 → 54.780 | 8.403 → 10.637 | 28 → 49 |
   | llena | 3 | 16,13 → 16,05 | 58,7 → 58,5 | 103.803 → 75.245 | 9.162 → 12.359 | 23 → 32 |
   | llena | 4 | 16,58 → 16,37 | 59,5 → 59,3 | 106.508 → 73.186 | 9.427 → 12.362 | 22 → 34 |
   | llena | 5 | 16,90 → 16,85 | 60,6 → 59,6 | 109.852 → 74.842 | 9.638 → 12.718 | 22 → 35 |
   | llena | 6 | 16,97 → 16,80 | 60,5 → 59,8 | 103.213 → 71.683 | 9.123 → 12.213 | 26 → 38 |

   Lo que se vio, sin valor de prueba: la potencia y los grados casi no cambiaron (entre −1,7 % y +1,0 %; entre −1,0 y
   +2,2 °C), el programa frenado hizo entre 26 % y 48 % menos de trabajo y, con la CPU llena, el otro programa hizo entre
   15 % y 35 % más. La carga ajena no fue igual en los dos modos, así que la diferencia no se puede atribuir al modo.
   Los textos de la acción dejaron de decir «con menos energía», que esta medición no comprueba.
4. **No se toca nada de la carpeta de Windows, salvo unas pocas herramientas, ni los programas de seguridad conocidos.**
   *Motivo:* sólo con una lista de nombres, partes de Windows abiertas por la propia persona (SmartScreen, el ícono de
   seguridad, el inicio de sesión de cuentas) se podían pausar o cerrar.
5. **«Crear reporte» lleva el antes y el después de cada modo eficiencia y cada pausa.** Son promedios de los 60 s anteriores, de
   60 s con la acción y, si se deshizo, de 60 s después, dejando 10 s para que el equipo se acomode: CPU total, del programa y del
   resto, potencia, temperatura, frecuencia, si estaba enchufado y si el programa estaba en uso. Cada promedio dice cuántas
   muestras tiene, y lo que falta es «sin dato». Viven en memoria (las últimas 50) y los programas van numerados, sin nombre.
   *Motivo:* sirve para juntar casos de varios equipos y decidir si el modo automático vale la pena. Son casos de uso real y sin
   control, no una medición: lo que hagan los demás programas también mueve las cifras.

## 2026-12-10 — Versión 2.0.4

1. **El historial de cada 2 s se conserva 7 días** (antes 48 h). Son unos 40 MB como máximo.
   *Motivo:* la recalibración usa ese detalle; con 48 h, el lunes ya no quedaban los días de trabajo y había que copiarlos
   a mano.
2. **El proyecto tiene licencia MIT.** Los módulos de PawnIO (LGPL 2.1), su instalador y la fuente de íconos conservan la
   suya.

## 2026-12-10 — Versión 2.0.3

1. **Vista «Características» en Rendimiento, y tipo y velocidad de la memoria en el encabezado.** Los datos salen de la
   tabla SMBIOS (`GetSystemFirmwareTable`), que se lee una vez al abrir. No hace falta administrador ni WMI.
   *Motivo:* la app sólo mostraba el total de memoria. Los números de serie y el UUID que trae la tabla no se leen.
2. **La velocidad se muestra en MT/s**, como el Administrador de tareas. Con módulos distintos vale la del más lento. Si el
   firmware informa un código de fabricante que no se conoce, no se muestra.

## 2026-12-10 — Versión 2.0.2

1. **Las versiones se buscan en la descarga pública del último release** (`releases/latest/download`), no en la API de
   GitHub.
   *Motivo:* la API sin cuenta permite 60 consultas por hora por IP, compartidas con cualquier programa que salga por la
   misma. En un equipo con el cupo agotado, «Buscar ahora» daba error 403.
2. **La app baja siempre el paquete completo (unos 18 MB), nunca el delta.** El último release sólo trae el delta desde la
   versión anterior. Si un equipo saltea una versión, Velopack 1.2.161 se lo aplica igual y no comprueba el resultado:
   en la prueba 2.0.0 → 2.0.2 quedaron cinco archivos mal sin ningún error. `MaximumDeltasBeforeFallback` no sirve para
   evitarlo, porque esa versión lo ignora. El delta se sigue publicando para la 2.0.1 y anteriores, que buscan por la API
   y reciben la cadena entera.
3. **El error de búsqueda se muestra en palabras**; el original queda en el registro.

## 2026-12-10 — Versión 2.0.1

1. **El instalador oficial de PawnIO se incluye en el paquete** (`pawnio-instalador\PawnIO_setup.exe`, 2.2.0, sin
   modificar). Cambia el punto 3 de la 2.0.0 y el 2 de «Sensores». Nunca corre solo: Ajustes → Sensores → *Instalar
   PawnIO* explica qué es, pide confirmación y recién ahí sale el permiso de administrador. La app comprueba su SHA-256
   antes de abrirlo. El archivo no se versiona en el repo: lo baja `tool/publicar.ps1`, que comprueba SHA-256 y firma;
   en una compilación sin él, Ajustes ofrece el enlace a pawnio.eu. Desinstalar la app no quita PawnIO, porque otros
   programas pueden usarlo.
   *Motivo:* buscarlo en una web era el paso que más costaba. El autor permite redistribuirlo si no se modifica
   ([PawnIO.Setup#13](https://github.com/namazso/PawnIO.Setup/issues/13) y los términos del propio instalador). No se
   compila el driver: sin la firma de Microsoft, Windows no lo carga.
2. **La app guarda un registro de errores en el equipo**, junto al historial: `registro-app.log` y `registro-lector.log`,
   con tope de 256 KB cada uno y una copia anterior. Anota errores, cierres inesperados, fallas de sensores,
   actualizaciones y PawnIO. No lleva nombres de programas; las rutas (salvo las de Windows y las de la app), el
   usuario y el nombre del equipo se tapan al escribir. «Borrar historial» también lo borra.
   *Motivo:* la 2.0.0 mandaba los errores sólo al depurador: en la versión instalada se perdían.
3. **«Crear reporte» arma un `.zip` en Descargas y no envía nada.** Lleva el registro y un resumen del equipo (versiones,
   modelos, qué sensores respondieron, incidentes). Los nombres de programas van sólo si se marca la casilla. El botón de
   GitHub abre un issue vacío; adjuntar el archivo lo decide la persona, avisada de que el repo es público.
   *Motivo:* un envío automático exige un servidor o una clave dentro de la app, que cualquiera podría sacar.
4. **Los símbolos de cada versión publicada se guardan** en `.cache\simbolos\<versión>` (sólo en el equipo que publica).
   *Motivo:* el código va ofuscado; sin ellos, los rastros de error del registro no se pueden leer.

## 2026-12-09 — Versión 2.0.0

1. **HWiNFO deja de empaquetarse.** La 2.0.0 ya no trae la carpeta `hwinfo` de la v1 y la app nunca lo abre. Si el
   usuario lo tiene abierto con memoria compartida, se usan sólo sus grados del procesador.
   *Motivo:* pedía administrador en cada arranque y todo lo demás tiene fuente nativa (decisión 1 de «Sensores»).
2. **El lector de PawnIO es un helper propio, `monitor_sensores.exe`, con manifiesto `asInvoker`.** Se eleva con
   `runas` sólo cuando el usuario elige habilitar o quitar la lectura en Ajustes. Al habilitar se copia a
   `%ProgramFiles%\MonitorDelSistema\Sensores` y registra la tarea programada `\MonitorDelSistema\Sensores`, que lo
   arranca elevado al iniciar sesión, sin volver a pedir UAC. La app lo verifica por SHA-256 antes de lanzarlo y lee
   los grados por una memoria compartida en un espacio de nombres privado; la app sigue sin administrador.
   *Motivo:* una copia en `%ProgramFiles%` no la puede reemplazar un usuario sin administrador, y una tarea programada
   evita un servicio y un UAC en cada arranque.
3. **Los módulos de PawnIO se empaquetan, fijados.** `IntelMSR.bin` y `AMDFamily17.bin` de PawnIO.Modules 0.2.12,
   sin modificar, en `pawnio-modulos\` con `COPYING` (LGPL 2.1) y `LEEME.txt` (origen y SHA-256). El build, el script de
   publicación y el helper comprueban el SHA-256; el helper sólo carga un módulo que coincide. El controlador PawnIO
   sigue sin empaquetarse: el usuario lo instala desde pawnio.eu. El dueño aprobó descargarlos y distribuirlos.
   *Motivo:* con los módulos en el paquete, la lectura funciona con sólo instalar el controlador, sin depender de que
   los módulos ya estén en el equipo ni de una descarga en tiempo de ejecución. Fijarlos por hash evita cargar en el
   controlador un bytecode distinto del revisado.
4. **La 2.0.0 sale con los umbrales calibrados con días sintéticos** (tarea 1.17). La calibración con días reales sigue
   después de la release con `tool/replay.dart`, que sólo edita `lib/inteligencia/umbrales.dart`.

## 2026-12-08 — Sensores

1. **Dejar de depender de HWiNFO.** Todo lo que Windows da sin administrador se lee directo (ver
   [investigación 11](investigacion/11-sin-hwinfo.md)); HWiNFO queda opcional y la app no lo abre sola.
   *Motivo:* pide administrador en cada arranque, es una dependencia externa y la mayoría de sus datos tienen fuente
   nativa.
2. **Los grados del procesador se leen con PawnIO, como opción** (tarea 1.S5). La app no empaqueta ni instala el
   controlador PawnIO: si el usuario ya lo tiene, lo usa; si no, ofrece el enlace. Esto precisa la decisión 6 de la v2:
   «sin dependencias nativas de terceros» significa sin empaquetarlas; usar un componente que el usuario instaló por su
   cuenta está permitido. Los módulos de PawnIO (bytecode LGPL, no código nativo) sí se empaquetan, fijados por SHA-256
   (ver la entrada del 2026-12-09).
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
