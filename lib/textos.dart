/// Todos los textos visibles de la app, en español neutro. Fuera de este archivo
/// sólo pueden aparecer datos (nombres de apps, números), nunca frases del producto.
abstract final class Tx {
  // Secciones
  static const resumen = 'Resumen';
  static const rendimiento = 'Rendimiento';
  static const disco = 'Disco';
  static const historial = 'Historial';
  static const ajustes = 'Ajustes';

  // Encabezado
  static const miEquipo = 'Mi equipo';
  static const nombreApp = 'Monitor del sistema';
  static const enTiempoReal = 'En tiempo real';
  static const enPausa = 'En pausa';
  static const pausarVista = 'Pausar la vista';
  static const reanudarVista = 'Reanudar la vista';
  static String sinLecturasDesde(String h) => 'Sin lecturas desde $h';
  static const escritorioRemoto = 'Escritorio remoto · sin animaciones';
  static const escritorioRemotoAyuda =
      'Por Escritorio remoto Windows dibuja sin tarjeta gráfica: las animaciones se apagan para no gastar CPU. Vuelven solas en una sesión local.';
  static const enVivo = 'En vivo · cada 2 s';

  // Niveles y confianza
  static const info = 'Información';
  static const advertencia = 'Advertencia';
  static const critico = 'Crítico';
  static String confianza(String n) => 'Confianza: $n';
  static const alta = 'alta';
  static const media = 'media';
  static const baja = 'baja';

  // Gráficos
  static const ahora = 'ahora';

  // Resumen
  static const ultimos15 = 'Últimos 15 minutos';
  static const hace15 = '−15 min';
  static const hace1h = '−1 h';

  /// Gráfico con menos de 30 muestras (un minuto).
  static const juntandoDatos = 'Juntando datos…';
  static const mayorConsumo = 'Mayor consumo';
  static const enAumento = 'en aumento';
  static const verDetalles = 'Ver detalles';
  static const cpu = 'CPU';
  static const memoria = 'Memoria';
  static const temperatura = 'Temperatura';
  static const potencia = 'Potencia';
  static const presionTermica = 'Presión térmica';

  /// Detalle tras el valor en la tarjeta Temperatura: «Elevada · presión térmica».
  static const presionTermicaDetalle = 'presión térmica';
  static const sinDatos = 'Sin datos';
  static const presionNormal = 'Normal';
  static const presionElevada = 'Elevada';
  static const presionFrenando = 'Frenando';
  static const sinTemperaturaCpu = 'Sin temperatura del procesador';
  static const verComo = 'Ver cómo';
  static const sinPotencia = 'Sin datos · este equipo no informa la potencia del procesador';

  // Rendimiento
  static const incidentes = 'Incidentes';
  static String incidentesN(int n) => 'Incidentes ($n)';
  static const sinIncidentes = 'Sin incidentes en este momento';
  static const proceso = 'Proceso';
  static const consumo = 'Consumo';
  static const papel = 'Papel';
  static const ultimaHora = 'Última hora';
  static String procesosN(int n) => '$n procesos';
  static const frenandoPorCalor = 'Frenando por calor';
  static const sinFrenoTermico = 'Sin freno térmico';
  static const sinTemperaturas = 'Sin temperaturas';
  static const nucleos = 'Núcleos';
  static const puntoCaliente = 'Punto caliente';
  static const reloj = 'Reloj';
  static const ventilador = 'Ventilador';
  static const detenido = 'detenido';
  static String usadoDeTotal(String u, String t) => '$u de $t';
  static const descargando = 'Descargando';
  static const enchufada = 'Enchufada';
  static const cargando = 'Cargando';
  static const completa = 'completa';
  static const carga = 'Carga';
  static const capacidad = 'Capacidad';
  static const desgaste = 'Desgaste';
  static const ciclos = 'Ciclos';
  static const noInformado = 'no informado';
  static const memoriaCompartida = 'Memoria compartida';
  static const procesos = 'Procesos';
  static const equipo = 'Equipo';
  static const caracteristicas = 'Características';
  static const sistema = 'Sistema';
  static const procesador = 'Procesador';
  static const zocalo = 'Zócalo';
  static const placaBase = 'Placa base';
  static const bios = 'BIOS';
  static const windows = 'Windows';
  static const instalada = 'Instalada';
  static const tipo = 'Tipo';
  static const velocidad = 'Velocidad';
  static const ranuras = 'Ranuras';
  static String mts(int v) => '$v MT/s';
  static String mtsDe(int v, int max) => '$v MT/s (admite $max)';
  static String ranurasEnUso(int n, int total) => '$n de $total en uso';
  static String modulo(int n) => 'Módulo $n';
  static String nucleosHilos(int n, int hilos) => '$n físicos · $hilos lógicos';
  static const tarjetaGrafica = 'Tarjeta gráfica';
  static const sinCargaGrafica = 'Windows no informa la carga de la tarjeta gráfica';
  static const verTarjetaGrafica = 'Tarjeta gráfica: ver el detalle en Rendimiento';
  static const gpu = 'GPU';
  static const tempCpu = 'Temp. CPU';
  static const tempGpu = 'Temp. GPU';
  static const causaProbable = 'Causa probable';
  static const acciones = 'Acciones';
  static const procesosInvolucrados = 'Procesos involucrados';
  static const cargaRepartida = 'Carga repartida';
  static const causa = 'causa';
  static const afectado = 'afectado';
  static const estable = 'estable';
  static const papelEsperado = 'esperado';
  static String desde(String h, String d) => 'desde $h · $d';
  static String yMas(int n) => 'y $n más';

  // Acciones sobre un programa. Ningún texto promete un resultado: no está medido.
  static const modoEficiencia = 'Modo eficiencia';
  static const quitarEficiencia = 'Quitar modo eficiencia';
  static const pausar = 'Pausar';
  static const reanudar = 'Reanudar';
  static const ignorar1h = 'Ignorar 1 h';
  static String ignoradoHasta(String h) => 'Ignorado hasta $h';
  static String cerrarPrograma(String n) => 'Cerrar $n';
  static const cerrandoPrograma = 'Cerrando…';
  static const forzarCierre = 'Forzar cierre';
  static const deshacer = 'Deshacer';
  static const deshacerTodo = 'Deshacer todo';
  static const automatico = 'automático';

  static const eficienciaQueHace = 'Windows puede hacerlo ir más lento para dejar lugar a otros programas. Sigue funcionando.';
  static const eficienciaNota = 'En modo eficiencia, Windows puede hacer ir más lento al programa para dejar lugar a otros. Sigue funcionando.';
  static const pausarQueHace = 'Detiene el programa. Su ventana no va a responder hasta reanudar.';
  static const quitarQueHace = 'Deja el programa como estaba.';
  static const forzarQueHace = 'Lo cierra de golpe. Antes pide otra confirmación.';
  static const ignorarQueHace = 'Durante una hora no avisa por este incidente. Se sigue viendo en esta ventana.';
  static const cerrarQueHace = 'Le pide al programa que se cierre. Antes pide confirmación.';
  static const queSeDeshace = 'Modo eficiencia y Pausar se pueden deshacer. Cerrar pide confirmación.';
  static const queSeDeshaceSinPausa = 'Modo eficiencia se puede deshacer. Cerrar pide confirmación.';
  static const liberarMemoria = 'Lo que libera memoria es cerrar el programa, o documentos y pestañas dentro de él.';
  static const sinProgramaClaro = 'No hay un programa claro sobre el que actuar.';
  static const parteDeWindows = 'Es parte de Windows o de la protección del equipo';
  static const requiereAdministrador = 'Requiere administrador';
  static const requiereAdministradorDesc = 'Esta app no tiene permiso para cambiarlo. Si tiene una ventana, se puede cerrar desde ahí.';

  // Acciones en curso
  static String enEficienciaDesde(String h) => 'En modo eficiencia desde $h';
  static String enPausaDesde(String h) => 'En pausa desde $h';
  static String programaEnEficiencia(String n, String h) => '$n en modo eficiencia desde $h';
  static String programaEnPausa(String n, String h) => '$n en pausa desde $h';
  static String programasConCambios(int n) => '$n programas con cambios';
  static const eficiencia = 'Eficiencia';

  // Confirmaciones
  static String confirmarPausa(String n) => '¿Pausar $n?';
  static const pausaNoResponde = 'Su ventana no va a responder hasta reanudar.';
  static const pausaSeReanuda = 'Se puede reanudar en cualquier momento. Al salir de esta app, se reanuda solo.';
  static String confirmarCierre(String n) => '¿Cerrar $n?';
  static const cierreSinGuardar = 'Se puede perder lo que no esté guardado.';
  static String confirmarForzado(String n) => '¿Forzar el cierre de $n?';
  static const forzadoSinGuardar = 'Se cierra de golpe, sin preguntar: lo que no esté guardado se pierde. No se puede deshacer.';

  /// [n] null: no se sabe cuántos.
  static String abarca(int? n) => switch (n) {
        null => 'Abarca todo lo que esté abierto con este programa.',
        1 => 'Abarca 1 proceso.',
        _ => 'Abarca $n procesos: todo lo que esté abierto con este programa.',
      };

  // Cómo terminó una acción
  static String accionParcial(String n) => 'El cambio alcanzó sólo a una parte de $n. Se puede deshacer.';
  static String accionAdmin(String n) => 'No se hizo: $n requiere administrador. Si tiene una ventana, se puede cerrar desde ahí.';
  static String accionNunca(String n) => 'No se hizo: $n es parte de Windows o de la protección del equipo.';
  static String accionSinAnotar(String n) =>
      'No se hizo: no se pudo guardar cómo estaba $n para deshacerlo después. Conviene revisar si queda espacio en el disco.';
  static String accionFallo(String n) => 'No se pudo hacer el cambio en $n. Se puede volver a intentar.';
  static String yaNoAbierto(String n) => '$n ya no está abierto.';
  static const yaNoEnPausa = 'Ya no está en pausa.';
  static const yaNoEnEficiencia = 'Ya no está en modo eficiencia.';
  static String seCerro(String n) => '$n se cerró.';
  static String sigueAbierto(String n) => '$n sigue abierto. Puede estar preguntando si guardar los cambios: conviene mirar su ventana.';
  static String sinVentanas(String n) => '$n no tiene una ventana que se pueda cerrar.';
  static String cierreParcial(String n) => 'Se cerró sólo una parte de $n. Se puede volver a intentar.';
  static String cierreFallo(String n) => 'No se pudo cerrar $n. Se puede volver a intentar, o cerrarlo desde su ventana.';

  /// [n]: un nombre o varios, separados por comas.
  static String siguePuesto(String n) => 'No se pudo deshacer el cambio en $n. Se puede volver a intentar.';
  static String deshacerFallo(String n) => 'No se pudo deshacer todo en $n. La app lo vuelve a intentar sola.';
  static String yaNoPuesto(String n) => 'El cambio en $n ya no estaba puesto.';

  // Acciones desde un aviso
  static String sePusoEnEficiencia(String n) => 'Se puso $n en modo eficiencia.';
  static String usaDeLaCpu(String n, String pct) => '$n usa el $pct de la CPU';
  static const avisoVencido = 'Ese aviso ya no corresponde a lo que pasa ahora. No se cambió ningún programa.';
  static String sinComprobar(String n) => 'No se cambió nada: todavía no se pudo comprobar si se puede actuar sobre $n. Se puede intentar desde esta ventana.';
  static const deshacerVencido = 'Ese aviso ya no corresponde: el cambio que deshacía ya no está puesto.';

  // Datos de incidentes por regla
  static String enUso(String pct) => '$pct en uso';
  static String sostenido(String pct) => '$pct sostenido';
  static String quedanLibres(String gb) => 'Quedan $gb libres';
  static String aumentoDe(String app, String g, String d) => '$app aumentó $g en $d';
  static String aproximado(String v) => '≈ $v';
  static String aumentoEn(String g, String d) => '+$g en $d';
  static String enMinutos(int n) => '$n min';

  // Explicación de la causa
  static const aumento = 'Aumento';
  static const parteDelAumento = 'Parte del aumento total';
  static String sinApp(String app) => 'Sin $app, la memoria estaría en';
  static const empezo = 'Empezó';
  static String antesQueElResto(String d) => '$d antes que el resto';
  static String sinAppCpu(String app) => 'Sin $app, la CPU estaría en';
  static String sinAppCommit(String app) => 'Sin $app, la memoria comprometida estaría en';
  static const baseDelSistema = 'base del sistema';
  static const parteDeLaCpu = 'Parte de la CPU';
  static String esperado(String carga) => 'esperado: $carga';

  // Cargas conocidas (se muestran como «esperado», nunca como causa)
  static const cargaDefender = 'Análisis de Microsoft Defender';
  static const cargaUpdate = 'Windows Update';
  static const cargaIndexacion = 'Indexación de Windows';
  static const cargaCompilacion = 'Compilación';

  /// Nombre de producto por imagen (en minúsculas, sin `.exe`); las que no están se muestran tal cual.
  static const nombresApps = {
    'chrome': 'Chrome',
    'msedge': 'Microsoft Edge',
    'firefox': 'Firefox',
    'brave': 'Brave',
    'opera': 'Opera',
    'code': 'Visual Studio Code',
    'devenv': 'Visual Studio',
    'ms-teams': 'Microsoft Teams',
    'teams': 'Microsoft Teams',
    'outlook': 'Outlook',
    'olk': 'Outlook',
    'winword': 'Word',
    'excel': 'Excel',
    'powerpnt': 'PowerPoint',
    'onenote': 'OneNote',
    'onedrive': 'OneDrive',
    'explorer': 'Explorador de archivos',
    'msmpeng': 'Microsoft Defender',
    'searchindexer': 'Indexador de búsqueda',
    'tiworker': 'Instalador de módulos de Windows',
    'spotify': 'Spotify',
    'discord': 'Discord',
    'slack': 'Slack',
    'zoom': 'Zoom',
    'steam': 'Steam',
    'vmmem': 'WSL y máquinas virtuales',
    'vmmemwsl': 'WSL',
  };

  // Historial
  static const periodo1h = '1 h';
  static const periodo24h = '24 h';
  static const periodo7d = '7 días';
  static const periodo30d = '30 días';
  static const sinDatosPeriodo = 'Todavía no hay datos de este período';
  static String aprendiendo(int d, int de) =>
      'Aprendiendo lo normal de este equipo · día $d de $de';
  static const sinTendencia = 'Sin tendencia clara';
  static const otrasProyecciones = 'Otras proyecciones';
  static String cadaPunto(int p) => 'cada punto: $p % de probabilidad';
  /// «1 día», «N días».
  static String dias(int n) => n == 1 ? '1 día' : '$n días';

  /// «entre 12 y 20 días»; con los dos iguales, «en ≈ N días»; desde 0, «en menos de N días»; con el máximo en 0,
  /// «en menos de un día».
  static String entreDias(int a, int b) => b <= 0
      ? enMenosDeUnDia
      : a == b
          ? enDias(a)
          : a <= 0
              ? 'en menos de ${dias(b)}'
              : 'entre $a y ${dias(b)}';
  static String masProbable(int d) => d <= 0 ? 'más probable: menos de un día' : 'más probable: ${dias(d)}';
  static const metrica = 'Métrica';
  static String discoSeLlena(String u) => 'Disco $u: se llena';
  static String posibleFuga(String app) => 'Posible fuga · $app';
  static const vidaSsd = 'Vida del SSD al ritmo actual';
  static const saludBateria = 'Salud de la batería';
  static const frenoTemperatura = 'Freno por temperatura';
  static const sinRiesgo = 'sin riesgo';
  static String anios(int n) => n <= 0 ? 'menos de un año' : (n == 1 ? '≈ 1 año' : '≈ $n años');
  /// Salud y desgaste por mes; sin desgaste medible (0), sólo la salud.
  static String bateriaTasa(int pct, int porMes) => porMes <= 0 ? '$pct %' : '$pct % · −$porMes %/mes';
  static String enDias(int d) => d <= 0 ? enMenosDeUnDia : 'en ≈ ${dias(d)}';
  static String enMasDeDias(int d) => d <= 0 ? enMenosDeUnDia : 'en más de ${dias(d)}';
  static String podriaLlenarseEn(int d) => d <= 0 ? 'podría llenarse en menos de un día' : 'podría llenarse en ≈ ${dias(d)}';
  static const masDeUnAnio = 'más de un año';
  static const sinEspacio = 'sin espacio libre';
  static const enMenosDeUnDia = 'en menos de un día';
  static String posibleEn(String d) => 'posible en $d';
  static String posibleEnDias(int d) => d <= 0 ? 'posible en menos de un día' : 'posible en ≈ ${dias(d)}';
  /// [rango]: de `rangoDuracion` («12 a 25 min»).
  static String limiteEntre(String rango) => 'llega al límite en $rango';
  static String vidaSsdDisco(int n) => 'Vida del disco $n al ritmo actual';
  static String masDeAnios(int n) => 'más de $n años';
  static String vecesHoy(int n) => n == 1 ? '1 vez en las últimas 24 h' : '$n veces en las últimas 24 h';
  static String frenoEn(int s) => 'posible en $s s';
  static String fugaRitmo(int mb) => '+$mb MB/h';
  static const memoriaComprometidaProy = 'Memoria comprometida';
  static String limiteEn(String d) => 'llega al límite en ≈ $d';
  static const memoriaSeAgota = 'La memoria comprometida se agota';
  static const riesgoFreno = 'Riesgo de freno por temperatura';
  static String saludPct(int pct) => '$pct %';
  static const autonomia = 'Autonomía con la batería';
  static String autonomiaEntre(String a, String b) => 'entre $a y $b';

  // Disco
  static const libre = 'Libre';
  static const actividad = 'Actividad';
  static const latencia = 'Latencia';
  static const salud = 'Salud';
  static String enCola(int n) => '$n en cola';
  static const abrirAlmacenamiento = 'Abrir configuración de almacenamiento';
  static String deTotalUsado(String total, String pct) => 'de $total · $pct usado';
  static String escritos(String tb) => '$tb escritos';
  static const unidades = 'Unidades';
  static const uso = 'Uso';
  static const saludCorrecta = 'Correcto';
  static const saludRevisar = 'Revisar';
  static const sinDiscos = 'No se encontraron discos';
  static const sinUnidad = 'sin unidad en Windows';
  static String unidadSuelta(String letra) => 'Unidad $letra:';
  static String discoN(int n) => 'Disco $n';

  /// Tipo de conexión del disco (vacío si no se conoce).
  static String busDisco(String bus) => switch (bus) {
        'nvme' => 'NVMe',
        'sata' => 'SATA',
        'usb' => 'USB',
        'raid' => 'RAID',
        _ => '',
      };

  // Barra
  static const ram = 'RAM';
  static const bateria = 'Batería';
  static String libres(String gb) => '$gb libres';

  // Bandeja y avisos
  static const abrir = 'Abrir';
  static const pausarAvisos = 'Pausar avisos 1 h';
  static const salir = 'Salir';
  static const sigueFuncionando = 'La app sigue funcionando junto al reloj';
  static const leyendo = 'Leyendo el sistema…';

  // Incidentes por regla
  static const memoriaAlta = 'Uso de memoria alto';
  static const cpuAlta = 'Uso de CPU alto';
  static const temperaturaAlta = 'Temperatura alta';
  static const potenciaAlta = 'Consumo del procesador alto';
  static const presionMemoria = 'Memoria al límite';
  static String habitual(String v) => 'lo habitual a esta hora: $v';
  static const esperasMemoria = 'Esperas de memoria altas';
  static String esperandoPaginas(String pct) => '$pct del tiempo esperando páginas';
  static String comprometida(String pct) => '$pct de memoria comprometida';
  static const frenoCpu = 'El procesador está frenando por temperatura';
  static const frenoRendimiento = 'El procesador está limitando su rendimiento';
  static String rindeAl(String pct) => 'rinde al $pct';
  static String discoCasiLleno(String u) => 'Disco $u casi lleno';
  static String saludDisco(String d) =>
      'El disco $d reporta un problema S.M.A.R.T.';

  // Ajustes
  static const ajustesNota = 'Los cambios se aplican al instante.';
  static const listo = 'Listo';
  static const ajusteNoGuardado = 'No se pudo guardar el ajuste en Windows.';
  static const abrirAlIniciar = 'Abrir al iniciar sesión';
  static const abrirAlIniciarDesc =
      'Se abre sola cuando inicias sesión en Windows.';
  static const empezarOculta = 'Empezar oculta';
  static const empezarOcultaDesc =
      'Arranca junto al reloj, sin abrir la ventana.';
  static const buscarAuto = 'Buscar automáticamente';
  static const buscarAutoDesc =
      'Al abrir la app y cada 6 horas. Descarga en segundo plano.';
  static const actualizaciones = 'Actualizaciones';
  static String version(String v) => 'Versión $v';
  static const reiniciar = 'Reiniciar';
  static const buscando = 'Buscando…';
  static const buscarAhora = 'Buscar ahora';
  static const actBuscando = 'Buscando actualizaciones…';
  static const actAlDia = 'Esta es la última versión.';
  static String actDescargando(String v) => 'Descargando la versión $v…';
  static String actLista(String v) =>
      'La versión $v está lista: se aplica al reiniciar.';
  static String actAplicando(String v) => 'Aplicando la versión $v…';
  static String actError(String d) => 'No se pudo buscar: $d';
  static const actErrorDesconocido = 'error desconocido';
  static const actLimite = 'GitHub limitó las consultas desde esta conexión. Se puede volver a buscar más tarde.';
  static String actRespuesta(int codigo) => 'GitHub respondió con un error ($codigo). Se puede volver a buscar más tarde.';
  static const actSinConexion = 'No se pudo conectar con GitHub. Conviene comprobar la conexión a internet.';
  static const actNoInstalada =
      'Sólo se actualiza la versión instalada con el instalador.';
  static const actInactivo = 'Se busca sola cada 6 horas.';

  // Ajustes: tema
  static const tema = 'Tema';
  static const temaDesc = 'Sigue al de Windows o fija uno.';
  static const temaSistema = 'Sistema';
  static const temaClaro = 'Claro';
  static const temaOscuro = 'Oscuro';

  // Ajustes: notificaciones
  static const notificaciones = 'Notificaciones';
  static const notifActivar = 'Mostrar notificaciones';
  static const notifActivarDesc =
      'Avisa cuando algo del equipo necesita atención.';
  static const notifNivelMinimo = 'Nivel mínimo';
  static const notifNivelMinimoDesc =
      'Sólo se notifican los incidentes de este nivel o superior.';
  static const notifNoMolestar = 'No molestar en pantalla completa';
  static const notifNoMolestarDesc =
      'No muestra avisos mientras una app usa toda la pantalla.';

  // Ajustes: privacidad
  static const privacidad = 'Privacidad';
  static const abrirCarpeta = 'Abrir carpeta';
  static const exportar = 'Exportar historial';
  static const exportando = 'Exportando…';
  static const exportarFallo = 'No se pudo exportar el historial.';
  static String exportadoEn(String ruta) => 'Exportado en $ruta';
  static const crearReporte = 'Crear reporte';
  static const reporteCrear = 'Crear';
  static const reporteCreando = 'Creando…';
  static const reporteQueLleva = 'Guarda un archivo .zip en Descargas con:';
  static const reporteContenido = [
    'los errores que anotó la app;',
    'las versiones de la app y de Windows;',
    'los modelos del equipo y qué sensores respondieron;',
    'los incidentes de esta sesión;',
    'las acciones hechas, con el uso de CPU, la potencia y la temperatura de antes y después.',
  ];
  static const reporteSinDatos = 'No lleva tu usuario, el nombre del equipo ni rutas personales. La app no lo envía a ningún lado.';
  static const reporteNombres = 'Incluir nombres de programas (ayuda a entender los incidentes y las acciones)';
  static const reporteFallo = 'No se pudo crear el reporte.';
  static const reporteListo = 'Reporte creado';
  static const reporteRevisar = 'Conviene mirar qué contiene antes de compartirlo.';
  static const reportePublico = 'GitHub es público: cualquiera puede ver lo que se adjunte ahí.';
  static const mostrarEnCarpeta = 'Mostrar en la carpeta';
  static const abrirIssue = 'Abrir GitHub';
  static const cerrar = 'Cerrar';
  static const borrarHistorial = 'Borrar historial';
  static const borrar = 'Borrar';
  static const cancelar = 'Cancelar';
  static const borrando = 'Borrando…';
  static const historialBorrado = 'Historial borrado. La app vuelve a aprender lo normal.';
  static const borrarFallo = 'No se pudo borrar todo el historial.';
  static const borrarConfirmar =
      'Se borran todo el historial y el registro de errores, y la app vuelve a aprender lo normal de este equipo. No se puede deshacer.';
  static const privacidadNota =
      'Sólo se guardan nombres de programas, métricas y errores de la app; nunca líneas de comando ni títulos de ventana. Nada sale del equipo.';
  static const privacidadNotaCelular =
      'Sólo se guardan nombres de programas, métricas y errores de la app. Nada sale del equipo salvo lo que consulta el celular vinculado.';

  // Ajustes: celular (API local para WOL-Android)
  static const celular = 'Celular';
  static const celularActivo = 'Celular · activo';
  static const celularAyuda = 'Ver este equipo desde la app WOL-Android';
  static const celularTitulo = 'Ver este equipo desde el celular';
  static const celularQueEs =
      'La app WOL-Android muestra el uso, la temperatura, los discos y los incidentes de este equipo, y lo enciende cuando está apagado. Sólo consulta: no cambia nada.';
  static const celularPrivacidad =
      'Los datos no pasan por internet: el celular se los pide a este equipo con una clave. Sólo responde a la red local y a Tailscale.';
  static const celularFirewall =
      'Windows puede preguntar si la app puede usar la red: hay que permitirlo en redes privadas.';
  static const celularActivar = 'Activar';
  static const celularActivando = 'Activando…';
  static const celularEscanear = 'En WOL-Android: Agregar › Escanear código.';
  static const celularSinRed = 'No se encontró una red local. El celular sólo llega si los dos están en la misma red o en Tailscale.';
  static String celularEquipo(String equipo, int puerto) => '$equipo · puerto $puerto';
  static String celularDireccion(String ip, String interfaz, bool tailscale) =>
      tailscale ? '$ip · $interfaz (fuera de casa)' : '$ip · $interfaz';
  static String celularMac(String mac) => 'MAC $mac (para encenderlo)';
  static const celularSinMac = 'No se pudo leer la MAC: el celular la busca en la red al vincularse.';
  static String celularUltimo(String ip, String cuando) => 'Última consulta: $ip, $cuando';
  static const celularNunca = 'Todavía no consultó ningún celular.';
  static const celularCambiarClave = 'Cambiar clave';
  static const celularCambiarClaveAyuda = 'Los celulares vinculados tienen que escanear el código otra vez.';
  static const celularDesactivar = 'Dejar de compartir';
  static String celularPuertoOcupado(int puerto) => 'El puerto $puerto lo está usando otro programa.';
  static const celularError = 'No se pudo activar el acceso del celular.';

  // Ajustes: secciones y créditos
  static const apariencia = 'Apariencia';
  static const inicioTitulo = 'Inicio';
  static const acercaDe = 'Acerca de';
  static const creditoHwinfo =
      'Si HWiNFO está abierto con memoria compartida, se usan sus temperaturas del procesador.';
  static const creditoPawnio =
      'Módulos de PawnIO con licencia LGPL 2.1: github.com/namazso/PawnIO.Modules.';
  /// La misma nota en modo compacto (el enlace está en `pawnio-modulos\LEEME.txt`).
  static const creditoPawnioCorto = 'Módulos de PawnIO con licencia LGPL 2.1.';

  // Ajustes: sensores (PawnIO)
  static const sensores = 'Sensores';
  static const tempProcesador = 'Temperatura del procesador';
  static const pawnioFalta = 'Hace falta PawnIO, un controlador gratuito de código abierto.';
  static const irAPawnio = 'Ir a pawnio.eu';
  static const instalarPawnio = 'Instalar PawnIO';
  static const instalar = 'Instalar';
  static const pawnioInstalando = 'Instalando PawnIO…';
  static const pawnioQueEs =
      'PawnIO es un controlador de Windows, gratuito y de código abierto, hecho por namazso. La app lo usa sólo para leer la temperatura del procesador.';
  static const pawnioAdvertencia =
      'Otros programas también pueden usarlo y algunos juegos con antitrampas pueden rechazarlo. Se quita desde las aplicaciones instaladas de Windows.';
  static const pawnioPermiso =
      'Windows va a pedir permiso de administrador. El autor lo ofrece tal como está, sin garantía.';
  static const habilitarComoAdmin = 'Habilitar como administrador';
  static const pawnioUnaVez = 'Pide permiso de administrador una sola vez; después se lee al iniciar sesión.';
  static const pawnioAntitrampas = 'Algunos juegos con antitrampas pueden rechazar PawnIO.';
  static const faltanModulos = 'Faltan los módulos de lectura de PawnIO.';
  static const faltanModulosDesc = 'Vienen con la app: reinstalarla los recupera.';
  static const esperandoLectura = 'Esperando la primera lectura';
  static const activa = 'Activa';
  static const quitar = 'Quitar';
  static const pawnioActualizar = 'El lector quedó de una versión anterior';
  static const pawnioEsperando = 'Esperando permiso de administrador…';

  /// Error al activar o quitar el lector de sensores (códigos del helper y de la app).
  static String pawnioError(int codigo) => switch (codigo) {
        10 => 'PawnIO no está instalado.',
        12 => 'No se pudo crear la tarea que lo arranca al iniciar sesión.',
        13 => 'No se pudieron copiar los archivos del lector.',
        14 => 'Hace falta permiso de administrador.',
        15 => 'Este procesador no es compatible.',
        16 || 17 => 'Otro programa ocupa los nombres que usa el lector.',
        -2 => 'El lector de sensores de la app fue modificado: no se ejecutó. Reinstala la app.',
        -3 => 'No se encontró el lector de sensores de la app.',
        -5 => 'El lector no pudo leer los sensores.',
        -6 => 'No se encontró el instalador de PawnIO.',
        -7 => 'El instalador de PawnIO fue modificado: no se ejecutó. Reinstala la app.',
        3010 => 'PawnIO quedó instalado. Reinicia el equipo para terminar.',
        > 10000 => 'No se pudo instalar PawnIO (error ${codigo - 10000} de Windows).',
        _ => 'No se pudo completar (código $codigo).',
      };
  static const creditoIconos =
      'Íconos: Material Symbols, de Google, con licencia Apache 2.0.';
}

/// Error de Velopack en palabras (viene como `Network(Http(StatusCode(403)))`). El original queda en el registro.
String textoErrorAct(String? detalle) {
  if (detalle == null || detalle.isEmpty) return Tx.actError(Tx.actErrorDesconocido);
  final codigo = int.tryParse(RegExp(r'StatusCode\((\d+)\)').firstMatch(detalle)?.group(1) ?? '');
  if (codigo == 403 || codigo == 429) return Tx.actLimite;
  if (codigo != null) return Tx.actRespuesta(codigo);
  return detalle.contains('Network') ? Tx.actSinConexion : Tx.actError(detalle);
}
