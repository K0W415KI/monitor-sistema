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

Una acción se aplica a **todos los procesos del programa** (la misma agrupación que ya muestra la app, por `clave`).

| Acción | Qué hace | Se deshace | Cuándo se ofrece |
|---|---|---|---|
| **Modo eficiencia** | EcoQoS (`ProcessPowerThrottling`, velocidad de ejecución) y prioridad `BELOW_NORMAL` si era mayor | Sí | CPU y temperatura. Botón principal |
| **Pausar / Reanudar** | `NtCreateProcessStateChange` + `NtChangeProcessState` | Sí | CPU y temperatura. Pide confirmación: «Su ventana no va a responder hasta reanudar». Si Windows no tiene esas funciones (Windows 10), el botón no aparece |
| **Ignorar 1 h** | No avisa por ese tipo de incidente y ese programa durante una hora. El incidente se sigue viendo | Vence solo | Todos |
| **Cerrar** | `WM_CLOSE` a sus ventanas visibles. Si a los 5 s sigue abierto, ofrece «Forzar cierre» (`TerminateProcess`) con otra confirmación. Sin ventanas, va directo a esa segunda confirmación | No | Todos. En memoria y fuga, es el único botón de solución |

**Memoria y fuga de memoria:** ni el modo eficiencia ni pausar la liberan. Se muestran Ignorar y Cerrar, con el texto
«Lo que libera memoria es cerrar el programa, o documentos y pestañas dentro de él».

**Sin causa clara** (carga repartida) o con una carga esperada (Defender, Windows Update): no hay acciones; sólo Ignorar.

**Comprobado el 2026-12-10** en Windows 11, sin administrador, sobre un proceso propio: el modo eficiencia se pone, se lee
y se revierte; en pausa el proceso pasa de un núcleo entero a 0 %; al soltar el handle sigue solo. No se midió cuánto baja
la temperatura: hasta medirlo, ningún texto promete una cifra.

### Programas que nunca se tocan

- Procesos críticos (`IsProcessCritical`) y protegidos (`ProcessProtectionLevelInfo`).
- De otra sesión, de otro usuario o elevados.
- Los de esta lista, por nombre: `system`, `registry`, `memory compression`, `secure system`, `lsass`, `services`,
  `svchost`, `csrss`, `wininit`, `winlogon`, `smss`, `dwm`, `explorer`, `audiodg`, `fontdrvhost`, `sihost`, `ctfmon`,
  `taskmgr`, `startmenuexperiencehost`, `shellexperiencehost`, `searchhost`, `textinputhost`, `applicationframehost`,
  `runtimebroker`, `vmmem`, `vmmemwsl`, `vmcompute`, `hwinfo64`, `hwinfo32`, la app y su lector.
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
6. El dueño no deshizo una acción automática sobre ese programa desde las 00:00 de ese día.

Si al abrirse el incidente falta alguna, se vuelve a comprobar mientras siga abierto.

**Se revierte cuando pasa lo primero de esto:**
- El incidente terminó **y** el programa lleva 2 minutos por debajo del 10 % de la CPU total. Sin la segunda condición,
  al enfriarse se revertiría, volvería a calentar y entraría en un ciclo.
- El programa pasa a primer plano. Si se deja de usar y el incidente sigue, vale de nuevo la regla 3.
- El programa empieza a usar audio.
- El dueño toca «Deshacer», apaga el interruptor, sale de la app o cierra la sesión.

**Tope:** 3 veces por programa en una hora. Después sólo avisa, hasta la hora siguiente.

Una acción **elegida por el dueño** no se revierte sola: dura hasta que la deshace, el programa se cierra o la app sale.
Si elige una acción sobre un programa que ya estaba en modo automático, pasa a ser suya.

## 5. Qué se ve

**Aviso cuando actúa sola** (respeta el nivel mínimo, las pausas y «no molestar» de Ajustes; si el aviso no se puede
mostrar, igual actúa y queda a la vista en la ventana):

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

En memoria el aviso sólo trae «Ver detalles»: cerrar exige confirmar en la ventana. Un botón tocado cuando ya no
corresponde (el programa se cerró) abre la ventana y lo dice.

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

- **Antes** de cambiar un proceso se guarda su estado (EcoQoS y prioridad) en `acciones.json`, junto al historial, con
  `pid` + hora de creación y lo que la app va a poner. El archivo no lleva nombres de programas.
- Justo antes de actuar o revertir se vuelve a comprobar `pid` + hora de creación: Windows reutiliza los números.
- Al revertir, sólo se toca lo que sigue como lo dejó la app. Si el programa u otra herramienta lo cambió, se respeta.
- Los procesos que el programa abra con la acción en curso también la reciben, a más tardar en la lectura siguiente.
- **Al salir** (menú, actualización, cierre de sesión) se revierte todo antes de terminar, dentro del tiempo que ya tiene
  el guardado al salir.
- **Si la app falla:** lo pausado sigue solo, porque Windows lo reanuda al cerrarse el handle. El modo eficiencia se
  revierte al volver a abrir la app, antes de leer el primer dato.
- **Si falla sólo el isolate del lector**, que la app relanza: no se pierde ningún estado ni queda nada en pausa sin
  dueño. Quien guarda los handles de las pausas no puede ser ese isolate.
- «Borrar historial» no borra `acciones.json` mientras haya algo por revertir.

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

- Pruebas automáticas de las reglas de §4, la lista de §3 y el archivo de §6 (cortado, viejo, con `pid` reutilizado),
  sin tocar procesos ajenos.
- Pruebas reales sobre procesos creados por la propia prueba: eficiencia, pausa, cierre, cierre forzado, hijo nuevo con
  la acción en curso, y corte brusco de la app con una pausa y un modo eficiencia puestos.
- Medición en el equipo del dueño, con una carga sostenida: potencia y temperatura antes y después del modo eficiencia.
  El resultado se anota en `decisiones.md`. Si no baja, se revisa el texto y si el modo automático tiene sentido.
- Revisión del dueño con la versión instalada antes de publicar.

## 10. Queda a criterio de quien construye

Cómo se reparten las clases, qué va en Dart (`dart:ffi`) y qué en el runner C++ (por ejemplo, el audio), el formato de
`acciones.json`, la disposición exacta en modo compacto y el texto de cada error.

**Decisiones tomadas al escribir esto, para revisar:**
1. Modo eficiencia usa prioridad `BELOW_NORMAL` y no `IDLE` (la del Administrador de tareas): con la CPU llena, `IDLE`
   puede dejar al programa casi detenido.
2. Para revertir no alcanza con que termine el incidente: el programa también tiene que haber bajado.
3. El tope de 3 veces por hora y la espera de 60 s después de dejar de usar el programa.
4. Pausar también pide confirmación, porque la ventana deja de responder.
5. Los compiladores sí se pueden frenar, aunque la app los muestre como «esperado», pero sólo con un clic.
