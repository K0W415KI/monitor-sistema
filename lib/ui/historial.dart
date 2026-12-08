// Sección Historial (spec §7.3): gráfico de la última hora, proyección destacada y otras proyecciones.
import 'package:material_ui/material_ui.dart';

import '../estado.dart';
import '../formato.dart';
import '../graficos.dart';
import '../incidentes.dart';
import '../modelo.dart';
import '../paleta.dart';
import '../textos.dart';
import 'comunes.dart';
import 'marco.dart';

enum _Metrica { cpu, memoria, temperatura }

class HistorialPantalla extends StatefulWidget {
  const HistorialPantalla({super.key, required this.estado});

  final EstadoApp estado;

  @override
  State<HistorialPantalla> createState() => _HistorialEstado();
}

class _HistorialEstado extends State<HistorialPantalla> {
  _Metrica _metrica = _Metrica.cpu;

  Serie _serie(_Metrica m) {
    final h = widget.estado.historial;
    return switch (m) {
      _Metrica.cpu => h.cpu,
      _Metrica.memoria => h.ram,
      _Metrica.temperatura => h.temp,
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final e = widget.estado;
    return ListenableBuilder(
      listenable: e,
      builder: (context, _) {
        final compacto = ModoMarco.de(context) == ModoMarco.compacto;
        final metricas = [
          (_Metrica.cpu, Tx.cpu),
          (_Metrica.memoria, Tx.memoria),
          if (!e.historial.temp.vacia) (_Metrica.temperatura, Tx.temperatura),
        ];
        final metrica = metricas.any((o) => o.$1 == _metrica) ? _metrica : _Metrica.cpu;
        final aprendiendo = e.aprendiendo;
        final visibles = [for (final x in e.proyecciones) if (x.mostrar) x];
        final destacada = visibles.where((x) => x.destacada).firstOrNull;
        final otras = [for (final x in visibles) if (!x.destacada) x];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Text(Tx.historial, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: p.tx)),
              const SizedBox(width: 12),
              Segmentado<String>(opciones: [(Tx.periodo1h, Tx.periodo1h)], valor: Tx.periodo1h, onCambio: (_) {}),
              const SizedBox(width: 8),
              Segmentado<_Metrica>(opciones: metricas, valor: metrica, onCambio: (m) => setState(() => _metrica = m)),
              const Spacer(),
              if (aprendiendo != null)
                Flexible(
                  child: Text(Tx.aprendiendo(aprendiendo.$1, aprendiendo.$2),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.t3)),
                ),
            ]),
            const SizedBox(height: 10),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(flex: 3, child: _grafico(p, metrica, metricas.firstWhere((o) => o.$1 == metrica).$2)),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (destacada != null) IntrinsicHeight(child: _TarjetaDestacada(destacada)),
                    if (destacada == null && otras.isEmpty)
                      IntrinsicHeight(
                        child: Tarjeta(child: Text(Tx.sinTendencia, style: TextStyle(fontSize: 12, color: p.t2))),
                      ),
                    if (otras.isNotEmpty && !compacto) ...[
                      if (destacada != null) const SizedBox(height: 10),
                      Flexible(
                        child: Tarjeta(
                          etiqueta: Tx.otrasProyecciones,
                          child: Expanded(
                            child: ClipRect(
                              child: OverflowBox(
                                alignment: Alignment.topCenter,
                                minHeight: 0,
                                maxHeight: double.infinity,
                                child: Column(mainAxisSize: MainAxisSize.min, children: [
                                  for (final x in otras)
                                    FilaDato(x.titulo, x.valor,
                                        color: x.nivel == null ? p.t2 : colorDeNivel(p, x.nivel!)),
                                ]),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ]),
                ),
              ]),
            ),
          ],
        );
      },
    );
  }

  Widget _grafico(Paleta p, _Metrica m, String nombre) {
    final (crudo, _) = _serie(m).ventana(Serie.cap - 1, maxPuntos: Serie.cap);
    final datos = reducirConPicos(crudo, 300);
    return Tarjeta(
      etiqueta: '$nombre$sepPunto${Tx.ultimaHora}',
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Expanded(
        child: datos.isEmpty
            ? const SizedBox.expand()
            : Grafico(
                // La proyección punteada sólo se dibuja cuando haya serie del recurso proyectado (tarea 1.8).
                key: ValueKey('hist:${m.name}:false'),
                datos: datos,
                total: datos.length,
                version: Object.hash(datos.length, datos.last),
                lo: m == _Metrica.temperatura ? 30 : 0,
                hi: 100,
                linea: p.chart,
                grilla: p.ln,
                texto: p.t3,
                anim: const AlwaysStoppedAnimation(1.0),
                desliza: false,
              ),
      ),
    );
  }
}

class _TarjetaDestacada extends StatelessWidget {
  const _TarjetaDestacada(this.x);

  final Proyeccion x;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final cuantiles = x.cuantilesDias ?? const <double>[];
    final columnas = <int, int>{};
    for (final d in cuantiles) {
      columnas.update(d.round(), (n) => n + 1, ifAbsent: () => 1);
    }
    final dias = columnas.keys.toList()..sort();
    var n = 0;
    final p10 = x.p10Dias, p90 = x.p90Dias, med = x.medianaDias;
    return Tarjeta(
      etiqueta: x.titulo,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (p10 != null && p90 != null)
          Text(Tx.entreDias(p10.round().toString(), p90.round().toString()),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.tx, fontFeatures: tabulares)),
        const SizedBox(height: 6),
        Align(
          alignment: Alignment.centerLeft,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.bottomLeft,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
              for (final d in dias)
                Padding(
                  padding: const EdgeInsets.only(right: 3),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    for (var i = 0; i < columnas[d]!; i++)
                      Container(
                        key: ValueKey('punto:${n++}'),
                        width: 7,
                        height: 7,
                        margin: const EdgeInsets.only(top: 1),
                        decoration: BoxDecoration(color: p.t3, shape: BoxShape.circle),
                      ),
                  ]),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          [Tx.cadaPunto(5), if (med != null) Tx.masProbable(med.round().toString())].join(sepPunto),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: p.t3),
        ),
      ]),
    );
  }
}
