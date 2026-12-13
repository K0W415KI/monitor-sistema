// Sección Resumen (spec §7.1): franja de estado, cuatro tarjetas, últimos 15 minutos y mayor consumo.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../estado.dart';
import '../formato.dart';
import '../graficos.dart';
import '../incidentes.dart';
import '../inteligencia/cargas_conocidas.dart';
import '../modelo.dart';
import '../paleta.dart';
import '../reglas.dart';
import '../textos.dart';
import 'comunes.dart';
import 'marco.dart';

class Resumen extends StatelessWidget {
  const Resumen({super.key, required this.estado, required this.anim});

  final EstadoApp estado;

  /// Animación de deslizamiento (Cuadros) que posee la app.
  final ValueListenable<double> anim;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: estado,
        builder: (context, _) {
          final m = estado.muestra;
          if (m == null) return Center(child: Text(Tx.leyendo, style: TextStyle(fontSize: 12, color: context.p.t2)));
          final compacto = ModoMarco.de(context) == ModoMarco.compacto;
          final inc = _principal(estado.incidentes);
          final alto = compacto ? 56.0 : 96.0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (inc != null) ...[_Franja(inc: inc, estado: estado), const SizedBox(height: 10)],
              SizedBox(height: alto, child: _Tarjetas(estado: estado, m: m, anim: anim, compacto: compacto)),
              const SizedBox(height: 10),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 7, child: _Ultimos15(estado: estado, inc: inc, anim: anim)),
                    const SizedBox(width: 10),
                    Expanded(flex: 5, child: _MayorConsumo(m: m, inc: inc, aumento: estado.enAumento)),
                  ],
                ),
              ),
            ],
          );
        },
      );
}

/// El incidente de mayor nivel (el primero si empatan).
Incidente? _principal(List<Incidente> l) {
  Incidente? r;
  for (final i in l) {
    if (r == null || i.nivel.index > r.nivel.index) r = i;
  }
  return r;
}

class _Franja extends StatelessWidget {
  const _Franja({required this.inc, required this.estado});
  final Incidente inc;
  final EstadoApp estado;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final aviso = tituloYDato(inc);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(color: p.s1, border: Border.all(color: p.bordeAviso), borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Pildora(textoNivel(inc.nivel), nivel: inc.nivel),
          const SizedBox(width: 12),
          Expanded(
            child: Text(aviso, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.tx)),
          ),
          const SizedBox(width: 12),
          Boton(Tx.verDetalles, tipo: TipoBoton.principal, onTap: () => estado.verIncidente(inc.id)),
        ],
      ),
    );
  }
}

class _Tarjetas extends StatelessWidget {
  const _Tarjetas({required this.estado, required this.m, required this.anim, required this.compacto});
  final EstadoApp estado;
  final Muestra m;
  final ValueListenable<double> anim;
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    final h = estado.historial;
    final pot = h.pot.maximo(60);
    final tarjetas = [
      _Kpi(etiqueta: Tx.cpu, serie: h.cpu, valor: m.cpu, numero: m.cpu.round().toString(), unidad: uPct, nivel: nivelDe(Metrica.cpu, m.cpu), lo: 0, hi: 100, anim: anim, compacto: compacto),
      _Kpi(etiqueta: Tx.memoria, serie: h.ram, valor: m.ramPct, numero: m.ramPct.round().toString(), unidad: uPct, nivel: nivelDe(Metrica.memoria, m.ramPct), lo: 0, hi: 100, anim: anim, compacto: compacto),
      _Kpi(
          etiqueta: Tx.temperatura,
          serie: h.temp,
          valor: m.cpuTemp,
          numero: m.cpuTemp?.round().toString() ?? '',
          unidad: uGrados,
          nivel: m.cpuTemp == null ? null : nivelDe(Metrica.temperatura, m.cpuTemp!),
          lo: 30,
          hi: 100,
          anim: anim,
          compacto: compacto,
          sinDato: _SinTemperatura(presion: m.presion, sinSenal: m.sinSenalTermica, compacto: compacto, alVer: () => estado.ir(Seccion.ajustes))),
      _Kpi(
          etiqueta: Tx.potencia,
          serie: h.pot,
          valor: m.potencia,
          numero: m.potencia == null ? '' : f1(m.potencia!),
          unidad: uVatios,
          lo: 0,
          hi: pot.isNaN ? 20 : (pot * 1.25).clamp(20, 400).toDouble(),
          anim: anim,
          compacto: compacto,
          sinDato: _SinPotencia(compacto: compacto)),
      if (m.gpu != null) _KpiGpu(g: m.gpu!, serie: h.gpu, abiertos: estado.incidentes, anim: anim, compacto: compacto, alVer: estado.verEquipo),
    ];
    // Con cinco tarjetas, la de Temperatura sin grados (texto y «Ver cómo») recibe 3/2 del ancho de las otras: así
    // conserva el ancho que tenía con cuatro.
    final anchaTemp = m.gpu != null && m.cpuTemp == null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < tarjetas.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(flex: anchaTemp && i == 2 ? 3 : 2, child: tarjetas[i]),
        ],
      ],
    );
  }
}

class _Kpi extends StatelessWidget {
  const _Kpi({
    required this.etiqueta,
    required this.serie,
    required this.valor,
    required this.numero,
    required this.unidad,
    this.nivel,
    required this.lo,
    required this.hi,
    required this.anim,
    required this.compacto,
    this.sinDato,
  });

  final String etiqueta, numero, unidad;
  final Serie serie;
  final double? valor;
  final Nivel? nivel;
  final double lo, hi;
  final ValueListenable<double> anim;
  final bool compacto;

  /// Qué se muestra cuando no hay valor.
  final Widget? sinDato;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final pad = compacto ? const EdgeInsets.fromLTRB(12, 5, 12, 3) : const EdgeInsets.fromLTRB(12, 10, 12, 10);
    if (valor == null) {
      return Tarjeta(
        etiqueta: etiqueta,
        padding: compacto ? pad : const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Expanded(child: sinDato ?? const SizedBox.shrink()),
      );
    }
    final color = nivel == null ? null : p.warn;
    return Tarjeta(
      etiqueta: etiqueta,
      padding: pad,
      child: Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Valor(numero, unidad, tam: compacto ? 16 : 20, color: color),
            if (!compacto)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: serie.largo < 2
                      ? const SizedBox.expand()
                      : Grafico(
                          datos: serie.ventana(60).$1,
                          total: 61,
                          version: serie.version,
                          lo: lo,
                          hi: hi,
                          linea: color ?? p.chart,
                          grilla: p.ln,
                          texto: p.t3,
                          anim: anim,
                          ejes: false,
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Tarjeta gráfica: carga con su gráfico del último minuto, grados en la línea de la etiqueta y memoria al lado de la
/// carga. Se pulsa (o Enter con el foco) para ver el detalle en Rendimiento › Equipo.
class _KpiGpu extends StatefulWidget {
  const _KpiGpu({required this.g, required this.serie, required this.abiertos, required this.anim, required this.compacto, required this.alVer});
  final Gpu g;
  final Serie serie;
  final List<Incidente> abiertos;
  final ValueListenable<double> anim;
  final bool compacto;
  final VoidCallback alVer;

  @override
  State<_KpiGpu> createState() => _KpiGpuEstado();
}

class _KpiGpuEstado extends State<_KpiGpu> {
  bool _resaltada = false;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final g = widget.g, compacto = widget.compacto;
    final carga = g.carga;
    final t = g.temp;
    final nivelT = t == null ? null : nivelBarra(Metrica.temperaturaGpu, t, widget.abiertos);
    final nivelC = carga == null ? null : nivelDe(Metrica.cpu, carga);
    final memTotal = g.memTotalMB;
    final memoria = g.memUsadaMB == null || memTotal == null || compacto
        ? null
        : '${f1(g.memUsadaMB! / 1024)} / ${(memTotal / 1024).round()} $uGb';
    final pad = compacto ? const EdgeInsets.fromLTRB(12, 5, 12, 3) : const EdgeInsets.fromLTRB(12, 10, 12, 10);
    final tarjeta = Tarjeta(
      etiqueta: compacto ? Tx.gpu : Tx.tarjetaGrafica,
      borde: _resaltada ? p.t3 : null,
      padding: pad,
      accesorio: t == null
          ? null
          : Text(grados(t),
              maxLines: 1,
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: nivelT == null ? p.tx : colorDeNivel(p, nivelT),
                  fontFeatures: tabulares)),
      child: Expanded(
        child: carga == null
            ? Text(Tx.sinCargaGrafica, maxLines: compacto ? 1 : 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.t2))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                    Valor(carga.round().toString(), uPct, tam: compacto ? 16 : 20, color: nivelC == null ? null : p.warn),
                    if (memoria != null) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(memoria,
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: p.t2, fontFeatures: tabulares)),
                      ),
                    ],
                  ]),
                  if (!compacto)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: widget.serie.largo < 2
                            ? const SizedBox.expand()
                            : Grafico(
                                datos: widget.serie.ventana(60).$1,
                                total: 61,
                                version: widget.serie.version,
                                lo: 0,
                                hi: 100,
                                linea: nivelC == null ? p.chart : p.warn,
                                grilla: p.ln,
                                texto: p.t3,
                                anim: widget.anim,
                                ejes: false,
                              ),
                      ),
                    ),
                ],
              ),
      ),
    );
    return Semantics(
      button: true,
      label: Tx.verTarjetaGrafica,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _resaltada = v),
        onShowFocusHighlight: (v) => setState(() => _resaltada = v),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.alVer())},
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.alVer, child: tarjeta),
      ),
    );
  }
}

/// Temperatura sin dato: la presión térmica deducida del límite de rendimiento, qué falta y un botón que lleva a Ajustes
/// (PawnIO o HWiNFO abierto).
class _SinTemperatura extends StatelessWidget {
  const _SinTemperatura({required this.presion, required this.sinSenal, required this.compacto, required this.alVer});
  final Presion presion;
  final bool sinSenal;
  final bool compacto;
  final VoidCallback alVer;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final (texto, color) = sinSenal ? (Tx.sinDatos, p.t2) : switch (presion) {
      Presion.normal => (Tx.presionNormal, p.tx),
      Presion.elevada => (Tx.presionElevada, p.warn),
      Presion.frenando => (Tx.presionFrenando, p.warn),
    };
    // El valor primero: si algo se corta es el detalle; en compacto, sólo el valor.
    final estado = Text.rich(
      TextSpan(children: [
        TextSpan(text: texto, style: TextStyle(fontSize: 11, height: 1.1, fontWeight: FontWeight.w700, color: color)),
        if (!compacto) TextSpan(text: '$sepPunto${Tx.presionTermicaDetalle}', style: TextStyle(fontSize: 11, height: 1.1, color: p.t2)),
      ]),
      // Fuera de compacto puede pasar a dos líneas (a 1100 × 720 no entra en una junto a «Ver cómo»).
      maxLines: compacto ? 1 : 2,
      overflow: TextOverflow.ellipsis,
    );
    // Fuera de compacto hay alto para dos líneas: en una sola, con «Ver cómo» al lado, se cortaba con «…».
    final titulo = Text(Tx.sinTemperaturaCpu, maxLines: compacto ? 1 : 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, height: 1.1, fontWeight: FontWeight.w600, color: p.t2));
    return Row(children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [estado, titulo])),
      const SizedBox(width: 6),
      Boton(Tx.verComo, onTap: alVer),
    ]);
  }
}

class _SinPotencia extends StatelessWidget {
  const _SinPotencia({required this.compacto});
  final bool compacto;

  @override
  Widget build(BuildContext context) => Text(Tx.sinPotencia,
      maxLines: compacto ? 1 : 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: context.p.t2));
}

class _Ultimos15 extends StatelessWidget {
  const _Ultimos15({required this.estado, required this.inc, required this.anim});
  final EstadoApp estado;
  final Incidente? inc;
  final ValueListenable<double> anim;

  static const _n = 450; // 15 min a 2 s

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final h = estado.historial;
    // Serie del recurso del incidente en warn; la otra, en chart. Sin incidente, CPU y memoria.
    // Los incidentes de disco (espacio, saludDisco) no tienen serie propia: muestran el gráfico por defecto, CPU y memoria.
    // Un incidente de potencia resalta la potencia, en W (máximo de la ventana × 1,25, entre 20 y 400).
    final vatios = inc?.medida == MedidaSerie.vatios && !h.pot.vacia;
    // Sin incidente, la segunda línea es la GPU cuando estuvo claramente más cargada que la CPU en la ventana.
    final maxGpu = h.gpu.maximo(_n), maxCpu = h.cpu.maximo(_n);
    final conGpu = !maxGpu.isNaN && maxGpu >= 20 && (maxCpu.isNaN || maxGpu > maxCpu + 10);
    final (String id, Serie principal, Color c1, String n1, Serie? segunda, Color? c2, String? n2, double lo) = switch (inc?.tipo) {
      _ when vatios => ('pot', h.pot, p.warn, Tx.potencia, null, null, null, 0.0),
      TipoIncidente.memoria || TipoIncidente.fuga => ('ram', h.ram, p.warn, Tx.memoria, h.cpu, p.chart, Tx.cpu, 0.0),
      TipoIncidente.cpu => ('cpu', h.cpu, p.warn, Tx.cpu, h.ram, p.chart, Tx.memoria, 0.0),
      TipoIncidente.temperatura when !h.temp.vacia => ('temp', h.temp, p.warn, Tx.tempCpu, null, null, null, 30.0),
      _ when conGpu => ('defecto-gpu', h.ram, p.chart, Tx.memoria, h.gpu, p.t3, Tx.gpu, 0.0),
      _ => ('defecto', h.ram, p.chart, Tx.memoria, h.cpu, p.t3, Tx.cpu, 0.0),
    };
    final v1 = principal.ventana(_n), v2 = segunda?.ventana(_n);
    final maxPot = vatios ? h.pot.maximo(_n) : double.nan;
    final hi = vatios ? (maxPot.isNaN ? 20.0 : (maxPot * 1.25).clamp(20.0, 400.0)) : 100.0;
    return Tarjeta(
      etiqueta: Tx.ultimos15,
      accesorio: principal.largo < minimoGrafico ? null : _Leyenda([(n1, c1), if (n2 != null && c2 != null) (n2, c2)]),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Expanded(
        child: principal.largo < minimoGrafico
            ? Center(child: Text(Tx.juntandoDatos, style: TextStyle(fontSize: 12, color: p.t3)))
            : Grafico(
                // Otra serie, otro caché: ram y cpu comparten versión y el trazado viejo se reutilizaría.
                key: ValueKey(id),
                datos: v1.$1,
                total: v1.$2,
                version: principal.version,
                lo: lo,
                hi: hi,
                linea: c1,
                datos2: v2?.$1,
                linea2: c2,
                grilla: p.ln,
                texto: p.t3,
                critico: p.crit,
                anim: anim,
                desliza: false,
                izquierda: Tx.hace15,
              ),
      ),
    );
  }
}

/// Nombre y color de cada línea del gráfico, en la línea de la etiqueta.
class _Leyenda extends StatelessWidget {
  const _Leyenda(this.items);
  final List<(String, Color)> items;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final (i, (nombre, color)) in items.indexed) ...[
        if (i > 0) const SizedBox(width: 10),
        Container(width: 10, height: 2, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(1))),
        const SizedBox(width: 4),
        Text(nombre, maxLines: 1, style: TextStyle(fontSize: 10.5, color: p.t2)),
      ],
    ]);
  }
}

class _MayorConsumo extends StatelessWidget {
  const _MayorConsumo({required this.m, required this.inc, required this.aumento});
  final Muestra m;
  final Incidente? inc;

  /// Claves de las apps en aumento según el proveedor.
  final Set<String> aumento;

  static const _alto = 32.0;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final porMemoria = inc?.tipo == TipoIncidente.memoria || inc?.tipo == TipoIncidente.fuga;
    // Por app (nombre visible); sin apps en la muestra, los procesos sueltos de topCpu/topMem.
    final List<(String, String, bool)> filas;
    if (m.apps.isNotEmpty) {
      final apps = [...m.apps]..sort((a, b) => porMemoria ? b.privBytes.compareTo(a.privBytes) : b.cpuPct.compareTo(a.cpuPct));
      filas = [for (final a in apps.take(5)) (nombreVisible(a.nombre), porMemoria ? gb(a.privBytes) : pct(a.cpuPct), aumento.contains(a.clave))];
    } else {
      filas = porMemoria ? [for (final (n, _, b) in m.topMem.take(5)) (n, gb(b), false)] : [for (final (n, _, v) in m.topCpu.take(5)) (n, pct(v), false)];
    }
    return Tarjeta(
      etiqueta: Tx.mayorConsumo,
      child: Expanded(
        child: LayoutBuilder(builder: (context, caja) {
          final caben = caja.maxHeight.isFinite ? (caja.maxHeight / _alto).floor() : filas.length;
          final visibles = filas.take(caben < 0 ? 0 : caben).toList();
          return ClipRect(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (nombre, valor, enAumento) in visibles)
                  Container(
                    height: _alto,
                    decoration: BoxDecoration(border: Border(top: BorderSide(color: p.ln))),
                    child: Row(
                      children: [
                        Expanded(child: Text(nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.tx))),
                        const SizedBox(width: 8),
                        if (enAumento)
                          Text.rich(
                            TextSpan(children: [
                              TextSpan(text: '$valor$sepPunto', style: TextStyle(color: p.t2)),
                              TextSpan(text: Tx.enAumento, style: TextStyle(color: p.warn)),
                            ]),
                            maxLines: 1,
                            style: TextStyle(fontSize: 12, fontFeatures: tabulares),
                          )
                        else
                          Text(valor, maxLines: 1, style: TextStyle(fontSize: 12, color: p.t2, fontFeatures: tabulares)),
                      ],
                    ),
                  ),
              ],
            ),
          );
        }),
      ),
    );
  }
}
