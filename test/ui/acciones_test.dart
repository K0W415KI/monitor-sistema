// Las acciones en la ventana. Siempre con un canal simulado: ninguna prueba toca un programa.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/acciones/canal.dart';
import 'package:monitor_sistema/acciones/control.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/acciones/pedidos.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/acciones.dart';
import 'package:monitor_sistema/ui/comunes.dart';
import 'package:monitor_sistema/ui/dialogos.dart';
import 'package:monitor_sistema/ui/marco.dart';
import 'package:monitor_sistema/ui/rendimiento.dart';

import '../ayudas.dart';

const _gb = 1 << 30;
const _a = Objetivo('handbrake|1', 'HandBrake'), _b = Objetivo('chrome|2', 'Chrome'), _c = Objetivo('blender|3', 'Blender');
const _largo = Objetivo('largo|4', 'Un programa con un nombre larguísimo que no entra en ningún botón de la ventana');

/// Contesta lo que se le diga y anota lo que se le pidió.
class _Canal implements CanalAcciones {
  final pedidos = <String>[];
  @override
  EstadoEjecutor estado = {};
  @override
  bool puedePausar = true;
  void Function()? _alCambiar;
  @override
  set alCambiar(void Function()? f) => _alCambiar = f;
  @override
  Set<String> pendientes = {};
  @override
  bool sinConfirmar(String clave) => false;

  Resultado alAplicar = Resultado.bien, alRevertir = Resultado.bien, alForzar = Resultado.bien;
  RespuestaCierre alCerrar = (resultado: Resultado.bien, ventanas: 1, procesos: 1, reanudado: false);
  Tocable? tocable = Tocable.si;
  bool abierto = true;

  /// Programas que no se pueden deshacer; con [responde] false, además, siguen en curso.
  Set<String> trabados = {};
  bool responde = true;
  Completer<void>? demora;
  int _n = 0;

  void _poner(String clave, TipoAccion? t) {
    estado = {...estado}..remove(clave);
    if (t != null) estado[clave] = (tipo: t, accion: ++_n, pausas: const []);
    _alCambiar?.call();
  }

  @override
  Future<Hecho> aplicar(String clave, TipoAccion t) async {
    pedidos.add('aplicar $clave ${t.name}');
    await demora?.future;
    final hecho = alAplicar == Resultado.bien || alAplicar == Resultado.parcial;
    _poner(clave, hecho ? t : null);
    return (resultado: alAplicar, codigo: null);
  }

  @override
  Future<Hecho> revertir(String clave, {int? accion}) async {
    pedidos.add('revertir $clave');
    await demora?.future;
    if (responde) _poner(clave, null);
    return (resultado: alRevertir, codigo: null);
  }

  @override
  Future<HechoTodo> revertirTodo() async {
    pedidos.add('revertirTodo');
    estado = responde ? {} : {for (final c in trabados) c: estado[c]!};
    _alCambiar?.call();
    return (sinDeshacer: trabados, codigo: null);
  }

  @override
  Future<Tocable> evaluar(String clave) async => tocable ?? await Completer<Tocable>().future;

  @override
  Future<RespuestaCierre> cerrar(String clave) async {
    pedidos.add('cerrar $clave');
    if (alCerrar.reanudado) _poner(clave, null);
    return alCerrar;
  }

  @override
  Future<Hecho> forzar(String clave) async {
    pedidos.add('forzar $clave');
    return (resultado: alForzar, codigo: null);
  }

  @override
  Future<bool> sigueAbierto(String clave) async => abierto;
  @override
  void extender() {}
  @override
  void olvidar() {}
}

class _Prov implements ProveedorIncidentes {
  _Prov(this.lista);
  List<Incidente> lista;
  @override
  List<Incidente> actualizar(Muestra m) => lista;
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

Incidente _inc(TipoIncidente t, Objetivo? o, {int procesos = 12, bool completo = false}) => Incidente(
      id: '${t.name}:',
      tipo: t,
      nivel: Nivel.critico,
      desde: DateTime(2026, 12, 10, 13, 42),
      titulo: 'Título ${t.name}',
      dato: '',
      confianza: Confianza.alta,
      objetivo: o,
      causa: o == null
          ? null
          : Causa(o.nombre, procesos, '6,2 GB', [
              (Tx.aumento, '+2,1 GB en 20 min'),
              (Tx.parteDelAumento, '58 %'),
              (Tx.sinApp(o.nombre), '≈ 66 %'),
              (Tx.empezo, '30 s antes que el resto'),
            ]),
      involucrados: completo
          ? [Involucrado(o!.nombre, 12, '6,2 GB', Papel.causa), const Involucrado('Teams', 6, '1,1 GB', Papel.afectado)]
          : const [],
      serie: const [10, 40, 80],
      limite: 90,
    );

App _app(Objetivo o, {int procesos = 12}) => App(
    clave: o.clave,
    nombre: o.nombre,
    procesos: procesos,
    privBytes: _gb,
    wsPrivBytes: _gb,
    cpuPct: 40,
    fallosDurosSeg: 0,
    fallosBlandosSeg: 0,
    ioBytesSeg: 0,
    cpuSeg: 1,
    primerPlano: false);

class _Banco {
  final canal = _Canal();
  final prov = _Prov(const []);
  var ahora = DateTime(2026, 12, 10, 14, 2);
  List<App> apps = [_app(_a), _app(_b, procesos: 30)];
  late final control = ControlAcciones(canal, reloj: () => ahora);
  late final estado = EstadoApp(proveedor: prov, reloj: () => ahora);
  late final pedidos = PedidosAcciones(control, procesosDe: estado.procesosDe);

  void recibir([List<Incidente>? lista]) {
    if (lista != null) prov.lista = lista;
    final m = Muestra.desde({
      ...mapaMuestra(nucleos: [for (var i = 0; i < 12; i++) ['Core $i', 55.0, 3.1]]),
      'apps': [for (final a in apps) a.toList()],
    });
    estado.recibir(m);
    control.alRecibir(m, estado.incidentesVivos);
  }
}

Future<_Banco> _montar(WidgetTester t, List<Incidente> lista,
    {void Function(_Banco)? antes,
    Size tam = const Size(1100, 720),
    bool compacto = false,
    Paleta p = Paleta.oscura,
    double escala = 1}) async {
  t.view.physicalSize = tam;
  t.view.devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = escala;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
  final b = _Banco();
  b.estado.addListener(() => b.pedidos.aLaVista = !b.estado.oculto); // como la app
  antes?.call(b);
  b.recibir(lista);
  Widget w = Rendimiento(estado: b.estado, acciones: b.pedidos, anim: const AlwaysStoppedAnimation(1.0));
  if (compacto) w = AlcanceModo(modo: ModoMarco.compacto, child: w);
  await t.pumpWidget(envolver(w, p: p, tam: tam));
  await t.pump();
  return b;
}

Finder _boton(String s) => find.widgetWithText(Boton, s);
Finder _enDialogo(String s) => find.descendant(of: find.byType(Dialog), matching: _boton(s));
bool _habilitado(WidgetTester t, String s) => t.widget<Boton>(_boton(s)).onTap != null;

Future<void> _tocar(WidgetTester t, String s, {bool enDialogo = false}) async {
  await t.tap(enDialogo ? _enDialogo(s) : _boton(s));
  await t.pumpAndSettle();
}

/// Deja vencer los textos que se van solos.
Future<void> _vencer(WidgetTester t) => t.pump(const Duration(minutes: 2));

void main() {
  group('qué se ofrece', () {
    for (final tipo in [TipoIncidente.cpu, TipoIncidente.temperatura]) {
      testWidgets('${tipo.name}: eficiencia, pausar, ignorar y cerrar con el nombre', (t) async {
        await _montar(t, [_inc(tipo, _a)]);
        expect(find.text(Tx.acciones.toUpperCase()), findsOneWidget);
        expect(t.widget<Boton>(_boton(Tx.modoEficiencia)).tipo, TipoBoton.principal);
        expect(_habilitado(t, Tx.pausar), isTrue);
        expect(_habilitado(t, Tx.ignorar1h), isTrue);
        expect(t.widget<Boton>(_boton('Cerrar HandBrake')).tipo, TipoBoton.peligro);
        expect(find.text(Tx.queSeDeshace), findsOneWidget);
        // A la derecha de la causa, a la misma altura.
        Rect tarjeta(String etiqueta) =>
            t.getRect(find.ancestor(of: find.text(etiqueta.toUpperCase()), matching: find.byType(Tarjeta)));
        final causa = tarjeta(Tx.causaProbable), acc = tarjeta(Tx.acciones);
        expect(acc.left, greaterThan(causa.right));
        expect((acc.top, acc.bottom), (causa.top, causa.bottom));
      });
    }

    for (final tipo in [TipoIncidente.memoria, TipoIncidente.fuga]) {
      testWidgets('${tipo.name}: sólo ignorar y cerrar, con qué libera memoria', (t) async {
        await _montar(t, [_inc(tipo, _b)]);
        expect(_boton(Tx.modoEficiencia), findsNothing);
        expect(_boton(Tx.pausar), findsNothing);
        expect(_boton(Tx.ignorar1h), findsOneWidget);
        expect(_boton('Cerrar Chrome'), findsOneWidget);
        expect(find.text('Lo que libera memoria es cerrar el programa, o documentos y pestañas dentro de él.'), findsOneWidget);
      });
    }

    testWidgets('sin objetivo: sólo ignorar', (t) async {
      await _montar(t, [_inc(TipoIncidente.cpu, null)]);
      expect(find.byType(Boton), findsOneWidget);
      expect(_habilitado(t, Tx.ignorar1h), isTrue);
      expect(find.text(Tx.sinProgramaClaro), findsOneWidget);
    });

    testWidgets('el objetivo no es la causa: la tarjeta nombra al programa sobre el que actúa', (t) async {
      final i = _inc(TipoIncidente.fuga, _b);
      await _montar(t, [
        Incidente(id: i.id, tipo: i.tipo, nivel: i.nivel, desde: i.desde, titulo: i.titulo, dato: '', causa: const Causa('Otro', 2, '1 GB', []), objetivo: _b)
      ]);
      expect(find.text('Chrome'), findsOneWidget);
      expect(_boton('Cerrar Chrome'), findsOneWidget);
    });

    testWidgets('si Windows no puede pausar no hay botón Pausar', (t) async {
      await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.puedePausar = false);
      expect(_boton(Tx.pausar), findsNothing);
      expect(_boton(Tx.modoEficiencia), findsOneWidget);
      expect(find.text(Tx.queSeDeshaceSinPausa), findsOneWidget);
    });

    testWidgets('requiere administrador: botones deshabilitados, salvo ignorar', (t) async {
      await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.tocable = Tocable.requiereAdmin);
      expect(find.text(Tx.requiereAdministrador), findsOneWidget);
      for (final s in [Tx.modoEficiencia, Tx.pausar, 'Cerrar HandBrake']) {
        expect(_habilitado(t, s), isFalse, reason: s);
      }
      expect(_habilitado(t, Tx.ignorar1h), isTrue);
      // Para un lector de pantalla también son botones, y se sabe cuáles no se pueden usar.
      final semantica = t.ensureSemantics();
      expect(t.getSemantics(_boton(Tx.ignorar1h)), isSemantics(isButton: true, isEnabled: true, label: Tx.ignorar1h));
      expect(t.getSemantics(_boton(Tx.modoEficiencia)), isSemantics(isButton: true, isEnabled: false, label: Tx.modoEficiencia));
      semantica.dispose();
    });

    testWidgets('nunca: sólo ignorar, con el motivo', (t) async {
      await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.tocable = Tocable.nunca);
      expect(find.byType(Boton), findsOneWidget);
      expect(_boton(Tx.ignorar1h), findsOneWidget);
      expect(find.text('Es parte de Windows o de la protección del equipo'), findsOneWidget);
    });

    testWidgets('mientras se averigua: deshabilitados y sin texto de error', (t) async {
      await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.tocable = null);
      expect(_habilitado(t, Tx.modoEficiencia), isFalse);
      expect(_habilitado(t, 'Cerrar HandBrake'), isFalse);
      expect(find.text(Tx.requiereAdministrador), findsNothing);
      expect(find.text(Tx.parteDeWindows), findsNothing);
    });

    testWidgets('terminado: lo dice', (t) async {
      await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.tocable = Tocable.terminado);
      expect(_habilitado(t, Tx.modoEficiencia), isFalse);
      expect(find.text(Tx.yaNoAbierto('HandBrake')), findsOneWidget);
    });
  });

  group('en curso', () {
    testWidgets('eficiencia: el botón pasa a quitarla y se ve desde cuándo', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await _tocar(t, Tx.modoEficiencia);
      expect(b.canal.pedidos, ['aplicar ${_a.clave} eficiencia']);
      expect(_boton(Tx.modoEficiencia), findsNothing);
      expect(find.text('En modo eficiencia desde 14:02'), findsOneWidget);
      expect(find.text('HandBrake en modo eficiencia desde 14:02'), findsOneWidget); // la línea
      await _tocar(t, Tx.quitarEficiencia);
      expect(b.canal.pedidos.last, 'revertir ${_a.clave}');
      expect(_boton(Tx.modoEficiencia), findsOneWidget);
      expect(_boton(Tx.deshacer), findsNothing);
    });

    testWidgets('la automática se distingue', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await b.control.actuar(_a, TipoAccion.eficiencia, Origen.automatica);
      await t.pump();
      expect(find.text('En modo eficiencia desde 14:02 · automático'), findsOneWidget);
      expect(find.text('HandBrake en modo eficiencia desde 14:02 · automático'), findsOneWidget);
    });

    testWidgets('pausa: confirma, y el botón pasa a Reanudar', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await _tocar(t, Tx.pausar);
      expect(b.canal.pedidos, isEmpty);
      expect(find.textContaining('Abarca 12 procesos'), findsOneWidget);
      expect(find.text('Su ventana no va a responder hasta reanudar.'), findsOneWidget);
      await _tocar(t, Tx.pausar, enDialogo: true);
      expect(b.canal.pedidos, ['aplicar ${_a.clave} pausa']);
      expect(find.text('En pausa desde 14:02'), findsOneWidget);
      expect(t.widget<Boton>(_boton(Tx.reanudar)).tipo, TipoBoton.principal);
      await _tocar(t, Tx.reanudar);
      expect(b.control.enCurso, isEmpty);
    });

    testWidgets('con el pedido sin contestar, los botones de ese programa se deshabilitan y un doble clic no repite', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      final d = b.canal.demora = Completer<void>();
      await t.tap(_boton(Tx.modoEficiencia));
      await t.tap(_boton(Tx.modoEficiencia));
      await t.pump();
      for (final s in [Tx.modoEficiencia, Tx.pausar, 'Cerrar HandBrake']) {
        expect(_habilitado(t, s), isFalse, reason: s);
      }
      await t.tap(_boton(Tx.modoEficiencia));
      d.complete();
      await t.pumpAndSettle();
      expect(b.canal.pedidos, hasLength(1));
      expect(_habilitado(t, Tx.quitarEficiencia), isTrue);
    });

    testWidgets('la línea se ve en las cuatro vistas, también sin incidentes, y sin nada en curso no ocupa lugar', (t) async {
      final b = await _montar(t, const []);
      final y = t.getTopLeft(find.byType(TablaPaginada)).dy;
      await b.control.elegir(_a, TipoAccion.eficiencia);
      await t.pump();
      for (final v in [Tx.incidentesN(0), Tx.equipo, Tx.caracteristicas, Tx.procesos]) {
        await t.tap(find.text(v));
        await t.pump();
        expect(find.text('HandBrake en modo eficiencia desde 14:02'), findsOneWidget, reason: v);
      }
      expect(t.getTopLeft(find.byType(TablaPaginada)).dy, greaterThan(y));
      await _tocar(t, Tx.deshacer);
      expect(t.getTopLeft(find.byType(TablaPaginada)).dy, y);
    });

    testWidgets('con tres: cuántos son y «Deshacer todo»', (t) async {
      final b = await _montar(t, const []);
      for (final o in [_a, _b, _c]) {
        await b.control.elegir(o, TipoAccion.eficiencia);
      }
      await t.pump();
      expect(find.text('3 programas con cambios'), findsOneWidget);
      await _tocar(t, Tx.deshacerTodo);
      expect(b.canal.pedidos.last, 'revertirTodo');
      expect(b.control.enCurso, isEmpty);
      expect(find.text(Tx.deshacerTodo), findsNothing);
    });

    testWidgets('«Deshacer todo» nombra los que no se pudieron deshacer', (t) async {
      final b = await _montar(t, const []);
      await b.control.elegir(_a, TipoAccion.eficiencia);
      await b.control.elegir(_b, TipoAccion.eficiencia);
      await t.pump();
      b.canal.trabados = {_a.clave, _b.clave};
      await _tocar(t, Tx.deshacerTodo);
      expect(find.text(Tx.deshacerFallo('HandBrake, Chrome')), findsOneWidget);
      await _vencer(t);
      expect(find.text(Tx.deshacerFallo('HandBrake, Chrome')), findsNothing);
    });

    testWidgets('«Deshacer todo» sin respuesta: siguen puestos y se puede reintentar', (t) async {
      final b = await _montar(t, const []);
      await b.control.elegir(_a, TipoAccion.eficiencia);
      await b.control.elegir(_b, TipoAccion.eficiencia);
      await t.pump();
      b.canal
        ..trabados = {_a.clave, _b.clave}
        ..responde = false;
      await _tocar(t, Tx.deshacerTodo);
      expect(find.text(Tx.siguePuesto('HandBrake, Chrome')), findsOneWidget);
      expect(_habilitado(t, Tx.deshacerTodo), isTrue);
      await _vencer(t);
    });

    testWidgets('píldoras en Procesos', (t) async {
      final b = await _montar(t, const []);
      expect(find.byType(Pildora), findsNothing);
      await b.control.elegir(_a, TipoAccion.eficiencia);
      await b.control.elegir(_b, TipoAccion.pausa);
      await t.pump();
      expect(find.widgetWithText(Pildora, 'Eficiencia'), findsOneWidget);
      expect(find.widgetWithText(Pildora, 'En pausa'), findsOneWidget);
      expect(t.getCenter(find.widgetWithText(Pildora, 'Eficiencia')).dy, closeTo(t.getCenter(find.text('HandBrake')).dy, 3));
    });
  });

  group('confirmaciones', () {
    testWidgets('cancelar en pausar, cerrar y forzar no llama al canal; Escape tampoco', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      for (final s in [Tx.pausar, 'Cerrar HandBrake']) {
        await _tocar(t, s);
        await _tocar(t, Tx.cancelar, enDialogo: true);
        expect(find.byType(Dialog), findsNothing);
        await _tocar(t, s);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
      }
      expect(b.canal.pedidos, isEmpty);
      b.canal.alCerrar = (resultado: Resultado.bien, ventanas: 0, procesos: 12, reanudado: false);
      await _tocar(t, 'Cerrar HandBrake');
      await _tocar(t, 'Cerrar HandBrake', enDialogo: true);
      expect(find.text(Tx.confirmarForzado('HandBrake')), findsOneWidget); // sin ventanas, directo a la segunda
      await _tocar(t, Tx.cancelar, enDialogo: true);
      expect(b.canal.pedidos, ['cerrar ${_a.clave}']);
      await _vencer(t);
    });

    testWidgets('el foco empieza en Cancelar: Enter no cierra nada', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await _tocar(t, 'Cerrar HandBrake');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(b.canal.pedidos, isEmpty);
    });

    testWidgets('los botones se usan con el teclado', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(b.canal.pedidos, ['aplicar ${_a.clave} eficiencia']);
    });

    testWidgets('la confirmación sigue siendo sobre el programa para el que se abrió', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await _tocar(t, 'Cerrar HandBrake');
      b.recibir([_inc(TipoIncidente.cpu, _b)]);
      await t.pumpAndSettle();
      expect(find.text('¿Cerrar HandBrake?'), findsOneWidget);
      expect(find.textContaining('Abarca 12 procesos'), findsOneWidget);
      expect(find.text(Tx.cierreSinGuardar), findsOneWidget);
      b.canal.abierto = false;
      await _tocar(t, 'Cerrar HandBrake', enDialogo: true);
      expect(b.canal.pedidos, ['cerrar ${_a.clave}']);
      // La tarjeta ya es de otro programa: el resultado se ve en la línea.
      expect(find.text(Tx.seCerro('HandBrake')), findsOneWidget);
      await _vencer(t);
    });

    testWidgets('aunque el incidente termine con la confirmación abierta, actúa sobre ese programa', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await _tocar(t, 'Cerrar HandBrake');
      b.recibir(const []);
      await t.pumpAndSettle();
      b.canal.alCerrar = (resultado: Resultado.bien, ventanas: 0, procesos: 12, reanudado: false);
      await _tocar(t, 'Cerrar HandBrake', enDialogo: true);
      expect(b.canal.pedidos, ['cerrar ${_a.clave}']);
      expect(find.textContaining(Tx.sinVentanas('HandBrake')), findsOneWidget);
      expect(_boton(Tx.forzarCierre), findsOneWidget); // ofrecido en la línea
      await _vencer(t);
    });

    testWidgets('un doble clic abre una sola confirmación', (t) async {
      await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await t.tap(_boton('Cerrar HandBrake'));
      await t.tap(_boton('Cerrar HandBrake'));
      await t.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('forzar no se acepta con el segundo clic de cerrar', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)],
          antes: (b) => b.canal.alCerrar = (resultado: Resultado.bien, ventanas: 0, procesos: 12, reanudado: false));
      await _tocar(t, 'Cerrar HandBrake');
      await t.tap(_enDialogo('Cerrar HandBrake'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      final forzar = _enDialogo(Tx.forzarCierre);
      expect(t.widget<Boton>(forzar).onTap, isNull);
      await t.pump(ConfirmarCierre.espera);
      expect(t.widget<Boton>(forzar).onTap, isNotNull);
      await t.tap(forzar);
      await t.pumpAndSettle();
      expect(b.canal.pedidos, ['cerrar ${_a.clave}', 'forzar ${_a.clave}']);
      await _vencer(t);
    });

    testWidgets('sin el dato en la lectura usa el del incidente, y sin ninguno no inventa un número', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _c, procesos: 7)]);
      await _tocar(t, 'Cerrar Blender');
      expect(find.textContaining('Abarca 7 procesos'), findsOneWidget);
      await _tocar(t, Tx.cancelar, enDialogo: true);
      final i = _inc(TipoIncidente.cpu, _c);
      b.recibir([Incidente(id: i.id, tipo: i.tipo, nivel: i.nivel, desde: i.desde, titulo: '', dato: '', objetivo: _c)]);
      await t.pump();
      await _tocar(t, 'Cerrar Blender');
      expect(find.text(Tx.abarca(null)), findsOneWidget);
    });
  });

  group('cerrar', () {
    Future<_Banco> cerrar(WidgetTester t, void Function(_Banco) antes) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: antes);
      await _tocar(t, 'Cerrar HandBrake');
      await t.tap(_enDialogo('Cerrar HandBrake'));
      await t.pump();
      return b;
    }

    testWidgets('si sigue abierto a los 5 s ofrece forzar, con otra confirmación', (t) async {
      final b = await cerrar(t, (b) {});
      await t.pump(const Duration(seconds: 1));
      expect(_habilitado(t, Tx.cerrandoPrograma), isFalse);
      await t.pump(U.esperaCierre);
      await t.pumpAndSettle();
      expect(find.text(Tx.sigueAbierto('HandBrake')), findsOneWidget);
      expect(find.textContaining(Tx.yaNoEnPausa), findsNothing);
      await _tocar(t, Tx.forzarCierre);
      expect(find.text(Tx.forzadoSinGuardar), findsOneWidget);
      expect(b.canal.pedidos, ['cerrar ${_a.clave}']);
      await t.pump(ConfirmarCierre.espera);
      await _tocar(t, Tx.forzarCierre, enDialogo: true);
      expect(b.canal.pedidos.last, 'forzar ${_a.clave}');
      expect(find.text(Tx.seCerro('HandBrake')), findsOneWidget);
      await _vencer(t);
    });

    testWidgets('si después se cierra solo, deja de ofrecer forzarlo', (t) async {
      final b = await cerrar(t, (b) {});
      await t.pump(U.esperaCierre);
      await t.pumpAndSettle();
      expect(_boton(Tx.forzarCierre), findsOneWidget);
      b.canal.tocable = Tocable.terminado;
      b.ahora = b.ahora.add(U.reevaluarTocable);
      b.recibir();
      await t.pumpAndSettle();
      expect(_boton(Tx.forzarCierre), findsNothing);
      expect(find.text(Tx.yaNoAbierto('HandBrake')), findsOneWidget);
    });

    testWidgets('si hubo que reanudarlo y sigue abierto, dice que ya no está en pausa', (t) async {
      await cerrar(
          t,
          (b) => b.canal
            ..estado = {_a.clave: (tipo: TipoAccion.pausa, accion: 1, pausas: const [])}
            ..alCerrar = (resultado: Resultado.bien, ventanas: 1, procesos: 1, reanudado: true));
      await t.pump(U.esperaCierre);
      await t.pumpAndSettle();
      expect(find.text('${Tx.sigueAbierto('HandBrake')} Ya no está en pausa.'), findsOneWidget);
      expect(find.textContaining('En pausa desde'), findsNothing);
      await _vencer(t);
    });

    for (final (r, texto) in [
      (Resultado.requiereAdmin, Tx.accionAdmin('HandBrake')),
      (Resultado.nunca, Tx.accionNunca('HandBrake')),
      (Resultado.fallo, Tx.cierreFallo('HandBrake')),
      (Resultado.terminado, Tx.seCerro('HandBrake')),
    ]) {
      testWidgets('cerrar con ${r.name}', (t) async {
        await cerrar(t, (b) => b.canal.alCerrar = (resultado: r, ventanas: 0, procesos: 0, reanudado: false));
        await t.pumpAndSettle();
        expect(find.text(texto), findsOneWidget);
        expect(find.byType(Dialog), findsNothing);
        await _vencer(t);
      });
    }

    for (final (r, texto) in [
      (Resultado.parcial, Tx.cierreParcial('HandBrake')),
      (Resultado.fallo, Tx.cierreFallo('HandBrake')),
      (Resultado.terminado, Tx.yaNoAbierto('HandBrake')),
    ]) {
      testWidgets('forzar con ${r.name}', (t) async {
        final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.alForzar = r);
        await b.pedidos.forzar(_a);
        await t.pump();
        expect(find.text(texto), findsOneWidget);
        await _vencer(t);
      });
    }
  });

  group('resultados', () {
    for (final (r, texto) in [
      (Resultado.parcial, Tx.accionParcial('HandBrake')),
      (Resultado.requiereAdmin, Tx.accionAdmin('HandBrake')),
      (Resultado.nunca, Tx.accionNunca('HandBrake')),
      (Resultado.terminado, Tx.yaNoAbierto('HandBrake')),
      (Resultado.noSePudoAnotar, Tx.accionSinAnotar('HandBrake')),
      (Resultado.fallo, Tx.accionFallo('HandBrake')),
    ]) {
      testWidgets('${r.name}: lo dice en la tarjeta, sin ventana aparte, y se va solo', (t) async {
        await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.alAplicar = r);
        await _tocar(t, Tx.modoEficiencia);
        expect(find.text(texto), findsOneWidget);
        expect(find.byType(Dialog), findsNothing);
        await _vencer(t);
        expect(find.text(texto), findsNothing);
      });
    }

    testWidgets('de pausa a eficiencia sin poder anotar: no dice que sigue en pausa', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await b.control.elegir(_a, TipoAccion.pausa);
      await t.pump();
      b.canal.alAplicar = Resultado.noSePudoAnotar;
      await _tocar(t, Tx.modoEficiencia);
      expect(find.text('${Tx.accionSinAnotar('HandBrake')} Ya no está en pausa.'), findsOneWidget);
      expect(find.textContaining('En pausa desde'), findsNothing);
      await _vencer(t);
    });

    testWidgets('deshacer que no sale, y que no contesta', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.alRevertir = Resultado.parcial);
      await b.control.elegir(_a, TipoAccion.eficiencia);
      await t.pump();
      await _tocar(t, Tx.deshacer);
      expect(find.text(Tx.deshacerFallo('HandBrake')), findsOneWidget);
      b.canal
        ..responde = false
        ..alRevertir = Resultado.fallo;
      await _tocar(t, Tx.modoEficiencia);
      await _tocar(t, Tx.deshacer);
      expect(find.text(Tx.siguePuesto('HandBrake')), findsOneWidget);
      expect(find.text('HandBrake en modo eficiencia desde 14:02'), findsOneWidget);
      await _vencer(t);
    });

    testWidgets('la acción siguiente saca el resultado anterior', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.alAplicar = Resultado.fallo);
      await _tocar(t, Tx.modoEficiencia);
      expect(find.text(Tx.accionFallo('HandBrake')), findsOneWidget);
      b.canal.alAplicar = Resultado.bien;
      await _tocar(t, Tx.modoEficiencia);
      expect(find.text(Tx.accionFallo('HandBrake')), findsNothing);
    });

    for (final (valor, habilitado) in [(Tocable.si, true), (Tocable.terminado, false)]) {
      testWidgets('con la vista en pausa y el incidente terminado se averigua igual: ${valor.name}', (t) async {
        final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.tocable = valor);
        b.estado.alternarPausa();
        for (var i = 0; i < 3; i++) {
          b.ahora = b.ahora.add(U.reevaluarTocable);
          b.recibir(const []);
          await t.pump();
        }
        expect(b.control.tocable(_a.clave), valor);
        // También si la tarjeta aparece cuando ya había terminado.
        await t.tap(find.text(Tx.procesos));
        await t.pump();
        b.recibir(const []);
        await t.pump();
        expect(b.control.tocable(_a.clave), isNull, reason: 'sin nadie mirándolo, no se averigua');
        await t.tap(find.text(Tx.incidentesN(1)));
        await t.pump();
        await t.pump();
        expect(_habilitado(t, Tx.modoEficiencia), habilitado);
        expect(find.text(Tx.yaNoAbierto('HandBrake')), habilitado ? findsNothing : findsOneWidget);
      });
    }

    testWidgets('el resultado de un programa no se pierde por pedir o ignorar algo en otro', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a), _inc(TipoIncidente.memoria, _b)]);
      b.canal.alCerrar = (resultado: Resultado.bien, ventanas: 0, procesos: 12, reanudado: false);
      await b.pedidos.cerrar(_a, procesos: 12);
      await t.pump();
      expect(_boton(Tx.forzarCierre), findsOneWidget);
      await t.tap(find.text('Título memoria'));
      await t.pump();
      await _tocar(t, Tx.ignorar1h);
      b.canal.alAplicar = Resultado.fallo;
      await b.pedidos.aplicar(_b, TipoAccion.eficiencia);
      await t.pump();
      expect(find.text(Tx.accionFallo('Chrome')), findsOneWidget); // en la tarjeta
      expect(find.text(Tx.sinVentanas('HandBrake')), findsOneWidget); // en la línea
      expect(_boton(Tx.forzarCierre), findsOneWidget);
      await _vencer(t);
      expect(_boton(Tx.forzarCierre), findsNothing);
    });

    testWidgets('el tiempo de un resultado ya visto no corre con la ventana oculta', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.alAplicar = Resultado.fallo);
      await _tocar(t, Tx.modoEficiencia);
      await t.pump(const Duration(seconds: 5));
      b.estado.oculto = true;
      await t.pump();
      await t.pump(const Duration(minutes: 2));
      b.estado.oculto = false;
      await t.pump();
      await t.pump(const Duration(seconds: 5));
      expect(find.text(Tx.accionFallo('HandBrake')), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
      expect(find.text(Tx.accionFallo('HandBrake')), findsNothing);
    });

    testWidgets('el resultado espera a que se lo vea, hasta un máximo', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)], antes: (b) => b.canal.alAplicar = Resultado.fallo);
      b.estado.oculto = true;
      await b.pedidos.aplicar(_a, TipoAccion.eficiencia);
      await t.pump();
      await t.pump(const Duration(minutes: 2));
      expect(find.text(Tx.accionFallo('HandBrake')), findsOneWidget);
      b.estado.oculto = false;
      await t.pump();
      await t.pump(const Duration(seconds: 11));
      expect(find.text(Tx.accionFallo('HandBrake')), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      expect(find.text(Tx.accionFallo('HandBrake')), findsNothing);
      b.estado.oculto = true;
      await b.pedidos.aplicar(_a, TipoAccion.eficiencia);
      await t.pump(const Duration(minutes: 11));
      b.estado.oculto = false;
      await t.pump();
      expect(find.text(Tx.accionFallo('HandBrake')), findsNothing);
    });
  });

  group('apretar, que cambie lo que hay debajo y soltar no hace nada', () {
    final otroComienzo = Incidente(
        id: 'cpu:', tipo: TipoIncidente.cpu, nivel: Nivel.critico, desde: DateTime(2026, 12, 10, 14), titulo: 'Título cpu', dato: '', objetivo: _a);
    for (final (que, nuevo) in [('otro programa', _inc(TipoIncidente.cpu, _b)), ('otro comienzo', otroComienzo), ('otro tipo', _inc(TipoIncidente.temperatura, _a))]) {
      for (final s in [Tx.modoEficiencia, Tx.pausar, Tx.ignorar1h, 'Cerrar HandBrake']) {
        testWidgets('$s, $que', (t) async {
          final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
          final dedo = await t.startGesture(t.getCenter(_boton(s)));
          await t.pump(const Duration(milliseconds: 20));
          b.recibir([nuevo]);
          await t.pump();
          await dedo.up();
          await t.pumpAndSettle();
          expect(b.canal.pedidos, isEmpty);
          expect(find.byType(Dialog), findsNothing);
          expect(b.control.ignorado(nuevo), isFalse);
        });
      }
    }

    testWidgets('«Modo eficiencia» que pasa a «Quitar» con el botón apretado no la quita', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      final dedo = await t.startGesture(t.getCenter(_boton(Tx.modoEficiencia)));
      await b.control.actuar(_a, TipoAccion.eficiencia, Origen.automatica);
      await t.pump();
      await dedo.up();
      await t.pumpAndSettle();
      expect(b.canal.pedidos, ['aplicar ${_a.clave} eficiencia']);
      expect(b.control.enCurso, hasLength(1));
    });

    testWidgets('«Deshacer» de la línea es de la acción que mostraba', (t) async {
      final b = await _montar(t, const []);
      await b.control.elegir(_a, TipoAccion.eficiencia);
      await t.pump();
      final dedo = await t.startGesture(t.getCenter(_boton(Tx.deshacer)));
      await b.control.deshacer(b.control.enCurso.single.id);
      await b.control.elegir(_b, TipoAccion.eficiencia);
      await t.pump();
      await dedo.up();
      await t.pumpAndSettle();
      expect(b.control.enCurso.single.clave, _b.clave);
    });
  });

  group('cuántos procesos abarca, al abrir la confirmación', () {
    for (final s in [Tx.pausar, 'Cerrar HandBrake']) {
      testWidgets(s, (t) async {
        final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
        b.estado.alternarPausa(); // la tarjeta no se redibuja, pero el número es el de ahora
        b.apps = [_app(_a, procesos: 3)];
        b.recibir();
        await t.pump();
        await _tocar(t, s);
        expect(find.textContaining('Abarca 3 procesos'), findsOneWidget);
      });
    }

    testWidgets('forzar: los que quedan, no los que había al pedir el cierre', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await _tocar(t, 'Cerrar HandBrake');
      expect(find.textContaining('Abarca 12 procesos'), findsOneWidget);
      await _tocar(t, 'Cerrar HandBrake', enDialogo: true);
      await t.pump(U.esperaCierre);
      await t.pumpAndSettle();
      b.apps = [_app(_a, procesos: 3)];
      b.recibir();
      await t.pump();
      await _tocar(t, Tx.forzarCierre);
      expect(find.textContaining('Abarca 3 procesos'), findsOneWidget);
      await _vencer(t);
    });
  });

  group('teclado', () {
    /// El texto del botón con el foco; null si no lo tiene ninguno.
    String? enfocado() => FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<Boton>()?.texto;
    Future<void> tecla(WidgetTester t, LogicalKeyboardKey k) async {
      await t.sendKeyEvent(k);
      await t.pumpAndSettle();
    }

    testWidgets('un segundo Enter actúa sobre el botón nuevo', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await tecla(t, LogicalKeyboardKey.tab);
      await tecla(t, LogicalKeyboardKey.enter);
      expect(enfocado(), Tx.quitarEficiencia);
      await tecla(t, LogicalKeyboardKey.enter);
      expect(b.control.enCurso, isEmpty);
      expect(enfocado(), Tx.modoEficiencia);
    });

    testWidgets('pausar y reanudar, con la confirmación en el medio', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await tecla(t, LogicalKeyboardKey.tab);
      await tecla(t, LogicalKeyboardKey.tab);
      expect(enfocado(), Tx.pausar);
      await tecla(t, LogicalKeyboardKey.enter);
      expect(enfocado(), Tx.cancelar);
      await tecla(t, LogicalKeyboardKey.tab);
      await tecla(t, LogicalKeyboardKey.enter);
      expect(b.control.enCurso.single.tipo, TipoAccion.pausa);
      expect(enfocado(), Tx.reanudar);
      await tecla(t, LogicalKeyboardKey.enter);
      expect(b.control.enCurso, isEmpty);
    });

    testWidgets('mientras espera conserva el foco sin repetir el pedido', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      final d = b.canal.demora = Completer<void>();
      await tecla(t, LogicalKeyboardKey.tab);
      await tecla(t, LogicalKeyboardKey.enter);
      await tecla(t, LogicalKeyboardKey.enter);
      expect(b.canal.pedidos, hasLength(1));
      expect(enfocado(), Tx.modoEficiencia);
      d.complete();
      await t.pumpAndSettle();
      expect(enfocado(), Tx.quitarEficiencia);
    });

    testWidgets('«Deshacer» de la línea: al irse, el foco pasa al botón de ese programa', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await b.control.elegir(_a, TipoAccion.eficiencia);
      await t.pump();
      await tecla(t, LogicalKeyboardKey.tab);
      expect(enfocado(), Tx.deshacer);
      await tecla(t, LogicalKeyboardKey.enter);
      expect(b.control.enCurso, isEmpty);
      expect(enfocado(), Tx.modoEficiencia);
    });

    testWidgets('el foco no pasa al botón de otro programa', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await tecla(t, LogicalKeyboardKey.tab);
      expect(enfocado(), Tx.modoEficiencia);
      b.recibir([_inc(TipoIncidente.cpu, _b)]);
      await t.pumpAndSettle();
      await tecla(t, LogicalKeyboardKey.enter);
      expect(b.canal.pedidos, isEmpty);
    });

    testWidgets('ningún botón queda marcado sin tener el foco', (t) async {
      final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
      await tecla(t, LogicalKeyboardKey.tab);
      final d = b.canal.demora = Completer<void>();
      await tecla(t, LogicalKeyboardKey.enter);
      FocusManager.instance.primaryFocus!.unfocus();
      await t.pump();
      d.complete();
      await t.pumpAndSettle();
      expect(enfocado(), isNull);
      final marcas = t.widgetList<Container>(find.descendant(of: find.byType(Boton), matching: find.byType(Container))).where((c) => c.foregroundDecoration != null);
      expect(marcas, isEmpty);
    });
  });

  testWidgets('ignorar: queda dicho hasta cuándo, y vence', (t) async {
    final b = await _montar(t, [_inc(TipoIncidente.cpu, _a)]);
    await _tocar(t, Tx.ignorar1h);
    expect(b.control.ignorado(b.estado.incidentes.first), isTrue);
    expect(_boton(Tx.ignorar1h), findsNothing);
    expect(_habilitado(t, 'Ignorado hasta 15:02'), isFalse);
    b.ahora = b.ahora.add(const Duration(hours: 1));
    b.recibir();
    await t.pump();
    expect(_habilitado(t, Tx.ignorar1h), isTrue);
  });

  test('ningún texto de acciones promete un resultado', () {
    final s = File('lib/textos.dart').readAsStringSync();
    final desde = s.indexOf('// Acciones sobre un programa'), hasta = s.indexOf('// Datos de incidentes por regla');
    expect(desde, greaterThan(0));
    final promesas = RegExp(r'enfr|calor|calent|temperatura|batería|energ|consum|rápid|aceler|mejora', caseSensitive: false);
    expect(promesas.allMatches(s.substring(desde, hasta)).map((m) => m[0]), isEmpty);
    expect(Tx.eficienciaQueHace, 'Windows puede hacerlo ir más lento para dejar lugar a otros programas. Sigue funcionando.');
    expect(Tx.eficienciaNota, 'En modo eficiencia, Windows puede hacer ir más lento al programa para dejar lugar a otros. Sigue funcionando.');
  });

  group('sin desbordes', () {
    final tres = [
      _inc(TipoIncidente.cpu, _largo, completo: true),
      _inc(TipoIncidente.memoria, _b, completo: true),
      _inc(TipoIncidente.temperatura, _a, completo: true),
    ];

    Future<void> recorrer(WidgetTester t, Size tam, Paleta p, {double escala = 1}) async {
      final b = await _montar(t, tres,
          tam: tam, compacto: tam.width < 960, p: p, escala: escala, antes: (b) => b.apps = [_app(_largo), _app(_a), _app(_b)]);
      expect(t.takeException(), isNull);
      await b.control.elegir(_largo, TipoAccion.eficiencia);
      await t.pump();
      // Las celdas de Equipo tienen alto fijo y con el texto agrandado ya desbordaban: no es de esta pantalla.
      for (final v in [Tx.procesos, if (escala == 1) Tx.equipo, Tx.caracteristicas, Tx.incidentesN(3)]) {
        await t.tap(find.text(v));
        await t.pump();
        expect(t.takeException(), isNull, reason: v);
        expect(find.byType(Scrollable), findsNothing, reason: v);
      }
      // Todos los botones quedan dentro de la ventana y se pueden tocar.
      for (final s in [Tx.quitarEficiencia, Tx.pausar, Tx.ignorar1h, Tx.cerrarPrograma(_largo.nombre)]) {
        expect(_boton(s).hitTestable(), findsOneWidget, reason: s);
      }
      b.canal.alAplicar = Resultado.noSePudoAnotar;
      await b.pedidos.aplicar(_largo, TipoAccion.pausa);
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.textContaining(Tx.accionSinAnotar(_largo.nombre)), findsOneWidget);
      await t.tap(find.text('Título memoria').first); // el resultado pasa a la línea
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.textContaining(Tx.accionSinAnotar(_largo.nombre)), findsOneWidget);
      expect(_boton('Cerrar Chrome').hitTestable(), findsOneWidget);
      await _vencer(t);
    }

    for (final (nombre, p) in [('oscuro', Paleta.oscura), ('claro', Paleta.clara)]) {
      for (final tam in const [Size(660, 380), Size(1100, 720)]) {
        testWidgets('$nombre ${tam.width.toInt()}x${tam.height.toInt()}', (t) => recorrer(t, tam, p));
      }
    }

    for (final d in <Widget>[
      const ConfirmarPausa(nombre: 'HandBrake', procesos: 12),
      ConfirmarCierre(nombre: _largo.nombre, procesos: 120, forzar: false),
      ConfirmarCierre(nombre: _largo.nombre, procesos: 120, forzar: true),
    ]) {
      testWidgets('$d con el texto al 150 % y al 200 %', (t) async {
        const tam = Size(800, 520);
        await t.binding.setSurfaceSize(tam);
        addTearDown(() => t.binding.setSurfaceSize(null));
        for (final escala in [1.5, 2.0]) {
          await t.pumpWidget(envolver(MediaQuery(data: MediaQueryData(size: tam, textScaler: TextScaler.linear(escala)), child: d), tam: tam));
          await t.pump(ConfirmarCierre.espera);
          expect(t.takeException(), isNull);
          expect(t.getRect(find.byType(Boton).last).bottom, lessThanOrEqualTo(tam.height));
        }
      });
    }

    // Va al final: cargar la fuente cambia las medidas de lo que siga. Con la de las pruebas, el doble de ancha, el 150 %
    // no dice nada de la ventana real.
    final segoe = File(r'C:\Windows\Fonts\segoeui.ttf');
    testWidgets('texto al 150 % con Segoe UI', skip: !segoe.existsSync(), (t) async {
      final bytes = segoe.readAsBytesSync();
      for (final f in ['Segoe UI', 'Segoe UI Variable Text']) {
        await t.runAsync(() => (FontLoader(f)..addFont(Future.value(ByteData.sublistView(bytes)))).load());
      }
      for (final tam in const [Size(660, 380), Size(1100, 720)]) {
        await recorrer(t, tam, Paleta.oscura, escala: 1.5);
        await t.pumpWidget(const SizedBox());
      }
      // Con nombres comunes, tres incidentes y un resultado largo a la vista, la letra no baja del mínimo.
      for (final (tam, escala) in const [(Size(660, 380), 1.0), (Size(720, 436), 1.5)]) {
        final b = await _montar(t, [_inc(TipoIncidente.cpu, _a), _inc(TipoIncidente.memoria, _b), _inc(TipoIncidente.temperatura, _c)],
            tam: tam, compacto: true, escala: escala);
        b.canal.alAplicar = Resultado.noSePudoAnotar;
        await b.pedidos.aplicar(_a, TipoAccion.eficiencia);
        await t.pump();
        for (final e in t.renderObjectList<RenderEncoge>(find.byType(Encoge))) {
          expect(e.escala, greaterThanOrEqualTo(RenderEncoge.minimo - 1e-9), reason: '$tam $escala');
        }
        await _vencer(t);
        await t.pumpWidget(const SizedBox());
      }
    });
  });
}
