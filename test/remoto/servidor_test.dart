import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/remoto/servidor.dart';

void main() {
  late ServidorRemoto srv;
  late HttpClient cliente;
  var ahora = DateTime(2026, 12, 14, 12);
  final accesos = <Acceso>[];

  setUp(() async {
    accesos.clear();
    srv = ServidorRemoto(
      clave: 'secreta',
      estado: () => {'equipo': 'PC'},
      puerto: 0,
      direccion: InternetAddress.loopbackIPv4,
      reloj: () => ahora,
      alAcceder: accesos.add,
    );
    await srv.iniciar();
    cliente = HttpClient();
  });

  tearDown(() async {
    cliente.close(force: true);
    await srv.detener();
  });

  Future<(int, Map<String, Object?>)> pedir(String ruta, {String? clave, String metodo = 'GET'}) async {
    final q = await cliente.openUrl(metodo, Uri.parse('http://127.0.0.1:${srv.puertoReal}$ruta'));
    if (clave != null) q.headers.set(HttpHeaders.authorizationHeader, 'Bearer $clave');
    final r = await q.close();
    final cuerpo = await r.transform(utf8.decoder).join();
    return (r.statusCode, (jsonDecode(cuerpo) as Map).cast<String, Object?>());
  }

  test('con la clave responde el estado y anota quién consultó', () async {
    final (c, j) = await pedir('/api/v1/estado', clave: 'secreta');
    expect(c, 200);
    expect(j['equipo'], 'PC');
    expect(srv.ultimoAcceso?.ip, '127.0.0.1');
    expect(accesos, hasLength(1));
  });

  test('sin clave o con otra: 401, y no cuenta como acceso', () async {
    expect((await pedir('/api/v1/estado')).$1, 401);
    expect((await pedir('/api/v1/estado', clave: 'otra')).$1, 401);
    expect(srv.ultimoAcceso, isNull);
  });

  test('ruta o método desconocidos: 404 y 405 (con clave)', () async {
    expect((await pedir('/api/v1/nada', clave: 'secreta')).$1, 404);
    expect((await pedir('/api/v1/estado', clave: 'secreta', metodo: 'POST')).$1, 405);
  });

  test('tras $maxFallos claves equivocadas en un minuto esa IP espera, aunque después acierte; al minuto vuelve', () async {
    for (var i = 0; i < maxFallos; i++) {
      await pedir('/api/v1/estado', clave: 'x$i');
    }
    expect((await pedir('/api/v1/estado', clave: 'secreta')).$1, 429);
    ahora = ahora.add(ventanaFallos + const Duration(seconds: 1));
    expect((await pedir('/api/v1/estado', clave: 'secreta')).$1, 200);
  });

  test('cambiar la clave deja afuera a la anterior', () async {
    srv.clave = 'nueva';
    expect((await pedir('/api/v1/estado', clave: 'secreta')).$1, 401);
    expect((await pedir('/api/v1/estado', clave: 'nueva')).$1, 200);
  });

  group('direccionPermitida', () {
    for (final ip in ['127.0.0.1', '192.168.1.20', '10.0.0.5', '172.16.0.1', '172.31.255.1', '100.64.0.1', '100.101.2.3', '169.254.1.1', 'fd7a:115c:a1e0::1', '::1', 'fe80::1']) {
      test('$ip sí', () => expect(direccionPermitida(InternetAddress(ip)), isTrue));
    }
    for (final ip in ['8.8.8.8', '172.32.0.1', '100.128.0.1', '181.10.20.30', '2800:810::1']) {
      test('$ip no (pública)', () => expect(direccionPermitida(InternetAddress(ip)), isFalse));
    }
  });

  test('claveCorrecta: sólo «Bearer <clave>» exacto', () {
    expect(claveCorrecta('Bearer abc', 'abc'), isTrue);
    expect(claveCorrecta('Bearer abcd', 'abc'), isFalse);
    expect(claveCorrecta('Basic abc', 'abc'), isFalse);
    expect(claveCorrecta(null, 'abc'), isFalse);
    expect(claveCorrecta('Bearer ', ''), isFalse, reason: 'una clave vacía nunca vale');
  });
}
