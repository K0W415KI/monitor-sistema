import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/cierre.dart';
import 'package:monitor_sistema/acciones/diario.dart';
import 'package:monitor_sistema/acciones/ejecutor.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/acciones/procesos.dart';

const _a = 'handbrake|1', _b = 'otro|2';

/// Un equipo en memoria: qué procesos hay y todo lo que se les hizo, en orden.
class _Equipo implements ControlProcesos {
  /// null: no se pudo leer la lista.
  Map<String, List<IdProceso>>? lista = {};
  final tocables = <IdProceso, Tocable>{};
  final hechos = <String>[];
  bool puedeTerminar = true;
  int conVentana = 1;

  IdProceso abrir(String clave, int pid, [Tocable t = Tocable.si]) {
    final id = (pid: pid, creado: pid + 5000);
    (lista![clave] ??= []).add(id);
    tocables[id] = t;
    return id;
  }

  @override
  List<IdProceso>? deClave(String clave) => lista == null ? null : [...?lista![clave]];
  @override
  Map<String, List<IdProceso>>? deClaves(Set<String> claves) => lista == null ? null : {for (final c in claves) c: deClave(c)!};
  @override
  Tocable evaluar(IdProceso p) => tocables[p] ?? Tocable.terminado;
  @override
  EstadoEco? leerEco(IdProceso p) => (control: 0, estado: 0);
  @override
  bool ponerEco(IdProceso p, EstadoEco e) => true;
  @override
  bool get puedePausar => true;
  @override
  int? pausar(IdProceso p) => p.pid;
  @override
  void soltar(int handle) => hechos.add('soltar $handle');
  @override
  bool esPausa(int handle) => true;
  @override
  int ventanas(List<IdProceso> ps) => conVentana;
  @override
  int? get ultimoError => puedeTerminar ? 0 : -5;
  @override
  int pedirCierre(List<IdProceso> ps) {
    hechos.add('cierre ${ps.map((p) => p.pid).join(',')}');
    return conVentana;
  }

  @override
  bool terminar(IdProceso p) {
    hechos.add('terminar ${p.pid}');
    if (puedeTerminar) tocables[p] = Tocable.terminado;
    return puedeTerminar;
  }
}

void main() {
  late Directory carpeta;
  late _Equipo eq;
  late Ejecutor ej;
  late Cierre c;
  setUp(() {
    carpeta = Directory.systemTemp.createTempSync('cierre_');
    eq = _Equipo();
    ej = Ejecutor(eq, Diario(carpeta));
    c = Cierre(eq, ej);
  });
  tearDown(() => carpeta.deleteSync(recursive: true));

  test('el cierre va sólo a los procesos vivos de esa clave, y dice cuántas ventanas lo recibieron', () {
    eq
      ..abrir(_a, 4)
      ..abrir(_a, 8, Tocable.terminado)
      ..abrir(_a, 12)
      ..abrir(_b, 16);
    expect(c.pedir(_a), (resultado: Resultado.bien, ventanas: 1, procesos: 2, reanudado: false));
    expect(eq.hechos, ['cierre 4,12']);
  });

  test('si un proceso no se puede tocar, no se toca ninguno', () {
    for (final (t, r) in [(Tocable.nunca, Resultado.nunca), (Tocable.requiereAdmin, Resultado.requiereAdmin)]) {
      eq.lista = {};
      eq
        ..abrir(_a, 4)
        ..abrir(_a, 8, t);
      expect(c.pedir(_a), (resultado: r, ventanas: 0, procesos: 0, reanudado: false));
      expect(c.forzar(_a), r);
    }
    expect(eq.hechos, isEmpty);
  });

  test('sin procesos, terminado; con la lista ilegible, fallo: no se da por cerrado', () {
    expect(c.pedir(_a).resultado, Resultado.terminado);
    expect(c.forzar(_a), Resultado.terminado);
    expect(c.sigueAbierto(_a), isFalse);
    eq.lista = null;
    expect(c.pedir(_a).resultado, Resultado.fallo);
    expect(c.forzar(_a), Resultado.fallo);
    expect(c.sigueAbierto(_a), isTrue);
  });

  test('en pausa se reanuda antes de pedir el cierre; para forzar no hace falta', () {
    eq.abrir(_a, 4);
    ej.aplicar(_a, TipoAccion.pausa);
    expect(c.forzar(_a), Resultado.bien);
    expect(eq.hechos, ['terminar 4']);
    eq.hechos.clear();
    eq.abrir(_b, 8);
    ej.aplicar(_b, TipoAccion.pausa);
    expect(c.pedir(_b).reanudado, isTrue);
    expect(eq.hechos, ['soltar 8', 'cierre 8']);
    expect(ej.estado.containsKey(_b), isFalse);
  });

  test('en pausa y sin ventanas no hay a quién pedirle: queda en pausa', () {
    eq
      ..abrir(_a, 4)
      ..conVentana = 0;
    ej.aplicar(_a, TipoAccion.pausa);
    expect(c.pedir(_a), (resultado: Resultado.bien, ventanas: 0, procesos: 1, reanudado: false));
    expect(eq.hechos, isEmpty);
    expect(ej.estado[_a]!.tipo, TipoAccion.pausa);
  });

  test('el modo eficiencia no se toca al pedir el cierre', () {
    eq.abrir(_a, 4);
    ej.aplicar(_a, TipoAccion.eficiencia);
    c.pedir(_a);
    expect(ej.estado.keys, [_a]);
  });

  test('sigue abierto aunque falte en la lista, hasta que el proceso termina de verdad', () {
    final p = eq.abrir(_a, 4);
    c.pedir(_a);
    eq.lista = {};
    expect(c.sigueAbierto(_a), isTrue, reason: 'no se pudo leer su ruta');
    eq.tocables[p] = Tocable.terminado;
    expect(c.sigueAbierto(_a), isFalse);
  });

  test('un proceso que ya terminó pero todavía figura en la lista no cuenta', () {
    eq.abrir(_a, 4, Tocable.terminado);
    expect(c.sigueAbierto(_a), isFalse);
  });

  test('forzar: parcial o fallo si quedó alguno; el que terminó solo no cuenta como falla', () {
    eq
      ..abrir(_a, 4)
      ..abrir(_a, 8)
      ..puedeTerminar = false;
    expect(c.forzar(_a), Resultado.fallo);
    expect(eq.hechos, ['terminar 4', 'terminar 8']);
    expect(ej.codigo, -5);
  });
}
