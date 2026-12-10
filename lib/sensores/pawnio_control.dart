// Lado de la interfaz de PawnIO (Ajustes). Aparte de pawnio.dart, así el lector y los scripts de tool/ no arrastran
// Flutter.
import 'package:flutter/foundation.dart' show ChangeNotifier;

import 'pawnio.dart';

/// Lo que Ajustes necesita saber de PawnIO: la última lectura (llega con cada muestra), lo que el lector averiguó
/// (instalado, módulos, habilitado), el último código del helper y si hay una acción en curso. No lee el registro ni
/// archivos: todo llega del isolate del lector.
class ControlPawnio extends ChangeNotifier {
  ControlPawnio({required this._enviar});

  final void Function(Object?) _enviar;
  LecturaPawnio? _lectura;
  int? _codigo;
  bool _ocupado = false;

  /// [_codigo] es de instalar PawnIO (no del helper).
  bool _codigoDeDriver = false;
  ({bool instalado, bool modulos, bool habilitado, bool instalador})? _disponible;

  LecturaPawnio? get lectura => _lectura;
  int? get ultimoCodigo => _codigo;
  bool get ocupado => _ocupado;

  /// null hasta que el lector lo informa.
  ({bool instalado, bool modulos, bool habilitado, bool instalador})? get disponible => _disponible;

  /// Pide al lector que vuelva a mirar si PawnIO y los módulos están (al abrir Ajustes).
  void revisar() => _enviar('pawnio:revisar');

  void pedir(AccionPawnio a) {
    if (_ocupado) return;
    _ocupado = true;
    _enviar('pawnio:${a.name}');
    notifyListeners();
  }

  void abrirSitio() => _enviar(urlPawnio);

  /// Mensajes del lector que no son muestras: `{'evento': 'pawnio', 'accion', 'codigo'}` (resultado del helper) y
  /// `{'evento': 'pawnioDisponible', 'instalado', 'instalador', 'modulos', 'habilitado'}`.
  void recibirEvento(Map<String, Object?> m) {
    if (m['evento'] == 'pawnioDisponible') {
      _disponible =
          (instalado: m['instalado'] == true, modulos: m['modulos'] == true, habilitado: m['habilitado'] == true, instalador: m['instalador'] == true);
      // PawnIO ya está (se instaló por otro lado): el intento que falló no importa más.
      if (m['instalado'] == true && _codigoDeDriver && _codigo != codigoReiniciar) _codigo = null;
      notifyListeners();
      return;
    }
    final codigo = m['codigo'] as int? ?? codigoFalloLanzar;
    final instalar = m['accion'] == AccionPawnio.instalar.name, quitar = m['accion'] == AccionPawnio.quitar.name;
    _ocupado = false;
    if (codigo != codigoCancelado) _codigoDeDriver = m['accion'] == AccionPawnio.driver.name;
    if (codigo == codigoCancelado) {
      // Todo queda como estaba.
    } else if (codigo == 0) {
      _codigo = instalar ? 0 : null;
      if (quitar) _lectura = null; // la tarjeta vuelve a «Habilitar» sin esperar la próxima muestra
    } else {
      _codigo = codigo;
    }
    notifyListeners();
  }

  /// La muestra trae `'pawnio'`: la lectura o null.
  void recibirMuestra(Map<String, Object?> m) {
    final l = LecturaPawnio.desde(m['pawnio']);
    final antes = _lectura;
    _lectura = l;
    final igual = antes?.estado == l?.estado && antes?.version == l?.version && antes?.paqueteC?.round() == l?.paqueteC?.round();
    if (!igual) notifyListeners();
  }
}
