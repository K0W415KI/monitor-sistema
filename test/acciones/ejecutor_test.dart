import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/diario.dart';
import 'package:monitor_sistema/acciones/ejecutor.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/acciones/procesos.dart';
import 'package:monitor_sistema/nativo.dart';
import 'package:monitor_sistema/sensores/apps.dart';

const EstadoEco _normal = (control: 0, estado: 0), _eficiente = (control: 1, estado: 1), _nuncaEco = (control: 1, estado: 0);

/// Un proceso del equipo falso.
class _P {
  _P(this.id, this.clave, this.eco);
  final IdProceso id;
  final String clave;
  EstadoEco eco;
  Tocable tocable = Tocable.si;
  bool vivo = true, fallaLeer = false, fallaPoner = false, fallaPausar = false;

  /// Vivo, pero la lista no lo reconoce como de su programa (no se pudo leer su ruta).
  bool oculto = false;
}

class _Equipo implements ControlProcesos {
  final ps = <_P>[];

  /// Lo que cambió algo, en orden.
  final hechos = <String>[];
  final pausas = <int, IdProceso>{};
  final evaluados = <IdProceso>{};
  bool listaIlegible = false;
  int _pid = 100, _handle = 1000;

  @override
  bool puedePausar = true;

  _P abrir(String clave, [EstadoEco eco = _normal]) {
    final p = _P((pid: _pid += 4, creado: 5000 + _pid), clave, eco);
    ps.add(p);
    return p;
  }

  @override
  int? ultimoError = 0;

  _P? _de(IdProceso id) => ps.where((p) => p.vivo && p.id == id).firstOrNull;
  bool pausado(_P p) => pausas.values.contains(p.id);
  int cuenta(String que) => hechos.where((h) => h.startsWith(que)).length;

  /// Veces que se leyó la lista de procesos.
  int listados = 0;

  @override
  List<IdProceso>? deClave(String clave) => deClaves({clave})?[clave];

  @override
  Map<String, List<IdProceso>>? deClaves(Set<String> claves) {
    listados++;
    if (listaIlegible) return null;
    return {
      for (final c in claves)
        c: [
          for (final p in ps)
            if (p.vivo && !p.oculto && p.clave == c) p.id
        ]
    };
  }

  @override
  bool esPausa(int handle) => pausas.containsKey(handle);

  @override
  Tocable evaluar(IdProceso id) {
    evaluados.add(id);
    return _de(id)?.tocable ?? Tocable.terminado;
  }

  @override
  EstadoEco? leerEco(IdProceso id) {
    final p = _de(id);
    ultimoError = p == null || p.fallaLeer ? -1 : 0;
    return p == null || p.fallaLeer ? null : p.eco;
  }

  @override
  bool ponerEco(IdProceso id, EstadoEco e) {
    expect(evaluados, contains(id), reason: 'actuó sin evaluar');
    hechos.add('eco ${id.pid}');
    final p = _de(id);
    ultimoError = p == null || p.fallaPoner ? -2 : 0;
    if (p == null || p.fallaPoner) return false;
    if (e == _eficiente) expect(p.tocable, Tocable.si); // deshacer se intenta siempre
    p.eco = e;
    return true;
  }

  @override
  int? pausar(IdProceso id) {
    expect(evaluados, contains(id), reason: 'actuó sin evaluar');
    hechos.add('pausa ${id.pid}');
    final p = _de(id);
    ultimoError = p == null || p.fallaPausar ? -3 : 0;
    if (p == null || p.fallaPausar) return null;
    expect(p.tocable, Tocable.si);
    expect(pausado(p), isFalse, reason: 'pausado dos veces');
    pausas[++_handle] = id;
    return _handle;
  }

  @override
  void soltar(int handle) {
    hechos.add('soltar');
    expect(pausas.remove(handle), isNotNull, reason: 'handle soltado dos veces o ajeno');
  }

  @override
  int ventanas(List<IdProceso> ps) => fail('no corresponde');
  @override
  int pedirCierre(List<IdProceso> ps) => fail('no corresponde');
  @override
  bool terminar(IdProceso p) => fail('no corresponde');
}

class _Diario extends Diario {
  _Diario(super.carpeta, this.hechos);
  final List<String> hechos;
  bool falla = false;

  @override
  bool guardar() {
    hechos.add('guardar');
    return !falla && super.guardar();
  }
}

void main() {
  const a = 'handbrake.exe|1234abcd', b = 'chrome.exe|9876abcd';
  late Directory carpeta;
  late _Equipo eq;
  late _Diario diario;
  late Ejecutor ej;
  late DateTime ahora;

  /// Cada pausa que se abrió (+) o se soltó (-), como las ve la interfaz.
  late List<String> avisos;
  Ejecutor nuevo() => Ejecutor(eq, diario,
      reloj: () => ahora, alCambiarPausa: (clave, p, {required abierta}) => avisos.add('${abierta ? '+' : '-'}$clave ${p.id.pid} ${p.handle}'));
  void pasa(Duration d) => ahora = ahora.add(d);

  setUp(() {
    carpeta = Directory.systemTemp.createTempSync('ejecutor_');
    eq = _Equipo();
    diario = _Diario(carpeta, eq.hechos);
    ahora = DateTime(2026, 12, 10, 15);
    avisos = [];
    ej = nuevo();
  });
  tearDown(() => carpeta.deleteSync(recursive: true));

  List<EntradaDiario> enArchivo() => (Diario(carpeta)..cargar()).procesos;

  /// Otro ejecutor sobre la misma carpeta, como al relanzar el isolate o abrir de nuevo la app.
  Ejecutor relanzado() {
    diario = _Diario(carpeta, eq.hechos);
    return nuevo();
  }

  group('modo eficiencia', () {
    test('el estado previo se guarda antes del primer cambio', () {
      final p = eq.abrir(a), q = eq.abrir(a, _nuncaEco);
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.bien);
      expect(eq.hechos, ['guardar', 'eco ${p.id.pid}', 'eco ${q.id.pid}']);
      expect([p.eco, q.eco], [_eficiente, _eficiente]);
      expect([for (final e in enArchivo()) (e.id, e.huella, e.antes, e.puso)],
          [(p.id, huellaDe(a), _normal, _eficiente), (q.id, huellaDe(a), _nuncaEco, _eficiente)]);
      expect(ej.estado.keys, [a]);
      expect(ej.estado[a]!.tipo, TipoAccion.eficiencia);
    });

    test('si no se pudo anotar, no cambia ninguno', () {
      final p = eq.abrir(a), q = eq.abrir(a);
      diario.falla = true;
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.noSePudoAnotar);
      expect(eq.cuenta('eco'), 0);
      expect([p.eco, q.eco], [_normal, _normal]);
      expect(ej.estado, isEmpty);
      expect(diario.procesos, isEmpty);
    });

    test('revertir deja cada uno como estaba y vacía el archivo', () {
      final p = eq.abrir(a), q = eq.abrir(a, _nuncaEco), propio = eq.abrir(a, _eficiente);
      ej.aplicar(a, TipoAccion.eficiencia);
      expect(ej.revertir(a), Resultado.bien);
      expect([p.eco, q.eco, propio.eco], [_normal, _nuncaEco, _eficiente]);
      expect(enArchivo(), isEmpty);
      expect(ej.estado, isEmpty);
    });

    test('lo que cambió otro se respeta', () {
      final p = eq.abrir(a), q = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      p.eco = _nuncaEco;
      ej.extender(); // tampoco se lo vuelve a poner
      expect(p.eco, _nuncaEco);
      expect(ej.revertir(a), Resultado.bien);
      expect([p.eco, q.eco], [_nuncaEco, _normal]);
      expect(enArchivo(), isEmpty);
    });

    test('aplicar dos veces no toma lo que puso la app como estado previo', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.bien);
      expect(eq.cuenta('eco'), 1);
      ej.revertir(a);
      expect(p.eco, _normal);
    });

    test('uno que falla entre tres: parcial, y los otros dos quedan', () {
      final p = eq.abrir(a), q = eq.abrir(a)..fallaPoner = true, r = eq.abrir(a);
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.parcial);
      expect([p.eco, q.eco, r.eco], [_eficiente, _normal, _eficiente]);
      expect([for (final e in enArchivo()) e.id], [p.id, r.id]);
    });

    test('uno que no se deja leer no se cambia: no habría cómo deshacerlo', () {
      eq.abrir(a);
      final q = eq.abrir(a)..fallaLeer = true;
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.parcial);
      expect(q.eco, _normal);
    });

    test('si fallan todos, fallo y nada queda en curso', () {
      eq.abrir(a).fallaPoner = true;
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.fallo);
      expect(ej.estado, isEmpty);
      expect(enArchivo(), isEmpty);
    });
  });

  group('a quién se puede tocar', () {
    test('uno nunca entre tres: ninguno cambia', () {
      final ps = [eq.abrir(a), eq.abrir(a)..tocable = Tocable.nunca, eq.abrir(a)];
      expect(ej.evaluar(a), Tocable.nunca);
      for (final t in TipoAccion.values) {
        expect(ej.aplicar(a, t), Resultado.nunca);
      }
      expect([for (final p in ps) p.eco], everyElement(_normal));
      expect(eq.hechos, isEmpty);
    });

    test('nunca gana sobre administrador, y administrador sobre los que sí', () {
      eq.abrir(a);
      eq.abrir(a).tocable = Tocable.requiereAdmin;
      expect(ej.evaluar(a), Tocable.requiereAdmin);
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.requiereAdmin);
      eq.abrir(a).tocable = Tocable.nunca;
      expect(ej.evaluar(a), Tocable.nunca);
      expect(eq.hechos, isEmpty);
    });

    test('un programa de la lista no se toca aunque el proceso parezca común', () {
      eq.abrir('explorer.exe|1');
      expect(ej.evaluar('explorer.exe|1'), Tocable.nunca);
      expect(ej.aplicar('explorer.exe|1', TipoAccion.eficiencia), Resultado.nunca);
      expect(eq.hechos, isEmpty);
    });

    test('uno que ya terminó no cuenta; si no queda ninguno, terminado', () {
      eq.abrir(a).tocable = Tocable.terminado;
      expect(ej.evaluar(a), Tocable.terminado);
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.terminado);
      final p = eq.abrir(a);
      expect(ej.evaluar(a), Tocable.si);
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.bien);
      expect(p.eco, _eficiente);
      expect(ej.evaluar(b), Tocable.terminado);
    });

    test('con la lista de procesos ilegible no se actúa ni se da por terminado', () {
      eq.abrir(a);
      eq.listaIlegible = true;
      expect(ej.evaluar(a), Tocable.nunca);
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.fallo);
      expect(eq.hechos, isEmpty);
    });
  });

  group('pausa', () {
    test('pausa todos y reanudar suelta cada handle una vez', () {
      final p = eq.abrir(a), q = eq.abrir(a);
      expect(ej.aplicar(a, TipoAccion.pausa), Resultado.bien);
      expect([for (final x in ej.estado[a]!.pausas) x.id], [p.id, q.id]);
      expect({for (final x in ej.estado[a]!.pausas) x.handle: x.id}, eq.pausas);
      expect(ej.revertir(a), Resultado.bien);
      expect(eq.pausas, isEmpty);
      expect(ej.estado, isEmpty);
    });

    test('sin soporte de Windows, fallo y la eficiencia puesta sigue', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      eq.puedePausar = false;
      expect(ej.aplicar(a, TipoAccion.pausa), Resultado.fallo);
      expect(p.eco, _eficiente);
      expect(ej.estado[a]!.tipo, TipoAccion.eficiencia);
    });

    test('uno que falla: parcial; todos: fallo', () {
      eq.abrir(a);
      eq.abrir(a).fallaPausar = true;
      expect(ej.aplicar(a, TipoAccion.pausa), Resultado.parcial);
      expect(ej.estado[a]!.pausas, hasLength(1));
      eq.abrir(b).fallaPausar = true;
      expect(ej.aplicar(b, TipoAccion.pausa), Resultado.fallo);
      expect(ej.estado.keys, [a]);
    });

    test('repetir la pausa cuando los nuevos fallan no pierde los handles de los que ya estaban', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.pausa);
      p.oculto = true;
      eq.abrir(a).fallaPausar = true;
      expect(ej.aplicar(a, TipoAccion.pausa), Resultado.fallo);
      expect(ej.estado[a]!.pausas.single.id, p.id);
      ej.revertir(a);
      expect(eq.pausas, isEmpty);
    });

    test('elegir pausa con eficiencia puesta revierte antes la eficiencia, y al revés', () {
      final p = eq.abrir(a, _nuncaEco);
      ej.aplicar(a, TipoAccion.eficiencia);
      eq.hechos.clear();
      expect(ej.aplicar(a, TipoAccion.pausa), Resultado.bien);
      expect(eq.hechos, ['eco ${p.id.pid}', 'guardar', 'pausa ${p.id.pid}']);
      expect(p.eco, _nuncaEco);
      expect(ej.estado[a]!.tipo, TipoAccion.pausa);
      expect(enArchivo(), isEmpty);

      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.bien);
      expect(eq.pausas, isEmpty);
      expect((p.eco, ej.estado[a]!.tipo, ej.estado[a]!.pausas.length), (_eficiente, TipoAccion.eficiencia, 0));
      ej.revertir(a);
      expect(p.eco, _nuncaEco);
    });

    test('si la eficiencia no se pudo quitar, no se pausa encima', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      p.fallaPoner = true;
      expect(ej.aplicar(a, TipoAccion.pausa), Resultado.fallo);
      expect(eq.pausas, isEmpty);
      expect(enArchivo().single.id, p.id);
    });
  });

  group('extender', () {
    test('un proceso nuevo recibe la acción y se anota lo que tenía', () {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      final q = eq.abrir(a, _nuncaEco), propio = eq.abrir(a, _eficiente);
      eq.hechos.clear();
      ej.extender();
      expect(eq.hechos, ['guardar', 'eco ${q.id.pid}']);
      expect(q.eco, _eficiente);
      expect(enArchivo().firstWhere((e) => e.id == q.id).antes, _nuncaEco);
      ej.revertir(a);
      expect([q.eco, propio.eco], [_nuncaEco, _eficiente]);
    });

    test('con la pausa, los nuevos se pausan y los demás no se repiten', () {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.pausa);
      final q = eq.abrir(a);
      ej.extender();
      ej.extender();
      expect(eq.pausado(q), isTrue);
      expect(eq.cuenta('pausa'), 2);
    });

    test('sin cambios no escribe en el disco', () {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      eq.hechos.clear();
      ej.extender();
      ej.extender();
      expect(eq.hechos, isEmpty);
    });

    test('un proceso que falla siempre no se reintenta sin fin', () {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      eq.abrir(a).fallaPoner = true;
      for (var i = 0; i < 20; i++) {
        ej.extender();
      }
      expect(eq.cuenta('eco'), lessThan(6));
      expect(ej.estado.keys, [a]);
    });

    test('uno nuevo que no se puede tocar se deja como está; si fue un error pasajero, entra después', () {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      final q = eq.abrir(a)..tocable = Tocable.nunca;
      ej.extender();
      expect(q.eco, _normal);
      q.tocable = Tocable.si;
      ej.extender();
      expect(q.eco, _eficiente);
    });

    test('los terminados se quitan; con el último, el programa sale de lo que está en curso', () {
      final p = eq.abrir(a), q = eq.abrir(a), r = eq.abrir(b);
      ej.aplicar(a, TipoAccion.eficiencia);
      ej.aplicar(b, TipoAccion.pausa);
      p.vivo = false;
      ej.extender();
      expect([for (final e in enArchivo()) e.id], [q.id]);
      expect(ej.estado.keys, [a, b]);
      q.vivo = r.vivo = false;
      ej.extender();
      expect(ej.estado, isEmpty);
      expect(enArchivo(), isEmpty);
      expect(eq.pausas, isEmpty); // el handle de uno terminado también se cierra
    });

    test('con la lista ilegible no se quita nada, y deshacer funciona igual', () {
      final p = eq.abrir(a), q = eq.abrir(b);
      ej.aplicar(a, TipoAccion.eficiencia);
      ej.aplicar(b, TipoAccion.pausa);
      eq.listaIlegible = true;
      ej.extender();
      expect(ej.estado.keys, [a, b]);
      expect(ej.revertir(a), Resultado.bien);
      expect(ej.revertir(b), Resultado.bien);
      expect((p.eco, eq.pausado(q)), (_normal, false));
    });

    test('con la lista ilegible tampoco se descarta un programa que terminó: se hace en la lectura siguiente', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      p.vivo = false;
      eq.listaIlegible = true;
      ej.extender();
      expect(ej.estado.keys, [a]);
      expect(enArchivo(), hasLength(1));
      eq.listaIlegible = false;
      ej.extender();
      expect(ej.estado, isEmpty);
    });

    test('uno vivo que falta en la lista no se da por terminado', () {
      final p = eq.abrir(a), q = eq.abrir(b);
      ej.aplicar(a, TipoAccion.eficiencia);
      ej.aplicar(b, TipoAccion.pausa);
      p.oculto = q.oculto = true;
      ej.extender();
      expect(ej.estado.keys, [a, b]);
      ej.revertirTodo();
      expect((p.eco, eq.pausas.length), (_normal, 0));
    });

    test('si no se puede anotar, el nuevo no cambia y se intenta en la siguiente', () {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      final q = eq.abrir(a);
      diario.falla = true;
      for (var i = 0; i < 5; i++) {
        ej.extender();
      }
      expect(q.eco, _normal);
      diario.falla = false;
      pasa(const Duration(minutes: 1));
      ej.extender();
      expect(q.eco, _eficiente);
    });
  });

  group('revertir', () {
    test('un pid reutilizado no se toca', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      p.vivo = false;
      final otro = _P((pid: p.id.pid, creado: p.id.creado + 1), b, _eficiente);
      eq.ps.add(otro);
      expect(ej.revertir(a), Resultado.terminado);
      expect(otro.eco, _eficiente);
      expect(enArchivo(), isEmpty);
    });

    test('con dos programas, revertir uno deja el otro', () {
      final p = eq.abrir(a), q = eq.abrir(b);
      ej.aplicar(a, TipoAccion.eficiencia);
      ej.aplicar(b, TipoAccion.eficiencia);
      ej.revertir(a);
      expect([p.eco, q.eco], [_normal, _eficiente]);
      expect(ej.estado.keys, [b]);
      expect(enArchivo().single.huella, huellaDe(b));
      ej.extender();
      expect([p.eco, q.eco], [_normal, _eficiente]);
    });

    test('el que no se pudo restaurar sigue anotado y se puede volver a intentar', () {
      final p = eq.abrir(a), q = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      q.fallaPoner = true;
      expect(ej.revertir(a), Resultado.parcial);
      expect([p.eco, q.eco], [_normal, _eficiente]);
      expect(enArchivo().single.id, q.id);
      expect(ej.revertir(a), Resultado.fallo);
      ej.extender(); // no vuelve a frenar al que ya se restauró
      expect(p.eco, _normal);
      q.fallaPoner = false;
      expect(ej.revertir(a), Resultado.bien);
      expect(q.eco, _normal);
      expect(enArchivo(), isEmpty);
    });

    test('se deshace aunque ahora el programa sea de los que no se tocan', () {
      for (final t in [Tocable.nunca, Tocable.requiereAdmin]) {
        final p = eq.abrir(a, _nuncaEco), q = eq.abrir(b);
        ej.aplicar(a, TipoAccion.eficiencia);
        ej.aplicar(b, TipoAccion.eficiencia);
        p.tocable = q.tocable = t;
        expect(ej.revertir(a), Resultado.bien, reason: t.name);
        ej.revertirTodo();
        expect([p.eco, q.eco], [_nuncaEco, _normal], reason: t.name);
        expect(enArchivo(), isEmpty);
        p.vivo = q.vivo = false;
      }
    });

    test('un error pasajero: la entrada queda y extender termina de deshacer', () {
      for (final fallar in <void Function(_P, bool)>[(p, si) => p.fallaPoner = si, (p, si) => p.fallaLeer = si]) {
        final p = eq.abrir(a);
        ej.aplicar(a, TipoAccion.eficiencia);
        fallar(p, true);
        expect(ej.revertir(a), Resultado.fallo);
        expect(enArchivo().single.id, p.id);
        fallar(p, false);
        pasa(const Duration(minutes: 1));
        ej.extender();
        expect(p.eco, _normal);
        expect(enArchivo(), isEmpty);
        p.vivo = false;
      }
    });

    test('volver a aplicar sobre uno sin restaurar conserva su estado original', () {
      final p = eq.abrir(a, _nuncaEco);
      ej.aplicar(a, TipoAccion.eficiencia);
      p.fallaPoner = true;
      ej.revertir(a);
      p.fallaPoner = false;
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.bien);
      ej.revertir(a);
      expect(p.eco, _nuncaEco);
    });

    test('si no se pudo escribir, la entrada se quita del archivo más tarde', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      diario.falla = true;
      expect(ej.revertir(a), Resultado.bien);
      expect(p.eco, _normal);
      expect(enArchivo(), hasLength(1));
      diario.falla = false;
      pasa(const Duration(minutes: 1));
      ej.extender();
      expect(enArchivo(), isEmpty);
    });

    test('lo que no está en curso es terminado', () => expect(ej.revertir(a), Resultado.terminado));

    test('revertirTodo suelta las pausas y quita todas las eficiencias, con una sola escritura', () {
      final p = eq.abrir(a), q = eq.abrir(b), r = eq.abrir('otro|1', _nuncaEco);
      ej.aplicar(a, TipoAccion.eficiencia);
      ej.aplicar(b, TipoAccion.pausa);
      ej.aplicar('otro|1', TipoAccion.eficiencia);
      eq.hechos.clear();
      ej.revertirTodo();
      expect([p.eco, r.eco], [_normal, _nuncaEco]);
      expect(eq.pausado(q), isFalse);
      expect((eq.hechos.first, eq.cuenta('guardar')), ('soltar', 1));
      expect(ej.estado, isEmpty);
      expect(enArchivo(), isEmpty);
    });
  });

  group('reintentos espaciados', () {
    /// Diez minutos de lecturas, una cada 2 s.
    void diezMinutos() {
      for (var i = 0; i < 300; i++) {
        pasa(const Duration(seconds: 2));
        ej.extender();
      }
    }

    test('la escritura que falla se reintenta cada vez menos, sin abandonarla', () {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      final q = eq.abrir(a);
      diario.falla = true;
      eq.hechos.clear();
      diezMinutos();
      expect(eq.cuenta('guardar'), inInclusiveRange(9, 20));
      expect(q.eco, _normal);
      diario.falla = false;
      pasa(const Duration(minutes: 1));
      ej.extender();
      expect(q.eco, _eficiente);
    });

    test('una escritura que falló y se descartó no queda pendiente', () {
      final p = eq.abrir(a);
      diario.falla = true;
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.noSePudoAnotar);
      p.vivo = false;
      eq.hechos.clear();
      diezMinutos();
      expect(eq.hechos, isEmpty);
    });

    test('el deshacer que falla se reintenta cada vez menos, sin abandonarlo ni frenar a los demás', () {
      final p = eq.abrir(a), q = eq.abrir(b);
      ej.aplicar(a, TipoAccion.eficiencia);
      ej.aplicar(b, TipoAccion.eficiencia);
      p.fallaPoner = true;
      ej.revertir(a);
      eq.hechos.clear();
      diezMinutos();
      expect(eq.cuenta('eco'), inInclusiveRange(9, 20));
      // Uno que falla recién ahora no espera lo que ya espera el otro.
      q.fallaPoner = true;
      ej.revertir(b);
      q.fallaPoner = false;
      pasa(const Duration(seconds: 2));
      ej.extender();
      expect(q.eco, _normal);
      p.fallaPoner = false;
      pasa(const Duration(minutes: 1));
      ej.extender();
      expect(p.eco, _normal);
    });

    test('si el reloj del equipo se atrasa, no espera de más', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      p.fallaPoner = true;
      ej.revertir(a);
      p.fallaPoner = false;
      pasa(const Duration(days: -1));
      ej.extender();
      expect(p.eco, _normal);
    });

    test('la lista de procesos se lee una vez por llamada, y ninguna sin nada en curso', () {
      ej.extender();
      expect(eq.listados, 0);
      for (final c in [a, b, 'otro|1']) {
        eq.abrir(c);
        ej.aplicar(c, TipoAccion.eficiencia);
      }
      eq.listados = 0;
      ej.extender();
      expect(eq.listados, 1);
    });
  });

  group('avisos de pausa', () {
    test('cada pausa se avisa al abrirse y al soltarse, también si el proceso terminó', () {
      final p = eq.abrir(a), q = eq.abrir(a);
      ej.aplicar(a, TipoAccion.pausa);
      expect(avisos, ['+$a ${p.id.pid} 1001', '+$a ${q.id.pid} 1002']);
      avisos.clear();
      q.vivo = false;
      ej.extender();
      expect(avisos, ['-$a ${q.id.pid} 1002']);
      ej.revertir(a);
      expect(avisos.last, '-$a ${p.id.pid} 1001');
      ej.aplicar(a, TipoAccion.pausa);
      ej.aplicar(a, TipoAccion.eficiencia);
      expect(avisos.last, '-$a ${p.id.pid} 1003');
      ej.aplicar(a, TipoAccion.pausa);
      ej.revertirTodo();
      expect(avisos.last, '-$a ${p.id.pid} 1004');
    });

    test('se avisa enseguida: antes de pausar el siguiente y después de soltar', () {
      final enElMomento = <int>[];
      ej = Ejecutor(eq, diario, alCambiarPausa: (_, _, {required abierta}) => enElMomento.add(eq.pausas.length));
      eq.abrir(a);
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.pausa);
      ej.revertir(a);
      expect(enElMomento, [1, 2, 1, 0]);
    });

    test('adoptar descarta los handles que ya no son una pausa y nunca los cierra', () {
      final p = eq.abrir(a), q = eq.abrir(a), r = eq.abrir(b);
      ej.aplicar(a, TipoAccion.pausa);
      ej.aplicar(b, TipoAccion.pausa);
      final previo = ej.estado;
      // El isolate anterior murió después de soltar éstos, sin llegar a contarlo.
      final viejos = [previo[a]!.pausas.last, previo[b]!.pausas.single];
      for (final x in viejos) {
        eq.soltar(x.handle);
      }
      avisos.clear();
      ej = relanzado()..adoptar(previo);
      expect(avisos, ['-$a ${q.id.pid} ${viejos[0].handle}', '-$b ${r.id.pid} ${viejos[1].handle}']);
      // b se había reanudado entero: no se lo vuelve a pausar.
      expect(ej.estado.keys, [a]);
      expect([for (final x in ej.estado[a]!.pausas) x.id], [p.id]);
      ej.extender();
      expect(eq.pausado(r), isFalse);
      ej.revertirTodo();
      expect(eq.pausas, isEmpty);
    });
  });

  group('recuperar al arrancar', () {
    test('revierte lo anotado y deja el diario sin procesos', () {
      final p = eq.abrir(a), q = eq.abrir(a, _nuncaEco), propio = eq.abrir(a, _eficiente), cambiado = eq.abrir(a), cerrado = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      cambiado.eco = _nuncaEco;
      cerrado.vivo = false;
      final reutilizado = _P((pid: cerrado.id.pid, creado: cerrado.id.creado + 1), a, _eficiente);
      eq.ps.add(reutilizado);
      eq.listaIlegible = true; // no hace falta la lista
      ej = relanzado();
      expect(ej.recuperar(), 2);
      expect([p.eco, q.eco, propio.eco, cambiado.eco, reutilizado.eco], [_normal, _nuncaEco, _eficiente, _nuncaEco, _eficiente]);
      expect(enArchivo(), isEmpty);
      expect(ej.estado, isEmpty);
    });

    test('corte entre anotar y cambiar: no hay nada que restaurar', () {
      final p = eq.abrir(a);
      diario
        ..procesos = [EntradaDiario(id: p.id, huella: huellaDe(a), antes: _normal, puso: _eficiente)]
        ..guardar();
      expect(relanzado().recuperar(), 0);
      expect(p.eco, _normal);
      expect(enArchivo(), isEmpty);
    });

    test('el que falla queda para el próximo arranque', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      p.fallaPoner = true;
      expect(relanzado().recuperar(), 0);
      expect(enArchivo().single.id, p.id);
      p.fallaPoner = false;
      expect(relanzado().recuperar(), 1);
      expect(p.eco, _normal);
    });

    test('recupera aunque ahora el programa sea de los que no se tocan', () {
      final p = eq.abrir(a, _nuncaEco);
      ej.aplicar(a, TipoAccion.eficiencia);
      p.tocable = Tocable.nunca;
      expect(relanzado().recuperar(), 1);
      expect(p.eco, _nuncaEco);
      expect(enArchivo(), isEmpty);
    });

    test('no pierde el tope ni los «Deshacer» del día', () {
      eq.abrir(a);
      diario.programas = {
        huellaDe(a): MemoriaPrograma(automaticasMs: [DateTime.now().millisecondsSinceEpoch])
      };
      ej.aplicar(a, TipoAccion.eficiencia);
      relanzado().recuperar();
      expect((Diario(carpeta)..cargar()).programas.keys, [huellaDe(a)]);
    });

    test('sin archivo, cero y sin escribir', () {
      expect(ej.recuperar(), 0);
      expect(eq.hechos, isEmpty);
    });
  });

  group('adoptar al relanzar el isolate', () {
    test('no repite las pausas ni pierde la eficiencia, y se puede deshacer todo', () {
      final p = eq.abrir(a, _nuncaEco), q = eq.abrir(b);
      ej.aplicar(a, TipoAccion.eficiencia);
      ej.aplicar(b, TipoAccion.pausa);
      final guardado = ej.estado;
      ej = relanzado()..adoptar(guardado);
      eq.hechos.clear();
      ej.extender();
      expect(eq.hechos, isEmpty);
      expect((p.eco, eq.pausado(q)), (_eficiente, true));
      expect(ej.estado.keys, [a, b]);
      final p2 = eq.abrir(a), q2 = eq.abrir(b);
      ej.extender();
      expect((p2.eco, eq.pausado(q2)), (_eficiente, true));
      expect(ej.revertir(a), Resultado.bien);
      expect(ej.revertir(b), Resultado.bien);
      expect([p.eco, p2.eco], [_nuncaEco, _normal]);
      expect(eq.pausas, isEmpty);
    });

    test('lo que el isolate anotó y la interfaz no llegó a saber se deshace', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      ej = relanzado()..adoptar(const {});
      ej.extender();
      expect(p.eco, _normal);
      expect(enArchivo(), isEmpty);
    });

    test('el estado es una copia y cruza entre isolates', () async {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.pausa);
      final e = ej.estado;
      final puerto = ReceivePort();
      puerto.sendPort.send(e);
      final llegado = await puerto.first as EstadoEjecutor;
      expect(llegado[a]!.pausas, e[a]!.pausas);
      ej.revertir(a);
      expect(e[a]!.pausas, hasLength(1));
    });
  });

  group('el archivo está tomado por otro programa (antivirus, copia de seguridad)', () {
    /// Lo bloquea de verdad: leerlo falla hasta cerrar lo que devuelve.
    RandomAccessFile bloquear() => File('${carpeta.path}${Platform.pathSeparator}acciones.json').openSync(mode: FileMode.append)..lockSync(FileLock.exclusive);

    test('al relanzar el isolate: no se cambia ni se anota nada, y al liberarse se deshace bien', () {
      final p = eq.abrir(a, _nuncaEco), q = eq.abrir(b);
      ej.aplicar(a, TipoAccion.eficiencia);
      final previo = ej.estado, bloqueo = bloquear();
      ej = relanzado()..adoptar(previo);
      final nuevo = eq.abrir(a);
      eq.hechos.clear();
      ej.extender();
      ej.extender();
      for (final t in TipoAccion.values) {
        expect(ej.aplicar(b, t), Resultado.noSePudoAnotar);
      }
      expect(eq.cuenta('eco') + eq.cuenta('pausa'), 0);
      expect(ej.estado.keys, [a]);
      bloqueo.closeSync();
      ej.extender();
      expect([p.eco, nuevo.eco, q.eco], [_eficiente, _eficiente, _normal]);
      expect(ej.revertir(a), Resultado.bien);
      expect([p.eco, nuevo.eco], [_nuncaEco, _normal]);
      expect(enArchivo(), isEmpty);
    });

    test('deshacer mientras no se puede leer: fallo, y se deshace al liberarse', () {
      final p = eq.abrir(a, _nuncaEco), q = eq.abrir(b);
      ej.aplicar(a, TipoAccion.eficiencia);
      ej.aplicar(b, TipoAccion.pausa);
      final previo = ej.estado, bloqueo = bloquear();
      ej = relanzado()..adoptar(previo);
      expect(ej.revertir(b), Resultado.bien); // la pausa no depende del archivo
      expect(eq.pausado(q), isFalse);
      expect(ej.revertir(a), Resultado.fallo);
      expect(p.eco, _eficiente);
      bloqueo.closeSync();
      ej.extender();
      expect(p.eco, _nuncaEco);
      expect(enArchivo(), isEmpty);
    });

    test('al arrancar después de una falla: la recuperación queda pendiente hasta poder leer', () {
      final p = eq.abrir(a, _nuncaEco);
      ej.aplicar(a, TipoAccion.eficiencia);
      final bloqueo = bloquear();
      ej = relanzado();
      expect(ej.recuperar(), 0);
      ej.extender();
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.noSePudoAnotar);
      bloqueo.closeSync();
      ej.extender();
      expect(p.eco, _nuncaEco);
      expect(enArchivo(), isEmpty);
    });

    test('al arrancar, si se libera justo antes de volver a aplicar, vale el estado original', () {
      final p = eq.abrir(a, _nuncaEco);
      ej.aplicar(a, TipoAccion.eficiencia);
      final bloqueo = bloquear();
      ej = relanzado()..recuperar();
      bloqueo.closeSync();
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.bien);
      expect(enArchivo().single.antes, _nuncaEco);
      expect(ej.revertir(a), Resultado.bien);
      expect(p.eco, _nuncaEco);
    });

    test('salir sin poder leer deja lo anotado para el próximo arranque', () {
      final p = eq.abrir(a, _nuncaEco);
      ej.aplicar(a, TipoAccion.eficiencia);
      final previo = ej.estado, bloqueo = bloquear();
      ej = relanzado()..adoptar(previo);
      ej.revertirTodo();
      bloqueo.closeSync();
      expect(relanzado().recuperar(), 1);
      expect(p.eco, _nuncaEco);
    });
  });

  group('código de la falla', () {
    test('es el de la primera que falló, en cada acción', () {
      eq.abrir(a);
      eq.abrir(a).fallaPoner = true;
      eq.abrir(a).fallaLeer = true;
      expect(ej.aplicar(a, TipoAccion.eficiencia), Resultado.parcial);
      expect(ej.codigo, -1, reason: 'el que no se pudo leer falla antes de poner los demás');
      ej.codigo = null;
      eq.abrir(b).fallaPausar = true;
      expect(ej.aplicar(b, TipoAccion.pausa), Resultado.fallo);
      expect(ej.codigo, -3);
    });

    test('al deshacer también; y nada si salió bien o el proceso terminó', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      expect(ej.codigo, isNull);
      p.fallaPoner = true;
      expect(ej.revertir(a), Resultado.fallo);
      expect(ej.codigo, -2);
      ej.codigo = null;
      p.vivo = false;
      pasa(const Duration(minutes: 1));
      ej.extender();
      expect(ej.codigo, isNull);
    });
  });

  group('deshacer sólo esa acción', () {
    test('si otra la reemplazó, no toca nada', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      final vieja = ej.estado[a]!.accion;
      ej.aplicar(a, TipoAccion.pausa);
      expect(ej.revertir(a, accion: vieja), Resultado.terminado);
      expect(eq.pausado(p), isTrue);
      expect(ej.revertir(a, accion: ej.estado[a]!.accion), Resultado.bien);
      expect(eq.pausado(p), isFalse);
    });

    test('la misma acción puesta de nuevo es otra; repetirla sin deshacer, no; y sobrevive al relanzamiento', () {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      final primera = ej.estado[a]!.accion;
      ej.aplicar(a, TipoAccion.eficiencia);
      expect(ej.estado[a]!.accion, primera);
      final previo = ej.estado;
      ej = relanzado()..adoptar(previo);
      expect(ej.estado[a]!.accion, primera);
      ej.revertir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      expect(ej.estado[a]!.accion, isNot(primera));
    });
  });

  group('pendientes', () {
    test('un programa que no se pudo deshacer figura hasta que se deshace', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      expect(ej.pendientes, isEmpty);
      p.fallaPoner = true;
      ej.revertirTodo();
      expect(ej.estado, isEmpty);
      expect(ej.pendientes, {a});
      ej = relanzado()..adoptar(ej.estado, pendientes: ej.pendientes);
      expect(ej.pendientes, {a}, reason: 'también al relanzar el isolate');
      p.fallaPoner = false;
      pasa(const Duration(minutes: 1));
      ej.extender();
      expect(ej.pendientes, isEmpty);
    });

    test('o hasta que el programa termina', () {
      final p = eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      p.fallaPoner = true;
      ej.revertir(a);
      expect(ej.pendientes, {a});
      p.vivo = false;
      pasa(const Duration(minutes: 1));
      ej.extender();
      expect(ej.pendientes, isEmpty);
    });

    test('con el archivo ilegible no se sabe: figura', () {
      eq.abrir(a);
      ej.aplicar(a, TipoAccion.eficiencia);
      final previo = ej.estado;
      final bloqueo = File('${carpeta.path}${Platform.pathSeparator}acciones.json').openSync(mode: FileMode.append)..lockSync(FileLock.exclusive);
      ej = relanzado()..adoptar(previo);
      expect(ej.revertir(a), Resultado.fallo);
      expect(ej.pendientes, {a});
      bloqueo.closeSync();
      ej.extender();
      expect(ej.pendientes, isEmpty);
    });
  });

  group('olvidar', () {
    Map<String, MemoriaPrograma> memoria() => {huellaDe(a): MemoriaPrograma(automaticasMs: [DateTime.now().millisecondsSinceEpoch])};

    test('se guarda enseguida y lo que está en curso se puede deshacer', () {
      final p = eq.abrir(a, _nuncaEco);
      diario.programas = memoria();
      ej.aplicar(a, TipoAccion.eficiencia);
      ej.olvidar();
      expect((Diario(carpeta)..cargar()).programas, isEmpty);
      expect(ej.revertir(a), Resultado.bien);
      expect(p.eco, _nuncaEco);
    });

    test('si no se pudo leer o escribir, lo completa extender', () {
      diario
        ..programas = memoria()
        ..guardar();
      final bloqueo = File('${carpeta.path}${Platform.pathSeparator}acciones.json').openSync(mode: FileMode.append)..lockSync(FileLock.exclusive);
      ej = relanzado()..adoptar(const {});
      ej.olvidar();
      bloqueo.closeSync();
      pasa(const Duration(minutes: 2));
      diario.falla = true;
      ej.extender();
      expect((Diario(carpeta)..cargar()).programas, isNotEmpty);
      diario.falla = false;
      pasa(const Duration(minutes: 2));
      ej.extender();
      expect((Diario(carpeta)..cargar()).programas, isEmpty);
    });
  });

  test('el archivo no lleva el nombre de la imagen', () {
    eq.abrir(a);
    diario.programas = {
      huellaDe(a): MemoriaPrograma(automaticasMs: [DateTime.now().millisecondsSinceEpoch])
    };
    ej.aplicar(a, TipoAccion.eficiencia);
    final texto = File('${carpeta.path}${Platform.pathSeparator}acciones.json').readAsStringSync().toLowerCase();
    expect(texto, contains(huellaDe(a)));
    expect(texto, isNot(contains('handbrake')));
  });

  test('sobre un proceso propio: se frena, la app se corta y al volver queda como estaba', () async {
    final x = await Process.start('cmd.exe', ['/c', 'pause']); // espera una tecla que nunca llega
    try {
      final mio = procesos().firstWhere((q) => q.pid == x.pid);
      // La lista trae sólo ese proceso: ningún otro cmd del equipo entra en la acción.
      final control = ProcesosWindows(
          listar: () => [
                for (final q in procesos())
                  if (q.pid == mio.pid && q.creado == mio.creado) q
              ]);
      final id = (pid: mio.pid, creado: mio.creado);
      final clave = claveApp(mio.nombre, rutaImagen(mio.pid));
      expect(control.deClave(clave), [id]);
      final original = control.leerEco(id);
      expect(original, isNotNull);
      expect(original, isNot(_eficiente));
      expect(Ejecutor(control, Diario(carpeta)).aplicar(clave, TipoAccion.eficiencia), Resultado.bien);
      expect(control.leerEco(id), _eficiente);
      expect(Ejecutor(control, Diario(carpeta)).recuperar(), 1);
      expect(control.leerEco(id), original);
      expect(enArchivo(), isEmpty);
    } finally {
      x.kill();
      await x.exitCode.timeout(const Duration(seconds: 30));
    }
  }, tags: ['nativo']);
}
