# Backlog

Trabajo planificado para la versión 2. Orden acordado el 2026-12-08 (ver [decisiones](decisiones.md)):
**0. Diseño visual completo → 1. Inteligencia (con la interfaz nueva que la muestra) → 2. Rendimiento → 3. Disco → 4. Más adelante.**

Cada tarea enlaza la investigación que la sostiene. Estado: ⬜ pendiente · 🟨 en curso · ✅ hecha.
Los umbrales marcados [propuesta] se calibran con datos reales (tarea 1.17).

---

## Tanda 0 · Diseño visual completo

Diseñar desde ya la ventana entera pensando en todas las tandas, aunque se construya por partes. Con la skill ui-ux-pro-max.

| # | Tarea | Estado |
|---|---|---|
| 0.1 | Estructura de la ventana: sin scroll, redimensionable, tamaño mínimo, menú lateral con nombres (Resumen, Rendimiento, Disco, Historial, Ajustes). Íconos Material Symbols Rounded. | ✅ |
| 0.2 | Barra inferior de estadísticas siempre visible: 18 px, sólo texto, CPU, RAM, temperatura, disco, batería; color sólo fuera de lo normal. [10](investigacion/10-almacenamiento-y-visualizacion.md) | ✅ |
| 0.3 | Pantalla de incidente: culpables, explicación con confianza, acciones por riesgo (aunque las acciones lleguen en la tanda 2). [09](investigacion/09-ranking-atribucion-aprendizaje.md) | ✅ |
| 0.4 | Proyecciones con incertidumbre (banda p10–p90, quantile dotplot). [07](investigacion/07-proyeccion.md) | ✅ |
| 0.5 | Pantalla de disco: mapa del espacio, categorías limpiables, vista previa antes de borrar. [03](investigacion/03-disco.md) | ✅ |
| 0.6 | Notificación de Windows y menú de la bandeja (descritos en el documento, sin maqueta: controles nativos). [04](investigacion/04-bandeja-y-notificaciones.md) | ✅ |
| 0.7 | [Documento de diseño](superpowers/specs/2026-12-08-interfaz-v2-design.md) aprobado por el dueño. | ✅ |
| 0.8 | Paleta «Grafito y amarillo» con tema oscuro y claro; el tema sigue al de Windows. | ✅ |
| 0.9 | Regla de textos: español neutro, sin voseo, avisos «qué pasa · dato concreto». | ✅ |

## Tanda 1 · Inteligencia

La primera tanda que se construye. Incluye la interfaz nueva y la bandeja porque la inteligencia tiene que verse en
la ventana y seguir vigilando con la app minimizada.

### 1.A · Interfaz y bandeja

Plan: [2026-12-08-interfaz-y-bandeja](superpowers/plans/2026-12-08-interfaz-y-bandeja.md). Pendiente de revisión manual del dueño: notebook 1366×768 a 150 %, reinicio real de Explorer, toast real con la app instalada, Asistente de concentración / No molestar, pantalla completa, `NIM_ADD` al iniciar sesión, actualización real con Velopack y revisión visual del ícono, menú y tooltip de la bandeja.

| # | Tarea | Estado |
|---|---|---|
| 1.1 | Nuevo layout sin scroll según el [documento de diseño](superpowers/specs/2026-12-08-interfaz-v2-design.md): estructura, barra inferior, Resumen, Historial, Ajustes. | ✅ |
| 1.1b | Tokens de la paleta en los dos temas (reemplazan la clase `T` de `tema.dart`) y cambio de tema en vivo siguiendo a Windows. | ✅ |
| 1.1c | Fuente Material Symbols Rounded como asset, con subconjunto de glifos. | ✅ |
| 1.1d | Todos los textos en un solo archivo, reescritos en español neutro (migrar el voseo de la v1). | ✅ |
| 1.2 | Cerrar = ocultar en la bandeja; menú Abrir / Salir; reaparece si Explorer se reinicia. | ✅ |
| 1.3 | Instancia única (mutex + traer la ventana existente al frente). | ✅ |
| 1.4 | Tamaño mínimo (`WM_GETMINMAXINFO` con DPI) y tamaño inicial ajustado a la pantalla. | ✅ |
| 1.5 | Notificaciones toast con botones (opción B), con globo como fallback. | ✅ |
| 1.6 | Salida limpia en todos los caminos (actualización, apagado) sin ícono fantasma. | ✅ |
| 1.7 | Medir el consumo con la ventana oculta (meta ≈ 0 % CPU). Medido el 2026-12-08 con `tool/medir_oculta.ps1` (release, 5 min tras 60 s de calentamiento, 12 núcleos lógicos), con la lectura cada 2 s también oculta (spec §9): CPU medio 0,043 % del total (1,55 s de CPU en 300 s), memoria privada 181 MB, working set 175 MB. Sin datos de HWiNFO en esta medición (perfil de usuario vacío). | ✅ |

### 1.S · Sensores sin HWiNFO

Va antes de las capas de inteligencia, porque son las que consumen estos datos. Detalle en la
[investigación 11](investigacion/11-sin-hwinfo.md).

| # | Tarea | Investigación | Estado |
|---|---|---|---|
| 1.S1 | **Lectura nativa sin administrador:** potencia del procesador (Energy Meter / EMI), frecuencia efectiva y «% Performance Limit» (con `PdhAddEnglishCounterW` por el idioma), GPU (carga, memoria y frecuencia por D3DKMT y contadores; temperatura y ventilador si el adaptador los da), batería (`IOCTL_BATTERY_*`), salud NVMe (registro de salud con el disco abierto con acceso 0) y actividad de disco. | [11](investigacion/11-sin-hwinfo.md) | ✅ |
| 1.S2 | **Presión térmica sin grados:** indicador a partir de «% Performance Limit», potencia y zonas ACPI o WMI del fabricante cuando existan; reemplaza el «freno» de HWiNFO. | [11](investigacion/11-sin-hwinfo.md) | ✅ |
| 1.S3 | **HWiNFO pasa a opcional:** la app deja de abrirlo sola (no más avisos de UAC); si el usuario lo tiene abierto, se usa sólo para los grados del procesador. Textos e interfaz para «sin temperatura del procesador». | [11](investigacion/11-sin-hwinfo.md) | ✅ |
| 1.S4 | **Verificar en otros equipos:** Energy Meter en Ryzen, temperatura de GPU dedicada (NVIDIA/AMD), NVMe detrás de VMD, temperatura de discos SATA. La herramienta (`tool/probar_sensores.dart`) y la tabla de la investigación 11 están listas; falta correrla en esos equipos. | [11](investigacion/11-sin-hwinfo.md) | 🟨 |
| 1.S5 | **Grados del procesador con PawnIO opcional:** detectar si está instalado (registro `HKLM\…\Uninstall\PawnIO`), leer MSR (Intel) y SMN (AMD) por sus IOCTL desde un helper elevado propio, sin empaquetar el controlador; si no está, mostrar «Instalar PawnIO» con enlace a pawnio.eu. Verificar el ACL de `\Device\PawnIO`, la licencia de los módulos y la convivencia con anticheats. | [11](investigacion/11-sin-hwinfo.md) | ✅ |

### 1.B · Capas de inteligencia (1 a 6)

**Hecho cuando:** la app guarda historial, detecta sobrecargas de CPU, memoria y calor con pocas falsas alarmas por día,
nombra culpables con explicación y confianza, y muestra proyecciones con rango; todo con < 0,5 % de CPU total.

| # | Tarea | Investigación | Estado |
|---|---|---|---|
| 1.8 | **Historial persistente:** cuantización + delta/zigzag/varint + zlib, segmentos diarios con CRC, rollups 2 s (48 h) / 1 min (30 d) / 1 h (1 año) con count/sum/sumSq/min/max/last, huecos marcados, versión de esquema. | [10](investigacion/10-almacenamiento-y-visualizacion.md) | ✅ |
| 1.9 | **Identidad y agrupación de procesos:** `pid + CreateTime`, árbol de procesos validado, apps por imagen + ruta, tabla curada de cargas conocidas, top-K con serie fina y eventos para procesos cortos. | [09](investigacion/09-ranking-atribucion-aprendizaje.md), [10](investigacion/10-almacenamiento-y-visualizacion.md) | ✅ |
| 1.10 | **Lectura ampliada:** private bytes, fallos duros, I/O por proceso, commit/límite, cola de procesador, latencia de disco (`IOCTL_DISK_PERFORMANCE`). Verificar offsets con prueba. | [02](investigacion/02-memoria.md), [03](investigacion/03-disco.md), [08](investigacion/08-paginacion-y-planificacion.md) | ✅ |
| 1.11 | **Señales derivadas:** `MemStall`, `CommitRatio`, `AvailRatio`, `CompGrowth`, thrashing por proceso (`R_i`, `Churn_i`), saturación de CPU por núcleo, freno térmico/potencia. | [08](investigacion/08-paginacion-y-planificacion.md) | ✅ |
| 1.12 | **Líneas base:** EWMA robusta (Welford + recorte Huber + piso de σ), fracción activa, DDSketch por hora para top-N y sistema, contexto (activo, batería, pantalla completa) + franja horaria con shrinkage, estado «aprendiendo» 24–72 h. | [06](investigacion/06-estadistica-streaming.md) | ✅ |
| 1.13 | **Detección:** CUSUM sobre series estandarizadas, histéresis, duración mínima, enfriamiento, agrupación en incidentes, tope de avisos, línea base congelada durante la alerta. Reglas de CPU y memoria como piso. | [01](investigacion/01-cpu.md), [02](investigacion/02-memoria.md), [06](investigacion/06-estadistica-streaming.md) | ✅ |
| 1.14 | **Culpables y explicación:** puntaje por cuota, EWMA, histéresis de top-k, Pareto, separar culpable/víctima, adelanto temporal, contrafactual, confianza, «carga repartida», «esperado: …». | [08](investigacion/08-paginacion-y-planificacion.md), [09](investigacion/09-ranking-atribucion-aprendizaje.md) | ✅ |
| 1.15 | **Proyecciones:** ETS amortiguado + ACI; disco (Theil–Sen con escalones), commit, fugas (prefiltro + Mann–Kendall corregido + Sen), térmica (RC + RLS), SSD (años al ritmo actual), batería (EWMA doble). «Sin tendencia» con pocos datos. | [07](investigacion/07-proyeccion.md) | ✅ |
| 1.16 | **Autoevaluación nocturna:** backtest con MASE, pinball y cobertura; ocultar proyecciones que no le ganan a «todo sigue igual». | [07](investigacion/07-proyeccion.md) | ✅ |
| 1.17 | **Calibración:** grabar días reales, harness de replay determinista con el mismo código, inyección de escalones/rampas/picos, métricas por evento y falsas alarmas por día. Hecho el replay (`tool/replay.dart`). Calibración del 2026-12-09 sólo con días sintéticos: 0 h reales grabadas (en el desarrollo la app grabó en carpetas temporales); 3 días sintéticos (72 h, semilla fija; ciclo diario, ruido, picos de fondo y ráfagas de trabajo), 47 h evaluadas con la base aprendida, 5 escalones de CPU (+50 puntos, 2 min), 3 rampas de commit (+2 puntos/min, 20 min) y 5 picos de 10 s. Antes: 11,2 falsas alarmas por día, precisión 0,15. Después (piso de σ de potencia 3 W y tope de z 5, [propuesta]): 1,5 falsas alarmas por día, precisión 0,63, demora mediana 64 s. El tope de z 5 retrasa la apertura de un escalón de CPU de 30–60 s a 62–67 s; con 6 o 5,5 abre a los 51–59 s pero da 2,0 falsas alarmas por día en los 3 días, así que queda 5. En la corrida corta de 2 días (23 h evaluadas), 5 da 2,1 por día (dos avisos, CPU y potencia, de un mismo pico de fondo) y 5,5 y 6 dan 3,1: ninguno queda en 2 o menos ahí. Con el piso de σ de 3 W, una rampa de potencia de menos de ~3 W/min ya no abre sola (la cubren la CPU y la temperatura). Las inyecciones de CPU cambian sólo la CPU total: no tocan núcleos, apps, potencia ni temperatura. Un aviso que ya estaba abierto antes del evento no cuenta como detección. Recall contando todas las fuentes (detector estadístico, reglas de piso y proyecciones): 0,63 (escalones de CPU 4 de 5; rampas de commit 1 de 3, por la regla de presión de memoria). Recall del detector estadístico solo: 0,50 (CPU 4 de 5; commit 0 de 3). **Límite conocido:** una rampa de commit de +2 puntos/min durante 20 min (de ~50 % a ~86–97 %) no abre aviso salvo que pase el piso de presión: el σ aprendido del commit (6–7 puntos) da z 3–5, y la proyección del commit llega a «posible en N min» pero no pide incidente porque la cota baja de su banda no alcanza el 100 % dentro de los 30 min. No se bajaron más umbrales: los que lo arreglaban superaban 2 falsas alarmas por día. Las fugas de una app las cubre la 1.15. **Revisión final de la 2.0.0** (un pico que sube CPU y potencia es un solo incidente: la potencia se junta con la CPU): en los 3 días, 1,0 falsas alarmas por día, precisión 0,71, recall 0,63 (detector estadístico solo 0,50), demora mediana 64 s; en la corrida de 2 días, 1,0 por día (antes 2,1) y, con las inyecciones, precisión 0,83, recall 0,63 y demora mediana 62 s. **La calibración con días reales sigue después de la release.** | [06](investigacion/06-estadistica-streaming.md) | ✅ |
| 1.18 | **Presupuesto:** medir costo por tick (meta < 1 ms) y consumo total (< 0,5 % CPU). Medido el 2026-12-09 (`tool/medir_motor.dart` en release AOT, 40 apps, base aprendida, 1800 ticks; `tool/medir_oculta.ps1` con el build de release y sensores nativos). Costo por tick: p50 entre 0,41 y 1,22 ms en 10 corridas (mediana de las corridas 0,94 ms; 0,41–0,53 ms con la máquina quieta) y p99 entre 4,0 y 14,8 ms. La dispersión sigue a la carga de la máquina: la misma corrida tarda de 47 a 116 s en total; con los umbrales anteriores, 0,55 ms en una corrida quieta. Remedido el 2026-12-09 con proyecciones activas (30 días de historia horaria leída por la fuente real, disco, commit, una fuga, batería, SSD y freno): antes de bajar el costo, p50 0,56–1,14 ms y p99 5,4–9,4 ms en 5 corridas; después (cada muestra se reduce una sola vez para proyectar, el mapa de apps sólo cuando hace falta y la lista de recientes sólo en los ticks que proyectan), p50 0,47–0,90 ms y p99 2,4–5,3 ms en 5 corridas. Con p99 bajo 8 ms, las proyecciones siguen en el mismo hilo. App con la ventana oculta: 0,13 % y 0,14 % de CPU del total (5 y 20 min), unos 220 MB privados. Historial: 3,0 KB/min de crudo y 3,8 KB/min en total (crudo + minuto + hora) en régimen, medido como diferencia entre una corrida de 6 min y una de 21 min; con días sintéticos, 3,4 KB/min con 40 apps. | — | ✅ |
| 1.19 | **Privacidad:** no guardar líneas de comando ni títulos; carpeta en `%LOCALAPPDATA%`; borrar y exportar historial. | [10](investigacion/10-almacenamiento-y-visualizacion.md) | ✅ |

## Tanda 2 · Rendimiento (CPU y memoria con acciones)

| # | Tarea | Investigación | Estado |
|---|---|---|---|
| 2.1 | Acciones. Hecho en la 2.1.0: modo eficiencia (EcoQoS), pausar y reanudar, cerrar y forzar el cierre, ignorar 1 h; el estado original se guarda y se restaura, y se revalida `pid` + hora de creación. Quedan afuera la prioridad y el tope de CPU ([diseño](superpowers/specs/2026-12-10-acciones-design.md)). Falta el modo automático (2.1b). | [01](investigacion/01-cpu.md), [02](investigacion/02-memoria.md) | 🟨 |
| 2.1b | **Modo automático**, sólo si las mediciones y los reportes de varios equipos muestran que el modo eficiencia sirve. Requisitos, además de los del §4 del diseño: comprobar el uso de CPU del programa en la lectura del momento, porque el valor guardado puede tener hasta 60 s; que el objetivo se sostenga varias lecturas seguidas y haya subido sobre su propio nivel anterior; reconocer qué programa está en primer plano en las apps de la Tienda, donde Windows informa `ApplicationFrameHost`; y saber si está usando audio. | [01](investigacion/01-cpu.md) | ⬜ |
| 2.2 | Lista de exclusión (críticos, protegidos, sistema, la propia app, HWiNFO) y «Requiere administrador» cuando corresponde. Hecho en la 2.1.0. | [01](investigacion/01-cpu.md) | ✅ |
| 2.3 | Botones de acción en las notificaciones (sólo modo eficiencia) y en la pantalla de incidente. Hecho en la 2.1.0. | [04](investigacion/04-bandeja-y-notificaciones.md) | ✅ |
| 2.4 | Deshacer todo al salir de la app, y lo que haya quedado de una falla al volver a abrirla. Hecho en la 2.1.0. Falta probar a mano el cierre de sesión de Windows con una acción en curso. | [01](investigacion/01-cpu.md) | ✅ |
| 2.5 | **Aprendizaje de decisiones (capa 8):** contadores Beta por app/recurso/contexto, silenciado, posponer, acción sugerida, «olvidar lo aprendido». | [09](investigacion/09-ranking-atribucion-aprendizaje.md) | ⬜ |
| 2.6 | **Batería por proceso (capa 7):** RLS de potencia con intervalo, base del sistema separada, «te cuesta X min de batería». | [05](investigacion/05-ideas-de-papers.md), [09](investigacion/09-ranking-atribucion-aprendizaje.md) | ⬜ |
| 2.7 | **Tarjeta gráfica a la vista:** quinta tarjeta en Resumen (carga con su gráfico, grados y memoria; lleva a Rendimiento › Equipo), «GPU» en la barra inferior, GPU como segunda línea de Últimos 15 minutos cuando supera a la CPU por 10 puntos (con leyenda) y GPU y Temp. GPU en Historial. Umbral propio de grados de la placa: 83 / 92 °C [propuesta], sin rojo porque no hay incidente de temperatura de GPU. Visto en la app real con una RTX 3060 en reposo (2026-12-13); falta verlo con la placa bajo carga. Sale en la 2.2.0. | — | ✅ |

## Tanda 3 · Disco

| # | Tarea | Investigación | Estado |
|---|---|---|---|
| 3.1 | Métricas: %activo, latencia, cola, MB/s, IOPS por disco; I/O por proceso; regla de cuello de botella por tipo de disco. | [03](investigacion/03-disco.md) | ⬜ |
| 3.2 | Analizador de espacio sin admin (enumeración por handle) y con admin (MFT), sin doble conteo (junctions, hard links), tamaño lógico y en disco, archivos de OneDrive. | [03](investigacion/03-disco.md) | ⬜ |
| 3.3 | Categorías limpiables con medición y limpieza segura (tabla de la investigación 03), cachés de desarrollo. | [03](investigacion/03-disco.md) | ⬜ |
| 3.4 | Borrado a la Papelera con vista previa, archivos en uso omitidos, advertencia si no entra en la Papelera; tareas de sistema en un auxiliar elevado. | [03](investigacion/03-disco.md) | ⬜ |
| 3.5 | Duplicados (tamaño → hash parcial → hash completo), nunca sobre archivos de la nube. | [05](investigacion/05-ideas-de-papers.md) | ⬜ |
| 3.6 | Salud de SSD: tendencia de errores incorregibles y reasignados como alerta; «% de vida» informativo. | [05](investigacion/05-ideas-de-papers.md), [07](investigacion/07-proyeccion.md) | ⬜ |

## Tanda 4 · Más adelante (ideas experimentales)

| # | Idea | Investigación |
|---|---|---|
| 4.1 | Ventanas colgadas (`IsHungAppWindow`) como señal de lo que el usuario percibe. | [05](investigacion/05-ideas-de-papers.md) |
| 4.2 | BOCPD para un «desde cuándo» del cambio de régimen. | [06](investigacion/06-estadistica-streaming.md) |
| 4.3 | Puntaje de estrés multivariado (Mahalanobis robusto). | [06](investigacion/06-estadistica-streaming.md) |
| 4.4 | Shapley para atribuir temperatura y latencia por contención. | [09](investigacion/09-ranking-atribucion-aprendizaje.md) |
| 4.5 | Importar historial de SRUM/E3 con permiso de administrador. | [05](investigacion/05-ideas-de-papers.md) |
| 4.6 | «Buckets» de uso al estilo Android para sugerir EcoQoS sólo con batería. | [05](investigacion/05-ideas-de-papers.md) |
| 4.7 | Modo avanzado con ETW (fallos duros e I/O finos). | [05](investigacion/05-ideas-de-papers.md) |
| 4.8 | Perfiles de comportamiento por app con clustering diario. | [09](investigacion/09-ranking-atribucion-aprendizaje.md) |
| 4.9 | Half-Space Trees / Spectral Residual sobre las series del sistema; Matrix Profile offline. | [06](investigacion/06-estadistica-streaming.md) |
| 4.10 | **Driver propio para los grados del procesador** (WDM en C, un IOCTL de sólo lectura). Descartado por ahora por el costo de la firma (EV + Partner Center); revisar si aparece una vía de firma gratuita para proyectos de código abierto. | [11](investigacion/11-sin-hwinfo.md) |

## Pendientes menores para la 2.0.x

Encontrados en la revisión final de la 2.0. Ninguno pierde datos ni da un aviso engañoso en el uso normal.

| # | Qué | Dónde |
|---|---|---|
| 5.1 | Si el proveedor de datos falla en un tick, los incidentes del motor se vuelven a avisar en el siguiente. | `lib/estado.dart` |
| 5.2 | Al recuperar el historial, las horas no descartan archivos con fecha futura (la lectura normal sí). | `lib/historial/almacen.dart` |
| 5.3 | ✅ 2.0.1: la espera para relanzar el lector se duplica hasta un minuto. | `lib/lector.dart` |
| 5.5 | El instalador de PawnIO y el lector se esperan sin límite de tiempo: si uno se cuelga, sus botones quedan deshabilitados hasta reiniciar la app. | `windows/runner/sha256_sensores.cpp` |
| 5.6 | Si Windows se apaga mientras la app arranca, el registro dice que la sesión anterior no cerró bien. | `lib/main.dart` |
| 5.4 | `tarjeta_temperatura_test` depende de una fuente de `C:\Windows\Fonts`. | `test/ui/` |

## Pendientes menores de la 2.1.0

Encontrados en las revisiones de las acciones. Ninguno deja un programa cambiado sin que la app lo sepa.

| # | Qué | Dónde |
|---|---|---|
| 6.1 | La prueba de fugas de handles no cubre el caso de acceso denegado. | `test/acciones/procesos_test.dart` |
| 6.2 | Al pasar de pausa a modo eficiencia, si no se puede escribir el archivo, el programa queda reanudado y sin la acción nueva. La ventana lo dice. | `lib/acciones/ejecutor.dart` |
| 6.3 | Si `acciones.json` se daña dos veces, la segunda copia reemplaza a la primera. | `lib/acciones/diario.dart` |
| 6.4 | Al volver a poner una acción, un proceso que no se había podido deshacer conserva la espera del intento anterior. | `lib/acciones/ejecutor.dart` |
| 6.5 | Si Windows niega el acceso a un proceso, se vuelve a leer la lista entera de procesos para evaluarlo. | `lib/acciones/procesos.dart` |
| 6.6 | Las tres pruebas del objetivo en memoria miran 60 lecturas, no hasta el cierre del incidente. | `test/inteligencia/objetivo_test.dart` |
| 6.7 | Si falla un cierre, el registro no aclara que Windows no dio un código. | `lib/acciones/control.dart` |
| 6.8 | «Deshacer todo» anota el código de la primera falla en todos los programas. | `lib/acciones/control.dart` |
| 6.9 | Lo que quedó sin deshacer de otra sesión no frena el aprendizaje de lo normal de ese programa. | `lib/acciones/control.dart` |
| 6.10 | Un aviso que Windows no llegó a mostrar igual cuenta para el máximo de uno cada 5 minutos. | `lib/avisos.dart` |
| 6.11 | «Ver detalles» de un aviso de disco puede abrir Rendimiento. | `lib/avisos.dart` |
| 6.12 | La función que acorta el identificador de un aviso para que Windows lo reemplace no tiene prueba automática. | `windows/runner/notificaciones.cpp` |
| 6.13 | Con el texto de Windows al 150 %, los núcleos de Equipo no entran en su tarjeta. Viene de antes de la 2.1.0. | `lib/ui/equipo.dart` |
| 6.14 | Al desinstalar la app con el modo eficiencia puesto, ese programa queda así hasta que se cierra. | `windows/runner/` |
| 6.15 | Las acciones no se probaron en Windows 10. | `lib/acciones/` |
| 6.16 | Al pausar un programa, el incidente puede dejar de señalarlo porque ya no consume: «Reanudar» sale de la tarjeta y queda sólo el «Deshacer» de la línea de arriba. | `lib/ui/acciones.dart` |
| 6.17 | Un programa fuera de la tabla de nombres se muestra en minúsculas en las acciones y en la causa. | `lib/inteligencia/cargas_conocidas.dart` |

## Tanda 7 · Celular

La 2.3.0 trae la lectura desde el celular (estado, métricas e incidentes) con la app WOL-Android. Sigue:

| # | Tarea | Estado |
|---|---|---|
| 7.0 | API local de sólo lectura, clave y QR de vinculación. | ✅ |
| 7.1 | Acciones desde el celular: modo eficiencia, cerrar programa, apagar y suspender el equipo. Con confirmación en el celular, registro en `acciones.json` y una clave de escritura aparte. | ⬜ |
| 7.2 | Avisos en el celular cuando se abre un incidente (sin nube: el celular consulta cada tanto, o un servicio de push a definir). | ⬜ |
| 7.3 | Crear la regla de firewall para redes privadas desde el instalador, en vez de esperar la pregunta de Windows. | ⬜ |
| 7.4 | Probar en Windows la lectura de la MAC (`GetAdaptersAddresses`) en equipos con varias placas de red. | ⬜ |
