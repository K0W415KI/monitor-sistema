// Sección Ajustes (spec §7.5): tarjetas de Apariencia, Inicio, Avisos, Sensores, Actualizaciones y Acerca de.
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../actualizador.dart';
import '../historial/exportar.dart';
import '../formato.dart';
import '../iconos.dart';
import '../incidentes.dart';
import '../paleta.dart';
import '../preferencias.dart';
import '../remoto/control.dart';
import '../sensores/pawnio.dart';
import '../sensores/pawnio_control.dart';
import '../textos.dart';
import '../reporte_control.dart';
import '../version.dart';
import 'comunes.dart';
import 'celular.dart';
import 'dialogos.dart';
import 'marco.dart';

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
    this.privacidad,
    this.reporte,
    this.remoto,
  });

  final ValueNotifier<TemaElegido> tema;
  final SendPort controlAct;
  final ValueListenable<EstadoAct> act;

  /// Dónde se guardan las preferencias de la app y la clave Run (por defecto, el registro de Windows).
  final AlmacenPref? almacen, almacenRun;

  /// Lectura y activación de PawnIO (tarjeta Sensores); sin él la tarjeta no se muestra. Si PawnIO y los módulos están
  /// lo averigua el isolate del lector (registro, archivos y SHA-256 no se tocan desde la interfaz).
  final ControlPawnio? pawnio;

  /// Carpeta, exportación y borrado del historial (tarjeta Privacidad); sin él la tarjeta no se muestra.
  final ControlPrivacidad? privacidad;

  /// «Crear reporte», en la tarjeta Privacidad; sin él no hay botón.
  final ControlReporte? reporte;

  /// Acceso desde el celular (botón «Celular» de la tarjeta Privacidad); sin él no hay botón.
  final ControlRemoto? remoto;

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
    final modo = ModoMarco.de(context);
    // En modo íconos (contenido de 880x568) las descripciones de cada ajuste no entran junto a la tarjeta Privacidad: con
    // ella se usa la presentación compacta, que sí cabe.
    final compacto = modo == ModoMarco.compacto || (modo == ModoMarco.iconos && widget.privacidad != null);
    // Con la tarjeta Privacidad hay una más: en cualquier modo, relleno bajo para que quepan sin scroll.
    final apretado = compacto || widget.privacidad != null;
    final pad = _relleno(apretado);
    final gap = apretado ? 2.0 : 6.0;
    return LayoutBuilder(builder: (context, c) {
      final dos = c.maxWidth >= _anchoDosColumnas;
      final apariencia = Tarjeta(
        padding: pad,
        espacioEtiqueta: gap,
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
        padding: pad,
        espacioEtiqueta: gap,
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
        padding: pad,
        espacioEtiqueta: gap,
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
          : _Sensores(key: const Key('sensores'), control: pawnio, compacto: compacto, apretado: apretado);
      final priv = widget.privacidad;
      final privacidad = priv == null ? null : _Privacidad(key: const Key('privacidad'), control: priv, reporte: widget.reporte, remoto: widget.remoto, compacto: compacto, apretado: apretado);
      final act = _Actualizaciones(
          act: widget.act, control: widget.controlAct, auto: _auto, onAuto: _cambiarAuto, compacto: compacto);

      // Actualizaciones y Acerca de comparten tarjeta (en una columna, y en modo compacto) para ganar altura.
      final fusionada = Tarjeta(
        padding: pad,
        espacioEtiqueta: gap,
        etiqueta: Tx.actualizaciones,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          act,
          Divider(color: p.ln, height: 8),
          _Etiqueta(Tx.acercaDe),
          acerca,
        ]),
      );
      final actualizar = compacto || privacidad != null
          ? fusionada
          : null; // sin Privacidad y en modo normal, Actualizaciones y Acerca de van en tarjetas separadas
      final separadas = [
        Tarjeta(padding: pad, espacioEtiqueta: gap, etiqueta: Tx.actualizaciones, child: act),
        Tarjeta(padding: pad, espacioEtiqueta: gap, etiqueta: Tx.acercaDe, child: acerca),
      ];
      final columnas = dos
          ? compacto
              // Seis tarjetas en dos columnas de 448 px: se reparten por altura.
              ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: _Pila([apariencia, avisos, ?sensores])),
                  const SizedBox(width: 12),
                  Expanded(child: _Pila([inicio, ?privacidad, fusionada])),
                ])
              : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: _Pila([apariencia, inicio, avisos])),
                  const SizedBox(width: 12),
                  Expanded(child: _Pila([?sensores, ?privacidad, if (actualizar != null) actualizar else ...separadas])),
                ])
          : _Pila([apariencia, inicio, avisos, ?sensores, ?privacidad, fusionada]);

      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        columnas,
        const SizedBox(height: 8),
        ListenableBuilder(
          listenable: Listenable.merge([widget.privacidad ?? const _SinCambios(), widget.remoto ?? const _SinCambios()]),
          builder: (_, _) {
            // Con la tarjeta Privacidad, el pie dice qué se guarda (o cómo terminó lo último que se pidió).
            final pr = widget.privacidad;
            final nota = widget.remoto?.activo == true ? Tx.privacidadNotaCelular : Tx.privacidadNota;
            final texto = _error ? Tx.ajusteNoGuardado : (pr == null ? Tx.ajustesNota : (pr.mensaje ?? nota));
            final rojo = _error || (pr?.error ?? false);
            return Text(texto, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: rojo ? p.crit : p.t3));
          },
        ),
      ]);
    });
  }
}

/// Relleno de las tarjetas: en modo compacto, más bajo, para que quepan todas sin scroll.
EdgeInsets _relleno(bool compacto) => compacto ? const EdgeInsets.fromLTRB(12, 6, 12, 6) : const EdgeInsets.fromLTRB(12, 10, 12, 10);

class _Pila extends StatelessWidget {
  const _Pila(this.hijos);
  final List<Widget> hijos;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < hijos.length; i++) ...[if (i > 0) SizedBox(height: ModoMarco.de(context) == ModoMarco.compacto ? 8 : 12), hijos[i]],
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
          padding: EdgeInsets.symmetric(vertical: compacto ? 1 : 6),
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
      Text(Tx.version(versionApp), style: TextStyle(fontSize: 12, color: p.tx, fontFeatures: tabulares)),
      // La nota de licencia de los módulos de PawnIO (LGPL) se muestra también en modo compacto.
      const SizedBox(height: 2),
      Text(compacto ? Tx.creditoPawnioCorto : Tx.creditoPawnio, style: TextStyle(fontSize: 11, color: p.t2)),
      if (!compacto) Text(Tx.creditoIconos, style: TextStyle(fontSize: 11, color: p.t2)),
    ]);
  }
}

/// Tarjeta «Sensores»: estado de PawnIO y el botón que corresponde. El UAC sólo sale tras tocar «Habilitar como
/// administrador», «Quitar» o, tras confirmar, «Instalar PawnIO»; cancelarlo deja todo como estaba.
class _Sensores extends StatefulWidget {
  const _Sensores({super.key, required this.control, required this.compacto, required this.apretado});
  final ControlPawnio control;
  final bool compacto, apretado;

  @override
  State<_Sensores> createState() => _SensoresEstado();
}

class _SensoresEstado extends State<_Sensores> {
  /// PawnIO y los módulos los vuelve a mirar el lector al abrir Ajustes (y después de cada acción del helper).
  @override
  void initState() {
    super.initState();
    widget.control.revisar();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return ListenableBuilder(
      listenable: widget.control,
      builder: (context, _) {
        final c = widget.control;
        final lectura = c.lectura;
        final d = c.disponible;
        final estado = d == null
            ? null
            : estadoPawnio(instalado: d.instalado, habilitado: d.habilitado, hayModulos: d.modulos, lectura: lectura, ultimoCodigo: c.ultimoCodigo);
        final habilitar = Boton(Tx.habilitarComoAdmin,
            icono: Ic.administrador, tipo: TipoBoton.principal, onTap: c.ocupado ? null : () => c.pedir(AccionPawnio.instalar));
        final quitar = Boton(Tx.quitar, onTap: c.ocupado ? null : () => c.pedir(AccionPawnio.quitar));
        final (List<String> textos, Widget? control) = switch (estado) {
          null => (const <String>[], null), // el lector todavía no informó
          EstadoPawnio.noInstalado => (
              [c.ocupado ? Tx.pawnioInstalando : (falloInstalador(c.ultimoCodigo) || c.ultimoCodigo == codigoFalloLanzar ? Tx.pawnioError(c.ultimoCodigo!) : Tx.pawnioFalta)],
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (d!.instalador) ...[
                  Boton(Tx.instalarPawnio, icono: Ic.administrador, tipo: TipoBoton.principal, onTap: c.ocupado ? null : _instalarPawnio),
                  const SizedBox(width: 8),
                ],
                Boton(Tx.irAPawnio, onTap: c.abrirSitio),
              ])
            ),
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
          // Instalado pero falta reiniciar: hasta entonces no hay qué habilitar.
          EstadoPawnio.error when c.ultimoCodigo == codigoReiniciar => ([Tx.pawnioError(codigoReiniciar)], null),
          EstadoPawnio.error => ([Tx.pawnioError(codigoErrorPawnio(lectura, c.ultimoCodigo))], habilitar),
        };
        final aviso = estado == EstadoPawnio.error;
        return Tarjeta(
          padding: _relleno(widget.apretado),
          espacioEtiqueta: widget.apretado ? 2 : 6,
          etiqueta: Tx.sensores,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // El botón va debajo del texto: «Habilitar como administrador» no entra al lado en media ventana.
            Padding(
              padding: EdgeInsets.symmetric(vertical: widget.compacto ? 2 : 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(Tx.tempProcesador, style: TextStyle(fontSize: 12, color: p.tx)),
                // Todos los textos, también en compacto (el de antitrampas es parte de lo que se acepta): sin recortar.
                for (final t in textos) Text(t, style: TextStyle(fontSize: 11, color: aviso ? p.warn : p.t2)),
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

  Future<void> _instalarPawnio() async {
    final control = widget.control;
    final ok = await mostrarDialogo<bool>(context, const ConfirmarPawnio());
    if (ok == true) control.pedir(AccionPawnio.driver);
  }

  static String _valor(LecturaPawnio? l) {
    final nucleos = l?.nucleosC.whereType<double>() ?? const <double>[];
    final v = l?.paqueteC ?? (nucleos.isEmpty ? null : nucleos.reduce((a, b) => a > b ? a : b));
    return v == null ? sinDato : grados(v);
  }
}

String _textoAct(EstadoAct e) => switch (e.fase) {
      'buscando' => Tx.actBuscando,
      'al-dia' => Tx.actAlDia,
      'descargando' => Tx.actDescargando(e.version ?? ''),
      'lista' => Tx.actLista(e.version ?? ''),
      'aplicando' || 'salir' => Tx.actAplicando(e.version ?? ''),
      'error' => textoErrorAct(e.detalle),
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
            : versionApp;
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

/// Tarjeta «Privacidad»: carpeta del historial, exportar a CSV (a Descargas) y borrar con confirmación.
class _Privacidad extends StatelessWidget {
  const _Privacidad({super.key, required this.control, required this.compacto, required this.apretado, this.reporte, this.remoto});
  final ControlPrivacidad control;
  final ControlReporte? reporte;
  final ControlRemoto? remoto;
  final bool compacto, apretado;

  Future<void> _confirmar(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: context.p.bg.withValues(alpha: 0.7),
      builder: (_) => const _ConfirmarBorrado(),
    );
    if (ok == true) control.borrar();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return ListenableBuilder(
      listenable: control,
      builder: (context, _) {
        final ocupado = control.ocupado;
        return Tarjeta(
          padding: _relleno(apretado),
          espacioEtiqueta: apretado ? 2 : 6,
          etiqueta: Tx.privacidad,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: EdgeInsets.symmetric(vertical: compacto ? 2 : 6),
              child: Row(children: [
                Expanded(child: Text(control.ruta, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.t2))),
                const SizedBox(width: 12),
                Boton(Tx.abrirCarpeta, onTap: control.abrirCarpeta),
              ]),
            ),
            Padding(
              padding: EdgeInsets.only(bottom: compacto ? 2 : 6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (remoto case final r?) ...[
                    // Con el acceso activo lleva el ojo: el equipo está a la vista del celular.
                    ListenableBuilder(
                      listenable: r,
                      builder: (context, _) => Boton(Tx.celular,
                          icono: r.activo ? Ic.vistaPrevia : null,
                          ayuda: r.activo ? Tx.celularActivo : Tx.celularAyuda,
                          onTap: () => mostrarDialogo<void>(context, DialogoCelular(control: r))),
                    ),
                    const SizedBox(width: 8),
                  ],
                  if (reporte case final r?) ...[
                    Boton(Tx.crearReporte, onTap: () => mostrarDialogo<void>(context, DialogoReporte(control: r))),
                    const SizedBox(width: 8),
                  ],
                  Boton(Tx.exportar, onTap: ocupado ? null : control.exportar),
                  const SizedBox(width: 8),
                  Boton(Tx.borrarHistorial, tipo: TipoBoton.peligro, onTap: ocupado ? null : () => _confirmar(context)),
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// Confirmación del borrado: dentro de la ventana, sin scroll.
class _ConfirmarBorrado extends StatelessWidget {
  const _ConfirmarBorrado();

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    return Dialog(
      backgroundColor: p.s1,
      insetPadding: const EdgeInsets.all(16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: p.ln)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(Tx.borrarHistorial, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.tx)),
            const SizedBox(height: 6),
            Text(Tx.borrarConfirmar, style: TextStyle(fontSize: 12, color: p.t2)),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Boton(Tx.cancelar, onTap: () => Navigator.of(context).pop(false)),
                const SizedBox(width: 8),
                Boton(Tx.borrar, tipo: TipoBoton.peligro, onTap: () => Navigator.of(context).pop(true)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Un [Listenable] que nunca cambia (para el pie cuando no hay tarjeta Privacidad).
class _SinCambios implements Listenable {
  const _SinCambios();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}
