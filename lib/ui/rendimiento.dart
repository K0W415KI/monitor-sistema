// Sección Rendimiento (spec §7.2): Incidentes, Procesos y Equipo.
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../acciones/control.dart' show EnCurso;
import '../acciones/modelo.dart' show TipoAccion;
import '../acciones/pedidos.dart';
import '../estado.dart';
import '../formato.dart';
import '../graficos.dart';
import '../incidentes.dart';
import '../inteligencia/cargas_conocidas.dart';
import '../modelo.dart';
import '../paleta.dart';
import '../textos.dart';
import 'acciones.dart';
import 'comunes.dart';
import 'caracteristicas.dart';
import 'equipo.dart';
import 'marco.dart';

enum VistaRendimiento { incidentes, procesos, equipo, caracteristicas }

class Rendimiento extends StatefulWidget {
  const Rendimiento({super.key, required this.estado, required this.anim, this.datosEquipo = const DatosEquipo(), this.acciones});

  final EstadoApp estado;
  final DatosEquipo datosEquipo;

  /// Acciones sobre programas; null: la pantalla sólo muestra.
  final PedidosAcciones? acciones;

  /// Animación de deslizamiento (Cuadros) que posee la app.
  final ValueListenable<double> anim;

  @override
  State<Rendimiento> createState() => _RendimientoEstado();
}

class _RendimientoEstado extends State<Rendimiento> {
  late VistaRendimiento _vista;
  String? _idSel;
  int _ultimoPedido = 0;

  /// El botón principal de la tarjeta de acciones. Otro por cada tarjeta: el foco puesto en un programa no pasa solo a otro.
  FocusNode _focoAccion = FocusNode();
  Key? _tarjeta;

  FocusNode _focoDe(Incidente? i) {
    final tarjeta = i == null ? null : TarjetaAcciones.claveDe(i);
    if (tarjeta != _tarjeta) {
      final viejo = _focoAccion;
      _tarjeta = tarjeta;
      _focoAccion = FocusNode();
      WidgetsBinding.instance.addPostFrameCallback((_) => viejo.dispose());
    }
    return _focoAccion;
  }

  List<Incidente> get _propios => [for (final i in widget.estado.incidentes) if (seccionDe(i.tipo) == Seccion.rendimiento) i];

  @override
  void initState() {
    super.initState();
    widget.estado.addListener(_sincronizar);
    final propios = _propios;
    _ultimoPedido = widget.estado.pedidoVer;
    final sel = widget.estado.incidenteSeleccionado;
    if (widget.estado.tomarPedidoEquipo()) {
      _vista = VistaRendimiento.equipo;
    } else if (sel != null && propios.any((i) => i.id == sel)) {
      _idSel = sel;
      _vista = VistaRendimiento.incidentes;
    } else {
      _vista = propios.isNotEmpty ? VistaRendimiento.incidentes : VistaRendimiento.procesos;
    }
  }

  @override
  void didUpdateWidget(Rendimiento anterior) {
    super.didUpdateWidget(anterior);
    if (anterior.estado != widget.estado) {
      anterior.estado.removeListener(_sincronizar);
      widget.estado.addListener(_sincronizar);
      _ultimoPedido = widget.estado.pedidoVer;
    }
  }

  @override
  void dispose() {
    widget.estado.removeListener(_sincronizar);
    _focoAccion.dispose();
    super.dispose();
  }

  /// Un «Ver detalles» nuevo con la sección ya abierta lleva al incidente pedido, aunque sea el mismo de antes.
  void _sincronizar() {
    if (!mounted) return;
    if (widget.estado.pedidoVer == _ultimoPedido) return;
    _ultimoPedido = widget.estado.pedidoVer;
    if (widget.estado.tomarPedidoEquipo()) {
      setState(() => _vista = VistaRendimiento.equipo);
      return;
    }
    final pedido = widget.estado.incidenteSeleccionado;
    if (pedido != null && _propios.any((i) => i.id == pedido)) {
      setState(() {
        _idSel = pedido;
        _vista = VistaRendimiento.incidentes;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([widget.estado, widget.acciones]),
        builder: (context, _) {
          final e = widget.estado;
          final propios = _propios;
          final acciones = widget.acciones;
          final elegido = propios.isEmpty ? null : propios.firstWhere((i) => i.id == _idSel, orElse: () => propios.first);
          final foco = _focoDe(elegido);
          final m = e.muestra;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Segmentado<VistaRendimiento>(
                  opciones: [
                    (VistaRendimiento.incidentes, Tx.incidentesN(propios.length)),
                    (VistaRendimiento.procesos, Tx.procesos),
                    (VistaRendimiento.equipo, Tx.equipo),
                    (VistaRendimiento.caracteristicas, Tx.caracteristicas),
                  ],
                  valor: _vista,
                  onCambio: (v) => setState(() => _vista = v),
                ),
              ),
              const SizedBox(height: 10),
              if (acciones != null)
                LineaEnCurso(
                  pedidos: acciones,
                  focoTarjeta: foco,
                  enTarjeta: _vista == VistaRendimiento.incidentes ? elegido?.objetivo?.clave : null,
                  abajo: ModoMarco.de(context) == ModoMarco.compacto ? 8 : 10,
                ),
              Expanded(
                child: switch (_vista) {
                  VistaRendimiento.incidentes => _Incidentes(
                      estado: e,
                      lista: propios,
                      elegido: elegido,
                      acciones: acciones,
                      focoAccion: foco,
                      anim: widget.anim,
                      alElegir: (id) => setState(() => _idSel = id),
                    ),
                  VistaRendimiento.procesos => m == null ? const SizedBox.shrink() : _Procesos(
                          m: m,
                          aumento: e.enAumento,
                          enCurso: {for (final x in acciones?.control.enCurso ?? const <EnCurso>[]) x.clave: x.tipo},
                        ),
                  VistaRendimiento.equipo => m == null ? const SizedBox.shrink() : Equipo(m: m, compacto: ModoMarco.de(context) == ModoMarco.compacto, abiertos: e.incidentes),
                  VistaRendimiento.caracteristicas => m == null ? const SizedBox.shrink() : Caracteristicas(m: m, datos: widget.datosEquipo),
                },
              ),
            ],
          );
        },
      );
}

// ---------- Incidentes ----------

class _Incidentes extends StatelessWidget {
  const _Incidentes({required this.estado, required this.lista, required this.elegido, required this.acciones, required this.focoAccion, required this.anim, required this.alElegir});

  final EstadoApp estado;
  final List<Incidente> lista;
  final Incidente? elegido;
  final PedidosAcciones? acciones;
  final FocusNode focoAccion;
  final ValueListenable<double> anim;
  final ValueChanged<String> alElegir;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final inc = elegido;
    if (inc == null) {
      return Center(child: Text(Tx.sinIncidentes, style: TextStyle(fontSize: 12, color: p.t2)));
    }
    final ahora = estado.reloj();
    final desde = Tx.desde(horaCorta(inc.desde), duracion(ahora.difference(inc.desde).isNegative ? Duration.zero : ahora.difference(inc.desde)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (lista.length > 1) ...[
          _ListaIncidentes(lista: lista, ahora: ahora, idSel: inc.id, alElegir: alElegir),
          const SizedBox(height: 8),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Pildora(textoNivel(inc.nivel), nivel: inc.nivel),
            const SizedBox(width: 10),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Flexible(child: Text(inc.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: p.tx))),
                const SizedBox(width: 10),
                Text(desde, maxLines: 1, style: TextStyle(fontSize: 12, color: p.t2, fontFeatures: tabulares)),
              ]),
            ),
            const SizedBox(width: 10),
            Text(Tx.confianza(textoConfianza(inc.confianza)), style: TextStyle(fontSize: 11, color: p.t3)),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: CustomMultiChildLayout(delegate: _Reparto(), children: [
            LayoutId(
              id: _Parte.tarjetas,
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(flex: 13, child: _Causa(inc: inc, m: estado.muestra)),
                  if (acciones case final a?) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 10,
                      child: TarjetaAcciones(
                        key: TarjetaAcciones.claveDe(inc),
                        inc: inc,
                        pedidos: a,
                        foco: focoAccion,
                      ),
                    ),
                  ],
                ]),
              ),
            ),
            LayoutId(
              id: _Parte.detalle,
              child: LayoutBuilder(
                  builder: (_, caja) => caja.maxHeight == 0 ? const SizedBox.shrink() : _Detalle(inc: inc, anim: anim)),
            ),
          ]),
        ),
      ],
    );
  }
}

enum _Parte { tarjetas, detalle }

/// Arriba la causa y las acciones, con el alto que pidan; el gráfico ocupa el resto, y si queda muy poco no se muestra.
class _Reparto extends MultiChildLayoutDelegate {
  static const _separacion = 10.0, _minDetalle = 80.0;

  @override
  void performLayout(Size size) {
    final alto = layoutChild(_Parte.tarjetas, BoxConstraints(minWidth: size.width, maxWidth: size.width, maxHeight: size.height)).height;
    positionChild(_Parte.tarjetas, Offset.zero);
    final resto = math.max(0.0, size.height - alto - _separacion);
    layoutChild(_Parte.detalle, BoxConstraints.tight(Size(size.width, resto < _minDetalle ? 0 : resto)));
    positionChild(_Parte.detalle, Offset(0, size.height - (resto < _minDetalle ? 0 : resto)));
  }

  @override
  bool shouldRelayout(_Reparto anterior) => false;
}

/// Hasta 3 filas fijas; si hay más, una fila «y N más» que pasa a las siguientes (sin scroll).
class _ListaIncidentes extends StatefulWidget {
  const _ListaIncidentes({required this.lista, required this.ahora, required this.idSel, required this.alElegir});
  final List<Incidente> lista;
  final DateTime ahora;
  final String idSel;
  final ValueChanged<String> alElegir;

  @override
  State<_ListaIncidentes> createState() => _ListaIncidentesEstado();
}

class _ListaIncidentesEstado extends State<_ListaIncidentes> {
  static const _filas = 3;
  // Con «y N más» quedan 2 incidentes y la fila de paso.
  static const _porPagina = _filas - 1;
  int _desde = 0;

  @override
  void initState() {
    super.initState();
    _mostrarElegido();
  }

  @override
  void didUpdateWidget(_ListaIncidentes anterior) {
    super.didUpdateWidget(anterior);
    final mismos = anterior.lista.length == widget.lista.length &&
        [for (var i = 0; i < widget.lista.length; i++) anterior.lista[i].id == widget.lista[i].id].every((b) => b);
    // La regla «el elegido se ve» sólo corre cuando cambia la elección o la lista, no en cada cuadro.
    if (anterior.idSel != widget.idSel || !mismos) _mostrarElegido();
  }

  void _mostrarElegido() {
    final n = widget.lista.length;
    if (n <= _filas) {
      _desde = 0;
      return;
    }
    _desde = _desde.clamp(0, n - 1);
    final i = widget.lista.indexWhere((x) => x.id == widget.idSel);
    if (i >= 0 && (i < _desde || i >= _desde + _porPagina)) _desde = i - i % _porPagina;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final n = widget.lista.length;
    final todas = n <= _filas;
    final porPagina = todas ? n : _porPagina;
    final desde = todas ? 0 : _desde.clamp(0, n - 1);
    final hasta = todas ? n : (desde + porPagina).clamp(0, n);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final x in widget.lista.sublist(desde, hasta))
          _FilaIncidente(inc: x, ahora: widget.ahora, activo: x.id == widget.idSel, onTap: () => widget.alElegir(x.id)),
        if (!todas)
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _desde = hasta >= n ? 0 : hasta),
              child: Container(
                height: 26,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                alignment: Alignment.centerLeft,
                child: Text(Tx.yMas(n - (hasta - desde)), style: TextStyle(fontSize: 11, color: p.t2)),
              ),
            ),
          ),
      ],
    );
  }
}

String textoConfianza(Confianza c) => switch (c) {
      Confianza.alta => Tx.alta,
      Confianza.media => Tx.media,
      Confianza.baja => Tx.baja,
    };

class _FilaIncidente extends StatelessWidget {
  const _FilaIncidente({required this.inc, required this.ahora, required this.activo, required this.onTap});
  final Incidente inc;
  final DateTime ahora;
  final bool activo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final d = ahora.difference(inc.desde);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 26,
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: activo ? p.s2 : null, borderRadius: BorderRadius.circular(6)),
          child: Row(children: [
            Pildora(textoNivel(inc.nivel), nivel: inc.nivel),
            const SizedBox(width: 10),
            Expanded(child: Text(inc.titulo, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.tx))),
            const SizedBox(width: 8),
            Text(Tx.desde(horaCorta(inc.desde), duracion(d.isNegative ? Duration.zero : d)),
                maxLines: 1, style: TextStyle(fontSize: 11, color: p.t2, fontFeatures: tabulares)),
          ]),
        ),
      ),
    );
  }
}

/// Tarjeta de causa probable; sin causa, carga repartida o el mayor consumo del recurso.
class _Causa extends StatelessWidget {
  const _Causa({required this.inc, required this.m});
  final Incidente inc;
  final Muestra? m;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final causa = inc.causa;
    if (causa != null) {
      final color = colorDeNivel(p, inc.nivel);
      return Tarjeta(
        etiqueta: Tx.causaProbable,
        child: Expanded(
          child: Encoge(
              prescindibles: causa.explicacion.length,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                        Flexible(child: Text(causa.app, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: p.tx))),
                        const SizedBox(width: 10),
                        Text(Tx.procesosN(causa.procesos), style: TextStyle(fontSize: 12, color: p.t2)),
                      ]),
                    ),
                    const SizedBox(width: 10),
                    Text(causa.consumo, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: color, fontFeatures: tabulares)),
                  ],
                ),
                for (final (k, v) in causa.explicacion) FilaDato(k, v),
              ],
          ),
        ),
      );
    }
    final muestra = m;
    final porMemoria = inc.tipo == TipoIncidente.memoria || inc.tipo == TipoIncidente.fuga;
    final List<(String, String)> filas;
    if (muestra == null) {
      filas = const [];
    } else if (muestra.apps.isNotEmpty) {
      final apps = [...muestra.apps]..sort((a, b) => porMemoria ? b.privBytes.compareTo(a.privBytes) : b.cpuPct.compareTo(a.cpuPct));
      filas = [for (final a in apps.take(4)) (nombreVisible(a.nombre), porMemoria ? gb(a.privBytes) : pct(a.cpuPct))];
    } else {
      filas = porMemoria ? [for (final (n, _, b) in muestra.topMem.take(4)) (n, gb(b))] : [for (final (n, _, v) in muestra.topCpu.take(4)) (n, pct(v))];
    }
    // Carga repartida: se dice así, sin nombrar a nadie como causa, y debajo se listan los mayores consumos.
    return Tarjeta(
      etiqueta: inc.cargaRepartida ? Tx.causaProbable : Tx.mayorConsumo,
      child: Expanded(child: Encoge(
        prescindibles: filas.length,
        children: [
          if (inc.cargaRepartida)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(Tx.cargaRepartida, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: p.tx)),
            ),
          if (inc.cargaRepartida)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(Tx.mayorConsumo.toUpperCase(),
                  style: TextStyle(fontSize: 10, letterSpacing: 1, fontWeight: FontWeight.w600, color: p.t2)),
            ),
          for (final (n, v) in filas) FilaDato(n, v),
        ],
      )),
    );
  }
}

class _Detalle extends StatelessWidget {
  const _Detalle({required this.inc, required this.anim});
  final Incidente inc;
  final ValueListenable<double> anim;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final (lo, hi) = rangoSerie(inc);
    final recurso = switch ((medidaDe(inc), inc.tipo)) {
      (MedidaSerie.vatios, _) => Tx.potencia,
      (MedidaSerie.megabytes, _) => Tx.memoria,
      (_, TipoIncidente.cpu) => Tx.cpu,
      (_, TipoIncidente.temperatura) => Tx.temperatura,
      _ => Tx.memoria,
    };
    final papelTabla = switch (inc.tipo) {
      TipoIncidente.cpu => Tx.cpu,
      TipoIncidente.memoria || TipoIncidente.fuga => Tx.memoria,
      _ => Tx.consumo,
    };
    final grafico = Tarjeta(
      etiqueta: '$recurso$sepPunto${Tx.ultimaHora}',
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Expanded(
        child: inc.serie.isEmpty
            ? const SizedBox.expand()
            : Grafico(
                key: ValueKey(inc.id),
                datos: inc.serie,
                total: inc.serie.length,
                // Cada tick trae una lista nueva: su identidad es la versión (largo y último pueden repetirse).
                version: identityHashCode(inc.serie),
                lo: lo,
                hi: hi,
                linea: colorDeNivel(p, inc.nivel),
                grilla: p.ln,
                texto: p.t3,
                critico: p.crit,
                umbral: inc.limite,
                anim: anim,
                desliza: false,
              ),
      ),
    );
    if (inc.involucrados.isEmpty) return grafico;
    final tabla = Tarjeta(
      etiqueta: Tx.procesosInvolucrados,
      child: Expanded(
        child: TablaPaginada(
          columnas: [Tx.proceso, papelTabla, Tx.papel],
          derecha: const {1},
          filas: [
            for (final i in inc.involucrados)
              [
                Text(i.app, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.tx)),
                Text(i.consumo),
                Pildora(_textoPapel(i.papel), nivel: i.papel == Papel.causa ? Nivel.advertencia : null),
              ],
          ],
        ),
      ),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 13, child: grafico),
        const SizedBox(width: 10),
        Expanded(flex: 10, child: tabla),
      ],
    );
  }
}

String _textoPapel(Papel p) => switch (p) {
      Papel.causa => Tx.causa,
      Papel.afectado => Tx.afectado,
      Papel.estable => Tx.estable,
      Papel.esperado => Tx.papelEsperado,
    };

// ---------- Procesos ----------

class _Procesos extends StatefulWidget {
  const _Procesos({required this.m, required this.aumento, required this.enCurso});
  final Muestra m;

  /// Claves de las apps en aumento según el proveedor.
  final Set<String> aumento;

  /// Qué acción tiene puesta cada app, por clave.
  final Map<String, TipoAccion> enCurso;

  @override
  State<_Procesos> createState() => _ProcesosEstado();
}

/// Una fila de la vista Procesos: nombre visible, CPU (%), memoria y disco (bytes/s), si está en aumento y qué acción tiene.
typedef _FilaProceso = ({String nombre, double? cpu, int? mem, double? disco, bool aumento, TipoAccion? accion});

class _ProcesosEstado extends State<_Procesos> {
  int _col = 1; // 0 nombre, 1 CPU, 2 memoria, 3 disco
  bool _desc = true;

  void _ordenar(int i) => setState(() {
        if (i == _col) {
          _desc = !_desc;
        } else {
          _col = i;
          _desc = i != 0;
        }
      });

  /// Por app desde m.apps; sin apps en la muestra, une topCpu (suma % por nombre) y topMem (suma bytes por nombre).
  List<_FilaProceso> _filas() {
    final m = widget.m;
    final List<_FilaProceso> filas;
    if (m.apps.isNotEmpty) {
      filas = [
        for (final a in m.apps)
          (nombre: nombreVisible(a.nombre), cpu: a.cpuPct, mem: a.privBytes, disco: a.ioBytesSeg, aumento: widget.aumento.contains(a.clave), accion: widget.enCurso[a.clave]),
      ];
    } else {
      final cpu = <String, double>{}, mem = <String, int>{};
      for (final (n, _, v) in m.topCpu) {
        cpu[n] = (cpu[n] ?? 0) + v;
      }
      for (final (n, _, b) in m.topMem) {
        mem[n] = (mem[n] ?? 0) + b;
      }
      filas = [for (final n in {...cpu.keys, ...mem.keys}) (nombre: n, cpu: cpu[n], mem: mem[n], disco: null, aumento: false, accion: null)];
    }
    int cmp(_FilaProceso a, _FilaProceso b) {
      if (_col == 0) {
        final r = a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
        return _desc ? -r : r;
      }
      final num? x = switch (_col) { 1 => a.cpu, 2 => a.mem, _ => a.disco }, y = switch (_col) { 1 => b.cpu, 2 => b.mem, _ => b.disco };
      if (x == null || y == null) return x == y ? 0 : (x == null ? 1 : -1); // sin dato, al final
      final r = x.compareTo(y);
      return _desc ? -r : r;
    }

    filas.sort(cmp);
    return filas;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Tarjeta(
      child: Expanded(
        child: TablaPaginada(
          columnas: [Tx.proceso, Tx.cpu, Tx.memoria, Tx.disco],
          derecha: const {1, 2, 3},
          alTocarCabecera: _ordenar,
          orden: (_col, _desc),
          filas: [
            for (final f in _filas())
              [
                Row(
                  children: [
                    Flexible(
                        child: Text(f.nombre, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.tx))),
                    if (f.accion case final a?) ...[
                      const SizedBox(width: 6),
                      Pildora(a == TipoAccion.pausa ? Tx.enPausa : Tx.eficiencia),
                    ],
                    if (f.aumento) ...[
                      const SizedBox(width: 6),
                      Text(Tx.enAumento, maxLines: 1, style: TextStyle(fontSize: 11, color: p.warn)),
                    ],
                  ],
                ),
                Text(f.cpu == null ? sinDato : pct(f.cpu!)),
                Text(f.mem == null ? sinDato : gb(f.mem!)),
                Text(f.disco == null ? sinDato : porSegundo(f.disco!)),
              ],
          ],
        ),
      ),
    );
  }
}
