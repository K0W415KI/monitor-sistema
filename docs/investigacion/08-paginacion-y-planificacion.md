# 08 · Paginación, gestión de memoria y planificación

## Lección común

Linux (PSI), Android (lmkd), Facebook (oomd, TMO) y macOS pasaron de medir **cantidad libre** a medir **tiempo perdido
esperando**. Y desde Denning (1968) el thrashing es un problema de aislamiento: hay que separar al **culpable** (crece y
acapara) de la **víctima** (sufre los fallos).

## 1. Working set y thrashing

- Denning, [The Working Set Model for Program Behavior](https://cs.uwaterloo.ca/~brecht/courses/epfl/Possible-Readings/vm-and-gc/working-set-model-denning-sosp-1967.pdf), CACM 1968.
- Denning, [Thrashing: Its Causes and Prevention](https://cs.uwaterloo.ca/~brecht/courses/epfl/Possible-Readings/vm-and-gc/thrashing-denning-afips-1968.pdf), AFIPS 1968.
- Chu & Opderbeck, [The Page Fault Frequency Replacement Algorithm](https://researchr.org/publication/ChuO72), AFIPS 1972: si la
  frecuencia de fallos de un proceso supera un umbral, necesita más marcos. Base directa de un detector por tasa de fallos.
- Criterio L = S: thrashing cuando el tiempo de ejecución entre fallos se acerca al tiempo de servicio de un fallo [NV fuente primaria].
- Belady et al., [An anomaly in space-time characteristics](https://cacm.acm.org/research/an-anomaly-in-space-time-characteristics-of-certain-programs-running-in-a-paging-machine), CACM 1969:
  más memoria no siempre da menos fallos → no prometer «liberando X se resuelve».
- **En Windows:** medir fallos duros por segundo de CPU (tiempo virtual), no sólo por segundo de reloj.

## 2. Reemplazo de páginas y señales observables

- 2Q ([VLDB 1994](https://www.vldb.org/conf/1994/P439.PDF)), LIRS ([SIGMETRICS 2002](https://xiaodongzhang1911.github.io/lirs-sigmetrics-02.html)),
  CLOCK-Pro ([USENIX ATC 2005](https://www.usenix.org/legacy/event/usenix05/tech/general/jiang.html)), ARC ([FAST 2003](https://www.usenix.org/conference/fast-03/arc-self-tuning-low-overhead-replacement-cache)):
  todos guardan historia de lo expulsado para distinguir «volvió porque se expulsó de más» de «primera vez».
- Linux [`mm/workingset.c`](https://sources.debian.org/src/linux/6.1.8-1/mm/workingset.c): shadow entries y *refault distance*.
  [MGLRU](https://docs.kernel.org/admin-guide/mm/multigen_lru.html) `min_ttl_ms` ≈ 1000 ms elimina casi todo el jank en escritorio.
- **Windows** ([Russinovich, PDC10](https://learn.microsoft.com/en-us/archive/blogs/tims/pdc10-mysteries-of-windows-memory-management-revealed-part-two)):
  reemplazo local (recorta primero el propio working set); lo recortado va a standby/modified (caché, 8 prioridades);
  «Available» incluye standby; la memoria comprimida se resuelve con fallos **blandos**.
- **Análogo de refault en Windows** ([contadores Memory](https://learn.microsoft.com/id-id/previous-versions/ms804008(v=msdn.10))):
  `Transition Faults/sec` (refault barato desde standby), `Page Reads/sec` (disco; incluye archivos mapeados). No hay
  refault distance; «working set recortado + fallos blandos altos + standby cayendo» es el equivalente funcional [propuesta].

## 3. Métricas de presión

- [PSI](https://docs.kernel.org/accounting/psi.html): fracción de tiempo con alguna (*some*) o todas (*full*) las tareas trabadas.
- [TMO](https://www.pdl.cmu.edu/PDL-FTP/NVM/tmo_asplos22.pdf), ASPLOS 2022: PSI como realimentación, 20–32 % de memoria ahorrada.
- [lmkd](https://source.android.com/docs/core/perf/lmkd): dejó vmpressure por los falsos positivos.
- [systemd-oomd](https://man7.org/linux/man-pages/man8/systemd-oomd.service.8.html): presión sostenida 30 s; 40 % usuario, 60 % sistema.
- macOS: [memory pressure warn/critical](https://developer.apple.com/tutorials/data/documentation/dispatch/dispatch_memorypressure_warn.md).
- Windows: [CreateMemoryResourceNotification](https://learn.microsoft.com/windows/win32/api/memoryapi/nf-memoryapi-creatememoryresourcenotification), binaria y gruesa.

## 4. Culpable y víctima

- Liang et al., [Acclaim](https://www.usenix.org/conference/atc20/presentation/liang-yu), ATC 2020: las apps de fondo
  retienen páginas y penalizan injustamente al primer plano.
- Lebeck et al., [End the Senseless Killing (Marvin)](https://usenix.org/conference/atc20/presentation/lebeck), ATC 2020.
- Quien hace los fallos duros suele ser la **víctima**; el **culpable** crece en memoria privada mientras otros pierden
  working set.

## 5. CPU y «se cuelga todo»

- Gregg, [USE method](https://brendangregg.com/usemethod.html): saturación = longitud de la cola; el promedio esconde
  núcleos saturados.
- [`Processor Queue Length`](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-2000-server/cc940375(v=technet.10)):
  total, snapshot, regla clásica > 2 por CPU sostenido; usar mediana y percentiles
  ([CMG 2002](https://www.cs.umb.edu/~eb/goalmode/cmg2002final.doc), autor [NV]).
- [EEVDF](https://docs.kernel.org/scheduler/sched-eevdf.html) reemplazó a CFS en Linux 6.6.
- Lo que mejor predice la falta de respuesta: cola saturada + espera de memoria + caída de frecuencia; el % de CPU solo
  no alcanza [propuesta razonada].

## 6. Fugas

- SWAT ([ASPLOS 2004](https://www.microsoft.com/en-us/research/?p=330515)), Bell/Sleigh ([ASPLOS 2006](https://cs.utexas.edu/~mckinley/papers/bell-asplos-2006.pdf)),
  LeakSurvivor ([ATC 2008](https://www.usenix.org/conference/2008-usenix-annual-technical-conference/leaksurvivor-towards-safely-tolerating-memory)):
  necesitan instrumentar el heap; no sirven desde afuera.
- RESIN ([OSDI 2022](https://www.usenix.org/conference/osdi22/presentation/lou-resin)): su etapa de detección sí es
  portable (crecimiento de cada entidad contra su población y su propia historia).

## Señales derivadas recomendadas [propuesta]

Muestras de 2 s, decisiones sobre ventanas de 30 s a 5 min. N = CPUs lógicas.

**Memoria del sistema**
- `CommitRatio = CommitCharge / CommitLimit`; `AvailRatio = Available / RAM`.
- `HardRate = ΔPageReads/Δt`; `SoftRate = ΔTransitionFaults/Δt`; `CompGrowth = Δ(almacén comprimido)/Δt`.
- `MemStall ≈ min(1, HardRate × S)`, con `S` = latencia media de lectura del disco del pagefile (medida, no fija).
  Análogo aproximado de PSI *some* (cota superior).
- Alerta: `MemStall` alto + `AvailRatio` bajo + `CompGrowth > 0` sostenidos ≥ 30 s.

**Thrashing por proceso**
- `L_i = ΔCPU_i / ΔHard_i`; `R_i = S / L_i` (> 1: espera páginas más de lo que computa).
- `Churn_i`: working set cayendo con fallos blandos altos (recorte y refault).

**CPU**
- `Q = med(ProcessorQueueLength) / N`: saturación si `Q > 2` sostenido y utilización p90 > 90 %. También por núcleo.
- `Share_i = ΔCPU_i / (Δt · N)`. Freno: rendimiento del procesador < ~70 % con carga alta [contador NV].

**Ranking**
- `Grow_i` = pendiente Theil–Sen de private bytes en 5–10 min, normalizada por RAM.
- `Culprit_i = Grow_i · (PrivateWS_i / ΣPrivateWS) · [sistema bajo presión]`, penalizado si el proceso no sufre fallos.
- `Victim_i = R_i` alto con working set estable o cayendo.
- Fuga: R² alto, sin retroceso tras inactividad, crecimiento sobre su línea base propia.

## Trampas

- Poca memoria *free* es normal. Nunca culpar a Memory Compression.
- `PageFaultCount` mezcla blandos y duros. Abrir apps genera ráfagas de `Page Reads` (archivos mapeados): exigir que se sostenga.
- La cola es un snapshot total con sesgo. Usar working set privado (el compartido se cuenta varias veces).
- `S` cambia mucho entre HDD y NVMe: medirlo. Histéresis y duración mínima siempre.
