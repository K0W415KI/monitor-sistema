# Acciones sobre los programas que saturan el equipo

Diseño de la primera parte de la tanda 2 ([backlog](../../backlog.md), 2.1 a 2.4). Completa el
[diseño de la interfaz](2026-12-08-interfaz-v2-design.md) (§7.2 y §9), que ya reserva el lugar de los botones.
Investigación: [CPU](../../investigacion/01-cpu.md), [memoria](../../investigacion/02-memoria.md),
[notificaciones](../../investigacion/04-bandeja-y-notificaciones.md).

## 1. Para qué

Cuando un programa satura el equipo, el procesador calienta, la batería dura menos y todo responde mal. Hoy la app dice
cuál es el programa; para hacer algo hay que abrir el Administrador de tareas. Con esto se resuelve desde el aviso o
desde el incidente y, si el dueño lo activa, la app lo hace sola cuando él no está atento.

**Objetivos**
- Resolver un incidente con un clic, y deshacerlo con otro.
- Modo automático opcional que sólo hace cosas reversibles.
- Que ningún programa quede alterado por culpa de la app: ni al salir, ni si la app falla.

**Fuera de esta parte**
- Aprender de las decisiones y batería por programa (2.5 y 2.6: segunda parte).
- Reglas fijas por programa, tope de CPU, afinidad, vaciar la memoria de un programa.
- Actuar sobre programas abiertos como administrador, servicios o de otros usuarios.
- Botones en la tabla de Procesos (sólo se marca ahí lo que está en curso).

**Sería un fracaso que** la app cierre, pause o frene algo sin que se entienda por qué, que entre en un ciclo de poner y
sacar, o que prometa un resultado que no midió.

## 2. Formas consideradas

| Forma | Resultado |
|---|---|
| **A. La app actúa y anota cada cambio en un archivo** | **Elegida por el dueño.** Sin procesos extra ni permisos. Si la app falla, el modo eficiencia queda puesto hasta que se vuelve a abrir. |
| B. Un proceso vigilante que revierte al instante | Otro proceso siempre abierto, para un caso raro y de consecuencia leve. |
| C. Tope de CPU con Job objects | Windows no deja sacar el programa del job, y puede fallar con navegadores. |

Cuánto decide la app: el dueño eligió **«sola, con lo que se puede deshacer»** sobre «sólo con clic» y «reglas por
programa».

## 3. Las acciones

Una acción se aplica a **todos los procesos del programa**: los que comparten `clave` (imagen y ruta), la misma agrupación
que ya muestra la app. Un ejecutable distinto abierto por ese programa no se toca.

Cada programa tiene **una sola acción a la vez**. Al elegir otra, primero se revierte la anterior. «Reanudar» lo deja como
estaba antes de toda acción.

| Acción | Qué hace | Se deshace | Cuándo se ofrece |
|---|---|---|---|
| **Modo eficiencia** | EcoQoS (`ProcessPowerThrottling`, velocidad de ejecución). No cambia la prioridad | Sí | CPU y temperatura. Botón principal |
| **Pausar / Reanudar** | `NtCreateProcessStateChange` + `NtChangeProcessState` | Sí | CPU y temperatura. Pide confirmación: «Su ventana no va a responder hasta reanudar». Si Windows no tiene esas funciones (Windows 10), el botón no aparece |
| **Ignorar 1 h** | No avisa por ese tipo de incidente y ese programa durante una hora, aunque pase a crítico, y el modo automático tampoco actúa sobre él. El incidente se sigue viendo. Si la causa pasa a ser otro programa, se avisa. Sin un programa identificado, vale para el tipo entero. No se guarda al cerrar la app | Vence solo | Todos los de Rendimiento |
| **Cerrar** | `WM_CLOSE` a sus ventanas visibles. Si a los 5 s sigue abierto, ofrece «Forzar cierre» (`TerminateProcess`) con otra confirmación. Sin ventanas, va directo a esa segunda confirmación | No | Todos los que tienen un programa identificado. En memoria y fuga, es el único botón de solución |

**Memoria y fuga de memoria:** ni el modo eficiencia ni pausar la liberan. Se muestran Ignorar y Cerrar, con el texto
«Lo que libera memoria es cerrar el programa, o documentos y pestañas dentro de él».

### Sobre qué programa actúan

El programa de las acciones es un dato propio del incidente (`objetivo`: clave y nombre), aparte de la causa que se muestra:

| Situación | Programa de las acciones | Botón en el aviso | Automático |
|---|---|---|---|
| Causa clara | La causa | Sí | Sí, con las reglas de §4 |
| Fuga de memoria | **Siempre el de la fuga**, aunque otro programa encabece el crecimiento | No | No |
| El que más consume es el que se está usando, sin causa atribuida | Ese, si tiene la mitad o más del consumo | No | No |
| Compilación | El compilador que más consume | No | No |
| Carga repartida, Defender, Windows Update, indexación | Ninguno: sólo Ignorar | No | No |

La tarjeta y los botones nombran siempre al programa («Cerrar Chrome»), y la confirmación lo repite. Si el objetivo cambia
con una confirmación abierta, la confirmación sigue siendo sobre el que nombró.

**Comprobado el 2026-12-10** en Windows 11, sin administrador, sobre un proceso propio: el modo eficiencia se pone, se lee
y se revierte; los procesos hijos no lo heredan; en pausa el proceso pasa de un núcleo entero a 0 %; al soltar el handle
sigue solo. **No está demostrado cuánto ayuda:** dos mediciones con el equipo ocupado por otros procesos no dieron una
diferencia clara. Por eso la medición de §9 va primero, y hasta entonces ningún texto promete un resultado.

### Programas que nunca se tocan

- Procesos críticos (`IsProcessCritical`) y protegidos (`ProcessProtectionLevelInfo`).
- De otra sesión, de otro usuario o elevados.
- Los de esta lista, por nombre: `system`, `registry`, `memory compression`, `secure system`, `lsass`, `services`,
  `svchost`, `csrss`, `wininit`, `winlogon`, `smss`, `dwm`, `explorer`, `audiodg`, `fontdrvhost`, `sihost`, `ctfmon`,
  `taskmgr`, `startmenuexperiencehost`, `shellexperiencehost`, `searchhost`, `textinputhost`, `applicationframehost`,
  `runtimebroker`, `vmmem`, `vmmemwsl`, `vmcompute`, `hwinfo64`, `hwinfo32`, la app y su lector.
- Todo lo que corre desde la carpeta de Windows, por su ruta real, salvo una lista corta de herramientas de la persona
  (`herramientasDeWindows`: PowerShell, la consola, el Bloc de notas…). Si no se puede leer la ruta, tampoco se toca.
- Lo instalado en la carpeta de un programa de seguridad conocido (`carpetasDeSeguridad`) o en la de WSL.
- Las demás partes de Windows y los programas de seguridad más comunes, por nombre (`imagenesIntocables`).
- Las cargas conocidas del sistema (`cargas_conocidas.dart`), salvo los compiladores.

Si un proceso del programa no se puede tocar (crítico, protegido o de la lista), no se toca ninguno. Si lo que falla es el
permiso, los botones de acción aparecen deshabilitados con «Requiere administrador».

## 4. Modo automático

Interruptor en Ajustes → Notificaciones: **«Actuar solo ante sobrecargas»**, con la descripción «Pone en modo eficiencia
al programa que satura el equipo, si no lo estás usando. Se puede deshacer». **Viene apagado.** Sólo usa el modo
eficiencia.

**Actúa si se cumple todo:**
1. Incidente crítico de CPU o temperatura, con causa y confianza alta, que no es carga repartida ni esperada.
2. El programa se puede tocar (§3).
3. No está en primer plano ni lo estuvo en los últimos 60 s.
4. No está reproduciendo ni grabando audio (cubre llamadas y música).
5. No hay ninguna aplicación en pantalla completa.
6. El dueño no deshizo una acción automática sobre ese programa desde las 00:00 de ese día, ni lo ignoró (§3).

Si al abrirse el incidente falta alguna, se vuelve a comprobar mientras siga abierto.

**Se revierte cuando pasa lo primero de esto:**
- El incidente terminó **y** el programa lleva 2 minutos por debajo del 10 % de la CPU total. Sin la segunda condición,
  al enfriarse se revertiría, volvería a calentar y entraría en un ciclo.
- El programa pasa a primer plano. Si se deja de usar y el incidente sigue, vale de nuevo la regla 3.
- El programa empieza a usar audio.
- El dueño toca «Deshacer», apaga el interruptor, sale de la app o cierra la sesión.

**Tope:** 3 veces por programa en una hora. Después sólo avisa, hasta la hora siguiente. El tope y los «Deshacer» del día
sobreviven a un reinicio de la app.

Una acción **elegida por el dueño** no se revierte sola: dura hasta que la deshace, el programa se cierra o la app sale.
Si elige una acción sobre un programa que ya estaba en modo automático, pasa a ser suya.

## 5. Qué se ve

**Aviso cuando actúa sola.** Reemplaza al aviso anterior de ese incidente y no cuenta para el máximo de uno cada 5 minutos.
Respeta los avisos desactivados, el nivel mínimo, la pausa y «no molestar», y no sale si la ventana tiene el foco. En
todos esos casos igual actúa, y queda a la vista en la ventana y en el menú del ícono:

```
Uso de CPU alto
Se puso HandBrake en modo eficiencia.
[ Deshacer ]   [ Ver detalles ]
```

**Aviso de un incidente cuando no actúa sola:** suma el botón sugerido, que se ejecuta sin abrir la ventana.

```
Uso de CPU alto
HandBrake usa el 78 %.
[ Modo eficiencia ]   [ Ver detalles ]
```

En memoria el aviso sólo trae «Ver detalles»: cerrar exige confirmar en la ventana.

**Vigencia de los botones:** los avisos quedan horas en el centro de notificaciones. «Modo eficiencia» sólo actúa si sigue
abierto el mismo incidente (tipo y hora de inicio) con el mismo programa; «Deshacer», si esa misma acción sigue en curso. Si
no, abre la ventana y dice que ya no corresponde.

**Incidente:** la tarjeta «Acciones» a la derecha de «Causa probable», como en la
[maqueta](../../diseno/v2/rendimiento.png). Con una acción en curso, el botón pasa a «Quitar modo eficiencia» o
«Reanudar», con una línea: «En modo eficiencia desde 14:02 · automático».

**Lo que está en curso**, aunque el incidente haya terminado: una línea en Rendimiento, visible en todas sus vistas.

```
HandBrake en modo eficiencia desde 14:02 · automático                     [ Deshacer ]
```

Con más de una: «3 programas con cambios» y «Deshacer todo». En Procesos, una píldora «Eficiencia» o «En pausa» junto al
nombre. En el menú del ícono, «Deshacer todo», sólo si hay algo en curso.

**Resultados:** si alguna acción falla, dice qué pasó y qué se puede hacer. Textos en español neutro, sin voseo, en
`textos.dart`. Sin scroll y sin desbordes en los tamaños que ya cubren las pruebas.

## 6. Cómo se garantiza el «Deshacer»

- **Antes** de cambiar un proceso se guarda su estado de EcoQoS en `acciones.json`, junto al historial, con
  `pid` + hora de creación y lo que la app va a poner. El archivo no lleva nombres de programas:
  para el tope y los «Deshacer» del día los identifica con una huella de su `clave`.
- Justo antes de actuar o revertir se vuelve a comprobar `pid` + hora de creación: Windows reutiliza los números.
- Deshacer se intenta siempre, aunque el programa haya pasado a ser de los que nunca se tocan.
- Al revertir, sólo se toca lo que sigue como lo dejó la app. Si el programa u otra herramienta lo cambió, se respeta.
- Los procesos nuevos con la misma `clave` también reciben la acción, a más tardar en la lectura siguiente.
- **Al salir** (menú, actualización, cierre de sesión) se revierte todo antes de terminar, dentro del tiempo que ya tiene
  el guardado al salir.
- **Si la app falla:** lo pausado sigue solo, porque Windows lo reanuda al cerrarse el handle. El modo eficiencia se
  revierte al volver a abrir la app, antes de leer el primer dato.
- **Si falla sólo el isolate del lector**, que la app relanza: no se pierde ningún estado ni queda nada en pausa sin
  dueño. Quien guarda los handles de las pausas no puede ser ese isolate.
- «Borrar historial» borra de `acciones.json` el tope y los «Deshacer» del día, pero no lo que falte revertir.

## 7. Detección y registro

- Con una acción en curso, las líneas base de ese programa no aprenden: si no, tomarían el uso frenado como normal.
- Cada acción queda en el registro local con tipo, origen (`automático` o `elegida`), resultado y código de error, **sin
  el nombre del programa**. El reporte suma cuántas hubo de cada tipo.
- El lector simulado (`MONITOR_SIMULAR`) y el replay nunca ejecutan acciones reales.

## 8. Restricciones

- Sin administrador, sin dependencias nuevas, sin procesos extra.
- Los permisos se piden al actuar, los mínimos, y se sueltan enseguida (salvo el handle de una pausa).
- Consumo: con la ventana oculta la app sigue bajo 0,5 % de CPU. El audio sólo se consulta si hay un incidente candidato
  o una acción automática en curso.
- Los valores de §4 (60 s, 2 min, 10 %, 3 por hora) van en `umbrales.dart`, marcados [propuesta].

## 9. Cuándo está terminado

**Primero, la medición.** Antes de construir el modo automático se comprueba que el modo eficiencia sirve, en el equipo del
dueño y con menos de 15 % de CPU ocupada por lo demás. Una carga propia, alternando normal y eficiencia tres veces, un
minuto cada una. Alcanza con que se cumpla una, de forma repetible:
- potencia del procesador 15 % menor, o 5 °C menos, con la carga a medias; o
- otro programa rinde 10 % más, con la CPU llena.

El resultado se anota en `decisiones.md`. **Si no se cumple ninguna, el modo automático no se construye** y se vuelve a
conversar; las acciones con clic siguen, y los textos dicen sólo lo que se haya comprobado.

Después:
- Pruebas automáticas de las reglas de §4, la lista de §3 y el archivo de §6 (cortado, viejo, con `pid` reutilizado),
  sin tocar procesos ajenos.
- Pruebas reales sobre procesos creados por la propia prueba: eficiencia, pausa, cierre, cierre forzado, hijo nuevo con
  la acción en curso, y corte brusco de la app con una pausa y un modo eficiencia puestos.
- Revisión del dueño con la versión instalada antes de publicar.

## 10. Queda a criterio de quien construye

Cómo se reparten las clases, qué va en Dart (`dart:ffi`) y qué en el runner C++ (por ejemplo, el audio), el formato de
`acciones.json`, la disposición exacta en modo compacto y el texto de cada error.

**Decisiones tomadas al escribir esto, para revisar:**
1. Modo eficiencia no baja la prioridad, a diferencia del Administrador de tareas: los programas que se abren desde otro con
   prioridad baja la heredan, y quedarían cambiados sin que la app lo sepa.
2. Para revertir no alcanza con que termine el incidente: el programa también tiene que haber bajado.
3. El tope de 3 veces por hora y la espera de 60 s después de dejar de usar el programa.
4. Pausar también pide confirmación, porque la ventana deja de responder.
5. Los compiladores y el programa en uso sí se pueden frenar o cerrar, pero sólo desde la ventana.
6. «Ignorar 1 h» calla también los críticos de ese programa.
7. El modo automático depende de que la medición dé bien.
