// Las acciones de un incidente y lo que está en curso (diseño de acciones §3 y §5). Acá nada actúa: todo pasa por
// [PedidosAcciones].
import 'dart:math' as math;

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

/// Pide confirmación y pausa [o], el programa que se veía al tocar el botón.
Future<void> pedirPausa(BuildContext context, PedidosAcciones ped, Objetivo o, int? procesos) async {
  if (ped.ocupado(o.clave)) return;
  if (await _confirmar(context, ped, ConfirmarPausa(nombre: o.nombre, procesos: procesos))) await ped.aplicar(o, TipoAccion.pausa);
}

/// Pide confirmación y el cierre de [o]; si no tiene ventanas, pasa a confirmar el forzado.
Future<void> pedirCierre(BuildContext context, PedidosAcciones ped, Objetivo o, int? procesos) async {
  if (ped.ocupado(o.clave)) return;
  if (!await _confirmar(context, ped, ConfirmarCierre(nombre: o.nombre, procesos: procesos, forzar: false))) return;
  final r = await ped.cerrar(o, procesos: procesos);
  // Si la pantalla ya no está, queda ofrecido en la línea.
  if (r?.estado == EstadoCierre.sinVentanas && context.mounted) await pedirForzado(context, ped, (objetivo: o, procesos: procesos));
}

Future<void> pedirForzado(BuildContext context, PedidosAcciones ped, Forzable f) async {
  if (ped.ocupado(f.objetivo.clave)) return;
  if (await _confirmar(context, ped, ConfirmarCierre(nombre: f.objetivo.nombre, procesos: f.procesos, forzar: true))) await ped.forzar(f.objetivo);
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

/// Qué se puede hacer con el programa de un incidente, de menor a mayor riesgo. Ocupa el alto que le den.
class TarjetaAcciones extends StatelessWidget {
  const TarjetaAcciones({super.key, required this.inc, required this.pedidos, this.vivo = true});
  final Incidente inc;
  final PedidosAcciones pedidos;

  /// El incidente sigue abierto. Con la vista en pausa puede haber terminado: ya no se averigua si el programa se puede
  /// tocar, así que se deja pedir y el resultado lo dice.
  final bool vivo;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: pedidos,
        builder: (context, _) {
          final p = context.p;
          final o = inc.objetivo;
          final tocable = o == null ? null : pedidos.control.tocable(o.clave);
          final curso = o == null ? null : pedidos.enCurso(o.clave);
          final nombrarlo = o != null && (o.nombre != inc.causa?.app || tocable == Tocable.nunca);
          return Tarjeta(
            etiqueta: Tx.acciones,
            accesorio: nombrarlo
                ? Flexible(
                    child: Text(o.nombre,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.tx)))
                : null,
            child: Expanded(
              child: Encoge(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ..._botones(context, o, tocable, curso),
                  const SizedBox(height: 8),
                  ..._textos(context, o, tocable, curso),
                ]),
              ),
            ),
          );
        },
      );

  bool get _deMemoria => inc.tipo == TipoIncidente.memoria || inc.tipo == TipoIncidente.fuga;

  List<Widget> _botones(BuildContext context, Objetivo? o, Tocable? tocable, EnCurso? curso) {
    final hasta = pedidos.control.ignoradoHasta(inc);
    final ignorar = hasta == null
        ? Boton(Tx.ignorar1h, icono: Ic.ignorar, ayuda: Tx.ignorarQueHace, onTap: () => pedidos.ignorar(inc))
        : Boton(Tx.ignoradoHasta(horaCorta(hasta)), icono: Ic.ignorar, ayuda: Tx.ignorarQueHace);
    if (o == null || tocable == Tocable.nunca) return [Align(alignment: Alignment.centerLeft, child: ignorar)];

    final libre = !pedidos.ocupado(o.clave);
    final puede = libre && (tocable == Tocable.si || (tocable == null && !vivo));
    final enEficiencia = curso?.tipo == TipoAccion.eficiencia, enPausa = curso?.tipo == TipoAccion.pausa;
    int? procesos() => pedidos.procesosDe(o.clave) ?? (inc.causa?.app == o.nombre ? inc.causa!.procesos : null);
    final forzar = pedidos.aviso?.forzar;
    final ofreceForzar = forzar != null && forzar.objetivo.clave == o.clave;
    // Deshacer no depende de si hoy se lo podría tocar.
    final quitar = libre && curso != null ? () => pedidos.deshacer(curso) : null;
    return [
      if (!_deMemoria) ...[
        Wrap(spacing: 8, runSpacing: 8, children: [
          enEficiencia
              ? Boton(Tx.quitarEficiencia, icono: Ic.eficiencia, tipo: TipoBoton.principal, onTap: quitar)
              : Boton(Tx.modoEficiencia,
                  icono: Ic.eficiencia,
                  tipo: enPausa ? TipoBoton.secundario : TipoBoton.principal,
                  ayuda: Tx.eficienciaQueHace,
                  onTap: puede ? () => pedidos.aplicar(o, TipoAccion.eficiencia) : null),
          if (enPausa)
            Boton(Tx.reanudar, icono: Ic.reanudar, tipo: TipoBoton.principal, onTap: quitar)
          else if (pedidos.control.puedePausar)
            Boton(Tx.pausar, icono: Ic.pausar, ayuda: Tx.pausarQueHace, onTap: puede ? () => pedirPausa(context, pedidos, o, procesos()) : null),
        ]),
        const SizedBox(height: 8),
      ],
      // Cerrar no se deshace: va aparte, a la derecha.
      Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, runSpacing: 8, children: [
        ignorar,
        ofreceForzar
            ? Boton(Tx.forzarCierre,
                icono: Ic.cerrar, tipo: TipoBoton.peligro, onTap: libre ? () => pedirForzado(context, pedidos, forzar) : null)
            : Boton(pedidos.cerrando(o.clave) ? Tx.cerrandoPrograma : Tx.cerrarPrograma(o.nombre),
                icono: Ic.cerrar,
                tipo: TipoBoton.peligro,
                ayuda: Tx.cerrarQueHace,
                recorta: true,
                onTap: puede ? () => pedirCierre(context, pedidos, o, procesos()) : null),
      ]),
    ];
  }

  List<Widget> _textos(BuildContext context, Objetivo? o, Tocable? tocable, EnCurso? curso) {
    final p = context.p;
    final aviso = pedidos.aviso;
    final nota = TextStyle(fontSize: 11, color: p.t2);
    return [
      if (curso != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
              _conOrigen(curso.tipo == TipoAccion.pausa ? Tx.enPausaDesde(horaCorta(curso.desde)) : Tx.enEficienciaDesde(horaCorta(curso.desde)), curso),
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.tx)),
        ),
      if (o == null)
        Text(Tx.sinProgramaClaro, style: nota)
      else if (aviso != null && aviso.clave == o.clave)
        TextoAviso(aviso)
      else if (tocable == Tocable.nunca)
        Text(Tx.parteDeWindows, style: nota)
      else if (tocable == Tocable.requiereAdmin) ...[
        Row(children: [
          Icono(Ic.administrador, tam: 15, color: p.tx),
          const SizedBox(width: 6),
          Flexible(child: Text(Tx.requiereAdministrador, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.tx))),
        ]),
        const SizedBox(height: 2),
        Text(Tx.requiereAdministradorDesc, style: nota),
      ] else if (tocable == Tocable.terminado)
        Text(Tx.yaNoAbierto(o.nombre), style: nota)
      else if (_deMemoria)
        Text(Tx.liberarMemoria, style: nota)
      else if (curso == null) ...[
        Text(pedidos.control.puedePausar ? Tx.queSeDeshace : Tx.queSeDeshaceSinPausa, style: nota),
        // Con poco lugar, lo mismo se lee al pasar el mouse por el botón.
        if (ModoMarco.de(context) != ModoMarco.compacto) ...[
          const SizedBox(height: 6),
          Text(Tx.eficienciaNota, style: nota),
        ],
      ],
    ];
  }
}

/// El resultado del último pedido: con un ícono si algo no salió, para que no dependa del color.
class TextoAviso extends StatelessWidget {
  const TextoAviso(this.aviso, {super.key, this.lineas});
  final AvisoAccion aviso;
  final int? lineas;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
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
class LineaEnCurso extends StatelessWidget {
  const LineaEnCurso({super.key, required this.pedidos, this.enTarjeta, this.abajo = 10});
  final PedidosAcciones pedidos;

  /// Programa de la tarjeta a la vista: sus resultados se dicen ahí.
  final String? enTarjeta;

  /// Separación con lo que sigue.
  final double abajo;

  static String _texto(EnCurso e) {
    final h = horaCorta(e.desde);
    return _conOrigen(e.tipo == TipoAccion.pausa ? Tx.programaEnPausa(e.nombre, h) : Tx.programaEnEficiencia(e.nombre, h), e);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: pedidos,
        builder: (context, _) {
          final p = context.p;
          final curso = pedidos.control.enCurso;
          final a = pedidos.aviso, aviso = a != null && (a.clave == null || a.clave != enTarjeta) ? a : null;
          final forzar = aviso?.forzar;
          if (curso.isEmpty && aviso == null) return const SizedBox.shrink();
          final uno = curso.length == 1 ? curso.single : null;
          return Container(
            margin: EdgeInsets.only(bottom: abajo),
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
                      ? Boton(Tx.deshacerTodo, onTap: pedidos.deshaciendoTodo ? null : pedidos.deshacerTodo)
                      : Boton(Tx.deshacer, onTap: pedidos.ocupado(uno.clave) ? null : () => pedidos.deshacer(uno)),
                ]),
              if (aviso != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(child: Tooltip(message: aviso.texto, child: TextoAviso(aviso, lineas: 2))),
                    if (forzar != null) ...[
                      const SizedBox(width: 8),
                      Boton(Tx.forzarCierre, icono: Ic.cerrar, tipo: TipoBoton.peligro, onTap: () => pedirForzado(context, pedidos, forzar)),
                    ],
                  ]),
                ),
            ]),
          );
        },
      );
}

/// Muestra a su hijo entero: si no entra en el alto que hay, lo achica lo justo, y le da más ancho para compensar.
class Encoge extends SingleChildRenderObjectWidget {
  const Encoge({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderEncoge();
}

class _RenderEncoge extends RenderProxyBox {
  static const _paso = 0.05, _minimo = 0.4;
  double _escala = 1;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(child?.getDryLayout(BoxConstraints.tightFor(width: constraints.maxWidth)) ?? Size.zero);

  @override
  void performLayout() {
    final hijo = child!, ancho = constraints.maxWidth, alto = constraints.maxHeight;
    for (_escala = 1;; _escala = math.max(_minimo, _escala - _paso)) {
      hijo.layout(BoxConstraints.tightFor(width: ancho / _escala), parentUsesSize: true);
      // El alto que pide un texto y el que ocupa pueden diferir en menos de un píxel.
      if (hijo.size.height * _escala <= alto + 0.5 || _escala <= _minimo) break;
    }
    size = constraints.constrain(Size(ancho, hijo.size.height * _escala));
  }

  Matrix4 get _matriz => Matrix4.diagonal3Values(_escala, _escala, 1);

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) => transform.multiply(_matriz);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(transform: _matriz, position: position, hitTest: (r, pos) => child!.hitTest(r, position: pos));

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_escala == 1) {
      layer = null;
      super.paint(context, offset);
    } else {
      layer = context.pushTransform(needsCompositing, offset, _matriz, super.paint, oldLayer: layer as TransformLayer?);
    }
  }
}
