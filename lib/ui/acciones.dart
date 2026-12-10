// Las acciones de un incidente y lo que está en curso (diseño de acciones §3 y §5). Acá nada actúa: todo pasa por
// [PedidosAcciones].
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../acciones/control.dart';
import '../acciones/modelo.dart';
import '../acciones/pedidos.dart';
import '../formato.dart';
import '../iconos.dart';
import '../incidentes.dart';
import '../paleta.dart';
import '../textos.dart';
import 'comunes.dart';
import 'dialogos.dart';
import 'marco.dart';

// El número de procesos es el del momento en que se abre cada confirmación; [guardado], por si la última lectura no lo trae.

/// Pide confirmación y pausa [o], el programa que se veía al tocar el botón.
Future<void> pedirPausa(BuildContext context, PedidosAcciones ped, Objetivo o, int? guardado) async {
  if (ped.ocupado(o.clave)) return;
  if (await _confirmar(context, ped, ConfirmarPausa(nombre: o.nombre, procesos: ped.procesosDe(o.clave) ?? guardado))) await ped.aplicar(o, TipoAccion.pausa);
}

/// Pide confirmación y el cierre de [o]; si no tiene ventanas, pasa a confirmar el forzado.
Future<void> pedirCierre(BuildContext context, PedidosAcciones ped, Objetivo o, int? guardado) async {
  if (ped.ocupado(o.clave)) return;
  final procesos = ped.procesosDe(o.clave) ?? guardado;
  if (!await _confirmar(context, ped, ConfirmarCierre(nombre: o.nombre, procesos: procesos, forzar: false))) return;
  final r = await ped.cerrar(o, procesos: procesos);
  // Si la pantalla ya no está, queda ofrecido en la línea.
  if (r?.estado == EstadoCierre.sinVentanas && context.mounted) await pedirForzado(context, ped, (objetivo: o, procesos: procesos));
}

Future<void> pedirForzado(BuildContext context, PedidosAcciones ped, Forzable f) async {
  if (ped.ocupado(f.objetivo.clave)) return;
  final o = f.objetivo;
  if (await _confirmar(context, ped, ConfirmarCierre(nombre: o.nombre, procesos: ped.procesosDe(o.clave) ?? f.procesos, forzar: true))) await ped.forzar(o);
}

/// Una confirmación a la vez; salir de ella de cualquier otra forma es no.
Future<bool> _confirmar(BuildContext context, PedidosAcciones ped, Widget dialogo) async {
  if (ped.confirmando) return false;
  ped.confirmando = true;
  try {
    return await mostrarDialogo<bool>(context, dialogo) ?? false;
  } finally {
    ped.confirmando = false;
  }
}

IconData _icono(TipoAccion t) => t == TipoAccion.pausa ? Ic.pausar : Ic.eficiencia;

String _conOrigen(String texto, EnCurso e) => e.origen == Origen.automatica ? '$texto$sepPunto${Tx.automatico}' : texto;

/// Qué se puede hacer con el programa de un incidente, de menor a mayor riesgo. Ocupa el alto que le den. Quien la usa le
/// pone una clave por incidente y programa ([claveDe]): si cambian con un botón apretado, soltarlo no hace nada.
class TarjetaAcciones extends StatefulWidget {
  const TarjetaAcciones({super.key, required this.inc, required this.pedidos, this.mirando = true, this.foco});
  final Incidente inc;
  final PedidosAcciones pedidos;

  /// La ventana está a la vista.
  final bool mirando;

  /// Para darle el foco al botón principal.
  final FocusNode? foco;

  static Key claveDe(Incidente i) => ValueKey((i.id, i.desde, i.objetivo?.clave));

  @override
  State<TarjetaAcciones> createState() => _TarjetaAccionesEstado();
}

class _TarjetaAccionesEstado extends State<TarjetaAcciones> {
  // Con la vista en pausa el incidente puede haber terminado: se sigue averiguando por el programa que se ve.
  late final String? _mirado = widget.inc.objetivo?.clave;

  @override
  void initState() {
    super.initState();
    if (_mirado case final c?) widget.pedidos.control.mirar(c);
  }

  @override
  void dispose() {
    if (_mirado case final c?) widget.pedidos.control.dejarDeMirar(c);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.pedidos,
        builder: (context, _) {
          final p = context.p;
          final inc = widget.inc, pedidos = widget.pedidos;
          final o = inc.objetivo;
          final tocable = o == null ? null : pedidos.control.tocable(o.clave);
          final curso = o == null ? null : pedidos.enCurso(o.clave);
          final nombrarlo = o != null && (o.nombre != inc.causa?.app || tocable == Tocable.nunca);
          final (texto, notas) = _textos(context, o, tocable, curso);
          return Tarjeta(
            etiqueta: Tx.acciones,
            accesorio: nombrarlo
                ? Flexible(
                    child: Text(o.nombre,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.tx)))
                : null,
            child: Expanded(
              child: Encoge(prescindibles: notas.length, children: [
                ..._botones(context, inc, pedidos, o, tocable, curso),
                ?texto,
                ...notas,
              ]),
            ),
          );
        },
      );

  bool get _deMemoria => widget.inc.tipo == TipoIncidente.memoria || widget.inc.tipo == TipoIncidente.fuga;

  List<Widget> _botones(BuildContext context, Incidente inc, PedidosAcciones pedidos, Objetivo? o, Tocable? tocable, EnCurso? curso) {
    final hasta = pedidos.control.ignoradoHasta(inc);
    final ignorar = hasta == null
        ? Boton(Tx.ignorar1h, icono: Ic.ignorar, ayuda: Tx.ignorarQueHace, onTap: () => pedidos.ignorar(inc))
        : Boton(Tx.ignoradoHasta(horaCorta(hasta)), icono: Ic.ignorar, ayuda: Tx.ignorarQueHace, recorta: true);
    if (o == null || tocable == Tocable.nunca) return [Align(alignment: Alignment.centerLeft, child: ignorar)];

    final libre = !pedidos.ocupado(o.clave);
    final puede = libre && tocable == Tocable.si;
    final enEficiencia = curso?.tipo == TipoAccion.eficiencia, enPausa = curso?.tipo == TipoAccion.pausa;
    final procesos = inc.causa?.app == o.nombre ? inc.causa!.procesos : null;
    final forzar = pedidos.avisoDe(o.clave)?.forzar;
    // Deshacer no depende de si hoy se lo podría tocar.
    final quitar = libre && curso != null ? () => pedidos.deshacer(curso) : null;
    // Los botones que se reemplazan ocupan el mismo lugar del árbol, todos con ayuda: así el foco sigue en el nuevo.
    return [
      if (!_deMemoria) ...[
        Wrap(spacing: 8, runSpacing: 8, children: [
          enEficiencia
              ? Boton(Tx.quitarEficiencia,
                  icono: Ic.eficiencia, tipo: TipoBoton.principal, ayuda: Tx.quitarQueHace, identidad: curso!.id, nodo: widget.foco, recorta: true, onTap: quitar)
              : Boton(Tx.modoEficiencia,
                  icono: Ic.eficiencia,
                  tipo: enPausa ? TipoBoton.secundario : TipoBoton.principal,
                  ayuda: Tx.eficienciaQueHace,
                  nodo: widget.foco,
                  onTap: puede ? () => pedidos.aplicar(o, TipoAccion.eficiencia) : null),
          if (enPausa)
            Boton(Tx.reanudar, icono: Ic.reanudar, tipo: TipoBoton.principal, ayuda: Tx.quitarQueHace, identidad: curso!.id, onTap: quitar)
          else if (pedidos.control.puedePausar)
            Boton(Tx.pausar, icono: Ic.pausar, ayuda: Tx.pausarQueHace, onTap: puede ? () => pedirPausa(context, pedidos, o, procesos) : null),
        ]),
        const SizedBox(height: 8),
      ],
      // Cerrar no se deshace: va aparte, a la derecha.
      Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, runSpacing: 8, children: [
        ignorar,
        forzar != null
            ? Boton(Tx.forzarCierre,
                icono: Ic.cerrar, tipo: TipoBoton.peligro, ayuda: Tx.forzarQueHace, onTap: libre ? () => pedirForzado(context, pedidos, forzar) : null)
            : Boton(pedidos.cerrando(o.clave) ? Tx.cerrandoPrograma : Tx.cerrarPrograma(o.nombre),
                icono: Ic.cerrar,
                tipo: TipoBoton.peligro,
                ayuda: Tx.cerrarQueHace,
                recorta: true,
                onTap: puede ? () => pedirCierre(context, pedidos, o, procesos) : null),
      ]),
    ];
  }

  /// Lo que hay que saber sí o sí, y lo que puede faltar si no hay lugar (lo primero, lo más útil).
  (Widget?, List<Widget>) _textos(BuildContext context, Objetivo? o, Tocable? tocable, EnCurso? curso) {
    final p = context.p, pedidos = widget.pedidos;
    final aviso = o == null ? null : pedidos.avisoDe(o.clave);
    Widget nota(String s, {double arriba = 8, bool fuerte = false}) => Padding(
        padding: EdgeInsets.only(top: arriba),
        child: Text(s, style: TextStyle(fontSize: 11, fontWeight: fuerte ? FontWeight.w600 : null, color: fuerte ? p.tx : p.t2)));
    final texto = aviso != null
        ? Padding(padding: const EdgeInsets.only(top: 8), child: TextoAviso(aviso, pedidos: pedidos, mirando: widget.mirando))
        : switch (tocable) {
            _ when o == null => nota(Tx.sinProgramaClaro),
            Tocable.nunca => nota(Tx.parteDeWindows),
            Tocable.requiereAdmin => Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  Icono(Ic.administrador, tam: 15, color: p.tx),
                  const SizedBox(width: 6),
                  Flexible(child: Text(Tx.requiereAdministrador, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.tx))),
                ])),
            Tocable.terminado => nota(Tx.yaNoAbierto(o.nombre)),
            _ => _deMemoria ? nota(Tx.liberarMemoria) : null,
          };
    return (
      texto,
      [
        if (curso != null)
          nota(_conOrigen(curso.tipo == TipoAccion.pausa ? Tx.enPausaDesde(horaCorta(curso.desde)) : Tx.enEficienciaDesde(horaCorta(curso.desde)), curso),
              fuerte: true),
        if (aviso == null && tocable == Tocable.requiereAdmin) nota(Tx.requiereAdministradorDesc, arriba: 2),
        if (o != null && texto == null && curso == null) ...[
          nota(pedidos.control.puedePausar ? Tx.queSeDeshace : Tx.queSeDeshaceSinPausa),
          // Con poco lugar, lo mismo se lee al pasar el mouse por el botón.
          if (ModoMarco.de(context) != ModoMarco.compacto) nota(Tx.eficienciaNota, arriba: 6),
        ],
      ]
    );
  }
}

/// El resultado de un pedido: con un ícono si algo no salió, para que no dependa del color. Su tiempo corre desde que se
/// lo ve.
class TextoAviso extends StatefulWidget {
  const TextoAviso(this.aviso, {super.key, required this.pedidos, required this.mirando, this.lineas});
  final AvisoAccion aviso;
  final PedidosAcciones pedidos;
  final bool mirando;
  final int? lineas;

  @override
  State<TextoAviso> createState() => _TextoAvisoEstado();
}

class _TextoAvisoEstado extends State<TextoAviso> {
  @override
  void initState() {
    super.initState();
    _ver();
  }

  @override
  void didUpdateWidget(TextoAviso anterior) {
    super.didUpdateWidget(anterior);
    _ver();
  }

  void _ver() {
    if (widget.mirando) widget.pedidos.visto(widget.aviso);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p, aviso = widget.aviso, lineas = widget.lineas;
    return Semantics(
      liveRegion: true,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (aviso.problema) ...[Icono(Ic.problema, tam: 15, color: p.warn), const SizedBox(width: 6)],
        Expanded(
            child: Text(aviso.texto,
                maxLines: lineas, overflow: lineas == null ? null : TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.tx))),
      ]),
    );
  }
}

/// Lo que está puesto ahora, aunque su incidente haya terminado, con su «Deshacer». Sin nada que decir no ocupa lugar.
class LineaEnCurso extends StatefulWidget {
  const LineaEnCurso({super.key, required this.pedidos, this.enTarjeta, this.mirando = true, this.focoTarjeta, this.abajo = 10});
  final PedidosAcciones pedidos;

  /// La ventana está a la vista.
  final bool mirando;

  /// El botón principal de la tarjeta de [enTarjeta]: recibe el foco cuando «Deshacer» se va con él puesto.
  final FocusNode? focoTarjeta;

  /// Programa de la tarjeta a la vista: sus resultados se dicen ahí.
  final String? enTarjeta;

  /// Separación con lo que sigue.
  final double abajo;

  @override
  State<LineaEnCurso> createState() => _LineaEnCursoEstado();
}

class _LineaEnCursoEstado extends State<LineaEnCurso> {
  final _foco = FocusNode();

  @override
  void dispose() {
    _foco.dispose();
    super.dispose();
  }

  /// Sólo pasa el foco a un botón del mismo programa: en el de otro, un segundo Enter haría algo que nadie pidió.
  Future<void> _deshacer(Iterable<String> claves, Future<void> Function() pedido) async {
    final tenia = _foco.hasFocus;
    await pedido();
    if (!tenia || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final destino = widget.focoTarjeta;
      if (mounted && widget.pedidos.control.enCurso.isEmpty && claves.contains(widget.enTarjeta) && destino?.context != null) destino!.requestFocus();
    });
  }

  static String _texto(EnCurso e) {
    final h = horaCorta(e.desde);
    return _conOrigen(e.tipo == TipoAccion.pausa ? Tx.programaEnPausa(e.nombre, h) : Tx.programaEnEficiencia(e.nombre, h), e);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.pedidos,
        builder: (context, _) {
          final p = context.p, pedidos = widget.pedidos;
          final curso = pedidos.control.enCurso;
          final aviso = pedidos.avisoFuera(widget.enTarjeta);
          final forzar = aviso?.forzar;
          if (curso.isEmpty && aviso == null) return const SizedBox.shrink();
          final uno = curso.length == 1 ? curso.single : null;
          return Container(
            margin: EdgeInsets.only(bottom: widget.abajo),
            padding: const EdgeInsets.fromLTRB(10, 3, 4, 3),
            decoration: BoxDecoration(color: p.s1, border: Border.all(color: p.ln), borderRadius: BorderRadius.circular(8)),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (curso.isNotEmpty)
                Row(children: [
                  Icono(uno == null ? Ic.deshacer : _icono(uno.tipo), tam: 15, color: p.t2),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Tooltip(
                        message: curso.map(_texto).join('\n'),
                        child: Text(uno == null ? Tx.programasConCambios(curso.length) : _texto(uno),
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.tx, fontFeatures: tabulares)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  uno == null
                      ? Boton(Tx.deshacerTodo,
                          nodo: _foco,
                          onTap: pedidos.deshaciendoTodo ? null : () => _deshacer([for (final e in curso) e.clave], pedidos.deshacerTodo))
                      : Boton(Tx.deshacer,
                          nodo: _foco,
                          identidad: uno.id,
                          onTap: pedidos.ocupado(uno.clave) ? null : () => _deshacer([uno.clave], () => pedidos.deshacer(uno))),
                ]),
              if (aviso != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(child: Tooltip(message: aviso.texto, child: TextoAviso(aviso, pedidos: pedidos, mirando: widget.mirando, lineas: 2))),
                    if (forzar != null) ...[
                      const SizedBox(width: 8),
                      Boton(Tx.forzarCierre, icono: Ic.cerrar, tipo: TipoBoton.peligro, identidad: forzar.objetivo.clave, onTap: () => pedirForzado(context, pedidos, forzar)),
                    ],
                  ]),
                ),
            ]),
          );
        },
      );
}

/// Una columna que no se corta: si no entra en el alto que hay se achica un poco, con más ancho para compensar, y si ni
/// así, deja de mostrar lo prescindible, de abajo hacia arriba.
class Encoge extends MultiChildRenderObjectWidget {
  const Encoge({super.key, required super.children, this.prescindibles = 0});

  /// Cuántos de los últimos hijos pueden faltar.
  final int prescindibles;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderEncoge(prescindibles);

  @override
  void updateRenderObject(BuildContext context, RenderEncoge renderObject) => renderObject.prescindibles = prescindibles;
}

class _DatosEncoge extends ContainerBoxParentData<RenderBox> {}

class RenderEncoge extends RenderBox with ContainerRenderObjectMixin<RenderBox, _DatosEncoge>, RenderBoxContainerDefaultsMixin<RenderBox, _DatosEncoge> {
  RenderEncoge(this._prescindibles);

  /// Con menos de esto cuesta leer.
  static const minimo = 0.8;
  static const _paso = 0.05;

  int _prescindibles;
  set prescindibles(int v) {
    if (_prescindibles == v) return;
    _prescindibles = v;
    markNeedsLayout();
  }

  double _escala = 1;
  int _visibles = 0;

  @visibleForTesting
  double get escala => _escala;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _DatosEncoge) child.parentData = _DatosEncoge();
  }

  double _suma(double Function(RenderBox) f) => getChildrenAsList().fold(0, (a, h) => a + f(h));

  @override
  double computeMinIntrinsicHeight(double width) => _suma((h) => h.getMinIntrinsicHeight(width));

  @override
  double computeMaxIntrinsicHeight(double width) => _suma((h) => h.getMaxIntrinsicHeight(width));

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(Size(constraints.maxWidth, _suma((h) => h.getDryLayout(BoxConstraints.tightFor(width: constraints.maxWidth)).height)));

  @override
  void performLayout() {
    final ancho = constraints.maxWidth, alto = constraints.maxHeight, hijos = getChildrenAsList();
    var total = 0.0;
    bool entra(double escala, int n) {
      _escala = escala;
      _visibles = n;
      total = 0;
      for (final (i, h) in hijos.indexed) {
        h.layout(BoxConstraints.tightFor(width: ancho / escala), parentUsesSize: true);
        (h.parentData! as _DatosEncoge).offset = Offset(0, total);
        if (i < n) total += h.size.height;
      }
      // El alto que pide un texto y el que ocupa pueden diferir en menos de un píxel.
      return total * escala <= alto + 0.5;
    }

    bool acomodar() {
      for (var n = hijos.length; n >= hijos.length - _prescindibles; n--) {
        for (var e = 1.0; e >= minimo - 1e-9; e -= _paso) {
          if (entra(e, n)) return true;
        }
      }
      return false;
    }

    if (!acomodar()) {
      // Último recurso: ni un botón ni un resultado pueden faltar.
      for (var e = minimo - _paso; !entra(e, hijos.length - _prescindibles) && e > 0.3; e -= _paso) {}
    }
    size = constraints.constrain(Size(ancho, total * _escala));
  }

  Iterable<RenderBox> get _aLaVista => getChildrenAsList().take(_visibles);

  Matrix4 get _matriz => Matrix4.diagonal3Values(_escala, _escala, 1);

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final o = (child.parentData! as _DatosEncoge).offset;
    transform
      ..multiply(_matriz)
      ..multiply(Matrix4.translationValues(o.dx, o.dy, 0));
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) => _aLaVista.forEach(visitor);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) => result.addWithPaintTransform(
      transform: _matriz,
      position: position,
      hitTest: (r, pos) => _aLaVista.any((h) => r.addWithPaintOffset(
          offset: (h.parentData! as _DatosEncoge).offset, position: pos, hitTest: (r, pos) => h.hitTest(r, position: pos))));

  void _pintar(PaintingContext context, Offset offset) {
    for (final h in _aLaVista) {
      context.paintChild(h, offset + (h.parentData! as _DatosEncoge).offset);
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_escala == 1) {
      layer = null;
      _pintar(context, offset);
    } else {
      layer = context.pushTransform(needsCompositing, offset, _matriz, _pintar, oldLayer: layer as TransformLayer?);
    }
  }
}
