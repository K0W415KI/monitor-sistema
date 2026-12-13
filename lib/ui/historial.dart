// Sección Historial (spec §7.3): gráfico de la última hora (o de 24 h, 7 y 30 días desde el historial persistente),
// proyección destacada y otras proyecciones.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../estado.dart';
import '../formato.dart';
import '../graficos.dart';
import '../historial/almacen.dart';
import '../incidentes.dart';
import '../modelo.dart';
import '../paleta.dart';
import '../textos.dart';
import 'comunes.dart';
import 'marco.dart';

enum _Metrica { cpu, memoria, temperatura, gpu, temperaturaGpu }

bool _esGrados(_Metrica m) => m == _Metrica.temperatura || m == _Metrica.temperaturaGpu;

class HistorialPantalla extends StatefulWidget {
  const HistorialPantalla({super.key, required this.estado});

  final EstadoApp estado;

  @override
  State<HistorialPantalla> createState() => _HistorialEstado();
}

class _HistorialEstado extends State<HistorialPantalla> {
  _Metrica _metrica = _Metrica.cpu;
  Periodo _periodo = Periodo.hora1;

  /// Serie larga leída del historial persistente y qué se pidió (columna, período, cuándo).
  List<PuntoHistorico>? _puntos;
  (String, Periodo)? _pedido;
  DateTime _pedidoEn = DateTime(2000);

  /// Una serie larga se vuelve a leer a lo sumo una vez por minuto (las cubetas de 1 min se escriben cada minuto).
  static const _refresco = Duration(minutes: 1);

  static String _columna(_Metrica m) => switch (m) {
        _Metrica.cpu => 'cpu',
        _Metrica.memoria => 'ram',
        _Metrica.temperatura => 'temp',
        _Metrica.gpu => 'gpu',
        _Metrica.temperaturaGpu => 'gpuTemp',
      };

  static String _texto(Periodo p) => switch (p) {
        Periodo.hora1 => Tx.periodo1h,
        Periodo.horas24 => Tx.periodo24h,
        Periodo.dias7 => Tx.periodo7d,
        Periodo.dias30 => Tx.periodo30d,
      };

  /// Pide la serie larga si cambió la métrica o el período, o si pasó [_refresco]. No llama a setState durante el build:
  /// el resultado llega después.
  void _asegurar(Periodo periodo, _Metrica m) {
    final leer = widget.estado.leerHistorico;
    if (leer == null || periodo == Periodo.hora1) return;
    final pedido = (_columna(m), periodo);
    final ahora = DateTime.now();
    if (pedido == _pedido && ahora.difference(_pedidoEn) < _refresco) return;
    if (pedido != _pedido) _puntos = null;
    _pedido = pedido;
    _pedidoEn = ahora;
    leer(pedido.$1, pedido.$2).then((r) {
      if (mounted && _pedido == pedido) setState(() => _puntos = r);
    }, onError: (Object _) {
      // Sin historial legible: el gráfico queda vacío.
    });
  }

  Serie _serie(_Metrica m) {
    final h = widget.estado.historial;
    return switch (m) {
      _Metrica.cpu => h.cpu,
      _Metrica.memoria => h.ram,
      _Metrica.temperatura => h.temp,
      _Metrica.gpu => h.gpu,
      _Metrica.temperaturaGpu => h.gpuTemp,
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
          if (!e.historial.temp.vacia) (_Metrica.temperatura, Tx.tempCpu),
          if (!e.historial.gpu.vacia) (_Metrica.gpu, Tx.gpu),
          if (!e.historial.gpuTemp.vacia) (_Metrica.temperaturaGpu, Tx.tempGpu),
        ];
        final metrica = metricas.any((o) => o.$1 == _metrica) ? _metrica : _Metrica.cpu;
        final periodos = [
          for (final x in e.leerHistorico == null ? const [Periodo.hora1] : Periodo.values) (x, _texto(x)),
        ];
        final periodo = periodos.any((o) => o.$1 == _periodo) ? _periodo : Periodo.hora1;
        _asegurar(periodo, metrica);
        final aprendiendo = e.aprendiendo;
        final visibles = [for (final x in e.proyecciones) if (x.mostrar) x];
        final destacada = visibles.where((x) => x.destacada).firstOrNull;
        final otras = [for (final x in visibles) if (!x.destacada) x];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(builder: (context, caja) {
              final titulo = Text(Tx.historial, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: p.tx));
              final selPeriodo = Segmentado<Periodo>(opciones: periodos, valor: periodo, onCambio: (x) => setState(() => _periodo = x));
              final selMetrica = Segmentado<_Metrica>(opciones: metricas, valor: metrica, onCambio: (m) => setState(() => _metrica = m));
              // Todo el espacio que sobra, con el texto pegado a la derecha (se corta con elipsis si no entra).
              final aprende = Expanded(
                child: aprendiendo == null
                    ? const SizedBox.shrink()
                    : Text(Tx.aprendiendo(aprendiendo.$1, aprendiendo.$2),
                        textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.t3)),
              );
              // Con la tarjeta gráfica hay hasta cinco métricas: si los dos selectores no entran en una fila, las
              // métricas bajan a una segunda.
              final escala = MediaQuery.textScalerOf(context);
              double ancho(String t, double tam, [FontWeight? peso]) {
                final tp = TextPainter(
                  text: TextSpan(text: t, style: DefaultTextStyle.of(context).style.copyWith(fontSize: tam, fontWeight: peso)),
                  textDirection: TextDirection.ltr,
                  textScaler: escala,
                  maxLines: 1,
                )..layout();
                final w = tp.width;
                tp.dispose();
                return w;
              }
              double seg(List<String> t) => 6 + t.fold<double>(0, (a, x) => a + ancho(x, 11) + 20) + 2 * (t.length - 1);
              final necesario = ancho(Tx.historial, 17, FontWeight.w600) + 12 + seg([for (final x in periodos) x.$2]) + 8 + seg([for (final x in metricas) x.$2]) + 12;
              if (necesario <= caja.maxWidth) {
                return Row(children: [titulo, const SizedBox(width: 12), selPeriodo, const SizedBox(width: 8), selMetrica, const SizedBox(width: 12), aprende]);
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [titulo, const SizedBox(width: 12), selPeriodo, const SizedBox(width: 12), aprende]),
                const SizedBox(height: 6),
                selMetrica,
              ]);
            }),
            const SizedBox(height: 10),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(
                  flex: 3,
                  child: periodo == Periodo.hora1
                      ? _grafico(p, metrica, metricas.firstWhere((o) => o.$1 == metrica).$2)
                      : _graficoLargo(p, metrica, metricas.firstWhere((o) => o.$1 == metrica).$2, periodo),
                ),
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

  /// Última hora anclada a la ventana: con menos de una hora de datos, la curva queda a la derecha (la izquierda es
  /// «−1 h»). Con menos de [minimoGrafico] muestras, «Juntando datos…».
  Widget _grafico(Paleta p, _Metrica m, String nombre) {
    final serie = _serie(m);
    final (crudo, _) = serie.ventana(Serie.cap - 1, maxPuntos: Serie.cap);
    final datos = reducirConPicos(crudo, 300);
    // Puntos de la hora entera en la escala de [datos] (reducidos en la misma proporción que lo que hay).
    final total = crudo.isEmpty ? Serie.cap : math.max(datos.length, (Serie.cap * datos.length / crudo.length).round());
    return Tarjeta(
      etiqueta: '$nombre$sepPunto${Tx.ultimaHora}',
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Expanded(
        child: serie.largo < minimoGrafico
            ? Center(child: Text(Tx.juntandoDatos, style: TextStyle(fontSize: 12, color: p.t3)))
            : Grafico(
                // La proyección punteada sólo se dibuja cuando haya serie del recurso proyectado (tarea 1.8).
                key: ValueKey('hist:${m.name}:false'),
                datos: datos,
                total: total,
                version: serie.version,
                izquierda: Tx.hace1h,
                lo: _esGrados(m) ? 30 : 0,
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

  /// Banda mín–máx con la media de las cubetas del historial persistente.
  Widget _graficoLargo(Paleta p, _Metrica m, String nombre, Periodo periodo) {
    final puntos = _pedido == (_columna(m), periodo) ? _puntos : null;
    final dur = switch (periodo) {
      Periodo.hora1 => const Duration(hours: 1),
      Periodo.horas24 => const Duration(hours: 24),
      Periodo.dias7 => const Duration(days: 7),
      Periodo.dias30 => const Duration(days: 30),
    };
    return Tarjeta(
      etiqueta: '$nombre$sepPunto${_texto(periodo)}',
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Expanded(
        child: puntos == null
            ? const SizedBox.expand()
            : puntos.every((x) => x.hueco)
                ? Center(child: Text(Tx.sinDatosPeriodo, style: TextStyle(fontSize: 12, color: p.t3)))
                : CustomPaint(
                key: ValueKey('hist:${m.name}:${periodo.name}'),
                size: Size.infinite,
                painter: _BandaPainter(
                  puntos: puntos,
                  fin: DateTime.now(),
                  dur: dur,
                  lo: _esGrados(m) ? 30 : 0,
                  hi: 100,
                  linea: p.chart,
                  grilla: p.ln,
                  texto: p.t3,
                  izquierda: _texto(periodo),
                ),
              ),
      ),
    );
  }
}

/// Columna de la banda: posición (0–1 del ancho), mínimo, máximo, media y si la curva se corta antes.
typedef _Col = ({double x, double min, double max, double media, bool corte});

/// Agrupa los puntos en hasta [n] columnas por tiempo (mín de mínimos, máx de máximos, media de medias). Un punto de
/// hueco corta la banda y la curva.
List<_Col> _agruparBanda(List<PuntoHistorico> puntos, DateTime fin, Duration dur, int n) {
  final out = <_Col>[];
  final ini = fin.subtract(dur).millisecondsSinceEpoch, total = dur.inMilliseconds;
  int? col;
  var mn = 0.0, mx = 0.0, suma = 0.0, k = 0;
  var corte = false;
  void cerrar() {
    if (col != null && k > 0) {
      out.add((x: (col! + 0.5) / n, min: mn, max: mx, media: suma / k, corte: corte));
      corte = false;
    }
    col = null;
    k = 0;
  }

  for (final pt in puntos) {
    if (pt.hueco) {
      cerrar();
      corte = out.isNotEmpty;
      continue;
    }
    final c = ((pt.t.millisecondsSinceEpoch - ini) / total * n).floor().clamp(0, n - 1);
    if (c != col) {
      cerrar();
      col = c;
      mn = pt.min!;
      mx = pt.max!;
    }
    if (pt.min! < mn) mn = pt.min!;
    if (pt.max! > mx) mx = pt.max!;
    suma += pt.media!;
    k++;
  }
  cerrar();
  return out;
}

class _BandaPainter extends CustomPainter {
  _BandaPainter({
    required this.puntos,
    required this.fin,
    required this.dur,
    required this.lo,
    required this.hi,
    required this.linea,
    required this.grilla,
    required this.texto,
    required this.izquierda,
  });

  final List<PuntoHistorico> puntos;
  final DateTime fin;
  final Duration dur;
  final double lo, hi;
  final Color linea, grilla, texto;
  final String izquierda;

  TextPainter _tp(String s) =>
      TextPainter(text: TextSpan(text: s, style: TextStyle(color: texto, fontSize: 10)), textDirection: TextDirection.ltr)..layout();

  @override
  void paint(Canvas canvas, Size size) {
    const left = 30.0, top = 6.0, bottom = 16.0, right = 8.0;
    final w = size.width - left - right, h = size.height - top - bottom;
    if (w <= 0 || h <= 0) return;
    double y(double v) => top + (1 - (v.clamp(lo, hi) - lo) / (hi - lo)) * h;
    final grid = Paint()
      ..color = grilla
      ..strokeWidth = 1;
    for (final f in const [0.0, 0.5, 1.0]) {
      canvas.drawLine(Offset(left, top + f * h), Offset(left + w, top + f * h), grid);
      final tp = _tp('${(hi - f * (hi - lo)).round()}');
      tp.paint(canvas, Offset(left - 6 - tp.width, top + f * h - tp.height / 2));
    }
    final a = _tp(izquierda), b = _tp(Tx.ahora);
    a.paint(canvas, Offset(left, size.height - a.height));
    b.paint(canvas, Offset(left + w - b.width, size.height - b.height));

    final cols = _agruparBanda(puntos, fin, dur, w.clamp(1, 400).round());
    final banda = Paint()..color = linea.withValues(alpha: 0.28);
    final media = Paint()
      ..color = linea
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round;
    // Tramos sin cortes: banda cerrada (máximos de ida, mínimos de vuelta) y la media encima.
    var desde = 0;
    for (var i = 1; i <= cols.length; i++) {
      if (i < cols.length && !cols[i].corte) continue;
      final tramo = cols.sublist(desde, i);
      desde = i;
      final ancho = w / 400;
      final pb = Path(), pm = Path();
      for (var j = 0; j < tramo.length; j++) {
        final x = left + tramo[j].x * w;
        if (j == 0) {
          pb.moveTo(x - ancho, y(tramo[j].max));
          pm.moveTo(x, y(tramo[j].media));
        } else {
          pb.lineTo(x, y(tramo[j].max));
          pm.lineTo(x, y(tramo[j].media));
        }
      }
      for (var j = tramo.length - 1; j >= 0; j--) {
        pb.lineTo(left + tramo[j].x * w + (j == tramo.length - 1 ? ancho : 0), y(tramo[j].min));
      }
      pb.close();
      canvas.drawPath(pb, banda);
      if (tramo.length == 1) {
        canvas.drawCircle(Offset(left + tramo.first.x * w, y(tramo.first.media)), 1.5, Paint()..color = linea);
      } else {
        canvas.drawPath(pm, media);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BandaPainter old) =>
      !identical(old.puntos, puntos) || old.linea != linea || old.lo != lo || old.hi != hi || old.izquierda != izquierda;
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
          Text(Tx.entreDias(p10.round(), p90.round()),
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
          [Tx.cadaPunto(5), if (med != null) Tx.masProbable(med.round())].join(sepPunto),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: p.t3),
        ),
      ]),
    );
  }
}
