// Avisos de Windows para los incidentes nuevos: deciden cuándo notificar (preferencias, pausa, foco, pantalla
// completa y un máximo por tipo) y qué hacer con el clic. La notificación en sí la muestra el runner
// (windows/runner/notificaciones.cpp); si Windows no la acepta (desarrollo sin AUMID), se usa el globo de la bandeja.
//
// Los botones que actúan llevan escrito sobre qué: un aviso puede tocarse horas después, o con otra sesión de la app. Si
// ya no corresponde no se toca ningún programa, y la ventana lo dice.
import 'dart:async';

import 'acciones/control.dart';
import 'acciones/diario.dart' show huellaDe;
import 'acciones/modelo.dart';
import 'acciones/pedidos.dart';
import 'estado.dart';
import 'formato.dart';
import 'incidentes.dart';
import 'preferencias.dart';
import 'textos.dart';
import 'ventana_nativa.dart';

/// Un incidente ignorado: sobre qué programa, para avisar si la causa pasa a ser otro. `clave` null: ya no hay nada que
/// comparar.
class _Callado {
  _Callado(this.desde);
  final DateTime desde;
  String? clave;

  /// De los que ya se avisó: si la causa va y viene, no se insiste.
  final avisados = <String>{};
}

class Avisos {
  /// [prefs] se lee en cada aviso, así los cambios de Ajustes valen enseguida. [pantallaCompleta] por omisión
  /// pregunta al runner. [anotar] recibe una línea por decisión (diagnóstico). Sin [acciones], los avisos sólo informan.
  /// [esperaTocable]: cuánto se espera, antes de avisar, a saber si se puede actuar sobre el programa.
  Avisos(this._estado, this._ventana, this._prefs,
      {DateTime Function()? reloj,
      Future<bool> Function()? pantallaCompleta,
      void Function(String)? anotar,
      this._acciones,
      this._esperaTocable = const Duration(seconds: 2)})
      : _reloj = reloj ?? DateTime.now,
        _pantallaCompleta = pantallaCompleta ?? _ventana.pantallaCompleta,
        _anotar = anotar ?? _nada {
    _subs.add(_estado.nuevos.listen(_nuevo));
    _subs.add(_ventana.eventos.listen(_evento));
  }

  /// Id del botón «Ver detalles» (llega en [ClicNotificacion.boton]).
  static const botonVer = 'ver';

  /// Los que actúan: `eficiencia@<comienzo del incidente, en ms>@<huella del programa>` y `deshacer@<id de EnCurso>`.
  /// Nunca llevan la clave del programa.
  static const _botonEficiencia = 'eficiencia', _botonDeshacer = 'deshacer';

  /// Máximo un aviso por tipo de incidente en este lapso.
  static const entreAvisos = Duration(minutes: 5);

  /// Lo que dura «Pausar avisos» del menú del ícono.
  static const pausaMenu = Duration(hours: 1);

  final EstadoApp _estado;
  final VentanaNativa _ventana;
  final PrefAvisos Function() _prefs;
  final DateTime Function() _reloj;
  final Future<bool> Function() _pantallaCompleta;
  final void Function(String) _anotar;
  final PedidosAcciones? _acciones;
  final Duration _esperaTocable;
  final _subs = <StreamSubscription<Object?>>[];
  /// Último aviso por tipo: hora, nivel e id.
  final _ultimo = <TipoIncidente, (DateTime, Nivel, String)>{};
  DateTime? _pausaHasta;

  final _callados = <String, _Callado>{};
  List<Incidente> _previos = const [];

  /// Los que [alRecibir] ya avisó en esta muestra: si además escalaron, no se repite.
  final _cambiados = <Incidente>{};

  /// El último aviso pedido de cada id: uno anterior que todavía esperaba ya no sale.
  final _turnos = <String, Object>{};
  bool _cerrado = false;

  static void _nada(String _) {}

  /// Sin avisos durante [d] desde ahora (sólo en esta sesión: no se guarda).
  void pausar(Duration d) {
    _pausaHasta = _reloj().add(d);
    _anotar('pausa hasta ${_pausaHasta!.toIso8601String()}');
  }

  bool get _enPausa => _pausaHasta != null && _reloj().isBefore(_pausaHasta!);

  /// En cada muestra, después de [ControlAcciones.alRecibir]: si la causa de un incidente ignorado pasa a ser otro programa,
  /// se avisa. Si no pasaron los 5 minutos espera, y avisa cuando pasen si sigue siendo otro.
  void alRecibir() {
    final control = _acciones?.control;
    if (control == null) return;
    final vivos = _estado.incidentesVivos;
    _cambiados.clear();
    _callados.removeWhere((id, g) => !vivos.any((i) => i.id == id && i.desde == g.desde));
    // Primero los de la muestra anterior: pudieron ignorarlo justo antes de que cambiara la causa.
    for (final i in [..._previos, ...vivos]) {
      if (!control.ignorado(i) || !vivos.any((v) => v.id == i.id && v.desde == i.desde)) continue;
      final g = _callados.putIfAbsent(i.id, () => _Callado(i.desde));
      g.clave = i.objetivo?.clave ?? g.clave;
    }
    _previos = vivos;
    for (final i in vivos) {
      final clave = i.objetivo?.clave, g = _callados[i.id];
      if (g?.clave != null && !control.ignorado(i)) {
        if (clave == null || clave == g!.clave) {
          g!.clave = null; // venció
        } else if (!g.avisados.contains(clave) && !_hacePoco(i.tipo)) {
          _cambiados.add(i);
          unawaited(_avisar(i));
        }
      }
    }
  }

  void _nuevo(Incidente i) {
    if (_cambiados.contains(i)) return;
    if (_frenadoPorTipo(i)) {
      _anotar('no avisa ${i.id}: ya se avisó de ${i.tipo.name} hace menos de 5 min');
    } else {
      unawaited(_avisar(i));
    }
  }

  /// Por qué no se puede avisar ahora; null si se puede. Con [nivel] null no se mira el mínimo.
  String? _motivo(Nivel? nivel) {
    final p = _prefs();
    if (!p.activos) return 'avisos desactivados';
    if (nivel != null && nivel.index < p.minimo.index) return 'nivel ${nivel.name} < ${p.minimo.name}';
    if (_enPausa) return 'en pausa';
    return _enUso ? 'ventana visible con foco' : null;
  }

  bool get _enUso => !_estado.oculto && _estado.enfocada;

  Future<void> _avisar(Incidente i) async {
    final motivo = _ignorado(i) ? 'ignorado' : _motivo(i.nivel);
    if (_callados[i.id] case final g? when motivo != 'ignorado') {
      if (i.objetivo?.clave case final clave?) g.avisados.add(clave);
      g.clave = null;
    }
    if (motivo != null) {
      _anotar('no avisa ${i.id}: $motivo');
      return;
    }
    // Se reserva el lugar antes de esperar: otro incidente del mismo tipo en la misma muestra no vuelve a avisar.
    final antes = _ultimo[i.tipo], reserva = _ultimo[i.tipo] = (_reloj(), i.nivel, i.id);
    final turno = _tomarTurno(i.id);
    final boton = await _ofrecer(i);
    final salio = !_ignorado(i) &&
        await _mostrar(i.id, turno,
            nivel: i.nivel,
            titulo: i.titulo,
            cuerpo: boton == null ? cuerpoAviso(i) : _conPrograma(i),
            cuerpoGlobo: cuerpoAviso(i),
            botones: [?boton]);
    // Si al final no se mostró nada, no cuenta para los 5 min.
    if (salio || _ultimo[i.tipo] != reserva) return;
    if (antes == null) {
      _ultimo.remove(i.tipo);
    } else {
      _ultimo[i.tipo] = antes;
    }
  }

  bool _ignorado(Incidente i) => _acciones?.control.ignorado(i) ?? false;

  /// La app puso sola [a] por [i]: reemplaza al aviso de ese incidente y no cuenta para los 5 minutos.
  Future<void> avisarAutomatica(Incidente i, EnCurso a) => _mostrar(i.id, _tomarTurno(i.id),
      nivel: i.nivel, titulo: i.titulo, cuerpo: Tx.sePusoEnEficiencia(a.nombre), botones: [_paraDeshacer(a)]);

  Object _tomarTurno(String id) => _turnos[id] = Object();

  /// Muestra un aviso en el lugar del anterior de [id]; «Ver detalles» va siempre al final. false si no salió.
  Future<bool> _mostrar(String id, Object turno,
      {required Nivel? nivel, required String titulo, required String cuerpo, String? cuerpoGlobo, List<Map<String, String>> botones = const []}) async {
    final completa = _prefs().noMolestarPantallaCompleta && await _pantallaCompleta();
    if (_cerrado) return false;
    if (_turnos[id] != turno) {
      _anotar('no avisa $id: ya hay otro aviso más nuevo');
      return true;
    }
    _turnos.remove(id);
    final motivo = _motivo(nivel) ?? (completa ? 'pantalla completa' : null);
    if (motivo != null) {
      _anotar('no avisa $id: $motivo');
      return false;
    }
    final toast = await _ventana.notificar(id: id, titulo: titulo, cuerpo: cuerpo, botones: [
      ...botones,
      const {'id': botonVer, 'texto': Tx.verDetalles},
    ]);
    switch (toast) {
      case ResultadoToast.mostrado:
        _anotar('aviso $id: toast');
        return true;
      case ResultadoToast.deshabilitado:
        // Los apagó el usuario en Windows: se respeta, sin globo.
        _anotar('no avisa $id: avisos de la app desactivados en Windows');
        return false;
      case ResultadoToast.noDisponible:
        break;
    }
    final globo = await _ventana.globo(titulo: titulo, cuerpo: cuerpoGlobo ?? cuerpo, id: id);
    _anotar('aviso $id: ${globo ? 'globo' : 'globo falló'}');
    return globo;
  }

  bool _hacePoco(TipoIncidente t) {
    final antes = _ultimo[t];
    return antes != null && _reloj().difference(antes.$1) < entreAvisos;
  }

  /// Máximo un aviso por tipo cada 5 min, salvo los críticos: un crítico sólo espera si lo último que se avisó de ese
  /// tipo fue ese mismo incidente en crítico (abre y cierra seguido). Una escalada a crítico siempre avisa (EstadoApp
  /// la emite una sola vez por escalada).
  bool _frenadoPorTipo(Incidente i) {
    if (!_hacePoco(i.tipo)) return false;
    final antes = _ultimo[i.tipo]!;
    if (i.nivel != Nivel.critico) return true;
    if (_estado.escalado(i.id)) return false;
    return antes.$2 == Nivel.critico && antes.$3 == i.id;
  }

  // ---------- Botones que actúan ----------

  static const _paraAvisar = {TipoIncidente.cpu, TipoIncidente.temperatura};

  /// El botón sugerido para [i]: sólo si se puede usar ahora mismo.
  Future<Map<String, String>?> _ofrecer(Incidente i) async {
    final o = i.objetivo, acciones = _acciones;
    if (acciones == null || o == null || !o.enAviso || !_paraAvisar.contains(i.tipo)) return null;
    if (await _tocable(acciones, o.clave) != Tocable.si || acciones.enCurso(o.clave) != null) return null;
    final id = '$_botonEficiencia@${i.desde.millisecondsSinceEpoch}@${huellaDe(o.clave)}';
    return _objetivoDe(i.id, id) == null ? null : {'id': id, 'texto': Tx.modoEficiencia};
  }

  static Map<String, String> _paraDeshacer(EnCurso e) => {'id': '$_botonDeshacer@${e.id}', 'texto': Tx.deshacer};

  /// El cuerpo con el programa sobre el que actúa el botón.
  static String _conPrograma(Incidente i) {
    final n = i.objetivo!.nombre, causa = i.causa;
    final quien = causa != null && causa.app == n ? Tx.usaDeLaCpu(n, causa.consumo) : n;
    return i.dato.isEmpty ? quien : '${i.dato}$sepPunto$quien';
  }

  /// El programa al que se refiere [boton] si sigue abierto el mismo incidente con el mismo programa.
  Objetivo? _objetivoDe(String id, String boton) {
    final i = _vivo(id), o = i?.objetivo;
    return o != null && boton == '$_botonEficiencia@${i!.desde.millisecondsSinceEpoch}@${huellaDe(o.clave)}' ? o : null;
  }

  Incidente? _vivo(String id) => _estado.incidentesVivos.where((i) => i.id == id).firstOrNull;

  /// Con un incidente recién abierto todavía se está averiguando. null si no se supo a tiempo.
  Future<Tocable?> _tocable(PedidosAcciones acciones, String clave) async {
    final control = acciones.control;
    if (control.tocable(clave) case final t?) return t;
    final listo = Completer<Tocable?>();
    void mirar() {
      final t = control.tocable(clave);
      if (t != null && !listo.isCompleted) listo.complete(t);
    }

    control.addListener(mirar);
    final tope = Timer(_esperaTocable, () {
      if (!listo.isCompleted) listo.complete(null);
    });
    try {
      return await listo.future;
    } finally {
      tope.cancel();
      control.removeListener(mirar);
    }
  }

  Future<void> _ponerEficiencia(String id, String boton) async {
    final acciones = _acciones, antes = _objetivoDe(id, boton);
    if (acciones == null || antes == null) return _noCorresponde(id, Tx.avisoVencido);
    final t = await _tocable(acciones, antes.clave);
    final o = _objetivoDe(id, boton); // pudo cambiar mientras tanto
    if (o == null) return _noCorresponde(id, Tx.avisoVencido);
    if (acciones.enCurso(o.clave) != null) {
      // Cambiar una acción por otra se decide viendo cuál está puesta.
      _anotar('el botón de $id no hace nada: ese programa ya tiene una acción');
      return _abrir(id);
    }
    if (t == null) {
      _anotar('el botón de $id no hace nada: no se supo a tiempo si se puede');
      acciones.decir(Tx.sinComprobar(o.nombre));
      return _abrir(id);
    }
    if (t != Tocable.si) return _noCorresponde(id, Tx.avisoVencido);
    _contar(id, o.clave, Tx.modoEficiencia, await acciones.aplicar(o, TipoAccion.eficiencia));
  }

  Future<void> _deshacer(String id, String cual) async {
    final acciones = _acciones;
    final e = acciones?.control.enCurso.where((e) => e.id == cual).firstOrNull;
    if (acciones == null || e == null) return _noCorresponde(id, Tx.deshacerVencido);
    _contar(id, e.clave, Tx.deshacer, await acciones.deshacer(e));
  }

  Future<void> _deshacerTodo() async {
    if (await _acciones?.deshacerTodo() ?? true) return;
    _estado.ir(Seccion.rendimiento); // ahí dice cuáles faltan
    unawaited(_ventana.mostrar());
  }

  void _noCorresponde(String id, String texto) {
    _anotar('el botón de $id ya no corresponde');
    _acciones?.decir(texto);
    _abrir(id);
  }

  /// Si no salió como se pidió desde un aviso, lo dice otro en su lugar; con la ventana en uso, la ventana.
  void _contar(String id, String clave, String titulo, Resultado? r) {
    if (r == Resultado.bien) return;
    final acciones = _acciones!, texto = acciones.avisoDe(clave)?.texto;
    // Sin resultado es que ya había un pedido sobre ese programa: se ve en la ventana.
    if (r == null || texto == null) return _abrir(id);
    if (_enUso) return _ir(id);
    final e = acciones.enCurso(clave);
    unawaited(_mostrar(id, _tomarTurno(id),
        nivel: _vivo(id)?.nivel, titulo: titulo, cuerpo: texto, botones: [if (e?.tipo == TipoAccion.eficiencia) _paraDeshacer(e!)]));
  }

  // ---------- Clics ----------

  void _abrir(String id) {
    _ventana.mostrar();
    _ir(id);
  }

  /// Al incidente, si sigue abierto; si no, a Rendimiento si ahí hay algo para leer.
  void _ir(String id) {
    // Tocar el aviso es una acción explícita: si la vista estaba en pausa se reanuda, para que el incidente
    // (que pudo nacer durante la pausa) esté en la lista y se pueda abrir.
    if (_estado.pausado) _estado.alternarPausa();
    if (_vivo(id) == null && _acciones?.avisoFuera(null) != null) _estado.ir(Seccion.rendimiento);
    _estado.verIncidente(id);
    _anotar('sección ${_estado.seccion.name} incidente ${_estado.incidenteSeleccionado ?? '-'}');
  }

  void _evento(EventoVentana e) {
    switch (e) {
      case ClicNotificacion(:final id, :final boton):
        _anotar('clic $id boton=${boton.isEmpty ? '(cuerpo)' : boton}');
        if (boton.startsWith('$_botonEficiencia@')) {
          unawaited(_ponerEficiencia(id, boton));
        } else if (boton.startsWith('$_botonDeshacer@')) {
          unawaited(_deshacer(id, boton.substring(_botonDeshacer.length + 1)));
        } else {
          _abrir(id); // el cuerpo o «Ver detalles»
        }
      case PausarAvisos():
        pausar(pausaMenu);
      case DeshacerTodo():
        unawaited(_deshacerTodo());
      case Cerrada() || Mostrada() || Saliendo():
        break;
    }
  }

  void dispose() {
    _cerrado = true;
    for (final s in _subs) {
      s.cancel();
    }
  }
}
