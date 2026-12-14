import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/remoto/control.dart';
import 'package:monitor_sistema/remoto/vinculo.dart';

ControlRemoto _control(AlmacenPref a, {int puerto = 0}) => ControlRemoto(
      estado: () => {'ok': true},
      equipo: 'PC',
      almacen: a,
      puerto: puerto,
      direcciones: () async => [const DireccionLocal('192.168.1.50', 'Ethernet', 7)],
      macs: () => {7: '1C:69:7A:0B:2F:4D'},
    );

void main() {
  test('apagado por defecto: iniciar no abre ningún puerto', () async {
    final c = _control(AlmacenMemoria());
    await c.iniciar();
    expect(c.activo, isFalse);
    expect(c.enlace, isNull);
    c.dispose();
  });

  test('activar: crea y guarda la clave, escucha y arma el enlace con la MAC del adaptador de la red', () async {
    final a = AlmacenMemoria();
    final c = _control(a);
    await c.activar();
    expect(c.activo, isTrue);
    expect(leerCelularActivo(a), isTrue);
    final clave = leerCelularClave(a);
    expect(clave, hasLength(32));
    expect(c.enlace!.queryParameters['k'], clave);
    expect(c.enlace!.queryParameters['m'], '1C:69:7A:0B:2F:4D');
    expect(c.enlace!.queryParameters['p'], '${c.puertoReal}');
    await c.desactivar();
    expect(leerCelularActivo(a), isFalse);
    expect(leerCelularClave(a), clave, reason: 'al reactivar, el celular ya vinculado sigue entrando');
    c.dispose();
  });

  test('si quedó activado, iniciar vuelve a escuchar con la misma clave', () async {
    final a = AlmacenMemoria();
    guardarCelularActivo(true, a);
    guardarCelularClave('k' * 32, a);
    final c = _control(a);
    await c.iniciar();
    expect(c.activo, isTrue);
    expect(c.enlace!.queryParameters['k'], 'k' * 32);
    c.dispose();
  });

  test('cambiar la clave la guarda y cambia el enlace', () async {
    final a = AlmacenMemoria();
    final c = _control(a);
    await c.activar();
    final antes = c.enlace!.queryParameters['k'];
    await c.cambiarClave();
    expect(c.enlace!.queryParameters['k'], isNot(antes));
    expect(leerCelularClave(a), c.enlace!.queryParameters['k']);
    c.dispose();
  });

  test('puerto ocupado: queda apagado con el error y sin marcarlo activo', () async {
    final ocupante = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    addTearDown(ocupante.close);
    final a = AlmacenMemoria();
    final c = _control(a, puerto: ocupante.port);
    await c.activar();
    expect(c.activo, isFalse);
    expect(c.error, ErrorRemoto.puertoOcupado);
    expect(leerCelularActivo(a), isFalse);
    c.dispose();
  });
}
