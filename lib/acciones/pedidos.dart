// Lo que la ventana le pide a [ControlAcciones]: qué pedidos están sin contestar y cómo contar el resultado del último.
// Vive lo que la app, no la pantalla: al volver a una sección, lo que sigue pendiente se ve igual.
import 'dart:async';

import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../incidentes_base.dart';
import '../textos.dart';
import 'control.dart';
import 'modelo.dart';

/// Un cierre forzado para ofrecer: sobre qué programa, y cuántos procesos tenía (null: no se sabe).
typedef Forzable = ({Objetivo objetivo, int? procesos});

/// Resultado del último pedido, para mostrar en su lugar. `clave`: de qué programa; null si es de varios. `problema`: no
/// salió como se pidió.
typedef AvisoAccion = ({String? clave, String texto, bool problema, Forzable? forzar});

class PedidosAcciones extends ChangeNotifier {
  PedidosAcciones(this.control, {this._procesosDe}) {
    control.addListener(_alCambiar);
  }

  final ControlAcciones control;
  final int? Function(String clave)? _procesosDe;

  /// Cuánto se ve un resultado, y cuánto se ofrece forzar un cierre: más, porque el programa puede estar preguntando algo.
  static const duraAviso = Duration(seconds: 12), duraForzar = Duration(minutes: 1);

  final _enVuelo = <String>{}, _cerrando = <String>{};
  bool _todo = false, _cerrado = false;
  AvisoAccion? _aviso;
  Timer? _vence;

  /// Hay una confirmación abierta: otro clic no abre otra.
  bool confirmando = false;

  AvisoAccion? get aviso => _aviso;
  bool get deshaciendoTodo => _todo;

  /// Hay un pedido sin contestar sobre ese programa.
  bool ocupado(String clave) => _todo || _enVuelo.contains(clave);

  /// Se le pidió que se cierre y se está esperando.
  bool cerrando(String clave) => _cerrando.contains(clave);

  /// Cuántos procesos tiene ahora; null si no se sabe.
  int? procesosDe(String clave) => _procesosDe?.call(clave);

  EnCurso? enCurso(String clave) => control.enCurso.where((e) => e.clave == clave).firstOrNull;

  Future<void> aplicar(Objetivo o, TipoAccion t) => _pedir(o.clave, () async {
        final antes = enCurso(o.clave)?.tipo;
        final r = await control.elegir(o, t);
        if (r == Resultado.bien) return;
        // Al cambiar una acción por otra, la anterior ya se deshizo aunque la nueva no salga.
        final perdida = antes != null && antes != t && enCurso(o.clave) == null;
        _mostrar(o.clave, [
          _textoAplicar(r, o.nombre),
          if (perdida && r != Resultado.terminado) antes == TipoAccion.pausa ? Tx.yaNoEnPausa : Tx.yaNoEnEficiencia,
        ].join(' '));
      });

  static String _textoAplicar(Resultado r, String n) => switch (r) {
        Resultado.parcial => Tx.accionParcial(n),
        Resultado.requiereAdmin => Tx.accionAdmin(n),
        Resultado.nunca => Tx.accionNunca(n),
        Resultado.terminado => Tx.yaNoAbierto(n),
        Resultado.noSePudoAnotar => Tx.accionSinAnotar(n),
        Resultado.fallo || Resultado.bien => Tx.accionFallo(n),
      };

  Future<void> deshacer(EnCurso e) => _pedir(e.clave, () async {
        final r = await control.deshacer(e.id);
        if (r == Resultado.bien) return;
        final sigue = enCurso(e.clave)?.id == e.id;
        _mostrar(
            e.clave,
            sigue
                ? Tx.siguePuesto(e.nombre)
                : r == Resultado.terminado
                    ? Tx.yaNoPuesto(e.nombre)
                    : Tx.deshacerFallo(e.nombre));
      });

  Future<void> deshacerTodo() async {
    if (_todo) return;
    _todo = true;
    _quitarAviso();
    _avisar();
    final faltan = await control.deshacerTodo();
    _todo = false;
    final puestos = {for (final e in control.enCurso) e.clave};
    String nombres(Iterable<Objetivo> l) => l.map((o) => o.nombre).join(', ');
    final siguen = faltan.where((o) => puestos.contains(o.clave)), resto = faltan.where((o) => !puestos.contains(o.clave));
    if (faltan.isNotEmpty) {
      _mostrar(null, [
        if (siguen.isNotEmpty) Tx.siguePuesto(nombres(siguen)),
        if (resto.isNotEmpty) Tx.deshacerFallo(nombres(resto)),
      ].join(' '));
    }
    _avisar();
  }

  /// null si ya había un pedido sobre ese programa. Si sigue abierto o no tiene ventanas, queda ofrecido forzarlo.
  Future<CierrePedido?> cerrar(Objetivo o, {int? procesos}) async {
    CierrePedido? r;
    await _pedir(o.clave, () async {
      _cerrando.add(o.clave);
      _avisar();
      final c = r = await control.cerrar(o);
      _cerrando.remove(o.clave);
      final (texto, forzar) = switch (c.estado) {
        EstadoCierre.cerrado => (Tx.seCerro(o.nombre), false),
        EstadoCierre.sigueAbierto => (Tx.sigueAbierto(o.nombre), true),
        EstadoCierre.sinVentanas => (Tx.sinVentanas(o.nombre), true),
        EstadoCierre.error => (_textoCierre(c.error, o.nombre), false),
      };
      final abierto = c.estado != EstadoCierre.cerrado;
      _mostrar(o.clave, c.reanudado && abierto ? '$texto ${Tx.yaNoEnPausa}' : texto,
          problema: abierto, forzar: forzar ? (objetivo: o, procesos: procesos) : null);
    });
    return r;
  }

  Future<void> forzar(Objetivo o) => _pedir(o.clave, () async {
        final r = await control.forzarCierre(o);
        _mostrar(o.clave, r == Resultado.bien ? Tx.seCerro(o.nombre) : _textoCierre(r, o.nombre), problema: r != Resultado.bien && r != Resultado.terminado);
      });

  static String _textoCierre(Resultado? r, String n) => switch (r) {
        Resultado.parcial => Tx.cierreParcial(n),
        Resultado.requiereAdmin => Tx.accionAdmin(n),
        Resultado.nunca => Tx.accionNunca(n),
        Resultado.terminado => Tx.yaNoAbierto(n),
        _ => Tx.cierreFallo(n),
      };

  void ignorar(Incidente i) {
    _quitarAviso();
    control.ignorar(i); // avisa
  }

  /// Un pedido por programa a la vez; el resultado anterior deja de verse.
  Future<void> _pedir(String clave, Future<void> Function() pedido) async {
    if (ocupado(clave)) return;
    _enVuelo.add(clave);
    _quitarAviso();
    _avisar();
    try {
      await pedido();
    } finally {
      _enVuelo.remove(clave);
      _avisar();
    }
  }

  void _mostrar(String? clave, String texto, {bool problema = true, Forzable? forzar}) {
    if (_cerrado) return;
    _aviso = (clave: clave, texto: texto, problema: problema, forzar: forzar);
    _vence?.cancel();
    _vence = Timer(forzar == null ? duraAviso : duraForzar, () {
      _aviso = null;
      _avisar();
    });
  }

  void _quitarAviso() {
    _vence?.cancel();
    _aviso = null;
  }

  void _alCambiar() {
    // Se cerró solo después de ofrecer forzarlo: ya no hay qué forzar.
    final forzar = _aviso?.forzar;
    if (forzar != null && control.tocable(forzar.objetivo.clave) == Tocable.terminado) _quitarAviso();
    _avisar();
  }

  void _avisar() {
    if (!_cerrado) notifyListeners();
  }

  @override
  void dispose() {
    _cerrado = true;
    _vence?.cancel();
    control.removeListener(_alCambiar);
    super.dispose();
  }
}
