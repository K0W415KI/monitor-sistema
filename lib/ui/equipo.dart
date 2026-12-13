// Vista Equipo de Rendimiento: núcleos, tarjeta gráfica (dedicada o integrada) y batería.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../formato.dart';
import '../incidentes.dart';
import '../inteligencia/umbrales.dart';
import '../modelo.dart';
import '../paleta.dart';
import '../reglas.dart';
import '../textos.dart';
import 'comunes.dart';

class Equipo extends StatelessWidget {
  const Equipo({super.key, required this.m, required this.compacto, this.abiertos = const []});

  final Muestra m;
  final bool compacto;

  /// Incidentes abiertos: el rojo de una temperatura exige un incidente crítico de temperatura (spec §8).
  final List<Incidente> abiertos;

  @override
  Widget build(BuildContext context) {
    final g = m.gpu;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 3, child: _Nucleos(m: m, compacto: compacto, abiertos: abiertos)),
        if (g != null) ...[const SizedBox(width: 10), Expanded(flex: 2, child: _Gpu(g: g, abiertos: abiertos))],
        if (m.tieneBateria) ...[const SizedBox(width: 10), Expanded(flex: 2, child: _Bateria(m: m))],
      ],
    );
  }
}

/// Barra fina de avance (pista `ln`).
class _Barra extends StatelessWidget {
  const _Barra(this.valor, this.color, {this.alto = 5});
  final double valor;
  final Color color;
  final double alto;

  @override
  Widget build(BuildContext context) => Container(
        height: alto,
        decoration: BoxDecoration(color: context.p.ln, borderRadius: BorderRadius.circular(alto)),
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: (valor / 100).clamp(0.02, 1.0).toDouble(),
          child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(alto))),
        ),
      );
}

/// Barras de uso: sin incidente que las respalde llegan a advertencia, nunca a rojo.
Color _colorPorUso(Paleta p, double v) => nivelDe(Metrica.cpu, v) == null ? p.chart : p.warn;

Color _colorPorTemp(Paleta p, double v, List<Incidente> abiertos, {Metrica metrica = Metrica.temperatura}) =>
    switch (nivelBarra(metrica, v, abiertos)) {
      Nivel.critico => p.crit,
      Nivel.advertencia => p.warn,
      _ => p.tx,
    };

class _Nucleos extends StatelessWidget {
  const _Nucleos({required this.m, required this.compacto, required this.abiertos});
  final Muestra m;
  final bool compacto;
  final List<Incidente> abiertos;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final temps = m.nucleos.map((n) => n.temp).whereType<double>();
    final maxT = temps.isEmpty ? null : temps.reduce(math.max);
    final estado = m.freno
        ? ((m.cpuTemp ?? 0) >= U.tempElevada
            ? Pildora(Tx.frenandoPorCalor, nivel: Nivel.critico)
            : Pildora(Tx.presionFrenando, nivel: Nivel.advertencia)) // lo mismo que dice Resumen
        : m.presion == Presion.elevada
        ? Pildora(Tx.presionElevada, nivel: Nivel.advertencia)
        : m.sinSenalTermica
        ? Pildora(Tx.sinDatos)
        : maxT == null
            ? Pildora(Tx.sinTemperaturas)
            : switch (nivelBarra(Metrica.temperatura, maxT, abiertos)) {
                null => Pildora(Tx.sinFrenoTermico),
                final n => Pildora(textoNivel(n), nivel: n),
              };
    final n = m.nucleos.length;
    final cols = n == 0 ? 1 : (n <= 4 ? math.min(n, 2) : (n <= 10 ? 5 : 6));
    return Tarjeta(
      etiqueta: Tx.nucleos,
      accesorio: estado,
      child: Expanded(
        child: Recortado(
          child: _Rejilla(
            columnas: cols,
            alto: compacto ? 56 : 70,
            hijos: [
            for (final c in m.nucleos)
              Container(
                padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
                decoration: BoxDecoration(color: p.s2, border: Border.all(color: p.ln), borderRadius: BorderRadius.circular(8)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(children: [
                      Expanded(child: Text(c.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.t2, fontSize: 11))),
                      if (c.uso != null) Text(pct(c.uso!), maxLines: 1, softWrap: false, style: TextStyle(color: p.t2, fontSize: 11, fontFeatures: tabulares)),
                    ]),
                    Text(c.temp == null ? sinDato : '${c.temp!.round()}$uGrado', maxLines: 1, softWrap: false,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: c.temp == null ? p.t3 : _colorPorTemp(p, c.temp!, abiertos),
                            fontFeatures: tabulares)),
                    _Barra(c.uso ?? 0, _colorPorUso(p, c.uso ?? 0), alto: 4),
                    if (!compacto)
                      Text(c.ghz == null ? ' ' : '${f1(c.ghz!)} $uGhz', maxLines: 1, softWrap: false, overflow: TextOverflow.clip, style: TextStyle(color: p.t3, fontSize: 11, fontFeatures: tabulares)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rejilla de celdas de alto fijo sin scroll (el contenedor que la envuelve recorta lo que no entra).
class _Rejilla extends StatelessWidget {
  const _Rejilla({required this.columnas, required this.alto, required this.hijos});
  final int columnas;
  final double alto;
  final List<Widget> hijos;

  /// Ancho mínimo de una celda: con menos columnas de las pedidas, las celdas no se aprietan.
  static const _anchoMin = 64.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, caja) {
        final cols = math.max(1, math.min(columnas, ((caja.maxWidth + 6) / (_anchoMin + 6)).floor()));
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < hijos.length; i += cols) ...[
              if (i > 0) const SizedBox(height: 6),
              SizedBox(
                height: alto,
                child: Row(children: [
                  for (var j = 0; j < cols; j++) ...[
                    if (j > 0) const SizedBox(width: 6),
                    Expanded(child: i + j < hijos.length ? hijos[i + j] : const SizedBox.shrink()),
                  ],
                ]),
              ),
            ],
          ],
        );
      });
}

class _Gpu extends StatelessWidget {
  const _Gpu({required this.g, required this.abiertos});
  final Gpu g;
  final List<Incidente> abiertos;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final t = g.temp;
    final carga = g.carga ?? 0;
    final mem = g.memTotalMB;
    return Tarjeta(
      etiqueta: Tx.tarjetaGrafica,
      child: Expanded(
        child: Recortado(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(g.nombre, style: TextStyle(color: p.t2, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 6),
            Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Valor(g.carga == null ? sinDato : g.carga!.round().toString(), uPct, tam: 24),
              const Spacer(),
              if (t != null) Valor(t.round().toString(), uGrados, tam: 18, color: _colorPorTemp(p, t, abiertos, metrica: Metrica.temperaturaGpu)),
            ]),
            const SizedBox(height: 6),
            _Barra(carga, _colorPorUso(p, carga)),
            const SizedBox(height: 4),
            FilaDato(Tx.puntoCaliente, g.caliente == null ? sinDato : grados(g.caliente!)),
            FilaDato(Tx.potencia, g.potencia == null ? sinDato : vatios(g.potencia!)),
            FilaDato(
                g.integrada ? Tx.memoriaCompartida : Tx.memoria,
                g.memUsadaMB == null
                    ? sinDato
                    : mem == null
                        ? gb(g.memUsadaMB! * (1 << 20))
                        : Tx.usadoDeTotal(f1(g.memUsadaMB! / 1024), gb(mem * (1 << 20)))),
            FilaDato(Tx.reloj, g.relojMHz == null ? sinDato : '${g.relojMHz!.round()} $uMhz'),
            FilaDato(
                Tx.ventilador,
                g.ventiladorRpm == null
                    ? sinDato
                    : g.ventiladorRpm! < 1
                        ? Tx.detenido
                        : '${g.ventiladorRpm!.round()} $uRpm'),
          ]),
        ),
      ),
    );
  }
}

class _Bateria extends StatelessWidget {
  const _Bateria({required this.m});
  final Muestra m;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final pc = m.batPct.toDouble();
    // Batería baja es advertencia: ninguna regla abre un incidente crítico por ella.
    final col = pc < 40 ? p.warn : p.ok;
    final estado = !m.enchufada
        ? Pildora(Tx.descargando, nivel: Nivel.advertencia)
        : Pildora(pc >= 100 ? Tx.enchufada : Tx.cargando);
    final llena = (m.batWh != null && pc > 0) ? m.batWh! / (pc / 100) : null;
    final diseno = m.batDisenoWh ?? ((llena != null && m.batDesgaste != null && m.batDesgaste! < 100) ? llena / (1 - m.batDesgaste! / 100) : null);
    final tasa = m.enchufada ? m.batTasaCarga : m.batTasaDescarga;
    final leyenda = !m.enchufada && m.batSeg > 0 ? duracion(Duration(seconds: m.batSeg)) : (pc >= 100 ? Tx.completa : Tx.cargando.toLowerCase());
    return Tarjeta(
      etiqueta: Tx.bateria,
      accesorio: estado,
      child: Expanded(
        child: Recortado(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(
              child: SizedBox(
                width: 92,
                height: 92,
                child: CustomPaint(
                  painter: _Anillo(pc / 100, col, p.ln),
                  child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Valor(pc.round().toString(), uPct, tam: 20),
                      Text(leyenda, style: TextStyle(color: p.t2, fontSize: 11)),
                    ]),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            FilaDato(m.enchufada ? (pc >= 100 ? Tx.carga : Tx.cargando) : Tx.consumo, tasa == null ? sinDato : vatios(tasa)),
            FilaDato(Tx.capacidad, llena == null ? sinDato : diseno == null ? '${f1(llena)} $uWh' : '${f1(llena)} / ${diseno.round()} $uWh'),
            FilaDato(Tx.salud, m.batDesgaste == null ? sinDato : pct(100 - m.batDesgaste!),
                color: m.batDesgaste != null && m.batDesgaste! > 30 ? p.warn : null),
            FilaDato(Tx.desgaste, m.batDesgaste == null ? sinDato : '${f1(m.batDesgaste!)} $uPct'),
            FilaDato(Tx.ciclos, m.batCiclos == null ? Tx.noInformado : '${m.batCiclos}'),
          ]),
        ),
      ),
    );
  }
}

class _Anillo extends CustomPainter {
  _Anillo(this.f, this.color, this.pista);
  final double f;
  final Color color, pista;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(4, 4, size.width - 8, size.height - 8);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(r, 0, math.pi * 2, false, base..color = pista);
    canvas.drawArc(r, -math.pi / 2, math.pi * 2 * f.clamp(0.0, 1.0), false, base..color = color);
  }

  @override
  bool shouldRepaint(_Anillo o) => o.f != f || o.color != color || o.pista != pista;
}
