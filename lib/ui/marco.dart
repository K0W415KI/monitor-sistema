import 'package:material_ui/material_ui.dart';

import '../estado.dart';
import '../formato.dart';
import '../iconos.dart';
import '../incidentes.dart';
import '../paleta.dart';
import '../textos.dart';
import 'barra_inferior.dart';
import 'comunes.dart';

/// Cómo se dibuja la ventana según su tamaño (spec §2).
enum ModoMarco {
  normal,
  iconos,
  compacto;

  /// Modo vigente para las secciones que se dibujan dentro del [Marco].
  static ModoMarco de(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AlcanceModo>()?.modo ?? ModoMarco.normal;
}

ModoMarco modoPara(Size s) {
  if (s.width < 960 || s.height < 640) return ModoMarco.compacto;
  if (s.width < 1100) return ModoMarco.iconos;
  return ModoMarco.normal;
}

class AlcanceModo extends InheritedWidget {
  const AlcanceModo({super.key, required this.modo, required super.child});

  final ModoMarco modo;

  @override
  bool updateShouldNotify(AlcanceModo old) => old.modo != modo;
}

/// Ventana: encabezado, menú lateral, contenido de la sección activa y barra inferior.
class Marco extends StatelessWidget {
  const Marco({super.key, required this.estado, required this.equipo, required this.secciones});

  final EstadoApp estado;
  final String equipo;
  final Map<Seccion, WidgetBuilder> secciones;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return LayoutBuilder(builder: (context, caja) {
      final modo = modoPara(caja.biggest);
      return Material(
        color: p.bg,
        child: AlcanceModo(
          modo: modo,
          child: ListenableBuilder(
            listenable: estado,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Encabezado(estado: estado, equipo: equipo),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Menu(estado: estado, modo: modo),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: KeyedSubtree(
                            key: ValueKey(estado.seccion),
                            child: Builder(
                                builder: secciones[estado.seccion] ?? (_) => const SizedBox.shrink()),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                BarraInferior(estado: estado),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _Encabezado extends StatelessWidget {
  const _Encabezado({required this.estado, required this.equipo});

  final EstadoApp estado;
  final String equipo;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final atrasada = estado.atrasada;
    final estadoTxt = atrasada
        ? Tx.sinLecturasDesde(horaCorta(estado.ultimaLectura!))
        : (estado.pausado ? Tx.enPausa : Tx.enTiempoReal);
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.ln))),
      child: DefaultTextStyle(
        style: TextStyle(fontSize: 11, color: p.t2),
        child: Row(
          children: [
            Text(Tx.miEquipo,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(fontWeight: FontWeight.w600, color: p.tx)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(equipo, maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false),
            ),
            if (estado.muestra?.remoto == true) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(Tx.escritorioRemoto,
                    maxLines: 1, overflow: TextOverflow.ellipsis, softWrap: false),
              ),
            ],
            const SizedBox(width: 10),
            // El estado es también el control de pausa de la vista (la lectura y los avisos siguen).
            Tooltip(
              message: estado.pausado ? Tx.reanudarVista : Tx.pausarVista,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: estado.alternarPausa,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(color: atrasada ? p.t3 : p.ok, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 6),
                    Text(estadoTxt, maxLines: 1, softWrap: false),
                  ]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Menu extends StatelessWidget {
  const _Menu({required this.estado, required this.modo});

  final EstadoApp estado;
  final ModoMarco modo;

  static const _items = [
    (Seccion.resumen, Ic.resumen, Tx.resumen),
    (Seccion.rendimiento, Ic.rendimiento, Tx.rendimiento),
    (Seccion.disco, Ic.disco, Tx.disco),
    (Seccion.historial, Ic.historial, Tx.historial),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final soloIconos = modo != ModoMarco.normal;
    Widget item((Seccion, IconData, String) it) => _ItemMenu(
          estado: estado,
          seccion: it.$1,
          icono: it.$2,
          nombre: it.$3,
          soloIconos: soloIconos,
        );
    return Container(
      width: soloIconos ? 56 : 150,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      decoration: BoxDecoration(border: Border(right: BorderSide(color: p.ln))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final it in _items) ...[item(it), const SizedBox(height: 2)],
          const Spacer(),
          item((Seccion.ajustes, Ic.ajustes, Tx.ajustes)),
        ],
      ),
    );
  }
}

class _ItemMenu extends StatelessWidget {
  const _ItemMenu({
    required this.estado,
    required this.seccion,
    required this.icono,
    required this.nombre,
    required this.soloIconos,
  });

  final EstadoApp estado;
  final Seccion seccion;
  final IconData icono;
  final String nombre;
  final bool soloIconos;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final activo = estado.seccion == seccion;
    final n = estado.insignia(seccion);
    final abiertos = estado.incidentes.where((i) => seccionDe(i.tipo) == seccion);
    // Sólo informativos: insignia neutra (t2 sobre s2).
    final Nivel? nivel = abiertos.any((i) => i.nivel == Nivel.critico)
        ? Nivel.critico
        : (abiertos.any((i) => i.nivel == Nivel.advertencia) ? Nivel.advertencia : null);
    final ico = Icono(icono, activo: activo, color: activo ? p.ac : p.t2);
    final Widget fila = soloIconos
        ? Stack(
            alignment: Alignment.center,
            children: [
              ico,
              if (n > 0)
                Positioned(
                  top: 6,
                  right: 8,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration:
                        BoxDecoration(color: colorDeNivel(p, nivel), shape: BoxShape.circle),
                  ),
                ),
            ],
          )
        : Row(
            children: [
              ico,
              const SizedBox(width: 8),
              Flexible(
                child: Text(nombre,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: activo ? FontWeight.w500 : FontWeight.w400,
                        color: activo ? p.tx : p.t2)),
              ),
              if (n > 0) ...[const SizedBox(width: 5), Pildora('$n', nivel: nivel)],
            ],
          );
    Widget cuerpo = Container(
      height: 34,
      decoration: BoxDecoration(
          color: activo ? p.s2 : null, borderRadius: BorderRadius.circular(8)),
      child: Stack(
        children: [
          if (activo)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 2,
              child: ColoredBox(color: p.ac),
            ),
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: soloIconos ? 0 : 6),
              child: Align(alignment: Alignment.center, child: fila),
            ),
          ),
        ],
      ),
    );
    cuerpo = ClipRRect(borderRadius: BorderRadius.circular(8), child: cuerpo);
    if (soloIconos) cuerpo = Tooltip(message: nombre, child: cuerpo);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => estado.ir(seccion),
        child: cuerpo,
      ),
    );
  }
}
