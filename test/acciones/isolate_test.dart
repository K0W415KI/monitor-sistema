// El isolate de acciones con procesos falsos y, al final, con procesos que crea la propia prueba.
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/control.dart';
import 'package:monitor_sistema/acciones/diario.dart';
import 'package:monitor_sistema/acciones/isolate.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/acciones/procesos.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/nativo.dart';
import 'package:monitor_sistema/sensores/apps.dart';

import '../ayudas.dart';

const EstadoEco _normal = (control: 0, estado: 0), _eficiente = (control: 1, estado: 1);

/// Vive dentro del isolate. Cada clave pide un comportamiento, y lo que hace queda en `hechos.txt`:
/// `morir…` termina el isolate, `lanza…` falla, `lento…` lo traba 600 ms, `cae…` muere al pausar su segundo proceso y
/// `pegado…` no se puede deshacer.
class _Falso implements ControlProcesos {
  _Falso(this.datos);
  final String datos;

  void _anotar(String que) => File('$datos/hechos.txt').writeAsStringSync('$que\n', mode: FileMode.append, flush: true);

  @override
  List<IdProceso>? deClave(String clave) {
    _anotar('lista $clave');
    if (clave.startsWith('morir')) Isolate.exit();
    if (clave.startsWith('lanza')) throw StateError('a propósito');
    if (clave.startsWith('lento')) sleep(const Duration(milliseconds: 600));
    if (clave.startsWith('pegado')) return [(pid: 16, creado: 1)];
    return [for (final pid in clave.startsWith('cae') ? [4, 8] : [4]) (pid: pid, creado: 1)];
  }

  @override
  Map<String, List<IdProceso>>? deClaves(Set<String> claves) => {for (final c in claves) c: deClave(c)!};
  @override
  Tocable evaluar(IdProceso p) => Tocable.si;
  final _eco = <IdProceso, EstadoEco>{};
  @override
  EstadoEco? leerEco(IdProceso p) => _eco[p] ?? _normal;
  @override
  bool ponerEco(IdProceso p, EstadoEco e) {
    if (p.pid == 16 && e == _normal) return false;
    _eco[p] = e;
    return true;
  }

  @override
  bool get puedePausar => true;
  @override
  int? pausar(IdProceso p) {
    if (p.pid == 8) Isolate.exit();
    return 1000 + p.pid;
  }

  @override
  void soltar(int handle) => _anotar('soltar $handle');
  @override
  bool esPausa(int handle) => handle == 1004;
  @override
  int get ultimoError => 0xC0000022 - 0x100000000;
  @override
  int ventanas(List<IdProceso> ps) => ps.length;
  @override
  int pedirCierre(List<IdProceso> ps) => ps.length;
  @override
  bool terminar(IdProceso p) => true;
}

void _falso(ArranqueAcciones a) => atenderAcciones(a, _Falso(a.datos));

void _arranqueLento(ArranqueAcciones a) {
  sleep(const Duration(milliseconds: 800));
  _falso(a);
}

/// Muere antes de estar listo las dos primeras veces.
void _arranqueRoto(ArranqueAcciones a) {
  final f = File('${a.datos}/arranques.txt')..writeAsStringSync('x', mode: FileMode.append, flush: true);
  if (f.lengthSync() < 3) Isolate.exit();
  _falso(a);
}

/// Procesos de verdad, pero la lista sólo trae los que anotó la prueba: ningún otro programa del equipo con el mismo
/// nombre puede entrar en la acción. La clave `morir` termina el isolate.
class _Propios extends ProcesosWindows {
  _Propios(String datos)
      : super(
            listar: () {
              final mios = File('$datos/mios.txt').readAsLinesSync().toSet();
              return [
                for (final q in procesos())
                  // El 4 (System) está siempre: con la lista vacía parecería que no se pudo leer. Nunca se toca.
                  if (q.pid == 4 || mios.contains('${q.pid} ${q.creado}')) q
              ];
            });

  @override
  List<IdProceso>? deClave(String clave) => clave == 'morir' ? Isolate.exit() : super.deClave(clave);
}

void _nativo(ArranqueAcciones a) => atenderAcciones(a, _Propios(a.datos));

void main() {
  late Directory dir;
  final canales = <CanalIsolate>[];
  setUp(() => dir = Directory.systemTemp.createTempSync('isolate_acciones_'));
  tearDown(() async {
    for (final c in canales) {
      await c.detener();
    }
    canales.clear();
    dir.deleteSync(recursive: true);
  });

  Future<CanalIsolate> iniciar(void Function(ArranqueAcciones) principal,
      {Duration limite = const Duration(seconds: 5), Duration relanzarTras = const Duration(milliseconds: 50), Duration arranque = const Duration(seconds: 20)}) async {
    final c = await iniciarAcciones(dir, principal: principal, limite: limite, relanzarTras: relanzarTras, arranque: arranque);
    canales.add(c);
    return c;
  }

  List<String> hechos() {
    final f = File('${dir.path}/hechos.txt');
    return f.existsSync() ? f.readAsLinesSync() : const [];
  }

  Future<void> hasta(bool Function() listo, String que, {int segundos = 30}) async {
    final r = Stopwatch()..start();
    while (!listo()) {
      if (r.elapsed.inSeconds >= segundos) fail('No pasó en $segundos s: $que');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  group('con procesos falsos', () {
    test('aplica, avisa el cambio antes de contestar y deshace', () async {
      final c = await iniciar(_falso);
      expect(c.puedePausar, isTrue);
      final vistos = <Set<String>>[];
      c.alCambiar = () => vistos.add({...c.estado.keys});
      expect(await c.evaluar('a|1'), Tocable.si);
      expect((await c.aplicar('a|1', TipoAccion.pausa)).resultado, Resultado.bien);
      expect(vistos.last, {'a|1'});
      expect(c.estado['a|1']!.pausas.single.handle, 1004);
      expect(await c.cerrar('b|1'), (resultado: Resultado.bien, ventanas: 1, procesos: 1, reanudado: false));
      expect(await c.sigueAbierto('b|1'), isTrue);
      expect((await c.forzar('b|1')).resultado, Resultado.bien);
      expect((await c.revertir('a|1')).resultado, Resultado.bien);
      expect(c.estado, isEmpty);
      expect((await c.aplicar('a|1', TipoAccion.eficiencia)).resultado, Resultado.bien);
      expect((await c.revertirTodo()).sinDeshacer, isEmpty);
      expect(c.estado, isEmpty);
    });

    test('lo que no se pudo deshacer vuelve con su código, y figura pendiente aunque el isolate se relance', () async {
      final c = await iniciar(_falso);
      await c.aplicar('pegado|1', TipoAccion.eficiencia);
      final r = await c.revertirTodo();
      expect(r.sinDeshacer, {'pegado|1'});
      expect(r.codigo, 0xC0000022 - 0x100000000);
      expect(c.estado, isEmpty);
      expect(c.pendientes, {'pegado|1'});
      final otra = await c.revertir('pegado|1');
      expect(otra, (resultado: Resultado.fallo, codigo: 0xC0000022 - 0x100000000));
      await c.evaluar('morir|1');
      await c.evaluar('a|1');
      expect(c.pendientes, {'pegado|1'});
    });

    test('si no contesta, revertirTodo dice que no se sabe de ninguno', () async {
      final c = await iniciar(_falso, limite: const Duration(milliseconds: 200));
      await c.aplicar('a|1', TipoAccion.pausa);
      final lento = c.evaluar('lento|1');
      expect((await c.revertirTodo()).sinDeshacer, {'a|1'});
      await lento;
    });

    test('deshacer una acción que otra reemplazó no toca la nueva', () async {
      final c = await iniciar(_falso);
      await c.aplicar('a|1', TipoAccion.eficiencia);
      final vieja = c.estado['a|1']!.accion;
      // Los dos salen antes de que la interfaz sepa de la pausa.
      final pausa = c.aplicar('a|1', TipoAccion.pausa), deshacer = c.revertir('a|1', accion: vieja);
      expect((await pausa).resultado, Resultado.bien);
      expect((await deshacer).resultado, Resultado.terminado);
      expect(c.estado['a|1']!.tipo, TipoAccion.pausa);
    });

    test('si muere en medio de un pedido, contesta fallo enseguida, se relanza con las pausas y se pueden deshacer', () async {
      final c = await iniciar(_falso);
      await c.aplicar('a|1', TipoAccion.pausa);
      final reloj = Stopwatch()..start();
      expect((await c.aplicar('morir|1', TipoAccion.eficiencia)).resultado, Resultado.fallo);
      expect(reloj.elapsed, lessThan(const Duration(seconds: 4)), reason: 'no espera el límite');
      expect(c.estado.keys, ['a|1']);
      // Se pide sin isolate: lo hace el que viene.
      expect((await c.revertir('a|1')).resultado, Resultado.bien);
      expect(hechos().where((h) => h.startsWith('soltar')), ['soltar 1004']);
      expect(c.estado, isEmpty);
    });

    test('si muere entre dos pausas, se conoce la que llegó a abrir', () async {
      final c = await iniciar(_falso);
      expect((await c.aplicar('cae|1', TipoAccion.pausa)).resultado, Resultado.fallo);
      expect(c.estado['cae|1']!.pausas, [(id: (pid: 4, creado: 1), handle: 1004)]);
      expect((await c.revertir('cae|1')).resultado, Resultado.bien);
      expect(hechos().last, 'soltar 1004');
    });

    test('los demás pedidos también se resuelven si muere, con lo que menos promete', () async {
      final c = await iniciar(_falso);
      expect(await c.evaluar('morir|1'), Tocable.nunca);
      expect(await c.sigueAbierto('morir|1'), isTrue);
      expect((await c.cerrar('morir|1')).resultado, Resultado.fallo);
      expect((await c.forzar('morir|1')).resultado, Resultado.fallo);
    });

    test('un error en un pedido no tumba el isolate', () async {
      final c = await iniciar(_falso);
      final reloj = Stopwatch()..start();
      expect((await c.aplicar('lanza|1', TipoAccion.pausa)).resultado, Resultado.fallo);
      expect(reloj.elapsed, lessThan(const Duration(seconds: 4)));
      expect((await c.aplicar('a|1', TipoAccion.pausa)).resultado, Resultado.bien);
    });

    test('si no contesta a tiempo, fallo; lo que venció en la cola no se hace después', () async {
      final c = await iniciar(_falso, limite: const Duration(milliseconds: 200));
      final lento = c.aplicar('lento|1', TipoAccion.pausa), detras = c.forzar('b|1');
      expect((await lento).resultado, Resultado.fallo);
      expect((await detras).resultado, Resultado.fallo);
      expect(c.sinConfirmar('lento|1'), isTrue, reason: 'venció, pero todavía se puede aplicar');
      // Mientras está trabado no se le amontonan consultas.
      expect(await c.evaluar('z|1'), Tocable.nunca);
      await hasta(() => c.estado.containsKey('lento|1'), 'que termine lo que estaba haciendo');
      expect(c.sinConfirmar('lento|1'), isFalse);
      expect((await c.revertir('lento|1')).resultado, Resultado.bien);
      expect(hechos().where((h) => h.endsWith('b|1') || h.endsWith('z|1')), isEmpty);
    });

    test('extender no se acumula si el isolate está ocupado', () async {
      final c = await iniciar(_falso);
      await c.aplicar('lento|1', TipoAccion.pausa);
      final antes = hechos().length;
      for (var i = 0; i < 20; i++) {
        c.extender();
      }
      expect(await c.evaluar('fin|1'), Tocable.si);
      expect(hechos().sublist(antes), ['lista lento|1', 'lista fin|1']);
      c.extender();
      await hasta(() => hechos().length == antes + 3, 'que extienda de nuevo');
    });

    test('un arranque trabado no frena la app: sigue, y los pedidos se atienden al terminar', () async {
      final reloj = Stopwatch()..start();
      final c = await iniciar(_arranqueLento, arranque: const Duration(milliseconds: 100));
      expect(reloj.elapsed, lessThan(const Duration(milliseconds: 700)));
      expect(c.puedePausar, isFalse);
      expect((await c.aplicar('a|1', TipoAccion.pausa)).resultado, Resultado.bien);
      expect(c.puedePausar, isTrue);
    });

    test('si muere al arrancar, se vuelve a lanzar', () async {
      final c = await iniciar(_arranqueRoto);
      expect((await c.aplicar('a|1', TipoAccion.pausa)).resultado, Resultado.bien);
    });

    test('salir con el isolate caído no espera el relanzamiento programado', () async {
      final c = await iniciar(_falso, relanzarTras: const Duration(seconds: 30));
      await c.aplicar('a|1', TipoAccion.pausa);
      await c.evaluar('morir|1');
      final reloj = Stopwatch()..start();
      await c.revertirTodo();
      expect(reloj.elapsed, lessThan(const Duration(seconds: 4)));
      expect(hechos().last, 'soltar 1004');
    });

    test('«Borrar historial» con el archivo tomado: se olvida apenas se puede leer', () async {
      final viejo = Diario(dir)
        ..programas = {'x': MemoriaPrograma(automaticasMs: [DateTime.now().millisecondsSinceEpoch])};
      expect(viejo.guardar(), isTrue);
      final archivo = File('${dir.path}/acciones.json'), malo = File('${archivo.path}.malo')..writeAsStringSync('viejo');
      final bloqueo = archivo.openSync(mode: FileMode.append)..lockSync(FileLock.exclusive);
      final c = await iniciar(_falso);
      c.olvidar();
      expect(await c.evaluar('a|1'), Tocable.si);
      expect(malo.existsSync(), isFalse);
      bloqueo.closeSync();
      expect((Diario(dir)..cargar()).programas, isNotEmpty);
      // Una muestra cada tanto, como en la app; la escritura se reintenta a los 2 s.
      await hasta(() {
        c.extender();
        return (Diario(dir)..cargar()).programas.isEmpty;
      }, 'que olvide lo que había');
    });
  });

  group('con procesos propios', () {
    final creados = <Process>[];
    tearDown(() async {
      for (final x in creados) {
        x.kill();
      }
      for (final x in creados) {
        await x.exitCode.timeout(const Duration(seconds: 30));
      }
      creados.clear();
    });

    const p = ProcesosWindows();

    Future<(IdProceso, Objetivo)> lanzar(String exe, List<String> args) async {
      final x = await Process.start(exe, args);
      creados.add(x);
      final q = procesos().firstWhere((q) => q.pid == x.pid);
      File('${dir.path}/mios.txt').writeAsStringSync('${q.pid} ${q.creado}\n', mode: FileMode.append);
      return ((pid: q.pid, creado: q.creado), Objetivo(claveApp(q.nombre, rutaImagen(q.pid)), 'Prueba'));
    }

    /// Espera una tecla que nunca llega.
    Future<(IdProceso, Objetivo)> quieto() => lanzar('cmd.exe', ['/c', 'pause']);

    test('al arrancar quita lo que dejó una sesión cortada, antes de seguir', () async {
      final (id, o) = await quieto();
      final original = p.leerEco(id)!;
      expect(
          (Diario(dir)..procesos = [EntradaDiario(id: id, huella: huellaDe(o.clave), antes: original, puso: _eficiente)]).guardar(), isTrue);
      expect(p.ponerEco(id, _eficiente), isTrue);
      await iniciar(_nativo);
      expect(p.leerEco(id), original);
    }, tags: ['nativo']);

    test('de punta a punta: eficiencia elegida, y al salir queda como estaba', () async {
      final (id, o) = await quieto();
      final original = p.leerEco(id);
      expect(original, isNot(_eficiente));
      final c = ControlAcciones(await iniciar(_nativo));
      expect(await c.elegir(o, TipoAccion.eficiencia), Resultado.bien);
      expect(p.leerEco(id), _eficiente);
      expect(c.enCurso.single.clave, o.clave);
      // Un proceso nuevo del mismo programa entra con la muestra siguiente.
      final (otro, _) = await quieto();
      c.alRecibir(muestra(), const []);
      await hasta(() => p.leerEco(otro) == _eficiente, 'que alcance al proceso nuevo');
      await c.alSalir(const Duration(seconds: 10));
      expect([p.leerEco(id), p.leerEco(otro)], [original, original]);
      expect((Diario(dir)..cargar()).procesos, isEmpty);
      expect(c.enCurso, isEmpty);
    }, tags: ['nativo'], timeout: const Timeout(Duration(minutes: 2)));

    test('el programa se cierra solo: sale de lo que está en curso; y forzar lo termina', () async {
      final (_, o) = await quieto();
      final c = ControlAcciones(await iniciar(_nativo));
      await c.elegir(o, TipoAccion.eficiencia);
      creados.single.kill();
      await creados.single.exitCode;
      c.alRecibir(muestra(), const []);
      await hasta(() => c.enCurso.isEmpty, 'que salga de lo que está en curso');
      final (id, _) = await quieto();
      await c.elegir(o, TipoAccion.pausa);
      expect((await c.cerrar(o)).estado, EstadoCierre.sinVentanas);
      expect(c.enCurso.single.tipo, TipoAccion.pausa, reason: 'sin ventanas sigue en pausa');
      expect(await c.forzarCierre(o), Resultado.bien);
      await hasta(() => p.evaluar(id) == Tocable.terminado, 'que termine, aun en pausa');
      expect((await c.cerrar(o)).estado, EstadoCierre.cerrado);
    }, tags: ['nativo'], timeout: const Timeout(Duration(minutes: 2)));

    test('el isolate termina con una pausa puesta: sigue en pausa y «Deshacer» la reanuda', () async {
      if (!p.puedePausar) return markTestSkipped('Esta versión de Windows no trae NtCreateProcessStateChange');
      final (id, o) =
          await lanzar('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', r'$r=[Diagnostics.Stopwatch]::StartNew(); while($r.Elapsed.TotalSeconds -lt 180){}']);
      int cpu() => procesos().firstWhere((q) => q.pid == id.pid && q.creado == id.creado).cpu100ns;
      Future<void> trabaja(String cuando) {
        final antes = cpu();
        return hasta(() => cpu() - antes > 5000000, 'usar 500 ms de CPU $cuando', segundos: 60);
      }

      await trabaja('antes de la pausa');
      final canal = await iniciar(_nativo), c = ControlAcciones(canal);
      expect(await c.elegir(o, TipoAccion.pausa), Resultado.bien);
      final curso = c.enCurso.single;
      expect(await canal.evaluar('morir'), Tocable.nunca);
      // Contesta el isolate nuevo, que ya adoptó la pausa.
      expect(await canal.evaluar(o.clave), Tocable.si);
      expect(c.enCurso.single.id, curso.id);
      final quieta = cpu();
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(cpu() - quieta, lessThan(500000));
      expect(await c.deshacer(curso.id), Resultado.bien);
      await trabaja('después de deshacer');
    }, tags: ['nativo'], timeout: const Timeout(Duration(minutes: 3)));
  });
}
