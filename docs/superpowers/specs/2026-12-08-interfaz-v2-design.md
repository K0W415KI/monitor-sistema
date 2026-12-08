# Diseño de la interfaz de la versión 2

**Fecha:** 2026-12-08 · **Estado:** aprobado por el dueño el 2026-12-08 · **Backlog:** tareas 0.1 a 0.7

Este documento fija cómo se ve y cómo se comporta la ventana de la versión 2. Cubre todas las tandas del
[backlog](../../backlog.md), aunque se construya por partes: la tanda 1 construye la estructura, la barra, el Resumen,
el Historial y la bandeja; las tandas 2 y 3 llenan Rendimiento (acciones) y Disco (análisis y limpieza).

Las imágenes están en [`docs/diseno/v2/`](../../diseno/v2/). Se generan con `pantallas.ps1` a partir de
`plantilla.html` (Edge en modo headless). Son referencia visual, no código a portar.

---

## 1. Principios

1. **Una ventana, sin scroll.** Todo entra en la ventana a cualquier tamaño a partir del mínimo. Si el espacio no
   alcanza, el contenido se resume (menos filas, gráfico más bajo), no se desplaza.
2. **Neutro por defecto, color sólo cuando algo pide atención.** Grises para todo lo normal. El amarillo marca dónde
   está el usuario y la acción principal. Naranja para advertencias, rojo para lo crítico.
3. **La app explica y el usuario decide.** Cada aviso dice qué pasa, quién lo causa, con qué confianza y qué se puede
   hacer. Nada se cierra, pausa ni borra sin que el usuario lo pida
   ([decisión 1](../../decisiones.md)).
4. **Herramienta técnica, sin sobrecarga visual.** Tamaños y espaciados consistentes, números tabulares, pocas
   tipografías y pocos pesos.

## 2. Estructura de la ventana

![Estructura](../../diseno/v2/estructura.png)

De arriba hacia abajo:

| Zona | Alto | Contenido |
|---|---|---|
| Encabezado | 30 px | «Mi equipo» (nombre del equipo) · tipo, procesador y memoria en gris · a la derecha, punto verde y «En tiempo real» (o «En pausa»). |
| Cuerpo | resto | Menú lateral (150 px) + contenido de la sección. |
| Barra inferior | 18 px | Estadísticas siempre visibles (sección 3). |

- **Menú lateral con nombres** (estructura A): Resumen, Rendimiento, Disco, Historial; Ajustes abajo de todo,
  separado. La sección activa tiene fondo `s2`, un filete de 2 px en el color principal a la izquierda y el ícono
  relleno en el color principal.
- **Insignia de incidentes:** la sección que tiene un incidente abierto muestra un número en una píldora naranja
  (por ejemplo, «Rendimiento 1»).
- **Sin barra de título propia:** se usa la de Windows. La ventana es redimensionable.
- **Tamaño mínimo:** 800 × 520 px lógicos, pero nunca más del 90 % del área de trabajo (en una notebook de
  1366 × 768 al 150 % el mínimo se achica para entrar). **Tamaño inicial:** 1100 × 720, o el 80 % del área de trabajo
  si la pantalla es más chica, centrada. Se recuerdan tamaño y posición entre sesiones.
- **Modo compacto** (alto menor a 640 o ancho menor a 960 lógicos): menú sólo con íconos, sin minigráficos, tarjetas
  secundarias ocultas, tablas con menos filas y paginación. La ventana nunca hace scroll; sólo se pagina dentro de
  una tabla.
- **Ventanas angostas:** por debajo de 1100 px de ancho, el menú lateral pasa a sólo íconos (56 px) con el nombre como
  tooltip. Las grillas de 4 tarjetas pasan a 2 × 2 sólo si el alto lo permite; si no, se ocultan los minigráficos.

## 3. Barra inferior

![Barra inferior](../../diseno/v2/barra-inferior.png)

- **18 px de alto**, letra de 10 px, mismo fondo que la ventana (`bg`), borde superior de 1 px (`ln`). Es parte de la
  ventana, no una barra aparte.
- **Sólo texto**, sin minigráficos ni íconos. Orden: `CPU 18 %` · `RAM 86 %` · `61 °C` · `C: 15 GB libres` ·
  `Batería 82 %`. Separadores: puntos de 2 px en `t3`.
- Etiquetas en `t3`, valores en `t2`, sin negrita, con números tabulares.
- **Color sólo en lo anómalo:** el par etiqueta-valor entero en `warn` (advertencia) o `crit` (crítico). Los umbrales
  son los mismos que usa la detección (tanda 1).
- A la derecha: punto de 5 px en `ok` y la hora de la última lectura. Si la lectura se atrasa más de 10 s, el punto
  pasa a `t3`.
- Lo que no hay se omite (sin batería en una PC de escritorio, sin temperatura si HWiNFO no está abierto); no se
  muestran guiones.
- Un clic en un valor lleva a la sección correspondiente (CPU, RAM y temperatura → Rendimiento; disco → Disco;
  batería → Rendimiento).

## 4. Íconos

![Íconos](../../diseno/v2/iconos.png)

- **Material Symbols Rounded**, peso 300, sin relleno, tamaño óptico 20. Activo: relleno, peso 400, color principal.
- Del menú: `space_dashboard` Resumen · `speed` Rendimiento · `hard_drive` Disco · `history` Historial ·
  `settings` Ajustes.
- De acciones: `eco` Modo eficiencia · `pause` Pausar · `notifications_paused` Ignorar · `close` Cerrar ·
  `shield_person` Como administrador.
- **No viene con Flutter.** Hay que sumar el archivo de la fuente (variable, de Google Fonts, licencia Apache 2.0)
  como asset en `pubspec.yaml`, con subconjunto de los glifos usados para no pesar de más. Es un asset, no código
  nativo: no rompe la [decisión 6](../../decisiones.md).

## 5. Textos

![Textos](../../diseno/v2/textos.png)

**Reglas:**

- **Español neutro, sin voseo ni modismos.** La app la usan personas de cualquier país. «Abre HWiNFO», no «Abrí
  HWiNFO»; «cuando inicias sesión», no «cuando entrás».
- **Etiquetas cortas.** «Mayor consumo», «Últimos 15 minutos», «En tiempo real».
- **Botones en infinitivo.** «Ver detalles», «Pausar», «Liberar 24,1 GB».
- **Avisos con el formato «qué pasa · dato concreto».** «Uso de memoria alto · Chrome aumentó 2,1 GB en 20 min».
- **Confianza siempre visible** junto a cada explicación: «Confianza: alta / media / baja».
- **Números con formato local** (coma decimal en español), espacio antes de `%`, `GB`, `°C`, `W`.
- **Todos los textos en un solo archivo** (`lib/textos.dart` o ARB), para poder agregar inglés después sin tocar
  pantallas.
- **Migración:** los textos actuales con voseo de la v1 (`main.dart`: «Abrí HWiNFO para verla», «Se abre sola cuando
  entrás a Windows», etc.) pasan al archivo único y se reescriben en neutro.

Niveles de los avisos: **Información**, **Advertencia**, **Crítico**.

## 6. Paleta «Grafito y amarillo»

![Paleta con el Resumen en oscuro y claro](../../diseno/v2/paleta-resumen.png)

Grises fríos casi neutros. El amarillo marca la ubicación y la acción principal; las advertencias van en naranja para
no confundirse con el amarillo.

| Token | Uso | Oscuro | Claro |
|---|---|---|---|
| `bg` | Fondo de ventana, encabezado y barra inferior | `#0E0F11` | `#F3F3F1` |
| `s1` | Tarjetas | `#16181B` | `#FFFFFF` |
| `s2` | Ítem activo, segmentos, píldoras neutras | `#1D2024` | `#ECECEA` |
| `ln` | Bordes y líneas de grilla | `#272A2F` | `#DCDCD8` |
| `tx` | Texto principal | `#ECEDEE` | `#1A1B1D` |
| `t2` | Texto secundario, valores de la barra | `#9A9EA5` | `#5C6067` |
| `t3` | Texto terciario, etiquetas de la barra | `#61666E` | `#8C9096` |
| `ac` | Principal: botón primario, ítem activo, proyecciones | `#F2C230` | `#B88A00` |
| `acTx` | Texto sobre `ac` | `#141414` | `#141414` |
| `warn` | Advertencia | `#F28C28` | `#C2570C` |
| `crit` | Crítico, acciones destructivas | `#EF5350` | `#C62828` |
| `ok` | Normal, punto «en vivo» | `#7BC67E` | `#2E7D32` |
| `chart` | Series normales de los gráficos | `#8B9098` | `#7A7F87` |

- **Fondos tintados** (píldoras de advertencia, insignias): el color al 18 % sobre transparente.
  Bordes de tarjeta en estado de advertencia: `warn` al 45 % mezclado con `ln`.
- **Tema:** sigue al de Windows (`AppsUseLightTheme`) por defecto; en Ajustes se puede fijar Claro u Oscuro.
  El cambio es en vivo.
- **Contraste:** los textos `tx` y `t2` y el texto sobre `ac` cumplen AA (4,5:1) en ambos temas. `t3` queda por debajo
  (≈ 3:1) y se usa sólo para etiquetas secundarias que repiten información visible en otra parte; nunca para un valor.
- Los colores de la v1 (`lib/tema.dart`, clase `T`) se reemplazan por estos tokens.

**Tipografía:** Segoe UI Variable (la del sistema). Tamaños: 10 (barra, etiquetas en mayúsculas con espaciado 1 px),
11–12 (cuerpo), 13,5 (título de aviso), 17 (título de sección), 18–22 (números destacados). Pesos 400, 500 y 600.
Números siempre tabulares.

**Formas:** tarjetas con radio 10 px y borde de 1 px, sin sombras. Botones con radio 7 px. Separación de 10 px entre
tarjetas y 12 px de margen interno del contenido.

## 7. Pantallas

### 7.1 Resumen (tanda 1)

Se ve en la imagen de la paleta.

- **Franja de estado** arriba, sólo si hay un incidente abierto: nivel, aviso en formato «qué pasa · dato» y botón
  «Ver detalles» que lleva a la sección del incidente. Sin incidentes, la franja no aparece y el resto sube.
- **Cuatro tarjetas:** CPU, Memoria, Temperatura, Potencia. Valor grande y minigráfico de los últimos minutos. Si el
  valor está en advertencia, valor y minigráfico van en `warn`. Si falta el dato (sin HWiNFO), la tarjeta dice por qué
  y cómo obtenerlo.
- **Últimos 15 minutos:** gráfico del recurso del incidente (o de CPU y memoria si no hay incidente). Serie con problema
  en `warn`, el resto en `chart`.
- **Mayor consumo:** los 3 a 5 procesos que más consumen del recurso relevante, con tendencia («en aumento» en `warn`).
  Agrupados por aplicación (Chrome, no 12 procesos `chrome.exe`).

### 7.2 Rendimiento (tanda 1 muestra; tanda 2 agrega acciones)

![Rendimiento](../../diseno/v2/rendimiento.png)

Arriba, un selector de vistas: **Incidentes (n)** · **Procesos** · **Equipo**. Abre en Incidentes si hay alguno; si
no, en Procesos. Equipo tiene lo que hoy muestra la v1: núcleos, placa de video y batería. Así nada de la v1 queda
inaccesible mientras hay un incidente.

**Con un incidente abierto** (la imagen):

- **Encabezado:** nivel, título, «desde 08:22 · 20 min» y la confianza.
- **Causa probable:** aplicación, cantidad de procesos, consumo actual y la explicación en filas: aumento, parte del
  aumento total, contrafactual («sin Chrome, la memoria estaría en ≈ 66 %») y adelanto temporal («empezó 30 s antes
  que el resto»). Si la carga está repartida, dice «carga repartida» y no nombra un culpable.
- **Acciones**, de menor a mayor riesgo: **Modo eficiencia** (botón principal) · Pausar · Ignorar 1 h · y separado, a
  la derecha y en rojo, **Cerrar Chrome**. Debajo, qué se puede deshacer. Cerrar pide confirmación.
  En la tanda 1 las acciones no están: el lugar lo ocupa la explicación.
- **Gráfico** del recurso de la última hora, con el límite punteado en `crit`, la zona del incidente sombreada y el
  promedio habitual en `chart`.
- **Procesos involucrados** con su papel: `causa` (píldora naranja), `afectado`, `estable`, `esperado` (por ejemplo,
  Windows Update).

**Vista Procesos:** tabla de procesos agrupados por aplicación, ordenable por CPU, memoria y disco (la columna
de energía llega con la tarea 2.6) y con tendencia cuando las líneas base estén listas (tarea 1.12). Si hay más filas
que espacio, se pagina dentro de la tabla.

**Varios incidentes a la vez:** una lista compacta arriba (uno por línea) y el detalle del seleccionado debajo.

### 7.3 Historial (tanda 1)

![Historial](../../diseno/v2/historial.png)

- **Selector de período:** 1 h · 24 h · 7 días · 30 días.
- **Gráfico principal:** la serie real en `chart`, la proyección punteada en `ac` con el rango probable (p10–p90)
  sombreado en `ac` al 12 %, el límite punteado en `crit`. Los gráficos reducen puntos con M4 para no perder picos.
- **Tarjeta de la proyección destacada:** «Disco C: se llena entre 12 y 20 días», con un gráfico de puntos (20 puntos,
  cada uno 5 % de probabilidad) y «más probable: 15 días».
- **Otras proyecciones:** posibles fugas, vida del SSD, salud de la batería, riesgo de freno por temperatura.
- **Aprendiendo:** mientras la línea base no está lista, arriba a la derecha «Aprendiendo lo normal de este equipo ·
  día 2 de 3». En ese período no se muestran avisos basados en lo habitual, sólo los de umbrales fijos.
- **Una proyección que no le gana a «todo sigue igual» en la autoevaluación no se muestra** (tarea 1.16). Con pocos
  datos se muestra «Sin tendencia clara».

### 7.4 Disco (tanda 1 muestra métricas; tanda 3 agrega análisis y limpieza)

![Disco](../../diseno/v2/disco.png)

**En la tanda 1** (sin maqueta propia): las cuatro tarjetas de arriba con lo que haya (actividad y latencia llegan con
la tarea 1.10; mientras tanto no se muestran) y, abajo, la lista de discos de la v1 (espacio por unidad y S.M.A.R.T.
de HWiNFO). «Analizar como administrador», «En qué se usa el espacio» y «Se puede liberar» no aparecen hasta la tanda
3: no se muestran botones deshabilitados.

**Desde la tanda 3** (la imagen):

- **Encabezado:** unidad y modelo; botón «Analizar como administrador» (escaneo rápido por MFT).
- **Cuatro tarjetas:** Libre (en `crit` si queda poco), Actividad, Latencia (con referencia según el tipo de disco),
  Salud (temperatura y TB escritos).
- **En qué se usa el espacio:** barra horizontal apilada en grises con la parte liberable en `ac`, y el detalle por
  categoría.
- **Se puede liberar:** tabla con casilla, categoría, tamaño y seguridad (`alta`, `alta · admin`, `revisar`,
  `sin vuelta atrás`). Lo seguro viene marcado; lo demás, no. Abajo: «Va a la Papelera cuando se puede.»,
  «Vista previa» y el botón principal «Liberar 24,1 GB» con el total marcado.
- Con varios discos, un selector de unidad en el encabezado.

### 7.5 Ajustes (tanda 1)

Sin maqueta; sigue el mismo estilo (tarjetas con filas de título, descripción y control a la derecha).
Contenido: tema (Sistema / Claro / Oscuro); abrir al iniciar sesión y empezar oculta en la bandeja; notificaciones
(activar, nivel mínimo, no molestar en pantalla completa); privacidad (carpeta del historial, exportar, borrar
historial); actualizaciones (lo que ya tiene la v1); acerca de.

## 8. Incidentes y proyecciones: qué datos recibe la interfaz

La interfaz se construye primero, al comienzo de la tanda 1, con los datos que ya lee la v1 y una fuente simulada de
incidentes y proyecciones para probar las pantallas. Las capas de inteligencia (1.8 a 1.16) después llenan ese mismo
modelo.

**Incidente:** id · tipo (`cpu`, `memoria`, `temperatura`, `espacio`, `saludDisco`, `fuga`) · nivel (`info`,
`advertencia`, `critico`) · desde · recurso y su serie · título y dato («qué pasa · dato concreto») · confianza
(`alta`, `media`, `baja`) · causa (aplicación, procesos, consumo, aumento, parte del aumento, contrafactual, adelanto)
o «carga repartida» · procesos involucrados con su papel (`causa`, `afectado`, `estable`, `esperado`) · acciones
posibles (vacía en la tanda 1).

**Sección de cada tipo:** cpu, memoria, temperatura y fuga → Rendimiento; espacio y saludDisco → Disco. La insignia
del menú cuenta los incidentes abiertos de esa sección.

**Proyección:** métrica · horizonte · mediana · rango p10–p90 · cuantiles para el gráfico de puntos · confianza ·
«mostrar» (falso si no pasa la autoevaluación). Una proyección es sólo informativa (Historial), salvo que su p10 caiga
dentro de 3 días: entonces abre un incidente del tipo que corresponda.

**Barra inferior y franja:** un valor en `crit` en la barra siempre corresponde a un incidente crítico abierto; un
valor en `warn` puede no tenerlo (es sólo el umbral fijo).

## 9. Bandeja y notificaciones (tanda 1)

Sin maqueta: usan los controles nativos de Windows, que ya tienen su propio estilo.

- **Cerrar la ventana la oculta** junto al reloj; la app sigue leyendo cada 2 s
  ([decisión 4](../../decisiones.md)). La primera vez muestra una notificación: «La app sigue funcionando junto al
  reloj».
- **Ícono de la bandeja:** el de la app. Con un incidente abierto, el mismo ícono con un punto naranja o rojo según el
  nivel. Tooltip: «CPU 18 % · RAM 86 % · 61 °C».
- **Clic** abre la ventana. **Clic derecho:** Abrir · Pausar avisos 1 h · Salir.
- **Notificaciones** con el formato de los avisos: título «Uso de memoria alto», cuerpo «Chrome aumentó 2,1 GB en
  20 min», botones «Ver detalles» y (desde la tanda 2) la acción sugerida. Clic en la notificación abre la ventana en
  el detalle del incidente.

## 10. Estados especiales

- **Sin inteligencia todavía** (primer día, o mientras se construye la tanda 1): Resumen sin franja y «Mayor consumo»
  sin tendencia; Rendimiento abre en Procesos; Historial muestra las series y «Aprendiendo lo normal de este equipo»
  en lugar de las proyecciones.
- **Arranque:** «Leyendo el sistema…» centrado hasta la primera lectura.
- **Sin HWiNFO:** las tarjetas de temperatura y potencia dicen «Sin datos · Abre HWiNFO con memoria compartida
  activada»; la barra omite la temperatura.
- **Escritorio remoto:** sin animaciones, como en la v1; se indica en el encabezado.
- **Acción que requiere administrador:** el botón muestra `shield_person` y dice «como administrador».
- **Error de lectura:** el punto de la barra pasa a `t3` y el encabezado dice «Sin lecturas desde 08:42».

## 11. Qué queda en manos de quien construya

- La estructura de widgets, la gestión de estado y los nombres en el código.
- Los umbrales exactos de advertencia y crítico (los fija la calibración, tarea 1.17).
- Las animaciones: cortas (150–200 ms), sólo en cambios de sección y de estado, desactivadas en escritorio remoto y si
  Windows tiene las animaciones apagadas.
- Cómo se resume el contenido en tamaños intermedios, respetando el principio 1.
- El subconjunto exacto de glifos de la fuente de íconos.
