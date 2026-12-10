import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/canal.dart';
import 'package:monitor_sistema/acciones/control.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/registro_local.dart';
import 'package:monitor_sistema/simulacion.dart';

import '../ayudas.dart';

const _a = Objetivo('secreto|1', 'Programa Secreto'), _b = Objetivo('otro|2', 'Otro');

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
  void avisar() => _alCambiar?.call();

  Resultado alAplicar = Resultado.bien, alRevertir = Resultado.bien, alForzar = Resultado.bien;

  /// Con false, lo que se pide no cambia [estado].
  bool actua = true;
  RespuestaCierre alCerrar = (resultado: Resultado.bien, ventanas: 1, procesos: 1);
  bool abierto = true;
  Future<void>? demoraRevertirTodo, demoraAplicar;
  final evaluaciones = <String, List<Completer<Tocable>>>{};

  @override
  Future<Resultado> aplicar(String clave, TipoAccion t) async {
    pedidos.add('aplicar $clave ${t.name}');
    if (demoraAplicar != null) await demoraAplicar;
    if (actua) estado = {...estado, clave: (tipo: t, pausas: const [])};
    avisar();
    return alAplicar;
  }

  @override
  Future<Resultado> revertir(String clave) async {
    pedidos.add('revertir $clave');
    if (actua) estado = {...estado}..remove(clave);
    avisar();
    return alRevertir;
  }

  @override
  Future<void> revertirTodo() async {
    pedidos.add('revertirTodo');
    if (demoraRevertirTodo != null) return demoraRevertirTodo;
    if (actua) estado = {};
    avisar();
  }

  @override
  Future<Tocable> evaluar(String clave) {
    pedidos.add('evaluar $clave');
    final c = Completer<Tocable>();
    (evaluaciones[clave] ??= []).add(c);
    return c.future;
  }

  @override
  Future<RespuestaCierre> cerrar(String clave) async {
    pedidos.add('cerrar $clave');
    return alCerrar;
  }

  @override
  Future<Resultado> forzar(String clave) async {
    pedidos.add('forzar $clave');
    return alForzar;
  }

  @override
  Future<bool> sigueAbierto(String clave) async {
    pedidos.add('sigue $clave');
    return abierto;
  }

  @override
  void extender() => pedidos.add('extender');
  @override
  void olvidar() => pedidos.add('olvidar');

  int cuantos(String que) => pedidos.where((p) => p.startsWith(que)).length;
}

Incidente _inc({TipoIncidente tipo = TipoIncidente.cpu, Nivel nivel = Nivel.advertencia, Objetivo? o = _a, String? id, DateTime? desde}) => Incidente(
    id: id ?? '${tipo.name}:', tipo: tipo, nivel: nivel, desde: desde ?? DateTime(2026, 12, 10, 9), titulo: 'x', dato: '', objetivo: o);

void main() {
  late _Canal canal;
  late ControlAcciones c;
  late DateTime ahora;
  late List<Set<String>> congeladas;
  var avisos = 0;

  setUp(() {
    ahora = DateTime(2026, 12, 10, 14, 2);
    canal = _Canal();
    congeladas = [];
    avisos = 0;
    c = ControlAcciones(canal, reloj: () => ahora, alCambiarProgramas: congeladas.add)..addListener(() => avisos++);
  });

  group('lo que está en curso', () {
    test('elegir: queda con su nombre, origen y hora; deshacer lo saca', () async {
      expect(await c.elegir(_a, TipoAccion.eficiencia), Resultado.bien);
      final e = c.enCurso.single;
      expect((e.clave, e.nombre, e.tipo, e.origen, e.desde), (_a.clave, _a.nombre, TipoAccion.eficiencia, Origen.elegida, ahora));
      expect(avisos, greaterThan(0));
      expect(await c.deshacer(e.id), Resultado.bien);
      expect(c.enCurso, isEmpty);
      expect(canal.pedidos, ['aplicar ${_a.clave} eficiencia', 'revertir ${_a.clave}']);
    });

    test('el id no se repite: el de una acción vieja no deshace la nueva', () async {
      await c.elegir(_a, TipoAccion.eficiencia);
      final viejo = c.enCurso.single.id;
      await c.elegir(_a, TipoAccion.pausa);
      expect(c.enCurso.single.tipo, TipoAccion.pausa);
      expect(await c.deshacer(viejo), Resultado.terminado);
      expect(canal.cuantos('revertir'), 0);
      expect(c.enCurso, hasLength(1));
    });

    test('repetir la misma acción no la empieza de nuevo', () async {
      await c.elegir(_a, TipoAccion.eficiencia);
      final e = c.enCurso.single;
      ahora = ahora.add(const Duration(minutes: 3));
      await c.elegir(_a, TipoAccion.eficiencia);
      expect((c.enCurso.single.id, c.enCurso.single.desde), (e.id, e.desde));
    });

    test('una automática que el dueño elige pasa a ser suya', () async {
      await c.actuar(_a, TipoAccion.eficiencia, Origen.automatica);
      final e = c.enCurso.single;
      expect(e.origen, Origen.automatica);
      await c.elegir(_a, TipoAccion.eficiencia);
      expect((c.enCurso.single.origen, c.enCurso.single.id), (Origen.elegida, e.id));
    });

    test('una automática no pisa la del dueño, tampoco si todavía no terminó de aplicarse', () async {
      final demora = Completer<void>();
      canal.demoraAplicar = demora.future;
      final f = c.elegir(_a, TipoAccion.pausa);
      expect(await c.actuar(_a, TipoAccion.eficiencia, Origen.automatica), Resultado.fallo);
      demora.complete();
      await f;
      expect(await c.actuar(_a, TipoAccion.eficiencia, Origen.automatica), Resultado.fallo);
      expect(canal.cuantos('aplicar'), 1);
      expect((c.enCurso.single.tipo, c.enCurso.single.origen), (TipoAccion.pausa, Origen.elegida));
    });

    test('si no se pudo aplicar no queda nada, y devuelve por qué', () async {
      canal
        ..actua = false
        ..alAplicar = Resultado.requiereAdmin;
      expect(await c.elegir(_a, TipoAccion.eficiencia), Resultado.requiereAdmin);
      expect(c.enCurso, isEmpty);
    });

    test('si el isolate contestó tarde pero llegó a actuar, se ve igual y se puede deshacer', () async {
      canal
        ..actua = false
        ..alAplicar = Resultado.fallo;
      await c.elegir(_a, TipoAccion.pausa);
      canal
        ..actua = true
        ..estado = {_a.clave: (tipo: TipoAccion.pausa, pausas: const [])}
        ..avisar();
      expect((c.enCurso.single.nombre, c.enCurso.single.origen), (_a.nombre, Origen.elegida));
      expect(await c.deshacer(c.enCurso.single.id), Resultado.bien);
    });

    test('deshacer que sale a medias o falla lo dice; si el isolate no lo hizo, sigue en curso', () async {
      await c.elegir(_a, TipoAccion.eficiencia);
      canal.alRevertir = Resultado.parcial;
      expect(await c.deshacer(c.enCurso.single.id), Resultado.parcial);
      expect(c.enCurso, isEmpty);
      await c.elegir(_a, TipoAccion.eficiencia);
      canal
        ..actua = false
        ..alRevertir = Resultado.fallo;
      expect(await c.deshacer(c.enCurso.single.id), Resultado.fallo);
      expect(c.enCurso, hasLength(1));
    });

    test('el programa se cierra: sale de lo que está en curso', () async {
      await c.elegir(_a, TipoAccion.eficiencia);
      await c.elegir(_b, TipoAccion.pausa);
      canal
        ..estado = {_b.clave: canal.estado[_b.clave]!}
        ..avisar();
      expect(c.enCurso.map((e) => e.clave), [_b.clave]);
    });

    test('las líneas base se congelan al empezar y se sueltan al deshacer; sólo se avisa si cambia', () async {
      await c.elegir(_a, TipoAccion.eficiencia);
      await c.elegir(_b, TipoAccion.eficiencia);
      await c.elegir(_b, TipoAccion.pausa);
      canal.avisar();
      await c.deshacerTodo();
      expect(congeladas, [
        {_a.clave},
        {_a.clave, _b.clave},
        <String>{}
      ]);
      expect(c.enCurso, isEmpty);
    });

    test('una respuesta sin cambios no redibuja', () async {
      await c.elegir(_a, TipoAccion.eficiencia);
      final antes = avisos;
      canal.avisar();
      expect(avisos, antes);
    });
  });

  group('tocable', () {
    Future<void> contestar(Tocable t, {Objetivo o = _a}) async {
      canal.evaluaciones[o.clave]!.last.complete(t);
      await pumpEventQueue();
    }

    void recibir([List<Incidente>? vivos]) => c.alRecibir(muestra(), vivos ?? [_inc()]);

    test('null mientras se averigua, y no se vuelve a preguntar en cada muestra', () async {
      recibir();
      recibir();
      expect(c.tocable(_a.clave), isNull);
      expect(canal.cuantos('evaluar'), 1);
      await contestar(Tocable.si);
      expect(c.tocable(_a.clave), Tocable.si);
      recibir();
      expect(canal.cuantos('evaluar'), 1);
    });

    test('un «nunca» pasajero se vuelve a averiguar, sin perder el valor mientras tanto', () async {
      recibir();
      await contestar(Tocable.nunca);
      ahora = ahora.add(U.reevaluarTocable);
      recibir();
      expect(canal.cuantos('evaluar'), 2);
      expect(c.tocable(_a.clave), Tocable.nunca);
      await contestar(Tocable.si);
      expect(c.tocable(_a.clave), Tocable.si);
    });

    test('al cambiar el objetivo se averigua el nuevo, y el anterior se olvida', () async {
      recibir();
      await contestar(Tocable.si);
      recibir([_inc(o: _b)]);
      expect(c.tocable(_b.clave), isNull);
      expect(canal.cuantos('evaluar ${_b.clave}'), 1);
      recibir();
      expect(c.tocable(_a.clave), isNull);
      expect(canal.cuantos('evaluar ${_a.clave}'), 2);
    });

    test('si el reloj se atrasa, se vuelve a averiguar', () async {
      recibir();
      await contestar(Tocable.nunca);
      ahora = ahora.subtract(const Duration(hours: 5));
      recibir();
      expect(canal.cuantos('evaluar'), 2);
    });

    test('sin objetivo no se pregunta nada; extender se pide siempre', () {
      recibir([_inc(o: null)]);
      recibir(const []);
      expect(canal.pedidos, ['extender', 'extender']);
    });
  });

  group('ignorar', () {
    test('calla una hora ese tipo y ese programa, también si pasa a crítico; después vuelve', () {
      c.ignorar(_inc());
      expect(c.ignorado(_inc()), isTrue);
      expect(c.ignorado(_inc(nivel: Nivel.critico)), isTrue);
      expect(c.ignorado(_inc(desde: DateTime(2026, 12, 10, 14, 30))), isTrue, reason: 'otro incidente del mismo programa');
      ahora = ahora.add(const Duration(minutes: 59));
      expect(c.ignorado(_inc()), isTrue);
      ahora = ahora.add(const Duration(minutes: 1));
      expect(c.ignorado(_inc()), isFalse);
    });

    test('con otra causa o de otro tipo vuelve a avisar', () {
      c.ignorar(_inc());
      expect(c.ignorado(_inc(o: _b)), isFalse);
      expect(c.ignorado(_inc(tipo: TipoIncidente.temperatura)), isFalse);
    });

    test('el mismo incidente que se queda un momento sin causa sigue callado; otro sin causa, no', () {
      c.ignorar(_inc());
      expect(c.ignorado(_inc(o: null, nivel: Nivel.critico)), isTrue);
      expect(c.ignorado(_inc(o: null, desde: DateTime(2026, 12, 10, 14, 30))), isFalse);
    });

    test('sin programa identificado vale para el tipo entero', () {
      c.ignorar(_inc(o: null));
      expect(c.ignorado(_inc(o: null)), isTrue);
      expect(c.ignorado(_inc(o: _b)), isTrue);
      expect(c.ignorado(_inc(tipo: TipoIncidente.memoria, o: null)), isFalse);
    });

    test('si el reloj se atrasa no queda callado de más; al vencer avisa a la pantalla', () {
      c.ignorar(_inc());
      final antes = avisos;
      c.alRecibir(muestra(), const []);
      expect(avisos, antes);
      ahora = ahora.subtract(const Duration(hours: 3));
      expect(c.ignorado(_inc()), isFalse);
      c.alRecibir(muestra(), const []);
      expect(avisos, antes + 1);
    });
  });

  group('cerrar', () {
    /// Pide el cierre y avanza [pasos] de 100 ms; devuelve lo que contestó y cuánto tardó (null si todavía no).
    Future<(CierrePedido?, int)> pedir(WidgetTester t, {int pasos = 80, int? seCierraA}) async {
      CierrePedido? r;
      unawaited(c.cerrar(_a).then((x) => r = x));
      await t.pump();
      var ms = 0;
      for (; r == null && ms < pasos * 100; ms += 100) {
        if (seCierraA != null && ms >= seCierraA) canal.abierto = false;
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.pump(U.sondeoCierre); // el último sondeo pendiente
      return (r, ms);
    }

    testWidgets('con ventanas espera 5 s y dice que sigue abierto', (t) async {
      final (r, ms) = await pedir(t);
      expect(r, (estado: EstadoCierre.sigueAbierto, error: null));
      expect(ms, inInclusiveRange(4900, 5200));
    });

    testWidgets('si se cierra antes, no espera de más', (t) async {
      final (r, ms) = await pedir(t, seCierraA: 1000);
      expect(r, (estado: EstadoCierre.cerrado, error: null));
      expect(ms, lessThanOrEqualTo(1500));
      expect(canal.pedidos.last, 'extender', reason: 'para que salga enseguida de lo que está en curso');
    });

    testWidgets('sin ventanas contesta enseguida', (t) async {
      canal.alCerrar = (resultado: Resultado.bien, ventanas: 0, procesos: 3);
      final (r, ms) = await pedir(t);
      expect((r!.estado, ms), (EstadoCierre.sinVentanas, 0));
      expect(canal.cuantos('sigue'), 0);
    });

    testWidgets('el error del isolate vuelve tal cual; si ya no estaba, quedó cerrado', (t) async {
      canal.alCerrar = (resultado: Resultado.requiereAdmin, ventanas: 0, procesos: 0);
      expect((await pedir(t)).$1, (estado: EstadoCierre.error, error: Resultado.requiereAdmin));
      canal.alCerrar = (resultado: Resultado.terminado, ventanas: 0, procesos: 0);
      expect((await pedir(t)).$1!.estado, EstadoCierre.cerrado);
    });

    test('forzar devuelve el resultado', () async {
      canal.alForzar = Resultado.parcial;
      expect(await c.forzarCierre(_a), Resultado.parcial);
      expect(canal.pedidos.first, 'forzar ${_a.clave}');
    });
  });

  group('salir', () {
    test('revierte, y después ya no actúa ni extiende', () async {
      await c.elegir(_a, TipoAccion.pausa);
      await c.alSalir(const Duration(seconds: 1));
      expect(canal.pedidos.last, 'revertirTodo');
      c.alRecibir(muestra(), [_inc()]);
      expect(await c.elegir(_a, TipoAccion.eficiencia), Resultado.fallo);
      expect((await c.cerrar(_a)).estado, EstadoCierre.error);
      expect(await c.forzarCierre(_a), Resultado.fallo);
      expect(canal.pedidos.last, 'revertirTodo');
    });

    test('no espera más de lo que se le da y no lanza', () async {
      canal.demoraRevertirTodo = Completer<void>().future;
      final reloj = Stopwatch()..start();
      await c.alSalir(const Duration(milliseconds: 100));
      expect(reloj.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  test('el registro y el conteo llevan tipo, origen y resultado, nunca el programa', () async {
    final dir = Directory.systemTemp.createTempSync('control_acciones_');
    iniciarRegistro(dir, archivoRegistroApp);
    addTearDown(() {
      cerrarRegistro();
      dir.deleteSync(recursive: true);
    });
    await c.elegir(_a, TipoAccion.eficiencia);
    await c.deshacer(c.enCurso.single.id);
    canal.alAplicar = Resultado.parcial;
    await c.elegir(_a, TipoAccion.eficiencia);
    await c.actuar(_b, TipoAccion.eficiencia, Origen.automatica);
    canal.alCerrar = (resultado: Resultado.nunca, ventanas: 0, procesos: 0);
    await c.cerrar(_a);
    await c.forzarCierre(_a);
    c.ignorar(_inc());
    await c.deshacerTodo();
    final s = File('${dir.path}/$archivoRegistroApp').readAsStringSync();
    expect(s, stringContainsInOrder(['eficiencia (elegida): bien', 'deshacer eficiencia (elegida): bien', 'eficiencia (elegida): parcial',
      'eficiencia (automatica): parcial', 'cerrar (elegida): nunca', 'forzar cierre (elegida): bien', 'ignorar (elegida): cpu']));
    for (final nombre in ['ecreto', 'otro|', 'Otro']) {
      expect(s, isNot(contains(nombre)));
    }
    final e = c.conteo.firstWhere((x) => x.que == 'eficiencia' && x.origen == Origen.elegida);
    expect(e.resultados, {'bien': 1, 'parcial': 1});
    expect(c.conteo.map((x) => x.que), containsAll(['cerrar', 'forzar cierre', 'ignorar', 'deshacer eficiencia']));
    c.olvidar();
    expect(canal.pedidos.last, 'olvidar');
    expect(c.conteo, isEmpty);
  });

  test('después de dispose, una respuesta tardía no lanza', () async {
    final demora = Completer<void>();
    canal.demoraAplicar = demora.future;
    final f = c.elegir(_a, TipoAccion.eficiencia);
    c.alRecibir(muestra(), [_inc()]);
    c.dispose();
    demora.complete();
    canal.evaluaciones[_a.clave]!.single.complete(Tocable.si);
    expect(await f, Resultado.bien);
  });

  group('con MONITOR_SIMULAR', () {
    test('el canal es el simulado, y todo se comporta como si actuara', () async {
      final dir = Directory.systemTemp.createTempSync('simulado_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final s = await canalPorEntorno({'MONITOR_SIMULAR': '1'}, dir);
      expect(s, isA<CanalSimulado>());
      expect(dir.listSync(), isEmpty);
      final c = ControlAcciones(s);
      c.alRecibir(muestra(), [_inc()]);
      await pumpEventQueue();
      expect(c.tocable(_a.clave), Tocable.si);
      await c.elegir(_a, TipoAccion.eficiencia);
      await c.elegir(_a, TipoAccion.pausa);
      expect(c.enCurso.single.tipo, TipoAccion.pausa);
      expect(await c.deshacer(c.enCurso.single.id), Resultado.bien);
      await c.elegir(_a, TipoAccion.pausa);
      expect((await c.cerrar(_a)).estado, EstadoCierre.cerrado);
      expect(c.enCurso, isEmpty);
    });
  });
}
