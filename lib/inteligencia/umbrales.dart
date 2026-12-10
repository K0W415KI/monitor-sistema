// Constantes de umbrales y topes del análisis. Cada tarea agrega las suyas; no se duplican en otros archivos.

abstract final class U {
  /// Apps que se conservan por tick: unión de los mejores por cada criterio, con este tope total.
  static const topKCpu = 20;
  static const topKPriv = 20;
  static const topKDuros = 10;
  static const topKIo = 10;
  static const maxApps = 40;

  /// Un proceso que termina con menos vida que esto genera un evento (procesos efímeros).
  static const vidaCorta = Duration(seconds: 30);

  /// Presión térmica: una muestra está limitada con límite de rendimiento por debajo de este % y carga de CPU desde el otro.
  static const limiteFreno = 95;
  static const cargaFreno = 50;

  /// Muestras de la ventana de presión (30 s a 2 s) y de la de grados sostenidos (20 s).
  static const ventanaPresion = 15;
  static const ventanaTemp = 10;

  /// Grados desde los que la presión es elevada; frenando es TjMax menos el margen (TjMax supuesto si no se conoce).
  static const tempElevada = 85;
  static const tjMaxSupuesto = 100;
  static const margenFreno = 10;

  /// Muestras seguidas con calor de [tempElevada] o más para pasar a elevada.
  static const muestrasTibia = 3;

  /// Muestras que entran en la ventana de las señales derivadas (30 s a 2 s por muestra).
  static const ventanaSenales = 15;

  /// Latencia por operación (s) cuando el disco no la informa, según el bus.
  static const latenciaPorBus = {'nvme': 0.0001, 'sata': 0.0005};
  static const latenciaOtroBus = 0.008;

  /// Cola del procesador por núcleo y utilización p90 (%) sobre las que hay saturación de CPU.
  static const colaPorCpuSatura = 2.0;
  static const cpuP90Satura = 90.0;

  /// Tope de R_i (espera de páginas / cómputo); evita valores infinitos o enormes.
  static const rMax = 1000.0;

  /// Intervalo (s) cuando no se puede medir entre dos muestras.
  static const intervaloDefecto = 2.0;

  /// Líneas base (06-estadistica-streaming): apps con línea base propia (las de más consumo).
  static const appsConBase = 30;

  /// Constante de tiempo de la EWMA robusta [propuesta].
  static const tauBase = Duration(minutes: 30);

  /// Shrinkage por contexto y franja: peso (minutos) de la media global.
  static const shrinkN0 = 30.0;

  /// «Aprendiendo»: mínimo y máximo de horas observadas, franjas cubiertas y minutos para cubrir una franja.
  static const aprendizajeMinHoras = 24;
  static const aprendizajeMaxHoras = 72;
  static const franjasCubiertas = 24;
  static const minutosFranjaCubierta = 30.0;

  /// Horas de DDSketch que se guardan por serie (7 días).
  static const horasSketch = 168;

  /// Pisos de σ por serie (CPU y memoria en puntos, temperatura en °C, potencia en W, fallos duros por s, privados en MB).
  /// Potencia 0,5 → 3 W [propuesta, calibración 1.17 con días sintéticos]: con 0,5 W cada pico de fondo de la CPU de
  /// medio minuto abría «Potencia alta» (8 falsas alarmas por día de 11); un escalón real de CPU lo detecta su serie.
  /// Consecuencia: una rampa de potencia de menos de ~3 W/min ya no abre por sí sola (la base la sigue antes de que z
  /// pase el umbral); la cubren la CPU (el mismo trabajo sube su serie) y la temperatura.
  static const pisoSigma = {'cpu': 0.5, 'commit': 0.5, 'memStall': 0.5, 'potencia': 3.0, 'temp': 1.0, 'hardRate': 50.0, 'priv': 16.0};

  /// CPU (%) sobre la que una app cuenta como activa (fracción activa).
  static const appActivaCpu = 0.5;

  /// Un hueco entre muestras mayor que esto (suspensión, cierre) no se cuenta como tiempo observado: vale intervaloDefecto.
  static const huecoMaxBase = Duration(minutes: 5);

  /// Tope de minutos por bin de contexto y franja: al pasarlo, el bin se reescala y olvida lo más viejo.
  static const topeMinutosBin = 600.0;

  /// Calentamiento de la EWMA robusta: hasta juntar estos datos, media de Welford sin recorte.
  static const calentamientoBase = Duration(minutes: 30);

  /// Elección de apps con línea base: constante de la EWMA de consumo, tiempo seguido en el top para entrar, protección
  /// de las ya elegidas (vista hace poco o con base larga) y ventaja en el ranking de las que ya tienen base.
  static const tauSeleccionApps = Duration(minutes: 5);
  static const admisionApp = Duration(minutes: 3);
  static const protegidaVista = Duration(minutes: 30);
  static const protegidaBaseMin = 60.0;
  static const ventajaIncumbente = 1.5;

  /// Cubos máximos por DDSketch horario (techo ~1 KB por hora y serie).
  static const maxCubosSketch = 128;

  /// Detección (06-estadistica-streaming §3 y §6): CUSUM de un lado sobre z (k, h en σ) [propuesta].
  static const cusumK = 0.5;
  static const cusumH = 5.0;

  /// Histéresis: entra con z suavizado > 4 y sale con < 2, cada cosa sostenida 30 s [propuesta].
  static const zEntrar = 4.0;
  static const zSalir = 2.0;
  static const duracionMinima = Duration(seconds: 30);

  /// Constante de tiempo de la EWMA de z y de la CPU total (01-cpu: τ ≈ 20 s) [propuesta].
  static const tauSuave = Duration(seconds: 20);

  /// Tope de |z| que entra a CUSUM y a la EWMA (winsorizado, como el recorte de Huber): un pico corto con σ chica no
  /// sostiene la alarma por sí solo. 2 × zEntrar → 1,25 × zEntrar [propuesta, calibración 1.17 con días sintéticos]:
  /// con 8 el z suavizado (τ 20 s) pasaba 4 a los 14 s y cada pico de fondo de 45 s abría un aviso; con 5 tarda ~32 s,
  /// así un pico de hasta un minuto no llega a sostenerse 30 s y un escalón de 2 min abre al minuto (62–67 s, antes
  /// 30–60 s). Con 6 y 5,5 abre a los 51–59 s pero da 2,0 falsas alarmas por día en 3 días (5 da 1,5).
  static const zTope = 1.25 * zEntrar;

  /// Congelación máxima de una serie con la alarma abierta: después la alarma cierra y la base adopta el nivel nuevo
  /// [propuesta].
  static const congelacionMax = Duration(minutes: 30);

  /// Pisos absolutos del detector estadístico: por debajo no avisa aunque z sea alto (un 2 → 15 % de CPU). CPU en %,
  /// commit en fracción, temperatura en °C; la potencia no tiene piso.
  static const pisoCpuEstadistico = 50.0;
  static const pisoCommitEstadistico = 0.70;
  static const pisoTempEstadistico = 70.0;

  /// Piso de las esperas de memoria (puntos de memStall): además hacen falta fallos duros > U.hardRatePresion
  /// [propuesta].
  static const pisoMemStallEstadistico = 10.0;

  /// Un tick con más que esto desde el anterior (suspensión, cambio de hora) reinicia CUSUM e histéresis.
  static const huecoDeteccion = Duration(seconds: 10);

  /// Incidentes: reabrir el anterior si vuelve antes de esto, enfriamiento por id de las advertencias tras cerrarse y
  /// tope de advertencias nuevas por hora (los críticos siempre pasan).
  static const agrupar = Duration(minutes: 2);
  static const enfriamiento = Duration(minutes: 10);
  static const topeAvisosHora = 3;

  /// Presión de memoria (02-memoria) [propuesta]: commit para advertir, crítico y salir; disponible mínimo (fracción
  /// de la RAM y bytes); fallos duros/s sostenidos; muestras para entrar y para salir.
  static const commitPresion = 0.85;
  static const commitCritico = 0.95;
  static const commitSalida = 0.80;
  static const disponibleMinFraccion = 0.05;
  static const disponibleMinBytes = 500 << 20;
  static const hardRatePresion = 500.0;
  static const muestrasPresion = 3;
  static const muestrasSalidaPresion = 5;

  /// El crítico de la presión baja a advertencia con commit < commitCritico − esto durante muestrasSalidaPresion
  /// muestras [propuesta, revisión final 2.0.0].
  static const margenSalidaCritico = 0.02;

  /// Sobrecarga de CPU (01-cpu) [propuesta]: EWMA τ 20 s para entrar (enchufada / con batería) y para salir.
  static const cpuSobrecarga = 85.0;
  static const cpuSobrecargaBateria = 75.0;
  static const cpuSalida = 70.0;
  static const cpuSalidaBateria = 60.0;

  /// Puntos que se guardan por serie para el gráfico del incidente (1 h a 2 s).
  static const puntosSerieIncidente = 1800;

  /// Cada cuánto se guardan las líneas base en disco (además de al salir).
  static const guardarBaseCada = Duration(hours: 1);

  /// Historial persistente (investigación 10 §2): retención por nivel y ticks por bloque crudo (60 s, lo que se pierde
  /// en un corte). El crudo queda una semana entera (unos 40 MB): alcanza para recalibrar con días de trabajo reales.
  static const retencionCrudo = Duration(days: 7);
  static const retencionMinuto = Duration(days: 30);
  static const retencionHora = Duration(days: 365);
  static const bloqueTicks = 30;

  /// Apps que se guardan en cada tick del bloque crudo: las de más CPU, más las que cambiaron de memoria privada en
  /// esta cantidad de MB o más desde su última fila guardada.
  static const appsTopHistorial = 10;
  static const cambioPrivHistorialMB = 32;

  /// Más que esto entre dos muestras es un hueco (suspensión, app cerrada).
  static const huecoHistorial = Duration(seconds: 10);

  /// Culpables (09-ranking-atribucion §1 y §6, 08-paginacion «Culpable y víctima») [propuesta]: EWMA del puntaje
  /// (α ≈ 0,3), top-k con histéresis (entra si supera al k-ésimo por δ durante 2 ticks, sale tras 3).
  static const alfaPuntaje = 0.3;
  static const topKCulpables = 3;
  static const deltaTopK = 0.05;
  static const ticksEntrarTopK = 2;
  static const ticksSalirTopK = 3;

  /// El aumento de memoria se mide desde el inicio del incidente menos esto; las instantáneas por minuto cubren hasta
  /// [ventanaAumentoMax] hacia atrás (un incidente más largo mide desde la más vieja).
  static const ventanaAumento = Duration(minutes: 5);
  static const ventanaAumentoMax = Duration(minutes: 65);

  /// Penalización de la cuota de memoria de una víctima (R_i > 1, con privados estables o en baja).
  static const penalVictima = 0.5;

  /// Adelanto: la serie de la app pasa su base + 2σ entre 2 y 6 ticks antes que la del sistema.
  static const zAdelanto = 2.0;
  static const adelantoMinTicks = 2;
  static const adelantoMaxTicks = 6;

  /// Confianza (09 §6): alta con cuota ≥ 0,5, margen ≥ 2× la segunda y (adelanto o cuota ≥ 0,7); media con cuota
  /// ≥ 0,3; baja en otro caso. Con cuota < [repartida] o confianza baja: «carga repartida», sin culpable.
  static const cuotaAlta = 0.5;
  static const margenAlta = 2.0;
  static const cuotaMuyAlta = 0.7;
  static const cuotaMedia = 0.3;
  static const repartida = 0.30;

  /// La app en primer plano sólo es causa con anomalía clara: cuota y z sobre su propia base.
  static const cuotaPrimerPlano = 0.5;
  static const zPrimerPlano = zEntrar;

  /// La app en primer plano que no es causa sólo es el objetivo de las acciones desde esta parte del consumo [propuesta].
  static const cuotaObjetivo = 0.5;

  /// En CPU, temperatura y potencia, un programa sólo es el objetivo si ahora mismo usa al menos este % de la CPU total (y
  /// el equipo, al menos [cpuCalorAtribuible]): al terminar la causa, el incidente sigue abierto un rato y la cuota señala
  /// a otro que no hizo nada [propuesta].
  static const cpuObjetivo = 15.0;

  /// En memoria, la causa sólo es el objetivo si ella misma creció al menos estos MB en la ventana del incidente: al
  /// cerrarse la que lo provocó, con la memoria todavía alta, otra que creció poco se lleva todo el aumento [propuesta].
  static const aumentoObjetivoMB = 256;

  /// Un incidente de temperatura sólo se atribuye a una app con la CPU total desde este % y, si su base está madura,
  /// con z ≥ [zAdelanto] sobre ella; si no, es del sistema [propuesta].
  static const cpuCalorAtribuible = 50.0;

  /// «En aumento» (Mayor consumo, Procesos): z de la CPU o de los privados de la app sobre su propia base.
  static const zAumento = 2.0;

  /// Proyecciones (investigación 07). Escalones del uso de disco (un juego de 80 GB es un escalón, no una tendencia):
  /// una diferencia horaria a más de k·MAD de las diferencias pasadas típicas (con la historia que haya, desde
  /// [escalonPasadoMin] diferencias)
  /// y mayor que max([escalonMinGB], [escalonMinFraccion] del disco) [propuesta]. Si hay [escalonesRecurrentes] o más y
  /// explican más de [escalonesCrecimiento] del crecimiento de la ventana, son la tendencia y no se quitan [propuesta].
  static const saltoMad = 5.0;
  static const escalonMinGB = 5.0;
  static const escalonMinFraccion = 0.01;
  static const escalonPasadoMin = 2;
  static const escalonesRecurrentes = 3;
  static const escalonesCrecimiento = 0.5;

  /// Escalones quitados que hacen falta para que su ritmo pueda, por sí solo, abrir una advertencia (ruling ronda 3).
  static const escalonesParaAvisar = 2;

  /// Banda del disco: backtest de origen móvil (un origen cada [origenCada] con al menos [historiaOrigenDias] detrás;
  /// errores sobre la serie cruda, escalones incluidos, a estos horizontes en días; se guardan los últimos
  /// [erroresMax] por horizonte y un horizonte está calibrado con [erroresMin]). Tolerancia para encontrar el valor real
  /// del horizonte y puntos con que se estima la pendiente de Sen [propuesta].
  static const origenCada = Duration(hours: 6);
  static const historiaOrigenDias = 3.0;
  static const horizontesDisco = [1.0, 2.0, 3.0, 5.0, 7.0, 10.0, 14.0, 21.0, 30.0];
  static const erroresMax = 200;
  static const erroresMin = 20;
  static const toleranciaHorizonte = Duration(hours: 1);
  static const puntosSenDisco = 120;

  /// Por debajo de esto libre (GB, la resolución de la columna) el disco está lleno: «sin espacio libre».
  static const libreMinGB = 0.01;

  /// Ancho mínimo de la banda del disco sin calibrar: p10 ≤ 0,7·mediana y p90 ≥ 1,5·mediana [propuesta].
  static const anchoMinP10 = 0.7;
  static const anchoMinP90 = 1.5;

  /// Días de historia sin los que se muestra «sin tendencia» (07, Riesgos: pocos datos).
  static const diasMinimos = 3.0;

  /// Mann–Kendall: p para dar fecha de disco y para confirmar una fuga (07 §3 y §5).
  static const pTendenciaDisco = 0.05;
  static const pTendenciaFuga = 0.01;

  /// Una proyección de espacio o de fuga abre un incidente (advertencia) si su p10 cae dentro de estos días (spec §8).
  static const p10Incidente = 3.0;

  /// Días máximos que se muestran en una proyección (más allá, el valor se recorta) [propuesta].
  static const diasMaxProyeccion = 365.0;

  /// Confianza de una proyección de disco calibrada: alta con p menor que esto y al menos [diasConfianzaAltaDisco] de
  /// historia; si no, media. Sin calibrar, siempre baja [propuesta].
  static const pConfianzaAltaDisco = 0.001;
  static const diasConfianzaAltaDisco = 7.0;

  /// Confianza alta de una fuga [propuesta].
  static const pConfianzaAltaFuga = 0.001;

  /// Commit: minutos de historia (ETS sobre el commit por minuto), mínimo para proyectar y horizonte del aviso (07 §3).
  static const minutosCommit = 30;
  static const minutosMinCommit = 10;
  static const horizonteCommitMin = 30;

  /// Fugas (07 §5, esquema RESIN): ventana del prefiltro barato (min), R² mínimo, puntos de 1 min del test caro y ritmo
  /// mínimo para mostrarla (MB/h) [propuesta].
  static const ventanaFugaMin = 30;
  static const fugaR2 = 0.8;
  static const puntosMinFuga = 60;
  static const puntosMaxFuga = 120;
  static const fugaMinMBHora = 10.0;

  /// Fugas: contra escaleras (la mayoría de las diferencias por minuto suben y ningún salto pasa de esta parte del
  /// crecimiento), contra aplanamiento (la pendiente de los últimos [ventanaAplanamientoMin] min no baja de esta parte de
  /// la de la ventana) y se ignoran los primeros [fugaIgnorarInicio] de una app recién vista (arranque) [propuesta].
  static const fugaFraccionSubidas = 0.5;
  static const fugaSaltoMax = 0.5;
  static const ventanaAplanamientoMin = 15;
  static const fugaAplanamiento = 0.5;
  static const fugaIgnorarInicio = Duration(minutes: 20);

  /// Térmica (07 §4): muestras de 2 s con las que se ajusta el modelo RC, mínimo de pares y horizonte de la predicción.
  static const ventanaTermica = 150;
  static const paresMinTermica = 30;
  static const horizonteTermico = Duration(seconds: 60);

  /// Muestras con que se mide que la temperatura viene subiendo antes de pedir un incidente térmico [propuesta].
  static const ventanaPendienteTermica = 15;

  /// Grados por debajo del freno desde los que «sin riesgo» vale aunque el modelo térmico no se pueda ajustar
  /// [propuesta].
  static const margenSinRiesgoTermico = 20;

  /// Freno: ventana de la frecuencia de episodios.
  static const ventanaFrenos = Duration(hours: 24);

  /// Batería (07 §3): EWMA doble de la descarga (rápida para la interfaz, lenta para estimar), semanas mínimas para el
  /// desgaste y descarga mínima (W) para mostrar la autonomía [propuesta].
  static const tauBateriaRapida = Duration(minutes: 2);
  static const tauBateriaLenta = Duration(minutes: 30);
  static const semanasMinBateria = 3;
  static const descargaMinW = 0.5;

  /// SSD: años máximos que se muestran (más allá, «más de N años») [propuesta].
  static const aniosMaxSsd = 20;

  /// Cada cuánto (tiempo de las muestras) se recalculan las proyecciones y la térmica, y se releen las series horarias
  /// [propuesta].
  static const proyeccionCada = Duration(minutes: 5);
  static const termicaCada = Duration(seconds: 10);
  static const recargaHorarias = Duration(hours: 1);

  /// Un análisis horario leído para la hora t se aplica en el primer tick con hora >= t + esto (tick determinista)
  /// [propuesta].
  static const aplicarAnalisisTras = Duration(minutes: 1);

  /// Bandas pendientes de verificar para ACI por clave (id y horizonte), como mucho [propuesta].
  static const pendientesPorClave = 100;

  /// Con una lectura horaria todavía en curso, cuándo se vuelve a intentar (tiempo de las muestras).
  static const reintentoRecarga = Duration(minutes: 1);

  // Autoevaluación nocturna (tarea 1.16, 07 §6).

  /// Una proyección con MASE >= esto no le gana a «todo sigue igual» y no se muestra (07 §6).
  static const maseMaxProyeccion = 1.0;

  /// Histéresis: una proyección oculta vuelve a mostrarse sólo con MASE <= esto (alternar 0,95 / 1,05 no parpadea)
  /// [propuesta].
  static const maseMostrarDeNuevo = 0.9;

  /// Cobertura aceptada de la banda p10–p90 (meta 80 %, 07 §6); fuera de este rango se empuja ACI.
  static const coberturaMin = 0.75;
  static const coberturaMax = 0.85;

  /// Paso máximo de α de ACI que da una evaluación nocturna (un solo empujón acotado, no un reinicio) [propuesta].
  static const empujeAciMax = 0.05;

  /// Registros mínimos en el buffer de un ACI (bandas mostradas ya verificadas) para medir su cobertura y empujarlo
  /// [propuesta].
  static const minCoberturaNudge = 30;

  /// La evaluación corre después de esta hora del día y con más de [entreEvaluaciones] desde la anterior (o nunca).
  static const horaEvaluacion = 3;
  static const entreEvaluaciones = Duration(hours: 20);

  /// Una evaluación que falló (lectura, isolate) se reintenta después de esto [propuesta].
  static const reintentoEvaluacion = Duration(hours: 1);

  /// Una última evaluación más en el futuro que esto (el reloj volvió atrás) cuenta como nunca [propuesta].
  static const relojAdelantadoMax = Duration(hours: 1);

  /// Orígenes mínimos del backtest de origen móvil de la evaluación (uno por día; se usan todos los que haya).
  static const origenesEvaluacion = 7;

  /// Bloques (días) de entrenamiento mínimos antes del primer origen (Theil–Sen y la escala del MASE) [propuesta].
  static const entrenamientoMinEvaluacion = 14;

  /// Errores propios mínimos para la banda del pronosticador de la evaluación; con menos, intervalo de Sen [propuesta].
  static const erroresMinBandaEvaluacion = 5;

  // Acciones sobre programas (diseño del 2026-12-10).

  /// «Ignorar»: cuánto calla ese tipo de incidente en ese programa.
  static const ignorarDurante = Duration(hours: 1);

  /// Cuánto se espera a que un programa se cierre solo antes de ofrecer forzarlo, y cada cuánto se mira.
  static const esperaCierre = Duration(seconds: 5);
  static const sondeoCierre = Duration(milliseconds: 250);

  /// Cada cuánto se vuelve a averiguar si se puede actuar sobre el programa de un incidente abierto: un «nunca» puede venir
  /// de un error pasajero [propuesta].
  static const reevaluarTocable = Duration(seconds: 15);

  /// Cuánto se espera la respuesta del isolate de acciones antes de dar el pedido por fallido [propuesta].
  static const esperaAccion = Duration(seconds: 5);

  /// Cuánto puede demorar el arranque de la app la recuperación de una sesión cortada [propuesta].
  static const esperaArranqueAcciones = Duration(seconds: 2);

  /// Espera antes de relanzar el isolate de acciones; menor que [esperaAccion], así lo pedido en el medio llega a
  /// hacerse [propuesta].
  static const relanzarAcciones = Duration(seconds: 1);
}
