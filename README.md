# Monitor del sistema

App de escritorio para Windows que muestra cómo viene la máquina (CPU, memoria, temperatura, potencia, placa de video,
batería y discos), aprende qué es lo normal en ese equipo, avisa cuando algo se sale de lo normal, dice quién lo está
causando y proyecta cuándo se va a llenar un disco o agotar la memoria.

![Diseño de la ventana (maqueta)](docs/diseno/v2/paleta-resumen.png)

## Novedades de la 2.3.0

- **Ver el equipo desde el celular.** En *Ajustes → Privacidad → Celular* la app comparte, sólo dentro de la red de la casa,
  el estado, las métricas y los incidentes. Se vincula escaneando un código QR con la app
  [WOL-Android](https://github.com/K0W415KI/wol-android). Viene apagado. Ver [Ver desde el celular](#ver-desde-el-celular).

## Novedades de la 2.2.0

- **La tarjeta gráfica a la vista.** El Resumen suma una tarjeta con su carga, sus grados y la memoria usada; al tocarla
  abre el detalle en Rendimiento › Equipo. La barra de abajo muestra «GPU 15 % · 52 °C», el gráfico de los últimos 15
  minutos la dibuja cuando trabaja más que la CPU, y el Historial suma GPU y Temp. GPU.

## Novedades de la 2.1.0

- **Acciones sobre el programa que satura el equipo**, desde el incidente: modo eficiencia, pausar, cerrar e ignorar por una
  hora. El aviso puede traer el botón **Modo eficiencia**. La app nunca actúa sola. Ver
  [Acciones sobre programas](#acciones-sobre-programas).
- **Crear reporte** suma el antes y el después de cada acción, para ver qué cambió en cada equipo.

## Novedades de la 2.0.0

- **Ventana nueva y bandeja.** Una sola ventana redimensionable, sin scroll, con menú lateral (Resumen, Rendimiento,
  Disco, Historial, Ajustes), barra de estado siempre visible abajo y tema claro u oscuro que sigue al de Windows. Al
  cerrarla, la app queda junto al reloj; una sola instancia.
- **Notificaciones de Windows** con el botón **Ver detalles**, que abre la ventana en el incidente. Nivel mínimo y «No
  molestar en pantalla completa» se eligen en Ajustes; desde la bandeja se pausan los avisos por 1 h.
- **Detección con culpables y confianza.** Durante los primeros días la app aprende lo normal de cada equipo, por hora
  del día y por contexto (en uso, con batería, pantalla completa). Después avisa sobrecargas de CPU, presión de memoria,
  calor y potencia fuera de lo normal; nombra la app que lo causa, cuánto pesa, si empezó antes que el resto y cómo
  estaría el equipo sin ella, con una confianza alta, media o baja. Si nadie domina dice «carga repartida»; las cargas
  conocidas (Windows Update, Defender, indexación, compilación) se marcan como esperadas. Las reglas fijas de siempre
  (disco casi lleno, fallas del disco, freno térmico) siguen como piso.
- **Proyecciones con rango:** cuándo se llena cada disco, si la memoria comprometida va a llegar al límite, apps con
  fuga de memoria, riesgo de freno térmico, años de vida del SSD al ritmo actual y salud y autonomía de la batería. Cada
  noche la app compara sus proyecciones con lo que pasó y oculta las que no le ganan a «todo sigue igual» (por ahora
  juzga las proyecciones de disco).
- **Sensores sin HWiNFO.** Todo lo que Windows da sin administrador se lee directo. HWiNFO deja de venir incluido y es
  opcional. **Si se usaba la 1.x con HWiNFO abierto, hay que cerrarlo antes de actualizar.**
- **Temperatura del procesador con PawnIO, opcional.** Ver más abajo.
- **Historial local** de hasta un año, que se puede exportar o borrar.

## Qué muestra

- **CPU**: uso total, por núcleo y frecuencia.
- **Potencia del procesador**, con el Energy Meter de Windows.
- **Temperatura del procesador**: con PawnIO (opcional) o con HWiNFO si ya está abierto. Sin ninguno, la app muestra la
  **presión térmica** (normal, elevada o frenando) a partir del límite de rendimiento, la potencia y la zona térmica
  ACPI cuando existe.
- **Memoria**: usada y comprometida.
- **Placa de video** (integrada y dedicada): carga, memoria y frecuencia; temperatura y ventilador si el adaptador los
  informa.
- **Batería** (sólo si el equipo tiene): carga, tiempo restante, salud, desgaste y ciclos.
- **Discos**: cada disco físico con sus unidades, espacio libre, actividad, latencia y cola; en NVMe, vida restante,
  temperatura y alertas de salud, leídas sin permiso de administrador. En SATA, temperatura sólo en los SSD (a un
  disco rotativo no se le consulta, para no despertarlo).
- **Apps**: las que más CPU y memoria usan, agrupadas por programa (WSL y las máquinas virtuales aparecen como una
  más), con «en aumento» cuando crecen sobre su propio normal.
- **Historial**: 1 h, 24 h, 7 días y 30 días.

En **Rendimiento → Características** están los datos fijos del equipo: tipo, velocidad, ranuras y módulos de memoria, placa
base, BIOS y procesador. Salen del firmware (SMBIOS), sin administrador; los números de serie no se leen.

Otras lecturas no se muestran como cifra pero alimentan la presión térmica y la detección: límite de rendimiento,
cola del procesador, fallos de página y memoria comprimida (contadores de rendimiento de Windows).

### Temperatura del procesador con PawnIO (opcional)

Windows no da la temperatura del procesador a un programa común. Para leerla, la app usa
[PawnIO](https://pawnio.eu), un controlador gratuito de código abierto. El paquete trae su instalador oficial, pero la
app nunca lo instala sola: en *Ajustes → Sensores*, **Instalar PawnIO** explica qué es, pide confirmación y recién
entonces Windows pide permiso de administrador. Al desinstalar la app, PawnIO queda, porque otros programas pueden
usarlo; se quita desde las aplicaciones instaladas de Windows.

Con PawnIO instalado, en el mismo lugar se activa la lectura. Eso pide permiso de administrador **una sola vez**:
copia el lector de la app (`monitor_sensores.exe`) a `%ProgramFiles%\MonitorDelSistema\Sensores` y crea una tarea
programada que lo arranca, elevado, al iniciar sesión, sin volver a pedir permiso. La app sigue sin administrador y
lee los grados por una memoria compartida. Desde el mismo lugar se quita (otra vez con permiso de administrador). Funciona con Intel y con AMD Ryzen
(familias 17h a 1Ah). Algunos juegos con antitrampas pueden rechazar PawnIO.

Si HWiNFO está abierto con memoria compartida, la app usa sus grados del procesador. Nunca lo abre ni pide permiso de
administrador por su cuenta.

### Acciones sobre programas

Un incidente de CPU, temperatura o memoria en **Rendimiento** tiene la tarjeta **Acciones**. Cada acción abarca todos los
procesos abiertos de ese programa, también los que abra después.

| Acción | Qué hace | Se deshace |
|---|---|---|
| **Modo eficiencia** | Activa EcoQoS de Windows en el programa. Windows puede hacerlo ir más lento para dejar lugar a otros programas. Sigue funcionando. | Sí |
| **Pausar** | Detiene el programa. Su ventana no responde hasta **Reanudar**. Pide confirmación. | Sí |
| **Cerrar** | Le pide que se cierre, como con la X de su ventana. Si a los 5 s sigue abierto, ofrece **Forzar cierre**, que lo termina de golpe. Las dos piden confirmación y pueden perder lo que no esté guardado. | No |
| **Ignorar 1 h** | No avisa por ese tipo de incidente en ese programa. El incidente se sigue viendo. | Vence solo |

Cuánto cambia la temperatura, el consumo o la velocidad del equipo no está comprobado: una primera medición no fue
concluyente ([decisiones](docs/decisiones.md)). Por eso el reporte lleva los datos de antes y después.

- **Deshacer.** Cada programa tiene una sola acción a la vez. Lo que está en curso se ve en Rendimiento, con **Deshacer**; en el
  menú del ícono está **Deshacer todo**. Una acción dura hasta que se deshace, el programa se cierra o se sale de la app.
  Al salir se deshace todo.
- **Dónde se guarda.** Antes de poner el modo eficiencia, la app anota en `acciones.json`, junto al historial, cómo estaba cada
  proceso: su número, su hora de creación y una huella del programa, sin el nombre.
- **Si la app falla.** Lo pausado sigue solo, porque Windows lo reanuda. El modo eficiencia queda puesto hasta que el programa se
  cierra o se vuelve a abrir la app, que lo quita al arrancar. Si otro programa cambió ese ajuste mientras tanto, se respeta.
- **Al desinstalar la app** con el modo eficiencia puesto, puede quedar así hasta que ese programa se cierre. Conviene usar antes
  **Deshacer todo**.
- **Cuándo no se ofrece:**
  - Partes de Windows (todo lo que corre desde su carpeta, salvo herramientas como PowerShell, la consola o el Bloc de notas),
    programas de seguridad conocidos, procesos protegidos, los de otra sesión y la propia app: nunca.
  - Programas abiertos como administrador o por otro usuario: los botones quedan deshabilitados, con «Requiere administrador».
  - Sin un programa claro (carga repartida, Windows Update, Defender, indexación): sólo **Ignorar 1 h**.
  - En incidentes de memoria: sólo **Cerrar** e **Ignorar 1 h**, porque lo demás no la libera.
  - Si Windows no tiene las funciones para pausar (Windows 10), **Pausar** no aparece.
- **Windows 10:** las acciones se probaron sólo en Windows 11.

### Historial y privacidad

- Todo queda en el equipo, en `%LOCALAPPDATA%\MonitorDelSistema\historial`: cada 2 s durante 7 días, por minuto durante
  30 días y por hora durante un año. El detalle ocupa unos 4 KB por minuto: hasta 40 MB por semana.
- De cada proceso se guarda sólo el nombre del programa y una huella de su ruta. Nunca líneas de comando, títulos de
  ventana ni el usuario.
- En *Ajustes → Privacidad*: **Abrir carpeta**, **Exportar historial** (un CSV en Descargas) y **Borrar historial**
  (pide confirmación; la app vuelve a aprender lo normal).
- **Crear reporte** guarda un `.zip` en Descargas para entender una falla: el registro de errores de la app, las versiones,
  los modelos del equipo, qué sensores respondieron y los incidentes de la sesión. También las acciones de la sesión: cuándo,
  cuál, cómo salió y los promedios de un minuto antes y uno después (CPU, potencia, temperatura y frecuencia). No lleva el
  usuario, el nombre del equipo ni rutas personales; los nombres de programas van sólo si se marca la casilla, y si no dice
  «programa 1», «programa 2». La app no lo envía a ningún lado.
- El registro de errores (`registro-app.log`, `registro-lector.log` y `registro-acciones.log`, 256 KB cada uno más una copia anterior) está en la
  misma carpeta, no lleva nombres de programas y también lo borra **Borrar historial**.
- Al desinstalar la app se borra el historial.

### Ver desde el celular

- Viene apagado. Al activarlo, la app abre el puerto **47811** y muestra un código QR con el nombre del equipo, sus
  direcciones en la red, el puerto, una clave aleatoria de 32 caracteres y la MAC (para encenderlo con Wake on LAN).
- Es **sólo lectura**: `GET /api/v1/estado` devuelve CPU, memoria, GPU, batería, discos, los 5 programas que más consumen,
  los incidentes abiertos y la última hora en puntos de 30 s. Desde el celular no se puede cambiar nada del equipo.
- Pide la clave en cada pedido (`Authorization: Bearer`), sólo atiende direcciones de la red local, de Tailscale
  (100.64.0.0/10) y locales de IPv6, y después de 10 claves equivocadas en un minuto deja de responder a esa dirección.
- Nada pasa por internet ni por un servidor nuestro. Para verlo fuera de casa, usar una VPN como Tailscale.
- La primera vez Windows pregunta si deja que la app use la red: hay que permitir **redes privadas**.
- **Cambiar clave** desvincula los celulares que ya estaban; **Dejar de compartir** cierra el puerto y conserva la clave.

### Límites conocidos

- La detección se calibró con días sintéticos (1,0 falsas alarmas por día, precisión 0,71). La calibración con días
  reales sigue después de esta versión.
- Un salto sostenido de la CPU se confirma en alrededor de un minuto, para no avisar por picos cortos.
- Una subida lenta de la memoria comprometida que se frena antes del límite no genera aviso.
- Las primeras 24 a 72 h la app está «aprendiendo»: avisan las reglas fijas (con la presión de memoria y la
  sobrecarga de CPU) y las proyecciones; la detección de lo que se sale de lo normal empieza después.
- Falta probar la lectura nativa en más equipos: potencia en Ryzen, temperatura de placas de video dedicadas NVIDIA y
  AMD, NVMe detrás de VMD y temperatura de SSD SATA.

## Uso

- Al cerrar la ventana, la app sigue funcionando junto al reloj. Con clic derecho en su ícono se elige **Abrir**,
  **Pausar avisos 1 h** o **Salir**, y **Deshacer todo** si hay alguna acción en curso.
- El tema (claro u oscuro) sigue al de Windows por defecto; se puede fijar en *Ajustes → Apariencia*.

## Instalar

Bajar `MonitorDelSistema-win-Setup.exe` del último [release](../../releases) y ejecutarlo. Crea accesos directos
en el escritorio y en el menú Inicio. Se desinstala desde *Configuración → Aplicaciones*.

Desde **Ajustes** se elige si se abre al iniciar sesión y si arranca minimizada.

### Actualizaciones

La app busca versiones nuevas en los releases de este repo a los 20 s de abrirse y después cada 6 horas.
No usa la API de GitHub, que limita las consultas por IP. Si hay una, la descarga completa en segundo plano y muestra **«Versión X lista · Reiniciar»** en el encabezado: un clic y se
reinicia actualizada. Si no se toca, queda lista y se ofrece de nuevo la próxima vez que se abra. En **Ajustes** está la versión instalada,
el botón *Buscar ahora* y el interruptor para desactivar la búsqueda automática.

**Si se usaba la 1.x con HWiNFO abierto, hay que cerrarlo antes de actualizar.** La 1.x lo abre sola al
iniciar y, mientras está abierto, Windows no deja reemplazar la carpeta de la app: la actualización no se aplica y vuelve a
abrirse la 1.x, sin perder nada. Con la 1.x abierta, hay que cerrar HWiNFO desde su ícono junto al reloj y volver a
actualizar.

## Cómo está hecha

Flutter para la interfaz y `dart:ffi` directo contra la API de Windows, sin paquetes nativos de terceros. El runner y el
lector de sensores están en C++.

| Archivo | Qué hace |
|---|---|
| `lib/lector.dart` | Lee todo cada 2 s en un *isolate* aparte, guarda el historial y manda una muestra a la interfaz. |
| `lib/nativo.dart` | Llamadas a Windows: tiempos de CPU, memoria, procesos (`NtQuerySystemInformation`), energía, registro y la memoria compartida de HWiNFO (sólo si ya está abierto). |
| `lib/sensores/` | Fuentes nativas: contadores de rendimiento (`pdh.dart`), placa de video (`gpu.dart`), batería, discos y NVMe, apps agrupadas por programa, presión térmica y la lectura de PawnIO. |
| `lib/historial/` | Formato propio del historial (columnar, zlib y CRC), resúmenes por minuto y por hora, exportar y borrar. |
| `lib/inteligencia/` | Señales derivadas, líneas base, detección, culpables, proyecciones, autoevaluación nocturna y el *replay* para calibrar. Todos los umbrales están en `umbrales.dart`. |
| `lib/acciones/` | Las acciones sobre programas, en un *isolate* propio: qué se puede tocar (`procesos.dart`), aplicar y deshacer (`ejecutor.dart`), el archivo `acciones.json` (`diario.dart`) y el antes y después para el reporte (`medidas.dart`). |
| `lib/reglas.dart` | Las reglas fijas que funcionan como piso de los avisos. |
| `lib/registro_local.dart`, `lib/reporte.dart` | Registro local de errores y el `.zip` de **Crear reporte**. |
| `lib/ui/` | Las pantallas: Resumen, Rendimiento, Disco, Historial, Ajustes y la barra inferior. |
| `lib/textos.dart`, `lib/paleta.dart`, `lib/formato.dart` | Todos los textos, los colores de los dos temas y el formato de números y unidades. |
| `lib/actualizador.dart` | Actualizaciones con la librería en C de Velopack (`velopack_libc`), en otro *isolate*. |
| `windows/runner/` | Ventana, bandeja, notificaciones y los avisos `--veloapp-*` del instalador. |
| `windows/runner/sensores/` | `monitor_sensores.exe`, el lector de PawnIO: corre con permisos normales salvo al activarlo o quitarlo, y publica los grados en una memoria compartida. |

### Rendimiento

- Con la ventana oculta usa entre 0,13 % y 0,22 % de CPU del total y unos 200–220 MB de memoria.
- La detección cuesta de 0,5 a 0,9 ms por lectura (mediana, en release).
- Entre una lectura y otra no se dibuja nada: no hay animaciones en bucle. Por **Escritorio remoto** apaga las
  animaciones.

Para diagnosticar: `MONITOR_PERF=1` escribe el costo de cada cuadro y de la detección en `%TEMP%\monitor-cuadros.txt`,
y `MONITOR_CAPTURA=ruta.png` guarda una imagen de la ventana a los 12 s. `tool/replay.dart` reproduce un historial
grabado (o días sintéticos) con el mismo código de detección. `tool/medir_eficiencia.ps1` mide si el modo
eficiencia de Windows baja el consumo o libera CPU en el equipo (unos 16 minutos, sin usarlo mientras tanto).

`dart run tool/probar_acciones.dart` prueba las acciones de punta a punta con el código real (unos 30 s): las pone, las deshace y
simula un corte de la app. Sólo toca programas que crea en una carpeta temporal y no usa los datos de la app instalada. Tiene
que terminar con `10 de 10 bien`.

## Licencia

El código de Monitor del sistema tiene licencia [MIT](LICENSE). Lo que incluye de terceros conserva la suya.

## Licencias de terceros

El paquete incluye, sin modificar, dos módulos de [PawnIO.Modules](https://github.com/namazso/PawnIO.Modules)
0.2.12 (`IntelMSR.bin` y `AMDFamily17.bin`), con licencia **GNU LGPL 2.1**. Están en `pawnio-modulos\` junto con el
texto de la licencia (`COPYING`) y un `LEEME.txt` con el origen y su SHA-256; el lector sólo carga los que coinciden con
ese SHA-256.

También incluye, sin modificar, el instalador oficial de [PawnIO](https://pawnio.eu) 2.2.0, de namazso, en
`pawnio-instalador\`. Es gratuito, se ofrece sin garantía y su autor
[permite redistribuirlo](https://github.com/namazso/PawnIO.Setup/issues/13) si no se modifica. La app comprueba su
SHA-256 antes de abrirlo. Monitor del sistema no está afiliado a PawnIO.

## Compilar y publicar

Requisitos: Flutter (canal stable), Visual Studio Build Tools con C++, `vpk` 1.2.161
(`dotnet tool install -g vpk --version 1.2.161`) y `gh` con sesión en la cuenta del repo.

```powershell
flutter run -d windows            # desarrollo
.\tool\publicar.ps1               # arma el instalador en releases\
.\tool\publicar.ps1 -Upload       # además lo publica como release v<versión>
```

La versión sale de `pubspec.yaml`. `velopack_libc` no se guarda en el repo: el script la baja la primera vez a
`.cache\` y la verifica por su SHA-256 fijo.

Para probar una actualización sin publicar: `.\tool\publicar.ps1 -VersionPrueba 2.0.0-prueba.1`, instalar ese
Setup, armar otra versión de prueba en una carpeta y abrir la app con `MONITOR_ACTUALIZAR_DESDE=<carpeta>`
(con `MONITOR_ACTUALIZAR_APLICAR=1` la aplica sola apenas la baja).

El plan, las decisiones y la investigación que sostienen la versión 2 están en [`docs/`](docs/README.md).
