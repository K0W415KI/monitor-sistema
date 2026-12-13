import 'package:material_ui/material_ui.dart';

import '../estado.dart';
import '../formato.dart';
import '../incidentes.dart';
import '../modelo.dart';
import '../paleta.dart';
import '../reglas.dart';
import '../textos.dart';

/// Barra de estadísticas siempre visible (spec §3): 18 px, sólo texto.
class BarraInferior extends StatelessWidget {
  const BarraInferior({super.key, required this.estado});

  final EstadoApp estado;

  /// Disco de sistema: el que contiene la letra C; si no hay, el primero con letras (y si ninguno tiene, el primero).
  static Disco? discoDeSistema(Muestra m) {
    if (m.discos.isEmpty) return null;
    return m.discos.firstWhere((d) => d.letras.contains('C'),
        orElse: () => m.discos.firstWhere((d) => d.letras.isNotEmpty, orElse: () => m.discos.first));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: estado,
        builder: (context, _) {
          final p = context.p;
          final m = estado.muestra;
          final ab = estado.incidentes;
          final items = <Widget>[];
          if (m != null) {
            items.add(_Dato(
                etiqueta: Tx.cpu,
                valor: pct(m.cpu),
                nivel: nivelBarra(Metrica.cpu, m.cpu, ab),
                destino: () => estado.ir(Seccion.rendimiento)));
            items.add(_Dato(
                etiqueta: Tx.ram,
                valor: pct(m.ramPct),
                nivel: nivelBarra(Metrica.memoria, m.ramPct, ab),
                destino: () => estado.ir(Seccion.rendimiento)));
            if (m.cpuTemp != null) {
              items.add(_Dato(
                  valor: grados(m.cpuTemp!),
                  nivel: nivelBarra(Metrica.temperatura, m.cpuTemp!, ab),
                  destino: () => estado.ir(Seccion.rendimiento)));
            }
            final g = m.gpu;
            if (g != null && (g.carga != null || g.temp != null)) {
              final nc = g.carga == null ? null : nivelBarra(Metrica.cpu, g.carga!, const []);
              final nt = g.temp == null ? null : nivelBarra(Metrica.temperaturaGpu, g.temp!, ab);
              items.add(_Dato(
                  etiqueta: Tx.gpu,
                  valor: [if (g.carga != null) pct(g.carga!), if (g.temp != null) grados(g.temp!)].join(sepPunto),
                  nivel: nc ?? nt,
                  destino: estado.verEquipo));
            }
            final d = discoDeSistema(m);
            if (d != null && d.letras.isNotEmpty) {
              final letra = d.letras.contains('C') ? 'C' : d.letras.first;
              items.add(_Dato(
                  etiqueta: '$letra:',
                  valor: Tx.libres(gb(d.libre)),
                  nivel: nivelBarra(Metrica.espacio, d.usoPct, ab, unidad: letra),
                  destino: () => estado.ir(Seccion.disco)));
            }
            if (m.tieneBateria) {
              items.add(_Dato(
                  etiqueta: Tx.bateria,
                  valor: pct(m.batPct),
                  destino: () => estado.ir(Seccion.rendimiento)));
            }
          }
          final separador = Container(
            width: 2,
            height: 2,
            margin: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(color: p.t3.withValues(alpha: 0.6), shape: BoxShape.circle),
          );
          return Container(
            height: 18,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(color: p.bg, border: Border(top: BorderSide(color: p.ln))),
            child: DefaultTextStyle(
              style: TextStyle(fontSize: 10, color: p.t3, fontFeatures: tabulares),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.centerLeft,
                          minWidth: 0,
                          maxWidth: double.infinity,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            for (var i = 0; i < items.length; i++) ...[
                              if (i > 0) separador,
                              items[i],
                            ],
                          ]),
                        ),
                      ),
                    ),
                  ),
                  if (m != null && estado.ultimaLectura != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                          color: estado.atrasada ? p.t3 : p.ok, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 5),
                    Text(hora(estado.ultimaLectura!), maxLines: 1, softWrap: false),
                  ],
                ],
              ),
            ),
          );
        },
      );
}

/// Par etiqueta-valor: etiqueta en t3, valor en t2; entero en el color del nivel si lo hay.
class _Dato extends StatelessWidget {
  const _Dato({this.etiqueta, required this.valor, this.nivel, required this.destino});

  final String? etiqueta;
  final String valor;
  final Nivel? nivel;
  final VoidCallback destino;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final c = nivel == null ? null : colorDeNivel(p, nivel);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: destino,
        child: Text.rich(
          TextSpan(children: [
            if (etiqueta != null)
              TextSpan(text: '$etiqueta ', style: TextStyle(color: c ?? p.t3)),
            TextSpan(text: valor, style: TextStyle(color: c ?? p.t2)),
          ]),
          maxLines: 1,
          softWrap: false,
        ),
      ),
    );
  }
}
