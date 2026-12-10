# 09 · Ranking, atribución, causa raíz y aprendizaje

[NV] = referencia clásica citada de memoria, sin abrir el enlace en esa sesión.

## 1. Ranking de culpables

- **Puntaje:** suma ponderada de *cuotas normalizadas* de lo que está saturado (CPU del proceso / CPU total, private
  bytes / commit, fallos duros, I/O). Un proceso sólo pesa si aporta al recurso en problemas.
- **Desempate:** frontera de Pareto (skyline): nunca mostrar a uno dominado en todo delante del otro. TOPSIS sólo si
  hacen falta pesos por modo (batería/enchufado).
- Normalizar con cuantiles robustos, no min-max.
- **Estabilidad:** puntaje con EWMA (α ≈ 0,3); entrar al top-k si supera al k-ésimo por un margen δ durante 2 ticks;
  salir tras 3. Medir con la distancia de Kendall para top-k (meta: < 1 cambio por minuto en régimen estable).
- Börzsönyi et al., The Skyline Operator, ICDE 2001 [NV] · Fagin et al., Comparing top k lists, SODA 2003 [NV] ·
  Hwang & Yoon, Multiple Attribute Decision Making, 1981 [NV].

## 2. Atribución de efectos compartidos (potencia, calor, batería)

- Modelo lineal online `P_pkg ≈ β₀ + Σ β_c·u_c` (CPU total en núcleos P/E si se puede, frecuencia/freno, disco) ajustado
  con **RLS** con olvido.
- La potencia dinámica se reparte por tiempo de CPU; la estática (β₀) se muestra como «base del sistema». Es el criterio
  de [Android power profiles](https://source.android.com/docs/core/power).
- **Shapley** sólo para efectos no aditivos (temperatura, latencia por contención): muestreo de ~200 permutaciones sobre
  5–8 sospechosos cada 30–60 s. Islam & Ren, [USENIX CoolDC 2016](https://usenix.org/node/195123) · [FaasMeter](https://arxiv.org/pdf/2408.06130).
- Incertidumbre del RLS: mostrar «≈ 4–7 W», no «5,3 W».
- Validar offline contra E3 (`powercfg /srumutil`): [powercfg](https://learn.microsoft.com/windows-hardware/design/device-experiences/powercfg-command-line-options),
  [Measuring your application power and carbon impact](https://devblogs.microsoft.com/sustainable-software/measuring-your-application-power-and-carbon-impact-part-1/).
- Joulemeter (SoCC 2010), PowerTutor (CODES+ISSS 2010), Eprof (EuroSys 2012) [NV].

## 3. Causa raíz

No hace falta descubrimiento causal completo. En una PC alcanza con:
1. Detectar el cambio en la métrica de la máquina (CUSUM o BOCPD, como BARO).
2. Buscar qué proceso cambió antes o a la vez (adelanto de 2–6 ticks) y más subió su cuota.
3. Granger por pares sólo entre el efecto y los 3–5 candidatos, como apoyo («subió antes»), nunca como única prueba.

Ningún método causal gana en todos los escenarios y los simples son competitivos (Pham et al.,
[How Far Are We?](https://arxiv.org/abs/2408.13729), ASE 2024). [BARO](https://arxiv.org/abs/2405.09330), FSE 2024 ·
[Sage](https://arxiv.org/pdf/2101.00267), ASPLOS 2021 · [MicroRCA](https://hal.archives-ouvertes.fr/hal-02441640), NOMS 2020
(dependen de grafos de servicios que en una PC no existen).

## 4. Agrupar en apps y reconocer cargas conocidas

- Capas: reglas (ruta, publicador, árbol de procesos, servicio de svchost) → co-ocurrencia (procesos que nacen y mueren
  juntos) → perfil de comportamiento diario agrupado offline (DBSCAN/k-means; Ester et al. KDD 1996 [NV]).
- **Tabla curada de firmas**, no ML: MsMpEng = escaneo de Defender; TiWorker/TrustedInstaller/wuauserv = Windows Update;
  SearchIndexer = indexación; cl.exe/msbuild/dart/gradle/node con hijos = compilación; navegadores multiproceso.

## 5. Aprender de las decisiones sin molestar

- Primera fase sin bandits: contadores **Beta(α, β)** por (app, recurso, contexto) sobre «actuó» vs. «ignoró/descartó».
- Si P(actuar) < 0,15 con ≥ 5 observaciones, el aviso pasa a silencioso para esa app. Acción por defecto = la más
  elegida; Thompson sampling si se quiere explorar. LinUCB sólo con > 100 decisiones.
- Ignorar es señal débil; descartar, «no volver a avisar» o posponer son fuertes.
- Avisar en pausas (cambio de ventana, inactividad), no en medio del tecleo.
- Botón «olvidar lo aprendido». Nada sale del equipo.
- Iqbal & Horvitz, [Notifications and Awareness](https://www.erichorvitz.com/shamsi_iqbal-eric_horvitz_cscw_2010.pdf),
  CSCW 2010 · LinUCB (WWW 2010), Thompson contextual (ICML 2013), Horvitz & Apacible (ICMI 2003) [NV].

## 6. Alertas explicables

- Aportes por métrica + contrafactual: «`msbuild` aporta el 61 % (subió 30 s antes). Sin él, la CPU estaría en ≈ 35 %».
- **Confianza explícita** (alta/media/baja). El puntaje de confianza calibra mejor la confianza del usuario que las
  explicaciones locales (Zhang, Liao, Bellamy, [FAT* 2020](https://arxiv.org/abs/2001.02114)).
- Contra culpas falsas: si el primero aporta < 30 % o la confianza es baja → «carga repartida». Cargas conocidas →
  «esperado: Windows Update». No culpar a la app en primer plano salvo anomalía clara.
- Wachter et al., Counterfactual Explanations, 2018 [NV] · Lee & See, Trust in Automation, 2004 [NV].

## 7. Estructuras por tick

- Top-k con min-heap o quickselect, reutilizando buffers (sin basura en Dart). Con ~300 procesos, ordenar todo también anda.
- «Quién fue pesado más seguido hoy»: **Space-Saving** con ~64 contadores (Metwally et al.,
  [ICDT 2005](https://link.springer.com/chapter/10.1007/978-3-540-30570-5_27)).

## Stack recomendado

1. Agrupación en apps + tabla de cargas conocidas. 2. Puntaje por cuota con EWMA, histéresis y Pareto.
3. RLS de potencia con intervalo. 4. Detección de cambio → adelanto → Granger. 5. Explicación con confianza.
6. Contadores Beta con silenciado y posponer. 7. Space-Saving diario.

## Riesgos

PIDs de vida corta (agrupar por ejecutable), fallos duros que reflejan al sistema y no al proceso, no linealidad por
turbo y freno, Granger con pocas muestras, sesgo de aprender sólo sobre el top-1 (mostrar 3), doble conteo de procesos
hijos, culpar a lo que el usuario eligió correr.
