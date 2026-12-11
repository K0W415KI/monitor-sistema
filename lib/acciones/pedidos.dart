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

class _Resultado {
  _Resultado(this.aviso, this.tope);
  final AvisoAccion aviso;

  /// Lo saca aunque nadie lo haya visto.
  final Timer tope;

  /// Ya se lo vio: desde ahí, le quedan [resta] segundos con la ventana a la vista.
  bool visto = false;
  late int resta = (aviso.forzar == null ? PedidosAcciones.duraAviso : PedidosAcciones.duraForzar).inSeconds;
  Timer? reloj;
}

/// Todo pedido que la ventana tenga que reflejar (botón sin repetir, resultado a la vista) pasa por acá y no directo por
/// [ControlAcciones]: también los de los avisos y los del modo automático.
class PedidosAcciones extends ChangeNotifier {
  PedidosAcciones(this.control, {this._procesosDe}) {
    control.addListener(_alCambiar);
  }

  final ControlAcciones control;
  final int? Function(String clave)? _procesosDe;

  /// Desde que se lo ve, cuánto dura un resultado, y cuánto se ofrece forzar un cierre: más, porque el programa puede estar preguntando algo.
  static const duraAviso = Duration(seconds: 12), duraForzar = Duration(minutes: 1);

  /// Lo más que espera a que se lo vea.
  static const esperaMaxima = Duration(minutes: 10);

  final _enVuelo = <String>{}, _cerrando = <String>{};
  bool _todo = false, _cerrado = false, _aLaVista = true;

  /// El último resultado de cada programa, del más viejo al más nuevo; con null, el de «Deshacer todo».
  final _resultados = <String?, _Resultado>{};

  /// Hay una confirmación abierta: otro clic no abre otra.
  bool confirmando = false;

  /// El resultado de ese programa.
  AvisoAccion? avisoDe(String clave) => _resultados[clave]?.aviso;

  /// El que corresponde mostrar fuera de la tarjeta de [enTarjeta]: el más nuevo. Una oferta de forzar dura más: cede el
  /// lugar mientras haya otro.
  AvisoAccion? avisoFuera(String? enTarjeta) {
    final otros = [
      for (final r in _resultados.values)
        if (r.aviso.clave == null || r.aviso.clave != enTarjeta) r.aviso
    ];
    return otros.where((a) => a.forzar == null).lastOrNull ?? otros.lastOrNull;
  }

  /// La pantalla lo muestra: su tiempo empieza a correr, si la ventana está a la vista.
  void visto(AvisoAccion a) {
    final r = _resultados[a.clave];
    if (r == null || r.aviso != a || r.visto) return;
    r.visto = true;
    _correr(r);
  }

  /// La ventana está a la vista. Oculta o minimizada, el tiempo de los resultados no corre.
  set aLaVista(bool v) {
    if (_aLaVista == v) return;
    _aLaVista = v;
    _resultados.values.forEach(_correr);
  }

  void _correr(_Resultado r) {
    r.reloj?.cancel();
    r.reloj = r.visto && _aLaVista
        ? Timer.periodic(const Duration(seconds: 1), (_) {
            if (--r.resta <= 0) _vencio(r);
          })
        : null;
  }

  /// Algo para contar que no es de un programa.
  void decir(String texto) {
    _mostrar(null, texto);
    _avisar();
  }

  bool get deshaciendoTodo => _todo;

  /// Hay un pedido sin contestar sobre ese programa.
  bool ocupado(String clave) => _todo || _enVuelo.contains(clave);

  /// Se le pidió que se cierre y se está esperando.
  bool cerrando(String clave) => _cerrando.contains(clave);

  /// Cuántos procesos tiene ahora; null si no se sabe.
  int? procesosDe(String clave) => _procesosDe?.call(clave);

  EnCurso? enCurso(String clave) => control.enCurso.where((e) => e.clave == clave).firstOrNull;

  /// Cómo salió; null si no se hizo porque ya había un pedido sobre ese programa. Si no es `bien`, queda en [avisoDe].
  Future<Resultado?> aplicar(Objetivo o, TipoAccion t) => _pedir(o.clave, () async {
        final antes = enCurso(o.clave)?.tipo;
        final r = await control.elegir(o, t);
        if (r == Resultado.bien) return r;
        // Al cambiar una acción por otra, la anterior ya se deshizo aunque la nueva no salga.
        final perdida = antes != null && antes != t && enCurso(o.clave) == null;
        _mostrar(o.clave, [
          _textoAplicar(r, o.nombre),
          if (perdida && r != Resultado.terminado) antes == TipoAccion.pausa ? Tx.yaNoEnPausa : Tx.yaNoEnEficiencia,
        ].join(' '));
        return r;
      });

  static String _textoAplicar(Resultado r, String n) => switch (r) {
        Resultado.parcial => Tx.accionParcial(n),
        Resultado.requiereAdmin => Tx.accionAdmin(n),
        Resultado.nunca => Tx.accionNunca(n),
        Resultado.terminado => Tx.yaNoAbierto(n),
        Resultado.noSePudoAnotar => Tx.accionSinAnotar(n),
        Resultado.fallo || Resultado.bien => Tx.accionFallo(n),
      };

  /// Como [aplicar].
  Future<Resultado?> deshacer(EnCurso e) => _pedir(e.clave, () async {
        final r = await control.deshacer(e.id);
        if (r == Resultado.bien) return r;
        final sigue = enCurso(e.clave)?.id == e.id;
        _mostrar(
            e.clave,
            sigue
                ? Tx.siguePuesto(e.nombre)
                : r == Resultado.terminado
                    ? Tx.yaNoPuesto(e.nombre)
                    : Tx.deshacerFallo(e.nombre));
        return r;
      });

  /// false si quedó algo sin deshacer: cuál, en [avisoFuera].
  Future<bool> deshacerTodo() async {
    if (_todo) return true; // lo cuenta el que ya estaba
    _todo = true;
    for (final clave in [null, for (final e in control.enCurso) e.clave]) {
      if (_resultados[clave]?.aviso.forzar == null) _quitarAviso(clave);
    }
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
    return faltan.isEmpty;
  }

  /// null si ya había un pedido sobre ese programa. Si sigue abierto o no tiene ventanas, queda ofrecido forzarlo.
  Future<CierrePedido?> cerrar(Objetivo o, {int? procesos}) => _pedir(o.clave, () async {
        _cerrando.add(o.clave);
        _avisar();
        final c = await control.cerrar(o);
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
        return c;
      });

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
    final clave = i.objetivo?.clave;
    if (clave != null && avisoDe(clave)?.forzar == null) _quitarAviso(clave);
    control.ignorar(i); // avisa
  }

  /// Un pedido por programa a la vez; su resultado anterior deja de verse.
  Future<T?> _pedir<T>(String clave, Future<T> Function() pedido) async {
    if (ocupado(clave)) return null;
    _enVuelo.add(clave);
    _quitarAviso(clave);
    _avisar();
    try {
      return await pedido();
    } finally {
      _enVuelo.remove(clave);
      _avisar();
    }
  }

  void _mostrar(String? clave, String texto, {bool problema = true, Forzable? forzar}) {
    if (_cerrado) return;
    _quitarAviso(clave);
    late final _Resultado r;
    r = _Resultado((clave: clave, texto: texto, problema: problema, forzar: forzar), Timer(esperaMaxima, () => _vencio(r)));
    _resultados[clave] = r;
    if (forzar != null) control.mirar(forzar.objetivo.clave); // para dejar de ofrecerlo si se cierra
  }

  void _vencio(_Resultado r) {
    if (!identical(_resultados[r.aviso.clave], r)) return;
    _quitarAviso(r.aviso.clave);
    _avisar();
  }

  void _quitarAviso(String? clave) {
    final r = _resultados.remove(clave);
    if (r == null) return;
    r.tope.cancel();
    r.reloj?.cancel();
    final forzar = r.aviso.forzar;
    if (forzar != null) control.dejarDeMirar(forzar.objetivo.clave);
  }

  void _alCambiar() {
    // Se cerró solo después de ofrecer forzarlo: ya no hay qué forzar.
    for (final MapEntry(key: clave, value: r) in [..._resultados.entries]) {
      final forzar = r.aviso.forzar;
      if (forzar != null && control.tocable(forzar.objetivo.clave) == Tocable.terminado) _quitarAviso(clave);
    }
    _avisar();
  }

  void _avisar() {
    if (!_cerrado) notifyListeners();
  }

  @override
  void dispose() {
    _cerrado = true;
    [..._resultados.keys].forEach(_quitarAviso);
    control.removeListener(_alCambiar);
    super.dispose();
  }
}
