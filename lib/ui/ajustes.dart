// Sección Ajustes (spec §7.5): tarjetas de Apariencia, Inicio, Avisos, Sensores, Actualizaciones y Acerca de.
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../actualizador.dart';
import '../formato.dart';
import '../iconos.dart';
import '../incidentes.dart';
import '../paleta.dart';
import '../preferencias.dart';
import '../sensores/pawnio.dart';
import '../textos.dart';
import 'comunes.dart';
import 'marco.dart';

const _versionCompilada = String.fromEnvironment('VERSION', defaultValue: 'desarrollo');

/// Ancho útil desde el cual las tarjetas se reparten en dos columnas.
const _anchoDosColumnas = 700.0;

class AjustesPantalla extends StatefulWidget {
  const AjustesPantalla({
    super.key,
    required this.tema,
    required this.controlAct,
    required this.act,
    this.almacen,
    this.almacenRun,
    this.pawnio,
    this.pawnioInstalado,
    this.pawnioModulos,
  });

  final ValueNotifier<TemaElegido> tema;
  final SendPort controlAct;
  final ValueListenable<EstadoAct> act;

  /// Dónde se guardan las preferencias de la app y la clave Run (por defecto, el registro de Windows).
  final AlmacenPref? almacen, almacenRun;

  /// Lectura y activación de PawnIO (tarjeta Sensores); sin él la tarjeta no se muestra.
  final ControlPawnio? pawnio;

  /// Si PawnIO está instalado y si están los módulos (por defecto, el registro y `<app>\pawnio-modulos`).
  final bool Function()? pawnioInstalado, pawnioModulos;

  @override
  State<AjustesPantalla> createState() => _AjustesEstado();
}

class _AjustesEstado extends State<AjustesPantalla> {
  late Inicio _inicio;
  late PrefAvisos _avisos;
  late bool _auto;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    _inicio = leerInicio(widget.almacenRun);
    _avisos = leerAvisos(widget.almacen);
    _auto = leerAutoActualizar(widget.almacen);
  }

  void _cambiarInicio(Inicio nuevo) => setState(() {
        _error = !guardarInicio(nuevo, widget.almacenRun);
        _inicio = _error ? leerInicio(widget.almacenRun) : nuevo;
      });

  void _cambiarAvisos(PrefAvisos nuevo) => setState(() {
        _error = !guardarAvisos(nuevo, widget.almacen);
        _avisos = _error ? leerAvisos(widget.almacen) : nuevo;
      });

  void _cambiarAuto(bool v) => setState(() {
        _error = !guardarAutoActualizar(v, widget.almacen);
        _auto = _error ? leerAutoActualizar(widget.almacen) : v;
      });

  void _cambiarTema(TemaElegido t) {
    final ok = guardarTema(t, widget.almacen);
    widget.tema.value = t; // el tema se aplica en vivo aunque falle el guardado
    if (!ok) setState(() => _error = true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final compacto = ModoMarco.de(context) == ModoMarco.compacto;
    return LayoutBuilder(builder: (context, c) {
      final dos = c.maxWidth >= _anchoDosColumnas;
      final apariencia = Tarjeta(
        etiqueta: Tx.apariencia,
        child: ValueListenableBuilder<TemaElegido>(
          valueListenable: widget.tema,
          builder: (_, t, _) => _Fila(
            titulo: Tx.tema,
            descripcion: Tx.temaDesc,
            compacto: compacto,
            control: Segmentado<TemaElegido>(
              opciones: const [
                (TemaElegido.sistema, Tx.temaSistema),
                (TemaElegido.claro, Tx.temaClaro),
                (TemaElegido.oscuro, Tx.temaOscuro),
              ],
              valor: t,
              onCambio: _cambiarTema,
            ),
          ),
        ),
      );
      final inicio = Tarjeta(
        etiqueta: Tx.inicioTitulo,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _Fila(
            titulo: Tx.abrirAlIniciar,
            descripcion: Tx.abrirAlIniciarDesc,
            compacto: compacto,
            control: _Interruptor(valor: _inicio.activo, onChanged: (v) => _cambiarInicio(Inicio(v, v && _inicio.minimizada))),
          ),
          _Fila(
            titulo: Tx.empezarOculta,
            descripcion: Tx.empezarOcultaDesc,
            compacto: compacto,
            control: _Interruptor(valor: _inicio.minimizada, onChanged: _inicio.activo ? (v) => _cambiarInicio(Inicio(true, v)) : null),
          ),
        ]),
      );
      final avisos = Tarjeta(
        etiqueta: Tx.notificaciones,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _Fila(
            titulo: Tx.notifActivar,
            descripcion: Tx.notifActivarDesc,
            compacto: compacto,
            control: _Interruptor(valor: _avisos.activos, onChanged: (v) => _cambiarAvisos(_avisos.copiar(activos: v))),
          ),
          _Fila(
            titulo: Tx.notifNivelMinimo,
            descripcion: Tx.notifNivelMinimoDesc,
            compacto: compacto,
            habilitada: _avisos.activos,
            control: Segmentado<Nivel>(
              opciones: const [(Nivel.advertencia, Tx.advertencia), (Nivel.critico, Tx.critico)],
              valor: _avisos.minimo,
              onCambio: (n) => _cambiarAvisos(_avisos.copiar(minimo: n)),
            ),
          ),
          _Fila(
            titulo: Tx.notifNoMolestar,
            descripcion: Tx.notifNoMolestarDesc,
            compacto: compacto,
            habilitada: _avisos.activos,
            control: _Interruptor(
                valor: _avisos.noMolestarPantallaCompleta,
                onChanged: (v) => _cambiarAvisos(_avisos.copiar(noMolestarPantallaCompleta: v))),
          ),
        ]),
      );
      final acerca = _Acerca(compacto: compacto);
      final pawnio = widget.pawnio;
      final sensores = pawnio == null
          ? null
          : _Sensores(
              key: const Key('sensores'),
              control: pawnio,
              instalado: widget.pawnioInstalado ?? pawnioInstalado,
              modulos: widget.pawnioModulos ?? hayModulosPawnio,
              compacto: compacto);
      final act = _Actualizaciones(
          act: widget.act, control: widget.controlAct, auto: _auto, onAuto: _cambiarAuto, compacto: compacto);

      // Actualizaciones y Acerca de comparten tarjeta (en una columna, y en modo compacto) para ganar altura.
      final fusionada = Tarjeta(
        etiqueta: Tx.actualizaciones,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          act,
          Divider(color: p.ln, height: 8),
          _Etiqueta(Tx.acercaDe),
          acerca,
        ]),
      );
      final columnas = dos
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: _Pila([apariencia, inicio, avisos])),
              const SizedBox(width: 12),
              Expanded(
                  child: _Pila([
                ?sensores,
                if (compacto) fusionada else ...[Tarjeta(etiqueta: Tx.actualizaciones, child: act), Tarjeta(etiqueta: Tx.acercaDe, child: acerca)],
              ])),
            ])
          : _Pila([apariencia, inicio, avisos, ?sensores, fusionada]);

      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        columnas,
        const SizedBox(height: 8),
        Text(_error ? Tx.ajusteNoGuardado : Tx.ajustesNota,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: _error ? p.crit : p.t3)),
      ]);
    });
  }
}

class _Pila extends StatelessWidget {
  const _Pila(this.hijos);
  final List<Widget> hijos;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < hijos.length; i++) ...[if (i > 0) const SizedBox(height: 12), hijos[i]],
        ],
      );
}

class _Etiqueta extends StatelessWidget {
  const _Etiqueta(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(texto.toUpperCase(),
            style: TextStyle(fontSize: 10, letterSpacing: 1, fontWeight: FontWeight.w600, color: context.p.t2)),
      );
}

/// Título 12 px + descripción 11 px a la izquierda y el control a la derecha.
class _Fila extends StatelessWidget {
  const _Fila({required this.titulo, required this.descripcion, required this.control, required this.compacto, this.habilitada = true});

  final String titulo, descripcion;
  final Widget control;
  final bool compacto, habilitada;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Opacity(
      opacity: habilitada ? 1 : 0.45,
      child: IgnorePointer(
        ignoring: !habilitada,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: compacto ? 2 : 6),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(titulo, style: TextStyle(fontSize: 12, color: p.tx)),
                if (!compacto) Text(descripcion, style: TextStyle(fontSize: 11, color: p.t2)),
              ]),
            ),
            const SizedBox(width: 12),
            control,
          ]),
        ),
      ),
    );
  }
}

class _Interruptor extends StatelessWidget {
  const _Interruptor({required this.valor, required this.onChanged});
  final bool valor;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Opacity(
      opacity: onChanged == null ? 0.45 : 1,
      child: SizedBox(
        height: 26,
        child: FittedBox(
          child: Switch(
            value: valor,
            onChanged: onChanged,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            activeThumbColor: p.acTx,
            activeTrackColor: p.ac,
            inactiveThumbColor: p.t2,
            inactiveTrackColor: p.s2,
            trackOutlineColor: WidgetStatePropertyAll(p.ln),
          ),
        ),
      ),
    );
  }
}

class _Acerca extends StatelessWidget {
  const _Acerca({required this.compacto});
  final bool compacto;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(Tx.version(_versionCompilada), style: TextStyle(fontSize: 12, color: p.tx, fontFeatures: tabulares)),
      if (!compacto) ...[
        const SizedBox(height: 2),
        Text(Tx.creditoPawnio, style: TextStyle(fontSize: 11, color: p.t2)),
        Text(Tx.creditoIconos, style: TextStyle(fontSize: 11, color: p.t2)),
      ],
    ]);
  }
}

/// Tarjeta «Sensores»: estado de PawnIO y el botón que corresponde. El UAC sólo sale tras tocar «Habilitar como
/// administrador» o «Quitar»; cancelarlo deja todo como estaba.
class _Sensores extends StatefulWidget {
  const _Sensores({super.key, required this.control, required this.instalado, required this.modulos, required this.compacto});
  final ControlPawnio control;
  final bool Function() instalado, modulos;
  final bool compacto;

  @override
  State<_Sensores> createState() => _SensoresEstado();
}

class _SensoresEstado extends State<_Sensores> {
  late bool _instalado, _modulos;
  int _eventos = -1;

  /// PawnIO y los módulos se miran al abrir Ajustes y después de cada activación, no en cada muestra.
  void _mirar() {
    if (_eventos == widget.control.eventos) return;
    _eventos = widget.control.eventos;
    _instalado = widget.instalado();
    _modulos = widget.modulos();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return ListenableBuilder(
      listenable: widget.control,
      builder: (context, _) {
        _mirar();
        final c = widget.control;
        final lectura = c.lectura;
        final estado = estadoPawnio(instalado: _instalado, habilitado: c.habilitado, hayModulos: _modulos, lectura: lectura, ultimoCodigo: c.ultimoCodigo);
        final habilitar = Boton(Tx.habilitarComoAdmin,
            icono: Ic.administrador, tipo: TipoBoton.principal, onTap: c.ocupado ? null : () => c.pedir(AccionPawnio.instalar));
        final quitar = Boton(Tx.quitar, onTap: c.ocupado ? null : () => c.pedir(AccionPawnio.quitar));
        final (List<String> textos, Widget? control) = switch (estado) {
          EstadoPawnio.noInstalado => ([Tx.pawnioFalta], Boton(Tx.irAPawnio, onTap: c.abrirSitio)),
          EstadoPawnio.sinHabilitar => (c.ocupado ? [Tx.pawnioEsperando] : [Tx.pawnioUnaVez, Tx.pawnioAntitrampas], habilitar),
          EstadoPawnio.sinModulos => ([Tx.faltanModulos, Tx.faltanModulosDesc], null),
          EstadoPawnio.esperando => ([Tx.esperandoLectura], quitar),
          EstadoPawnio.activo => (
              [Tx.activa],
              Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_valor(lectura), style: TextStyle(fontSize: 12, color: p.tx, fontFeatures: tabulares)),
                const SizedBox(width: 10),
                quitar,
              ])
            ),
          EstadoPawnio.desactualizado => ([Tx.pawnioActualizar], habilitar),
          EstadoPawnio.error => ([Tx.pawnioError(codigoErrorPawnio(lectura, c.ultimoCodigo))], habilitar),
        };
        final aviso = estado == EstadoPawnio.error;
        return Tarjeta(
          etiqueta: Tx.sensores,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // El botón va debajo del texto: «Habilitar como administrador» no entra al lado en media ventana.
            Padding(
              padding: EdgeInsets.symmetric(vertical: widget.compacto ? 2 : 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(Tx.tempProcesador, style: TextStyle(fontSize: 12, color: p.tx)),
                for (final t in widget.compacto ? textos.take(1) : textos)
                  Text(t,
                      maxLines: widget.compacto ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: aviso ? p.warn : p.t2)),
                if (control != null) ...[
                  SizedBox(height: widget.compacto ? 3 : 6),
                  // Con una tipografía más ancha que la de Windows, se achica antes que desbordar.
                  FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: control),
                ],
              ]),
            ),
            if (!widget.compacto) Text(Tx.creditoHwinfo, style: TextStyle(fontSize: 11, color: p.t3)),
          ]),
        );
      },
    );
  }

  static String _valor(LecturaPawnio? l) {
    final v = l?.paqueteC ?? (l == null || l.nucleosC.isEmpty ? null : l.nucleosC.reduce((a, b) => a > b ? a : b));
    return v == null ? sinDato : grados(v);
  }
}

String _textoAct(EstadoAct e) => switch (e.fase) {
      'buscando' => Tx.actBuscando,
      'al-dia' => Tx.actAlDia,
      'descargando' => Tx.actDescargando(e.version ?? ''),
      'lista' => Tx.actLista(e.version ?? ''),
      'aplicando' || 'salir' => Tx.actAplicando(e.version ?? ''),
      'error' => Tx.actError(e.detalle ?? Tx.actErrorDesconocido),
      'no-instalada' => Tx.actNoInstalada,
      _ => Tx.actInactivo,
    };

class _Actualizaciones extends StatelessWidget {
  const _Actualizaciones(
      {required this.act, required this.control, required this.auto, required this.onAuto, required this.compacto});

  final ValueListenable<EstadoAct> act;
  final SendPort control;
  final bool auto, compacto;
  final ValueChanged<bool> onAuto;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return ValueListenableBuilder<EstadoAct>(
      valueListenable: act,
      builder: (_, e, _) {
        final version = (e.fase == 'inactivo' || e.fase == 'al-dia' || e.fase == 'buscando') && e.version != null
            ? e.version!
            : _versionCompilada;
        final ocupado = e.fase == 'buscando' || e.fase == 'descargando' || e.fase == 'aplicando';
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.symmetric(vertical: compacto ? 2 : 6),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(Tx.version(version), style: TextStyle(fontSize: 12, color: p.tx, fontFeatures: tabulares)),
                  Text(_textoAct(e), style: TextStyle(fontSize: 11, color: e.fase == 'error' ? p.crit : p.t2)),
                ]),
              ),
              const SizedBox(width: 12),
              if (e.fase == 'lista')
                Boton(Tx.reiniciar, tipo: TipoBoton.principal, onTap: () => control.send('aplicar'))
              else
                Boton(ocupado ? Tx.buscando : Tx.buscarAhora,
                    onTap: ocupado || e.fase == 'no-instalada' ? null : () => control.send('buscar')),
            ]),
          ),
          _Fila(titulo: Tx.buscarAuto, descripcion: Tx.buscarAutoDesc, compacto: compacto, control: _Interruptor(valor: auto, onChanged: onAuto)),
        ]);
      },
    );
  }
}
