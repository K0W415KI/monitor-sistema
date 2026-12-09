// Sección Disco, tanda 1 (spec §7.4): tarjetas del disco elegido, incidentes y lista de discos.
import 'package:material_ui/material_ui.dart';

import '../estado.dart';
import '../formato.dart';
import '../incidentes.dart';
import '../modelo.dart';
import '../paleta.dart';
import '../reglas.dart';
import '../textos.dart';
import 'barra_inferior.dart';
import 'comunes.dart';
import 'rendimiento.dart' show textoConfianza;

class DiscoPantalla extends StatefulWidget {
  const DiscoPantalla({super.key, required this.estado, this.onAbrirUri});

  final EstadoApp estado;

  /// Abre una dirección del sistema (p. ej. `ms-settings:storagesense`).
  final void Function(String uri)? onAbrirUri;

  @override
  State<DiscoPantalla> createState() => _DiscoPantallaEstado();
}

/// Letra o nombre con que se identifica un disco en los incidentes.
String _unidadDe(Disco d) => d.letras.isEmpty ? d.nombre : d.letras.first;

String _etiquetaDe(Disco d) => d.letras.isNotEmpty ? d.unidades : d.nombre;

class _DiscoPantallaEstado extends State<DiscoPantalla> {
  /// Nombre del disco elegido; null = el de sistema.
  String? _nombre;

  /// Último «Ver detalles» atendido (EstadoApp.pedidoVer).
  int _pedidoVisto = -1;

  /// Un «Ver detalles» de un incidente de disco elige ese disco.
  void _atenderPedido(List<Disco> ds) {
    final e = widget.estado;
    if (e.pedidoVer == _pedidoVisto) return;
    _pedidoVisto = e.pedidoVer;
    final inc = e.incidentes.where((i) => i.id == e.incidenteSeleccionado).firstOrNull;
    if (inc == null || inc.unidad == null || seccionDe(inc.tipo) != Seccion.disco) return;
    final d = ds.where((d) => _unidadDe(d) == inc.unidad).firstOrNull;
    if (d != null) _nombre = d.nombre;
  }

  Disco? _elegido(List<Disco> ds, Muestra m) {
    if (ds.isEmpty) return null;
    for (final d in ds) {
      if (d.nombre == _nombre) return d;
    }
    return BarraInferior.discoDeSistema(m);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.estado,
        builder: (context, _) {
          final p = context.p;
          final m = widget.estado.muestra;
          final ds = m?.discos ?? const <Disco>[];
          _atenderPedido(ds);
          final sel = m == null ? null : _elegido(ds, m);
          if (m == null || sel == null) {
            return Center(child: Text(Tx.sinDiscos, style: TextStyle(fontSize: 12, color: p.t2)));
          }
          final idx = ds.indexOf(sel);
          final propios = [for (final i in widget.estado.incidentes) if (seccionDe(i.tipo) == Seccion.disco) i];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Text(Tx.disco, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: p.tx)),
                const SizedBox(width: 10),
                Flexible(
                  child: Text([sel.nombre, Tx.busDisco(sel.bus)].where((t) => t.isNotEmpty).join(sepPunto),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.t2)),
                ),
                if (ds.length > 1) ...[
                  const SizedBox(width: 14),
                  Expanded(
                    child: _SelectorDisco(
                      etiquetas: [for (final d in ds) _etiquetaDe(d)],
                      idx: idx,
                      onCambio: (i) => setState(() => _nombre = ds[i].nombre),
                    ),
                  ),
                ],
              ]),
              const SizedBox(height: 10),
              _Tarjetas(d: sel, abiertos: widget.estado.incidentes),
              if (propios.isNotEmpty) ...[
                const SizedBox(height: 10),
                _Incidentes(estado: widget.estado, lista: propios, onAbrirUri: widget.onAbrirUri),
              ],
              const SizedBox(height: 10),
              Expanded(
                child: Tarjeta(
                  child: Expanded(
                    child: TablaPaginada(
                      columnas: [Tx.disco, Tx.unidades, Tx.uso, Tx.libre, Tx.salud],
                      derecha: const {3},
                      filas: [
                        for (final d in ds) _fila(p, d, activo: identical(d, sel), alTocar: () => setState(() => _nombre = d.nombre)),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );

  List<Widget> _fila(Paleta p, Disco d, {required bool activo, required VoidCallback alTocar}) {
    Widget celda(Widget w, {bool derecha = false}) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: alTocar,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: SizedBox(
              width: double.infinity,
              height: 28,
              child: Align(alignment: derecha ? Alignment.centerRight : Alignment.centerLeft, child: w),
            ),
          ),
        );
    final mal = d.fallo || d.adv;
    final uso = d.usoPct;
    final colorUso = switch (nivelBarra(Metrica.espacio, uso, widget.estado.incidentes, unidad: _unidadDe(d))) {
      Nivel.critico => p.crit,
      Nivel.advertencia => p.warn,
      _ => p.ac,
    };
    return [
      celda(Text(d.nombre, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: activo ? p.tx : p.t2))),
      celda(Text(d.letras.isEmpty ? sinDato : d.unidades)),
      celda(d.total > 0
          ? Row(children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                      value: (uso / 100).clamp(0.0, 1.0), minHeight: 6, backgroundColor: p.s2, color: colorUso),
                ),
              ),
              const SizedBox(width: 6),
              Text(pct(uso)),
            ])
          : Text(sinDato)),
      celda(Text(d.total > 0 ? gb(d.libre) : sinDato), derecha: true),
      celda(mal ? const Pildora(Tx.saludRevisar, nivel: Nivel.critico) : const Text(Tx.saludCorrecta)),
    ];
  }
}

/// Selector de unidad sin scroll: muestra las que entran y un «+N» que pasa a la siguiente.
class _SelectorDisco extends StatelessWidget {
  const _SelectorDisco({required this.etiquetas, required this.idx, required this.onCambio});
  final List<String> etiquetas;

  static String _corta(String t) => t.length > 16 ? '${t.substring(0, 15)}…' : t;
  final int idx;
  final ValueChanged<int> onCambio;

  /// Ancho real de un segmento de [Segmentado] (texto de 11 px, relleno de 10 + 2 de separación).
  static double _ancho(String t, TextScaler escala) {
    final tp = TextPainter(text: TextSpan(text: t, style: const TextStyle(fontSize: 11)), textDirection: TextDirection.ltr, textScaler: escala, maxLines: 1)..layout();
    return tp.width + 22;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, caja) {
        final etiquetas = [for (final e in this.etiquetas) _corta(e)];
        final n = etiquetas.length;
        var k = n;
        final escala = MediaQuery.textScalerOf(context);
        double suma(int a, int b) => [for (var i = a; i < b; i++) _ancho(etiquetas[i], escala)].fold(0.0, (x, y) => x + y);
        // Se reserva lugar para el «+N» apenas no entran todas.
        if (suma(0, n) + 8 > caja.maxWidth) {
          k = 0; // si no entra ni una etiqueta con el «+N», queda sólo el «+N»
          while (k < n && suma(0, k + 1) + _ancho('+$n', escala) + 8 <= caja.maxWidth) {
            k++;
          }
        }
        final desde = k == 0 ? 0 : (idx < k ? 0 : idx - k + 1);
        final hasta = k == 0 ? 0 : (desde + k).clamp(0, n);
        return Align(
          alignment: Alignment.centerLeft,
          child: ClipRect(
            child: Segmentado<int>(
              opciones: [
                for (var i = desde; i < hasta; i++) (i, etiquetas[i]),
                if (hasta - desde < n) (-1, '+${n - (hasta - desde)}'),
              ],
              valor: idx,
              onCambio: (i) => onCambio(i < 0 ? (idx + 1) % n : i),
            ),
          ),
        );
      });
}

/// Libre, Salud y, si hay rendimiento del disco, Actividad y Latencia.
class _Tarjetas extends StatelessWidget {
  const _Tarjetas({required this.d, required this.abiertos});
  final Disco d;
  final List<Incidente> abiertos;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final tieneEspacio = d.total > 0;
    final nivel = nivelBarra(Metrica.espacio, d.usoPct, abiertos, unidad: _unidadDe(d));
    final colorLibre = switch (nivel) {
      Nivel.critico => p.crit,
      Nivel.advertencia => p.warn,
      _ => p.tx,
    };
    // Rojo sólo con el incidente crítico de salud (fallo o advertencia SMART); poca vida restante es advertencia.
    final colorSalud = d.fallo || d.adv ? p.crit : (d.vida != null && d.vida! < 20 ? p.warn : p.tx);
    final subSalud = [
      if (d.temp != null) grados(d.temp!),
      if (d.escritoGB != null) Tx.escritos('${f1(d.escritoGB! / 1000)} $uTb'),
    ].join(sepPunto);
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: _TarjetaValor(
            etiqueta: Tx.libre,
            valor: tieneEspacio ? Valor(f1(d.libre / (1 << 30)), uGb, color: colorLibre) : Valor(sinDato, '', color: p.t3),
            sub: tieneEspacio ? Tx.deTotalUsado(gb(d.total, dec: 0), pct(d.usoPct)) : Tx.sinUnidad,
            borde: nivel == Nivel.critico ? p.crit : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _TarjetaValor(
            etiqueta: Tx.salud,
            valor: d.vida != null ? Valor('${d.vida!.round()}', uPct, color: colorSalud) : Valor(sinDato, '', color: p.t3),
            sub: subSalud,
            borde: d.fallo || d.adv ? p.crit : null,
          ),
        ),
        // Actividad y latencia llegan juntas del rendimiento del disco (IOCTL_DISK_PERFORMANCE).
        if (d.actividad != null) ...[
          const SizedBox(width: 10),
          Expanded(child: _TarjetaValor(etiqueta: Tx.actividad, valor: Valor('${d.actividad!.round()}', uPct), sub: '')),
        ],
        if (d.latenciaMs != null) ...[
          const SizedBox(width: 10),
          Expanded(child: _TarjetaValor(etiqueta: Tx.latencia, valor: Valor(cifraMs(d.latenciaMs!), uMs), sub: d.cola == null ? '' : Tx.enCola(d.cola!))),
        ],
      ]),
    );
  }
}

class _TarjetaValor extends StatelessWidget {
  const _TarjetaValor({required this.etiqueta, required this.valor, required this.sub, this.borde});
  final String etiqueta, sub;
  final Widget valor;
  final Color? borde;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Tarjeta(
      etiqueta: etiqueta,
      borde: borde,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        valor,
        if (sub.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.t3, fontFeatures: tabulares)),
          ),
      ]),
    );
  }
}

/// Detalle compacto de los incidentes de la sección (hasta dos filas).
class _Incidentes extends StatelessWidget {
  const _Incidentes({required this.estado, required this.lista, required this.onAbrirUri});
  final EstadoApp estado;
  final List<Incidente> lista;
  final void Function(String uri)? onAbrirUri;

  static const _maximo = 2;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final ahora = estado.reloj();
    final visibles = lista.take(_maximo).toList();
    final hayEspacio = lista.any((i) => i.tipo == TipoIncidente.espacio);
    return Tarjeta(
      etiqueta: Tx.incidentesN(lista.length),
      accesorio: hayEspacio
          ? Boton(Tx.abrirAlmacenamiento, onTap: onAbrirUri == null ? null : () => onAbrirUri!('ms-settings:storagesense'))
          : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final i in visibles) _fila(p, i, ahora),
        if (lista.length > _maximo)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(Tx.yMas(lista.length - _maximo), style: TextStyle(fontSize: 11, color: p.t3)),
          ),
      ]),
    );
  }

  Widget _fila(Paleta p, Incidente i, DateTime ahora) {
    final d = ahora.difference(i.desde);
    return SizedBox(
      height: 26,
      child: Row(children: [
        Pildora(textoNivel(i.nivel), nivel: i.nivel),
        const SizedBox(width: 10),
        Flexible(
          child: Text(i.dato.isEmpty ? i.titulo : '${i.titulo}$sepPunto${i.dato}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.tx)),
        ),
        const SizedBox(width: 10),
        Text(Tx.desde(horaCorta(i.desde), duracion(d.isNegative ? Duration.zero : d)),
            maxLines: 1, style: TextStyle(fontSize: 11, color: p.t2, fontFeatures: tabulares)),
        const SizedBox(width: 10),
        Text(Tx.confianza(textoConfianza(i.confianza)), maxLines: 1, style: TextStyle(fontSize: 11, color: p.t3)),
      ]),
    );
  }
}
