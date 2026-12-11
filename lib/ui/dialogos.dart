// Diálogos: instalar PawnIO, crear el reporte y confirmar una acción sobre un programa. Siempre dentro de la ventana.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../iconos.dart';
import '../paleta.dart';
import '../reporte_control.dart';
import '../textos.dart';
import 'comunes.dart';

Future<T?> mostrarDialogo<T>(BuildContext context, Widget dialogo) =>
    showDialog<T>(context: context, barrierColor: context.p.bg.withValues(alpha: 0.7), builder: (_) => dialogo);

class MarcoDialogo extends StatelessWidget {
  const MarcoDialogo({super.key, required this.titulo, required this.hijos, required this.botones, this.ancho = 440});
  final String titulo;
  final List<Widget> hijos, botones;
  final double ancho;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Dialog(
      backgroundColor: p.s1,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.ln)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: ancho),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(titulo, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.tx)),
            const SizedBox(height: 6),
            // Con el texto de Windows muy agrandado se desplaza el contenido; los botones quedan siempre a la vista.
            Flexible(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: hijos))),
            const SizedBox(height: 14),
            Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: botones),
          ]),
        ),
      ),
    );
  }
}

class _Parrafo extends StatelessWidget {
  const _Parrafo(this.texto, {this.color});
  final String texto;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(texto, style: TextStyle(fontSize: 12, color: color ?? context.p.t2)));
}

/// Qué es PawnIO antes de instalarlo. Devuelve true si la persona acepta; recién después sale el UAC.
class ConfirmarPawnio extends StatelessWidget {
  const ConfirmarPawnio({super.key});

  @override
  Widget build(BuildContext context) => MarcoDialogo(
        titulo: Tx.instalarPawnio,
        hijos: const [_Parrafo(Tx.pawnioQueEs), _Parrafo(Tx.pawnioAdvertencia), _Parrafo(Tx.pawnioPermiso)],
        botones: [
          Boton(Tx.cancelar, onTap: () => Navigator.of(context).pop(false)),
          Boton(Tx.instalar, tipo: TipoBoton.principal, onTap: () => Navigator.of(context).pop(true)),
        ],
      );
}

/// Antes de pausar. Devuelve true sólo si la persona acepta. El nombre es el del programa para el que se abrió.
class ConfirmarPausa extends StatelessWidget {
  const ConfirmarPausa({super.key, required this.nombre, required this.procesos});
  final String nombre;

  /// null: no se sabe cuántos.
  final int? procesos;

  @override
  Widget build(BuildContext context) => MarcoDialogo(
        titulo: Tx.confirmarPausa(nombre),
        hijos: [_Parrafo(Tx.pausaNoResponde, color: context.p.tx), _Parrafo(Tx.abarca(procesos)), const _Parrafo(Tx.pausaSeReanuda)],
        botones: [
          Boton(Tx.cancelar, foco: true, onTap: () => Navigator.of(context).pop(false)),
          Boton(Tx.pausar, icono: Ic.pausar, tipo: TipoBoton.principal, onTap: () => Navigator.of(context).pop(true)),
        ],
      );
}

/// Antes de cerrar y, aparte, antes de forzar el cierre. Devuelve true sólo si la persona acepta.
class ConfirmarCierre extends StatefulWidget {
  const ConfirmarCierre({super.key, required this.nombre, required this.procesos, required this.forzar});
  final String nombre;
  final int? procesos;
  final bool forzar;

  /// Forzar puede abrirse apenas se acepta cerrar, con el botón en el mismo lugar: un doble clic no lo tiene que aceptar.
  static const espera = Duration(milliseconds: 700);

  @override
  State<ConfirmarCierre> createState() => _ConfirmarCierreEstado();
}

class _ConfirmarCierreEstado extends State<ConfirmarCierre> {
  late bool _listo = !widget.forzar;
  Timer? _habilita;

  @override
  void initState() {
    super.initState();
    if (!_listo) _habilita = Timer(ConfirmarCierre.espera, () => setState(() => _listo = true));
  }

  @override
  void dispose() {
    _habilita?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p, n = widget.nombre;
    return MarcoDialogo(
      titulo: widget.forzar ? Tx.confirmarForzado(n) : Tx.confirmarCierre(n),
      hijos: [
        _Parrafo(widget.forzar ? Tx.forzadoSinGuardar : Tx.cierreSinGuardar, color: widget.forzar ? p.crit : p.tx),
        _Parrafo(Tx.abarca(widget.procesos)),
      ],
      botones: [
        Boton(Tx.cancelar, foco: true, onTap: () => Navigator.of(context).pop(false)),
        Boton(widget.forzar ? Tx.forzarCierre : Tx.cerrarPrograma(n),
            icono: Ic.cerrar, tipo: TipoBoton.peligro, recorta: true, onTap: _listo ? () => Navigator.of(context).pop(true) : null),
      ],
    );
  }
}

class DialogoReporte extends StatefulWidget {
  const DialogoReporte({super.key, required this.control});
  final ControlReporte control;

  @override
  State<DialogoReporte> createState() => _DialogoReporteEstado();
}

class _DialogoReporteEstado extends State<DialogoReporte> {
  bool _nombres = false;

  @override
  void initState() {
    super.initState();
    widget.control.reiniciar();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final c = widget.control;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final cerrar = Boton(Tx.cerrar, onTap: () => Navigator.of(context).pop());
        if (c.fase == FaseReporte.listo) {
          return MarcoDialogo(
            titulo: Tx.reporteListo,
            hijos: [_Parrafo(c.ruta ?? ''), const _Parrafo(Tx.reporteRevisar), _Parrafo(Tx.reportePublico, color: p.warn)],
            botones: [
              cerrar,
              Boton(Tx.mostrarEnCarpeta, onTap: c.mostrar),
              Boton(Tx.abrirIssue, tipo: TipoBoton.principal, onTap: c.abrirGitHub),
            ],
          );
        }
        final creando = c.fase == FaseReporte.creando;
        return MarcoDialogo(
          titulo: Tx.crearReporte,
          hijos: [
            const _Parrafo(Tx.reporteQueLleva),
            for (final x in Tx.reporteContenido) _Parrafo('• $x'),
            const _Parrafo(Tx.reporteSinDatos),
            MouseRegion(
              cursor: creando ? SystemMouseCursors.basic : SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: creando ? null : () => setState(() => _nombres = !_nombres),
                child: Row(children: [
                  SizedBox.square(
                    dimension: 24,
                    child: Checkbox(
                      value: _nombres,
                      activeColor: p.ac,
                      checkColor: p.acTx,
                      side: BorderSide(color: p.t2),
                      onChanged: creando ? null : (v) => setState(() => _nombres = v ?? false),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(Tx.reporteNombres, style: TextStyle(fontSize: 12, color: p.tx))),
                ]),
              ),
            ),
            if (c.fase == FaseReporte.error) ...[const SizedBox(height: 6), _Parrafo(Tx.reporteFallo, color: p.crit)],
          ],
          botones: [
            Boton(Tx.cancelar, onTap: () => Navigator.of(context).pop()),
            Boton(creando ? Tx.reporteCreando : Tx.reporteCrear, tipo: TipoBoton.principal, onTap: creando ? null : () => c.crear(nombres: _nombres)),
          ],
        );
      },
    );
  }
}
