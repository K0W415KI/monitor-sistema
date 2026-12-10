// Avisos de Windows para los incidentes nuevos: deciden cuándo notificar (preferencias, pausa, foco, pantalla
// completa y un máximo por tipo) y qué hacer con el clic. La notificación en sí la muestra el runner
// (windows/runner/notificaciones.cpp); si Windows no la acepta (desarrollo sin AUMID), se usa el globo de la bandeja.
import 'dart:async';

import 'estado.dart';
import 'incidentes.dart';
import 'preferencias.dart';
import 'textos.dart';
import 'ventana_nativa.dart';

class Avisos {
  /// [prefs] se lee en cada aviso, así los cambios de Ajustes valen enseguida. [pantallaCompleta] por omisión
  /// pregunta al runner. [anotar] recibe una línea por decisión (diagnóstico).
  Avisos(this._estado, this._ventana, this._prefs, {DateTime Function()? reloj, Future<bool> Function()? pantallaCompleta, void Function(String)? anotar})
      : _reloj = reloj ?? DateTime.now,
        _pantallaCompleta = pantallaCompleta ?? _ventana.pantallaCompleta,
        _anotar = anotar ?? _nada {
    _subs.add(_estado.nuevos.listen(_nuevo));
    _subs.add(_ventana.eventos.listen(_evento));
  }

  /// Id del botón «Ver detalles» (llega en [ClicNotificacion.boton]).
  static const botonVer = 'ver';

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
  final _subs = <StreamSubscription<Object?>>[];
  /// Último aviso por tipo: hora, nivel e id.
  final _ultimo = <TipoIncidente, (DateTime, Nivel, String)>{};
  DateTime? _pausaHasta;

  static void _nada(String _) {}

  /// Sin avisos durante [d] desde ahora (sólo en esta sesión: no se guarda).
  void pausar(Duration d) {
    _pausaHasta = _reloj().add(d);
    _anotar('pausa hasta ${_pausaHasta!.toIso8601String()}');
  }

  bool get _enPausa => _pausaHasta != null && _reloj().isBefore(_pausaHasta!);

  Future<void> _nuevo(Incidente i) async {
    final p = _prefs();
    String? motivo;
    if (!p.activos) {
      motivo = 'avisos desactivados';
    } else if (i.nivel.index < p.minimo.index) {
      motivo = 'nivel ${i.nivel.name} < ${p.minimo.name}';
    } else if (_enPausa) {
      motivo = 'en pausa';
    } else if (!_estado.oculto && _estado.enfocada) {
      motivo = 'ventana visible con foco';
    } else if (_frenadoPorTipo(i)) {
      motivo = 'ya se avisó de ${i.tipo.name} hace menos de 5 min';
    }
    if (motivo != null) {
      _anotar('no avisa ${i.id}: $motivo');
      return;
    }
    // Se reserva el lugar antes de esperar: otro incidente del mismo tipo en la misma muestra no vuelve a avisar.
    final antes = _ultimo[i.tipo];
    _ultimo[i.tipo] = (_reloj(), i.nivel, i.id);
    // Si al final no se mostró nada, no cuenta para los 5 min.
    void devolverLugar() {
      if (antes == null) {
        _ultimo.remove(i.tipo);
      } else {
        _ultimo[i.tipo] = antes;
      }
    }

    if (p.noMolestarPantallaCompleta && await _pantallaCompleta()) {
      devolverLugar();
      _anotar('no avisa ${i.id}: pantalla completa');
      return;
    }
    final toast = await _ventana.notificar(id: i.id, titulo: i.titulo, cuerpo: cuerpoAviso(i), botones: const [
      {'id': botonVer, 'texto': Tx.verDetalles},
    ]);
    switch (toast) {
      case ResultadoToast.mostrado:
        _anotar('aviso ${i.id}: toast');
        return;
      case ResultadoToast.deshabilitado:
        // Los apagó el usuario en Windows: se respeta, sin globo.
        devolverLugar();
        _anotar('no avisa ${i.id}: avisos de la app desactivados en Windows');
        return;
      case ResultadoToast.noDisponible:
        break;
    }
    final globo = await _ventana.globo(titulo: i.titulo, cuerpo: cuerpoAviso(i), id: i.id);
    if (!globo) devolverLugar();
    _anotar('aviso ${i.id}: ${globo ? 'globo' : 'globo falló'}');
  }

  /// Máximo un aviso por tipo cada 5 min, salvo los críticos: un crítico sólo espera si lo último que se avisó de ese
  /// tipo fue ese mismo incidente en crítico (abre y cierra seguido). Una escalada a crítico siempre avisa (EstadoApp
  /// la emite una sola vez por escalada).
  bool _frenadoPorTipo(Incidente i) {
    final antes = _ultimo[i.tipo];
    if (antes == null || _reloj().difference(antes.$1) >= entreAvisos) return false;
    if (i.nivel != Nivel.critico) return true;
    if (_estado.escalado(i.id)) return false;
    return antes.$2 == Nivel.critico && antes.$3 == i.id;
  }

  void _evento(EventoVentana e) {
    switch (e) {
      case ClicNotificacion(:final id, :final boton):
        // El cuerpo o «Ver detalles»: abrir la ventana en el incidente (si sigue abierto).
        _anotar('clic $id boton=${boton.isEmpty ? '(cuerpo)' : boton}');
        _ventana.mostrar();
        // Tocar el aviso es una acción explícita: si la vista estaba en pausa se reanuda, para que el incidente
        // (que pudo nacer durante la pausa) esté en la lista y se pueda abrir.
        if (_estado.pausado) _estado.alternarPausa();
        _estado.verIncidente(id);
        _anotar('sección ${_estado.seccion.name} incidente ${_estado.incidenteSeleccionado ?? '-'}');
      case PausarAvisos():
        pausar(pausaMenu);
      case Cerrada() || Mostrada() || Saliendo():
        break;
    }
  }

  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
  }
}
