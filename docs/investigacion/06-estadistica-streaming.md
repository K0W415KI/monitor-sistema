# 06 · Estadística en streaming, líneas base y anomalías

**Escala:** ~300 procesos × 5 métricas ≈ 1.500 series, 43.200 muestras por día cada una. El estado por serie tiene que
caber en decenas de bytes; las estructuras más grandes, sólo para el top-N y las señales del sistema.

## 1. Estadística de una pasada

- **Todas las series:** media y varianza con ponderación exponencial en forma Welford/West (3 doubles, ~10 operaciones).
  Incremental, no `E[x²] − E[x]²` (pierde precisión). Welford 1962; Finch 2009 [NV].
- **Cuantiles (top-N y sistema): DDSketch** [1]. Error relativo garantizado y fusionable. Con α = 2 % entre 0,1 y
  100 % de CPU, ~175 buckets + contador de ceros, < 0,4 KB. Un sketch por hora; «últimos 7 días» = fusionar 168.
- Descartados: P² (no fusiona ni ventanea), GK/KLL [2] (error de rango, malo con colas pesadas), t-digest [3]
  (más complejo, fusión no determinista).

## 2. Robustez

- Datos con muchos ceros: separar probabilidad de estar activo (EWMA) y distribución de los valores > 0.
- Escala robusta del sketch: (Q75 − Q25) / 1,349.
- **Filtro de Hampel** [4] sobre crudos (ventana 7, 3·MAD) para glitches de contadores (primer delta de un PID,
  vuelta de suspensión).
- Recortar la entrada a mediana ± 3·escala antes de alimentar la línea base (Huber/winsorizing).
- **Piso de σ** (por ejemplo 0,5 % de CPU, 1 °C): si no, MAD = 0 da z infinito.

## 3. Cambios de régimen

- **Principal: CUSUM de Page** sobre la serie estandarizada, un lado, k = 0,5, h = 5 σ. O(1). EWMA chart para cambios
  chicos sostenidos. SPRT como marco teórico de «¿es sostenido?».
- **BOCPD** [5] truncado a 100–200 longitudes: sólo 3–5 series del sistema agregadas por minuto.
- **ADWIN** [6] O(log W): primera señal de fuga (cambio de nivel en private bytes).
- KSWIN [7]: O(n log n), sólo en lotes por minuto.

## 4. Lo normal en una PC personal

- **Contexto antes que reloj:** activo/inactivo, enchufado/batería, pantalla completa; después franja horaria
  (hora × laborable/fin de semana, 48 bins).
- Pocos datos por bin: shrinkage empírico-bayesiano `media_bin·n/(n+n₀) + media_global·n₀/(n+n₀)`, n₀ ≈ 30.
- **Arranque en frío:** 24–72 h con umbrales absolutos y estado «aprendiendo». Persistir sketches cada hora.
- OneShotSTL [8] (O(1), ~20 µs/punto en Java): sólo para pocas series del sistema.

## 5. Detectores de anomalías

| Método | Costo | Uso aquí |
|---|---|---|
| Matrix Profile (STOMP/SCRIMP) | O(n²) lote | Sólo offline sobre lo grabado |
| Half-Space Trees [9] | Memoria constante | Opcional, vector del sistema |
| RRCF [10] | Árboles × 256 puntos | Caro en Dart |
| Spectral Residual [11] | Una FFT por ventana | Lote por minuto, series del sistema |
| S-H-ESD [12] | STL + ESD | Revisión horaria opcional |

NAB [13] premia detectar temprano. **Wu & Keogh [14]**: los benchmarks públicos están rotos (trivialidad, densidad
irreal, etiquetas erróneas, sesgo run-to-failure) → empezar simple y evaluar con datos propios.

## 6. Puntaje de estrés multivariado

- z robustos por señal (CPU total, temperatura, potencia, presión de memoria) + freno como evidencia binaria.
- Mahalanobis con covarianza robusta (MCD) en 4–6 dimensiones; inversa recalculada por hora (~36 multiplicaciones por
  muestra). Priorizar lo explicable: mostrar qué componente domina.
- Contra tormentas de alertas: histéresis (entrar z > 4, salir z < 2), duración mínima ~30 s, enfriamiento por entidad,
  agrupar la cadena causal en un incidente, tope por hora, **congelar la línea base mientras hay alerta abierta**.
- **Comparaciones múltiples:** 1.500 series × 43.200 chequeos × p = 10⁻⁴ ≈ 6.500 falsas alarmas por día. El tiempo
  medio entre falsas alarmas por serie tiene que ser de años.

## 7. Evaluación offline

- Grabar días reales y reproducirlos con un harness determinista que use el mismo código Dart.
- Ground truth inyectando escalones, rampas y picos sobre datos reales, más marcas del usuario.
- Métricas: precisión y recall por evento [15], VUS-PR [16], tiempo de detección, **falsas alarmas por día**.

## Stack recomendado

1. Preproceso: deltas, Hampel, agregación a 10 s, identidad por imagen + ruta.
2. EWMA robusta + fracción activa para todas las series.
3. DDSketch por hora para top-N y sistema; líneas base por contexto con shrinkage.
4. CUSUM con histéresis, duración mínima y agrupación de incidentes + harness de replay.
5. Después: ADWIN para fugas, puntaje de estrés robusto. Opcional: HST y Spectral Residual; Matrix Profile offline.

Estimado: < 1 ms por tick para 1–4 (a medir).

## Referencias

1. Masson, Rim, Lee. [DDSketch](https://www.vldb.org/pvldb/vol12/p2195-masson.pdf). PVLDB 12(12), 2019.
2. Karnin, Lang, Liberty. [Optimal Quantile Approximation in Streams](https://arxiv.org/abs/1603.05346). FOCS 2016.
3. Dunning, Ertl. [t-Digests](https://arxiv.org/abs/1902.04023). arXiv 2019.
4. Pearson et al. [Generalized Hampel Filters](https://asp-eurasipjournals.springeropen.com/track/pdf/10.1186/s13634-016-0383-6). EURASIP 2016.
5. Adams, MacKay. [Bayesian Online Changepoint Detection](https://arxiv.org/abs/0710.3742). 2007.
6. Bifet, Gavaldà. [ADWIN](https://core.ac.uk/download/41830896.pdf). SIAM SDM 2007.
7. Raab, Heusinger, Schleif. [KSWIN](https://arxiv.org/abs/2007.05432). Neurocomputing 2020.
8. He et al. [OneShotSTL](https://www.vldb.org/pvldb/vol16/p1399-he.pdf). PVLDB 16(6), 2023.
9. Tan, Ting, Liu. [Fast Anomaly Detection for Streaming Data](https://ijcai.org/proceedings/2011/254). IJCAI 2011.
10. Guha et al. [Robust Random Cut Forest](https://proceedings.mlr.press/v48/guha16.html). ICML 2016.
11. Ren et al. [Time-Series Anomaly Detection Service at Microsoft](https://arxiv.org/abs/1906.03821). KDD 2019.
12. Hochenbaum, Vallis, Kejariwal. [Automatic Anomaly Detection in the Cloud](https://arxiv.org/abs/1704.07706). 2017.
13. Lavin, Ahmad. [Numenta Anomaly Benchmark](https://arxiv.org/abs/1510.03336). ICMLA 2015.
14. Wu, Keogh. [Current TSAD benchmarks are flawed](https://arxiv.org/abs/2009.13807). IEEE TKDE 2021.
15. Tatbul et al. [Precision and Recall for Time Series](https://arxiv.org/abs/1803.03639). NeurIPS 2018.
16. Paparrizos et al. [Volume Under the Surface](https://www.vldb.org/pvldb/vol15/p2774-paparrizos.pdf). PVLDB 15(11), 2022.
