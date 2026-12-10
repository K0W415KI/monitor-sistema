import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/preferencias.dart';

void main() {
  test('valores por defecto', () {
    final a = AlmacenMemoria();
    expect(leerTema(a), TemaElegido.sistema);
    final v = leerAvisos(a);
    expect(v.activos, isTrue);
    expect(v.minimo, Nivel.advertencia);
    expect(v.noMolestarPantallaCompleta, isTrue);
    expect(leerAutoActualizar(a), isTrue);
    final i = leerInicio(AlmacenMemoria());
    expect(i.activo, isFalse);
    expect(i.minimizada, isFalse);
  });

  test('ida y vuelta del tema', () {
    final a = AlmacenMemoria();
    for (final t in TemaElegido.values) {
      expect(guardarTema(t, a), isTrue);
      expect(leerTema(a), t);
    }
    a.escribir('Tema', 'raro');
    expect(leerTema(a), TemaElegido.sistema);
  });

  test('ida y vuelta de los avisos', () {
    final a = AlmacenMemoria();
    const p = PrefAvisos(activos: false, minimo: Nivel.critico, noMolestarPantallaCompleta: false);
    expect(guardarAvisos(p, a), isTrue);
    final v = leerAvisos(a);
    expect(v.activos, isFalse);
    expect(v.minimo, Nivel.critico);
    expect(v.noMolestarPantallaCompleta, isFalse);
    guardarAvisos(const PrefAvisos(activos: true, minimo: Nivel.advertencia, noMolestarPantallaCompleta: true), a);
    expect(leerAvisos(a).minimo, Nivel.advertencia);
    expect(leerAvisos(a).activos, isTrue);
  });

  test('ida y vuelta de actualizar automáticamente', () {
    final a = AlmacenMemoria();
    guardarAutoActualizar(false, a);
    expect(leerAutoActualizar(a), isFalse);
    guardarAutoActualizar(true, a);
    expect(leerAutoActualizar(a), isTrue);
  });

  test('ida y vuelta del inicio con Windows', () {
    final run = AlmacenMemoria();
    expect(guardarInicio(const Inicio(true, true), run), isTrue);
    var i = leerInicio(run);
    expect(i.activo, isTrue);
    expect(i.minimizada, isTrue);
    guardarInicio(const Inicio(true, false), run);
    i = leerInicio(run);
    expect(i.activo, isTrue);
    expect(i.minimizada, isFalse);
    guardarInicio(const Inicio(false, false), run);
    expect(leerInicio(run).activo, isFalse);
  });

  test('corregirRuta reescribe una entrada que apunta a otro ejecutable', () {
    final run = AlmacenMemoria();
    run.escribir('Monitor del sistema', r'"C:\viejo\monitor.exe" --minimizada');
    corregirRuta(run);
    final i = leerInicio(run);
    expect(i.activo, isTrue);
    expect(i.minimizada, isTrue);
    expect(run.leer('Monitor del sistema'), isNot(contains(r'C:\viejo')));
  });

  test('ida y vuelta de «Sensores» (PawnIO habilitado)', () {
    final a = AlmacenMemoria();
    expect(leerPawnioHabilitado(a), isFalse);
    expect(guardarPawnioHabilitado(true, a), isTrue);
    expect(a.leer('Sensores'), '1');
    expect(leerPawnioHabilitado(a), isTrue);
    expect(guardarPawnioHabilitado(false, a), isTrue);
    expect(leerPawnioHabilitado(a), isFalse);
  });
}
