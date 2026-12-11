// Puente con el runner de Windows (windows/runner/flutter_window.cpp) por el canal 'monitor/ventana'.
// La ventana, el ícono de la bandeja y las notificaciones viven en C++; Dart les pide cosas y recibe eventos.
import 'dart:async';

import 'package:flutter/services.dart';

import 'formato.dart';
import 'incidentes.dart';
import 'modelo.dart';
import 'preferencias.dart';
import 'textos.dart';

/// Lo que avisa el runner.
sealed class EventoVentana {
  const EventoVentana();
}

/// La ventana se ocultó (con la X o desde la bandeja). Llega cada vez:
/// el motor no avisa onHide al ocultar con SW_HIDE.
final class Cerrada extends EventoVentana {
  const Cerrada();
}

/// Se eligió «Pausar avisos» en el menú del ícono.
final class PausarAvisos extends EventoVentana {
  const PausarAvisos();
}

/// Se eligió «Deshacer todo» en el menú del ícono.
final class DeshacerTodo extends EventoVentana {
  const DeshacerTodo();
}

/// Se tocó una notificación: [boton] es el id del botón, o '' si fue el cuerpo.
final class ClicNotificacion extends EventoVentana {
  const ClicNotificacion(this.id, this.boton);
  final String id, boton;
}

/// La ventana volvió a mostrarse (desde la bandeja, otra instancia o [VentanaNativa.mostrar]).
final class Mostrada extends EventoVentana {
  const Mostrada();
}

/// El runner va a terminar el proceso (menú «Salir» del ícono o fin de la sesión de Windows) y espera hasta [espera]
/// a que Dart conteste [VentanaNativa.listoParaSalir] para guardar lo pendiente.
final class Saliendo extends EventoVentana {
  const Saliendo(this.espera);
  final Duration espera;
}

/// Qué pasó con un toast.
enum ResultadoToast {
  mostrado,

  /// Windows no lo va a mostrar (sin el acceso directo con el AUMID, como en desarrollo, o un error): usar el globo.
  noDisponible,

  /// El usuario (o una directiva) apagó los avisos de la app en Windows: no se avisa por otro lado.
  deshabilitado,
}

class VentanaNativa {
  VentanaNativa([this._canal = const MethodChannel('monitor/ventana')]) {
    _canal.setMethodCallHandler(_recibir);
  }

  final MethodChannel _canal;
  final _eventos = StreamController<EventoVentana>.broadcast();

  Stream<EventoVentana> get eventos => _eventos.stream;

  Future<Object?> _recibir(MethodCall c) async {
    final a = c.arguments is Map ? c.arguments as Map : const {};
    final evento = switch (c.method) {
      'cerrada' => const Cerrada(),
      'pausarAvisos' => const PausarAvisos(),
      'deshacerTodo' => const DeshacerTodo(),
      'notificacion' => ClicNotificacion('${a['id'] ?? ''}', '${a['boton'] ?? ''}'),
      'mostrada' => const Mostrada(),
      'saliendo' => Saliendo(Duration(milliseconds: a['espera'] is int ? a['espera'] as int : 800)),
      _ => null,
    };
    if (evento != null) _eventos.add(evento);
    return null;
  }

  /// Llama a C++; si el método todavía no está implementado o falla, devuelve null sin romper nada.
  Future<Object?> _llamar(String metodo, [Object? argumentos]) async {
    try {
      return await _canal.invokeMethod<Object?>(metodo, argumentos);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> mostrar() => _llamar('mostrar');

  /// Única forma de terminar la app: el runner saca el ícono, guarda la posición y destruye la ventana.
  Future<void> salir() => _llamar('salir');

  /// Respuesta a [Saliendo]: lo pendiente ya se guardó (o se acabó el tiempo) y el runner puede terminar.
  Future<void> listoParaSalir() => _llamar('listoParaSalir');

  /// [nivel]: '', 'advertencia' o 'critico'. [deshacer]: el menú ofrece «Deshacer todo».
  Future<void> bandeja({required String tooltip, String nivel = '', bool deshacer = false}) =>
      _llamar('bandeja', {'tooltip': tooltip, 'nivel': nivel, 'deshacer': deshacer});

  Future<void> textosBandeja({required String abrir, required String deshacer, required String pausar, required String salir}) =>
      _llamar('textosBandeja', {'abrir': abrir, 'deshacer': deshacer, 'pausar': pausar, 'salir': salir});

  /// Notificación de Windows (toast). [botones]: mapas `{id, texto}`.
  Future<ResultadoToast> notificar({required String id, required String titulo, required String cuerpo, List<Map<String, String>> botones = const []}) async =>
      switch (await _llamar('notificar', {'id': id, 'titulo': titulo, 'cuerpo': cuerpo, 'botones': botones})) {
        true => ResultadoToast.mostrado,
        'deshabilitado' => ResultadoToast.deshabilitado,
        _ => ResultadoToast.noDisponible,
      };

  /// Devuelve true sólo si el runner mostró el globo (false si no está implementado o falló). Con [id], el clic en el
  /// globo llega como [ClicNotificacion] de ese incidente; sin id, abre la ventana.
  Future<bool> globo({required String titulo, required String cuerpo, String id = ''}) async {
    try {
      await _canal.invokeMethod<Object?>('globo', {'titulo': titulo, 'cuerpo': cuerpo, if (id.isNotEmpty) 'id': id});
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Hay una app en pantalla completa (o una presentación): no conviene molestar.
  Future<bool> pantallaCompleta() async => await _llamar('pantallaCompleta') == true;
}

/// La primera vez que se cierra la ventana en esta instalación avisa que la app sigue junto al reloj.
/// Sólo se recuerda si el globo se mostró de verdad; si no, se vuelve a intentar en el próximo cierre.
Future<void> avisarPrimerCierre(VentanaNativa ventana, [AlmacenPref? almacen]) async {
  if (leerAvisoCerrar(almacen)) return;
  if (await ventana.globo(titulo: Tx.sigueFuncionando, cuerpo: '')) guardarAvisoCerrar(true, almacen);
}

/// Tooltip del ícono de la bandeja: «CPU 18 % · RAM 86 % · 61 °C» (sin temperatura si no hay lectura).
/// Windows corta a 127 caracteres (szTip); este texto queda siempre muy por debajo.
String tooltipBandeja(Muestra m) {
  final t = m.cpuTemp;
  return '${Tx.cpu} ${pct(m.cpu)}$sepPunto${Tx.ram} ${pct(m.ramPct)}${t == null ? '' : '$sepPunto${grados(t)}'}';
}

/// Punto del ícono según el incidente más grave abierto: info no lleva punto.
String nivelBandeja(Nivel? n) => switch (n) {
      Nivel.advertencia => 'advertencia',
      Nivel.critico => 'critico',
      Nivel.info || null => '',
    };

/// Manda al runner el tooltip, el nivel del ícono y si hay algo para deshacer, sólo cuando cambian (el runner los guarda y
/// los vuelve a poner si Explorer se reinicia).
class SincroBandeja {
  SincroBandeja(this._ventana);
  final VentanaNativa _ventana;
  (String, String)? _icono; // tooltip y nivel
  bool _deshacer = false;

  Future<void> actualizar(Muestra m, Nivel? nivel) async {
    final icono = (tooltipBandeja(m), nivelBandeja(nivel));
    if (icono == _icono) return;
    _icono = icono;
    await _mandar();
  }

  /// No espera a la próxima muestra; antes de la primera sólo lo recuerda.
  Future<void> deshacer(bool hay) async {
    if (hay == _deshacer) return;
    _deshacer = hay;
    await _mandar();
  }

  Future<void> _mandar() async {
    if (_icono case (final tooltip, final nivel)) await _ventana.bandeja(tooltip: tooltip, nivel: nivel, deshacer: _deshacer);
  }
}
