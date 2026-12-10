# 07 · Proyección y tiempo hasta agotarse

## 1. Pronóstico liviano

- **Damped-trend ETS (A,Ad,N)** / local linear trend, actualizado al cerrar cada minuto u hora. O(1), 3–4 números de
  estado por serie. **TSB** para series intermitentes (eventos de freno, picos de fallos). Theta = SES con deriva, no
  aporta aparte.
- M4: los métodos de ML puros quedaron por debajo de una combinación de tres métodos estadísticos simples. Para métricas
  de una sola máquina sin variables exógenas, lo racional es ES amortiguado.
- Fuentes: Gardner & McKenzie, [Forecasting Trends in Time Series](https://ideas.repec.org/a/inm/ormnsc/v31y1985i10p1237-1246.html),
  Management Science 1985 · Hyndman et al., [state space framework](https://econpapers.repec.org/RePEc:eee:intfor:v:18:y:2002:i:3:p:439-454),
  IJF 2002 · Makridakis et al., [The M4 Competition](https://econpapers.repec.org/RePEc:eee:intfor:v:36:y:2020:i:1:p:54-74),
  IJF 2020 · Hyndman & Billah, [Unmasking the Theta method](https://bridges.monash.edu/articles/journal_contribution/Unmasking_the_Theta_method/5084719),
  IJF 2003 · Teunter et al., [TSB](https://doi.org/10.1016/j.ejor.2011.05.018), EJOR 2011.

## 2. Intervalos bien calibrados

- Envolver el pronóstico con **Adaptive Conformal Inference**: buffer de ~200 residuos por horizonte,
  `α_{t+1} = α_t + γ(α − err_t)`. Cobertura de largo plazo sin suponer el proceso.
- «Entre 12 y 20 días» = cortar las bandas con el umbral de capacidad.
- Fuentes: Gibbs & Candès, [ACI](https://arxiv.org/abs/2106.00170), NeurIPS 2021 · Xu & Xie, [EnbPI](https://proceedings.mlr.press/v139/xu21h.html),
  ICML 2021 · Romano et al., [Conformalized Quantile Regression](https://arxiv.org/abs/1905.03222), NeurIPS 2019.

## 3. Tiempo hasta agotarse

- **Disco:** pendiente **Theil–Sen** sobre espacio usado (puntos horarios, 7–30 días). Cortar el segmento ante saltos
  > k·MAD (instalaciones, borrados): un juego de 80 GB es un escalón, no una tendencia. Dar fecha sólo si Mann–Kendall
  confirma la tendencia. Sen, [Estimates of the Regression Coefficient Based on Kendall's Tau](https://doi.org/10.1080/01621459.1968.10480934), JASA 1968.
- **Commit de memoria:** pendiente local del total y de private bytes por proceso (5–30 min); avisar si el límite queda
  a menos de N minutos y el límite inferior del intervalo lo confirma.
- **Batería:** el fuel gauge ya cuenta coulombs (no repetir el Kalman de SoC de Plett). Tasa de descarga con EWMA doble
  (rápida para la UI, lenta para estimar). Desgaste: Theil–Sen semanal de la capacidad a carga completa.
  Plett, [EKF for BMS](https://doi.org/10.1016/j.jpowsour.2004.02.031), J. Power Sources 2004 · Severson et al.,
  [Nature Energy 2019](https://doi.org/10.1038/s41560-019-0356-8) (contexto).
- **SSD:** regresión diaria de TB escritos y % de vida; mostrar «años al ritmo actual», no fecha de falla. La edad pesa
  más que el uso en los errores (Schroeder et al., [FAST 2016](https://www.usenix.org/conference/fast16/technical-sessions/presentation/schroeder)).

## 4. Predicción térmica

- Modelo RC de primer orden `T[k+1] = a·T[k] + b·P[k] + c·T_amb` ajustado con **RLS** con olvido (3 parámetros). Predecir
  10–60 s con la potencia actual; avisar si cruza el umbral de freno.
- Con muestras de 2 s sólo se ve el polo lento (disipador, heatpipes) [NV, razonamiento de ingeniería].
- Skadron et al., [HotSpot](https://www.cs.virginia.edu/~skadron/Papers/hotspot_isca03.abstract.html), ISCA 2003 ·
  Coskun et al., [Proactive temperature balancing](https://www.bu.edu/peaclab/files/2014/03/coskun_TCAD09.pdf), ICCAD 2008.

## 5. Fugas y tendencias

- **Mann–Kendall** sobre private bytes por minuto (30–120 puntos) con corrección por autocorrelación (Hamed–Rao) +
  **pendiente de Sen**. Regímenes con regresión segmentada (Muggeo) o BOCPD.
- Esquema RESIN: filtro barato para todos (pendiente EWMA) y test caro sólo sobre candidatos.
- Lou et al., [RESIN](https://www.usenix.org/conference/osdi22/presentation/lou-resin), OSDI 2022 · Hamed & Rao,
  [modified Mann-Kendall](https://scinapse.io/papers/2005751867), J. Hydrology 1998 · Muggeo, [segmented regression](https://doi.org/10.1002/sim.1545), 2003.

## 6. Evaluación de pronósticos

- Backtest nocturno sobre el historial propio. **MASE** (si ≥ 1, no mostrar la proyección), **pinball loss**, cobertura
  empírica del intervalo (meta 80 % → aceptar 75–85 %).
- Hyndman & Koehler, [Another look at measures of forecast accuracy](https://doi.org/10.1016/j.ijforecast.2006.03.001),
  IJF 2006 · Gneiting & Raftery, [Strictly proper scoring rules](https://doi.org/10.1198/016214506000001437), JASA 2007.

## 7. Retención para pronosticar

Ver [10 · Almacenamiento](10-almacenamiento-y-visualizacion.md). Por bucket: min, max, media, último, cantidad, suma de
cuadrados, sketch de cuantiles; contadores como delta, nunca promediados.

## Riesgos

- Extrapolar escalones. Mann–Kendall sin corregir autocorrelación. Huecos de suspensión que parecen tendencias planas.
- Promediar contadores o percentiles. Bandas gaussianas de ETS sin calibrar.
- **Pocos datos:** sin 3 días de historia y tendencia significativa, mostrar «sin tendencia», no una fecha.
- El TBW no predice la muerte del SSD.
