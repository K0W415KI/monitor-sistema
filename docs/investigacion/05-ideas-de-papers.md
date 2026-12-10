# 05 · Ideas de papers: probadas y experimentales

Primera búsqueda amplia de literatura científica y técnica. Esfuerzo: S pequeño, M mediano, L grande.

## A. Probadas y prácticas

| # | Idea | Por qué sirve | Esf. | Fuente |
|---|---|---|---|---|
| 1 | Línea base por proceso con EWMA + z robusto (mediana/MAD × 1,4826) | «Chrome con 3 GB» puede ser normal acá; evita falsos positivos de umbrales fijos | S | Rousseeuw & Hubert, [Anomaly Detection by Robust Statistics](https://arxiv.org/abs/1707.09752), WIREs DMKD 2018 |
| 2 | Fugas por tendencia en dos etapas (filtro barato + confirmación) | Distingue «usa mucho» de «crece sin parar». 85 % precisión / 91 % recall en Azure | M | Lou et al., [RESIN](https://www.usenix.org/conference/osdi22/presentation/lou-resin), OSDI 2022 |
| 3 | Presión de memoria al estilo PSI, no «% usado» | La RAM llena de caché no es presión; los fallos duros sostenidos sí | M | [PSI](https://docs.kernel.org/accounting/psi.html), [lmkd](https://source.android.com/docs/core/perf/lmkd) |
| 4 | Umbrales por niveles y modo «dry run» (como systemd-oomd) | Más sensible con el primer plano que con el fondo; registrar sin actuar | S | [systemd-oomd(8)](https://man7.org/linux/man-pages/man8/systemd-oomd.service.8.html) |
| 5 | EcoQoS como acción reversible antes de cerrar | Ataca calor y batería; se deshace | S | [Introducing EcoQoS](https://devblogs.microsoft.com/sustainable-software/introducing-ecoqos/) |
| 6 | Medir lo que el usuario nota: ventanas colgadas (`IsHungAppWindow`) | Lo percibido es latencia, no throughput | S | Endo et al., [Using Latency to Evaluate Interactive System Performance](https://www.usenix.org/legacy/publications/library/proceedings/osdi96/endo.html), OSDI 1996 |
| 7 | Pronóstico «disco lleno en X días» (Holt o regresión robusta sobre espacio usado) | Un número estático pasa a ser un aviso accionable | S | Sin paper académico; [patente](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/11449253), [BMC](https://docs.bmc.com/docs/helixcapacityoptimization/hco2002/working-with-time-forecasting-models-914170925.html) |
| 8 | Analizador de espacio basado en estudios reales; duplicados de archivo completo | Archivo completo logra ~¾ de lo que da deduplicar por bloques | M | Agrawal et al., [Five-Year Study of File-System Metadata](https://www.usenix.org/conference/fast-07/five-year-study-file-system-metadata), FAST 2007 · Meyer & Bolosky, [A Study of Practical Deduplication](https://www.usenix.org/conference/fast11/study-practical-deduplication), FAST 2011 |
| 9 | Salud de SSD: no fiarse de un solo atributo | Errores incorregibles y reasignados como alerta; «% de vida» sólo informativo | S | Schroeder et al., [Flash Reliability in Production](https://research.google/pubs/flash-reliability-in-the-field-the-expected-and-the-unexpected/), FAST 2016 · Meza et al., [Flash failures in the field](https://research.facebook.com/file/334236058437521/a-large-scale-study-of-flash-memory-failures-in-the-field.pdf), SIGMETRICS 2015 |
| 10 | Contra la fatiga de alertas: un aviso por incidente, con porqué, acción y tope diario | La app vive en la bandeja: mal calibrada es ruido | S | Iqbal & Horvitz, [Notifications and Awareness](https://www.erichorvitz.com/shamsi_iqbal-eric_horvitz_cscw_2010.pdf), CSCW 2010 |

## B. Audaces o experimentales

| # | Idea | Por qué sirve | Esf. | Fuente |
|---|---|---|---|---|
| 11 | Cambio de régimen con BOCPD | Da un «desde cuándo» explicable | M | Adams & MacKay, [Bayesian Online Changepoint Detection](https://arxiv.org/abs/0710.3742), 2007 |
| 12 | «Este proceso te cuesta X minutos de batería» (modelo lineal potencia ~ CPU por proceso) | Ya hay potencia de paquete y tasa de descarga | M | [Joulemeter (MSR)](https://www.microsoft.com/en-us/research/project/joulemeter-computational-energy-measurement-and-optimization/) · Pathak et al., [Eprof](https://www.cs.columbia.edu/~nieh/teaching/e6998_s13/papers/eprof_eurosys2012.pdf), EuroSys 2012 |
| 13 | Historial de 30 días desde SRUM/E3 (`powercfg /srumutil`) | Línea base sin haber muestreado antes; requiere admin | M | [powercfg](https://learn.microsoft.com/windows-hardware/design/device-experiences/powercfg-command-line-options) |
| 14 | «Buckets» de uso al estilo Android App Standby | Sugerir EcoQoS a lo poco usado, sólo con batería | M | [App Standby Buckets](https://developer.android.com/topic/performance/appstandby) (sin estudios de ahorro [NV]) |
| 15 | ETW para señales finas (fallos duros e I/O por proceso) | Modo avanzado opcional; requiere admin | L | [StartTrace](https://learn.microsoft.com/en-us/windows/desktop/ETW/starttrace) |

## Notas

- **Race to idle** no es universalmente mejor (Das et al., [DATE 2016](https://eprints.soton.ac.uk/384892/1/date16-doi.pdf)):
  no prometer ahorros fijos; medir la potencia antes y después de cada acción.
- No se encontraron: un paper de Meta sobre fugas, ni estudios que cuantifiquen el ahorro de App Nap / Doze / Standby.
