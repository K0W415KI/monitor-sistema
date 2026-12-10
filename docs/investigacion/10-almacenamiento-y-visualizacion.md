# 10 · Almacenamiento de series y visualización

**Volumen:** 30 series de máquina × 43.200 muestras/día ≈ 1,3 M puntos. 300 procesos × 5 métricas serían 65 M por día
a 2 s: no conviene guardarlo todo.

## 1. Compresión

- Cuantizar antes: CPU 0,1 %, temperatura 0,1 °C, memoria en páginas de 4 KB; contadores como diferencias.
- Por columna, en bloques de 10 min: delta (o delta-of-delta) + zigzag + varint, y al final `ZLibCodec` de `dart:io`
  (sin dependencias). Timestamp una sola vez por tick.
- Gorilla: ~12× menos; ~96 % de timestamps y ~51 % de valores en 1 bit → ≈ 1,3 B/punto [cálculo propio].
- Chimp y Elf mejoran floats, innecesarios con valores cuantizados. Sprintz: predecir + bit packing en enteros.
- **Estimado:** máquina 1–2 MB/día; procesos (filtrados) 6–10 MB/día.
- Pelkonen et al., Gorilla, PVLDB 2015 ([resumen](https://blog.acolyer.org/2016/05/03/gorilla-a-fast-scalable-in-memory-time-series-database/)) ·
  [Chimp](https://vldb.org/pvldb/vol15/p3058-liakos.pdf), PVLDB 2022 · [Elf](https://www.vldb.org/pvldb/vol16/p1763-li.pdf), PVLDB 2023 ·
  [Sprintz](https://arxiv.org/pdf/1808.02515).

## 2. Retención y rollups

| Nivel | Resolución | Retención |
|---|---|---|
| Crudo | 2 s | 48 h |
| Rollup | 1 min | 30 días |
| Rollup | 15 min / 1 h | 1 año |

- Cada bucket: `count`, `sum`, `sumSq`, `min`, `max`, `last` → media y varianza exactas al fusionar.
- Percentiles: nunca promediar percentiles; guardar **DDSketch** fusionable para las métricas clave.
- Marcar huecos (app cerrada, suspensión): un bucket incompleto no es un cero (idea de RRDtool `xff`).
- ~200–300 MB por año [estimado].
- [Thanos compactor](https://thanos.io/tip/components/compact.md/) · [DDSketch](https://www.vldb.org/pvldb/vol12/p2195-masson.pdf) ·
  [rrdcreate](https://oss.oetiker.ch/rrdtool/doc/rrdcreate.en.html) [URL NV].

## 3. Cómo guardarlo

- **Archivos de segmento append-only**, uno por día y por nivel (`raw/2026-12-08.seg`).
- Registro `[len][tipo][payload][CRC32]`; escritura en lotes cada 30–60 s con `flush()`, sin fsync por muestra.
- Al arrancar, cortar en el último registro con CRC válido (se pierde ≤ 60 s). Retención = borrar archivos enteros.
- Escrituras ≈ 10–15 MB/día: despreciable para el SSD.
- **Descartado:** SQLite (`package:sqlite3` trae biblioteca nativa; WAL duplica escrituras), archivo circular tipo RRD
  (escrituras aleatorias), memory-mapped (no está en `dart:io`).
- [SQLite WAL](https://www.sqlite.org/wal.html) · [package:sqlite3](https://pub.dev/packages/sqlite3).

## 4. Muchos procesos de vida corta

- Identidad `(pid, creationTime)`; agrupación por app: nombre de imagen + hash de la ruta.
- Serie de 2 s sólo para el **top-K (20–30)** por CPU, I/O y private bytes en ventana móvil.
- El resto: rollup de 1 min por app, sólo en minutos con actividad.
- Procesos de < ~30 s: un evento de ciclo de vida (inicio, fin, CPU total, pico de memoria).
- Space-Saving (k = 64) para acotar memoria en ventanas largas. Metwally et al., [ICDT 2005](https://old.cs.ucsb.edu/research/tech_reports/reports/2005-23.pdf).

## 5. Reducir puntos para los gráficos

- **M4** (min, max, primero, último por columna de píxeles) o MinMax: garantiza que se vean los picos.
- LTTB queda lindo pero no garantiza conservar cada pico; MinMaxLTTB combina ambos.
- Si el bucket del rollup coincide con un píxel, el min/max guardado ya es M4.
- Jugel et al., [M4](https://datavis.cs.columbia.edu/files/papers/m4.pdf), PVLDB 2014 · Steinarsson, LTTB, tesis 2013 [NV] ·
  [MinMaxLTTB](https://arxiv.org/pdf/2305.00332).

## 6. Resúmenes visuales

- **Barra de estado (~32 px):** cinco celdas (~90 px): valor actual + mini curva de 60 min de 12–14 px dibujada como banda
  min/max. Horizon chart de 2 bandas para CPU y disco en espacio muy chico.
- **Color neutro**; sólo toma color cuando el valor sale de la línea base propia de esa hora y día.
- Sin parpadeo: histéresis, duración mínima y tope de avisos.
- Detalle sólo bajo demanda (hover/clic), según heurísticas de displays ambientales.
- Pronósticos: banda p10–p90 con la mediana; en el detalle, **quantile dotplot** de ~20 puntos («cuándo se llena el disco»).
- Small multiples por app con misma escala y eje de tiempo.
- Heer, Kong, Agrawala, [Sizing the Horizon](https://idl.uw.edu/papers/horizon), CHI 2009 · Kay et al.,
  [When(ish) is My Bus?](https://idl.uw.edu/papers/when-ish-is-my-bus), CHI 2016 · Mankoff et al.,
  [Heuristic Evaluation of Ambient Displays](https://www.doi.org/10.1145/642611.642642), CHI 2003 · Tufte, Beautiful Evidence, 2006.

## 7. Privacidad

- **Guardar:** nombre de imagen, hash de la ruta, editor/firma, métricas, inicio y fin de cada proceso.
- **No guardar:** líneas de comando, títulos de ventana, usuario o SID.
- Por defecto: crudo 48 h, 1 min 30 días, agregados 1 año. Botones «borrar historial» y «exportar».
- Carpeta en `%LOCALAPPDATA%`, sólo accesible por el usuario.

## Stack recomendado

Muestreo → buffers en RAM (1 h) → cada 60 s codificador columnar (cuantización + delta/zigzag/varint + zlib) → segmentos
diarios con CRC → rollups (1 min / 15 min / 1 h) con DDSketch → top-K con Space-Saving → lectura con M4. Sin dependencias.

## Trampas

Promediar percentiles o medias de buckets de distinto tamaño, huecos tratados como ceros, PID como identidad, mezclar
contadores con medidas instantáneas en rollups, fsync por muestra, LTTB escondiendo picos, barra que parpadea, cambiar la
cuantización sin versión de esquema en el encabezado del segmento.
