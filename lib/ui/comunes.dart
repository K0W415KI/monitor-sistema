import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../formato.dart';
import '../iconos.dart';
import '../incidentes.dart';
import '../paleta.dart';
import '../textos.dart';

/// Tarjeta con etiqueta opcional en mayúsculas (spec: .card / .lab).
class Tarjeta extends StatelessWidget {
  const Tarjeta({
    super.key,
    this.etiqueta,
    this.accesorio,
    required this.child,
    this.borde,
    this.padding = const EdgeInsets.fromLTRB(12, 10, 12, 10),
    this.espacioEtiqueta = 6,
  });

  final String? etiqueta;
  final Widget? accesorio;
  final Widget child;
  final Color? borde;
  final EdgeInsets padding;

  /// Espacio bajo la etiqueta.
  final double espacioEtiqueta;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.s1,
        border: Border.all(color: borde ?? p.ln),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (etiqueta != null || accesorio != null)
            Padding(
              padding: EdgeInsets.only(bottom: espacioEtiqueta),
              child: Row(
                children: [
                  if (etiqueta != null)
                    Expanded(
                      child: Text(
                        etiqueta!.toUpperCase(),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 10, letterSpacing: 1, fontWeight: FontWeight.w600, color: p.t2),
                      ),
                    )
                  else
                    const Spacer(),
                  ?accesorio,
                ],
              ),
            ),
          child,
        ],
      ),
    );
  }
}

/// Etiqueta redondeada (.chip / .tag): neutra o tintada por nivel.
class Pildora extends StatelessWidget {
  const Pildora(this.texto, {super.key, this.nivel});

  final String texto;
  final Nivel? nivel;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final color = nivel == null ? p.t2 : colorDeNivel(p, nivel);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      decoration: BoxDecoration(
        color: nivel == null ? p.s2 : p.tinte(color),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(texto,
          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color)),
    );
  }
}

/// Texto del nivel (Información / Advertencia / Crítico).
String textoNivel(Nivel n) => switch (n) {
      Nivel.info => Tx.info,
      Nivel.advertencia => Tx.advertencia,
      Nivel.critico => Tx.critico,
    };

/// Selector segmentado (.seg): una opción activa entre varias.
class Segmentado<T> extends StatelessWidget {
  const Segmentado({super.key, required this.opciones, required this.valor, required this.onCambio});

  final List<(T, String)> opciones;
  final T valor;
  final ValueChanged<T> onCambio;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(border: Border.all(color: p.ln), borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < opciones.length; i++) ...[
            if (i > 0) const SizedBox(width: 2),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onCambio(opciones[i].$1),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: opciones[i].$1 == valor ? p.s2 : null,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(opciones[i].$2,
                      style: TextStyle(fontSize: 11, color: opciones[i].$1 == valor ? p.tx : p.t2)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Contenido que se recorta (nunca scrollea) si no entra en el alto disponible; alineado arriba.
class Recortado extends StatelessWidget {
  const Recortado({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: OverflowBox(alignment: Alignment.topCenter, minHeight: 0, maxHeight: double.infinity, child: child),
      );
}

enum TipoBoton { principal, secundario, peligro }

class Boton extends StatefulWidget {
  const Boton(this.texto, {super.key, this.icono, this.tipo = TipoBoton.secundario, this.onTap, this.ayuda, this.foco = false, this.recorta = false, this.identidad, this.nodo});

  final String texto;
  final IconData? icono;
  final TipoBoton tipo;
  final VoidCallback? onTap;

  /// Qué hace, al pasar el mouse por encima.
  final String? ayuda;

  /// Toma el foco del teclado al aparecer.
  final bool foco;

  /// El texto lleva un nombre que puede no entrar: se corta con «…» (o es tan largo que podría no entrar con el texto agrandado). Los demás botones se leen siempre enteros.
  final bool recorta;

  /// Sobre qué actúa, si el texto no alcanza para distinguirlo: si cambia con el botón apretado, soltarlo no hace nada.
  final Object? identidad;

  /// Para darle el foco desde afuera.
  final FocusNode? nodo;

  @override
  State<Boton> createState() => _BotonEstado();
}

class _BotonEstado extends State<Boton> {
  bool _encima = false, _enfocado = false;
  FocusNode? _propio;
  FocusNode get _nodo => widget.nodo ?? (_propio ??= FocusNode());

  /// Qué decía el botón al apretarlo; null si se activó de otra forma.
  (String, Object?)? _apretado;

  static final _activan = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  };

  @override
  void dispose() {
    _propio?.dispose();
    super.dispose();
  }

  void _tocado() {
    final antes = _apretado;
    _apretado = null;
    if (antes == null || antes == (widget.texto, widget.identidad)) widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final activo = widget.onTap != null;
    final principal = widget.tipo == TipoBoton.principal;
    final colorTexto = switch (widget.tipo) {
      TipoBoton.principal => p.acTx,
      TipoBoton.secundario => p.tx,
      TipoBoton.peligro => p.crit,
    };
    final fondo = principal
        ? (_encima && activo ? Color.lerp(p.ac, p.tx, 0.08)! : p.ac)
        : (_encima && activo ? p.s2 : Colors.transparent);
    final borde = switch (widget.tipo) {
      TipoBoton.principal => null,
      TipoBoton.secundario => Border.all(color: p.ln),
      TipoBoton.peligro => Border.all(color: Color.lerp(p.ln, p.crit, 0.5)!),
    };
    final ayuda = widget.ayuda;
    final texto = Text(widget.texto,
        maxLines: widget.recorta ? 1 : null,
        overflow: widget.recorta ? TextOverflow.ellipsis : null,
        style: TextStyle(fontSize: 11, fontWeight: principal ? FontWeight.w600 : FontWeight.w500, color: colorTexto));
    final boton = FocusableActionDetector(
      focusNode: _nodo,
      // Si se deshabilita con el foco puesto (un pedido en vuelo, una confirmación abierta) lo conserva.
      enabled: activo || _nodo.enclosingScope?.focusedChild == _nodo,
      onFocusChange: (_) => setState(() {}),
      autofocus: widget.foco,
      mouseCursor: activo ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onShowHoverHighlight: (v) => setState(() => _encima = v),
      onShowFocusHighlight: (v) => setState(() => _enfocado = v),
      actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call())},
      child: Listener(
        onPointerDown: (_) => _apretado = (widget.texto, widget.identidad),
        // Después del toque, que se resuelve en este mismo evento: un clic derecho o sobre un botón deshabilitado no llega a
        // serlo, y lo apretado no puede quedar para la próxima activación.
        onPointerUp: (_) => scheduleMicrotask(() => _apretado = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: activo ? _tocado : null,
          onTapCancel: () => _apretado = null,
          child: Opacity(
            opacity: activo ? 1 : 0.5,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: principal ? 12 : 10, vertical: 5),
              decoration: BoxDecoration(
                color: fondo,
                border: borde,
                borderRadius: BorderRadius.circular(7),
              ),
              foregroundDecoration: _enfocado && _nodo.hasFocus
                  ? BoxDecoration(border: Border.all(color: principal ? p.acTx : p.tx, width: 1.5), borderRadius: BorderRadius.circular(7))
                  : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icono != null) ...[
                    Icono(widget.icono!, tam: 15, color: colorTexto),
                    const SizedBox(width: 6),
                  ],
                  widget.recorta ? Flexible(child: texto) : texto,
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // Con la tecla sostenida actúa una sola vez: si no, pondría y sacaría lo mismo sin parar.
    final sinRepetir = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: (_, e) => e is KeyRepeatEvent && _activan.contains(e.logicalKey) ? KeyEventResult.handled : KeyEventResult.ignored,
      child: boton,
    );
    return Semantics(container: true, button: true, enabled: activo, child: ayuda == null ? sinRepetir : Tooltip(message: ayuda, child: sinRepetir));
  }
}

/// Fila etiqueta / valor (.kv).
class FilaDato extends StatelessWidget {
  const FilaDato(this.etiqueta, this.valor, {super.key, this.color});

  final String etiqueta;
  final String valor;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
              child: Text(etiqueta,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: p.t2))),
          const SizedBox(width: 8),
          Text(valor,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: color ?? p.tx,
                  fontFeatures: tabulares)),
        ],
      ),
    );
  }
}

/// Número grande con unidad a la mitad de tamaño.
class Valor extends StatelessWidget {
  const Valor(this.numero, this.unidad, {super.key, this.tam = 22, this.color});

  final String numero;
  final String unidad;
  final double tam;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Text.rich(
      TextSpan(children: [
        TextSpan(
            text: numero,
            style: TextStyle(
                fontSize: tam,
                fontWeight: FontWeight.w600,
                color: color ?? p.tx,
                fontFeatures: tabulares)),
        if (unidad.isNotEmpty)
          TextSpan(
              text: ' $unidad',
              style: TextStyle(fontSize: tam * 0.5, color: p.t2, fontWeight: FontWeight.w400)),
      ]),
      maxLines: 1,
      overflow: TextOverflow.clip,
    );
  }
}

/// Tabla que nunca desborda: muestra las filas que entran y una última fila
/// «y N más» que avanza de página (la última vuelve al inicio).
class TablaPaginada extends StatefulWidget {
  const TablaPaginada({
    super.key,
    required this.columnas,
    required this.filas,
    this.derecha = const {},
    this.alTocarCabecera,
    this.orden,
  });

  final List<String> columnas;
  final List<List<Widget>> filas;
  final Set<int> derecha;

  /// Si se da, los encabezados se pueden tocar (para ordenar).
  final ValueChanged<int>? alTocarCabecera;

  /// Columna ordenada y sentido (true = descendente), para la flecha del encabezado.
  final (int, bool)? orden;

  @override
  State<TablaPaginada> createState() => _TablaPaginadaEstado();
}

class _TablaPaginadaEstado extends State<TablaPaginada> {
  static const double _altoFila = 28;
  static const double _altoCabecera = 22;
  int _pagina = 0;

  Widget _fila(BuildContext c, List<Widget> celdas, {required bool cabecera}) {
    final p = c.p;
    return Container(
      height: cabecera ? _altoCabecera : _altoFila,
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.ln))),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: [
          for (var i = 0; i < celdas.length; i++)
            Expanded(
              flex: i == 0 ? 2 : 1,
              child: Align(
                alignment: widget.derecha.contains(i) ? Alignment.centerRight : Alignment.centerLeft,
                // Una columna alineada a la derecha no debe pegarse a la que sigue.
                child: Padding(
                  padding: EdgeInsets.only(right: widget.derecha.contains(i) && i < celdas.length - 1 ? 12 : 0),
                  child: celdas[i],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _titulo(Paleta p, int i) {
    final o = widget.orden;
    final flecha = o != null && o.$1 == i ? (o.$2 ? ' ↓' : ' ↑') : '';
    final titulo = '${widget.columnas[i].toUpperCase()}$flecha';
    final t = Text(titulo,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(
            fontSize: 10,
            letterSpacing: 0.8,
            fontWeight: FontWeight.w600,
            color: o != null && o.$1 == i ? p.tx : p.t3));
    final tocar = widget.alTocarCabecera;
    if (tocar == null) return t;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => tocar(i), child: t),
    );
  }

  @override
  void didUpdateWidget(TablaPaginada anterior) {
    super.didUpdateWidget(anterior);
    // Si la lista se achicó y la página actual ya no existe, vuelve al inicio.
    if (_pagina > 0 && _pagina >= widget.filas.length) _pagina = 0;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final n = widget.filas.length;
    return LayoutBuilder(builder: (context, caja) {
      final caben = caja.maxHeight.isFinite
          ? ((caja.maxHeight - _altoCabecera) / _altoFila).floor().clamp(0, n)
          : n;
      final todas = n <= caben; // incluye n == 0: sólo la cabecera
      // Con una sola fila de lugar y más datos, queda sólo «y N más».
      final soloMas = !todas && caben == 1;
      final sinLugar = !todas && caben < 1;
      final porPagina = todas ? n : (soloMas || sinLugar ? 0 : caben - 1);
      final paginas = porPagina == 0 ? 1 : (n / porPagina).ceil();
      final pagina = _pagina >= paginas ? 0 : _pagina;
      final desde = pagina * porPagina;
      final hasta = todas ? n : (desde + porPagina).clamp(0, n);
      final restantes = n - hasta;
      final cabecera = [
        for (var i = 0; i < widget.columnas.length; i++) _titulo(p, i),
      ];
      final estilo = TextStyle(fontSize: 12, color: p.t2, fontFeatures: tabulares);
      return DefaultTextStyle.merge(
        style: estilo,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        softWrap: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _fila(context, cabecera, cabecera: true),
            for (var i = desde; i < hasta; i++) _fila(context, widget.filas[i], cabecera: false),
            if (!todas && !sinLugar)
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _pagina = restantes > 0 && !soloMas ? pagina + 1 : 0),
                  child: SizedBox(
                    height: _altoFila,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        // En la última página «restantes» es 0: se muestran las filas
                        // de las otras páginas, que es lo que queda por ver al volver.
                        child: Text(Tx.yMas(restantes > 0 ? restantes : n - (hasta - desde)),
                            style: TextStyle(fontSize: 11, color: p.t3)),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    });
  }
}
