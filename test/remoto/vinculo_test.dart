import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/remoto/vinculo.dart';

({String nombre, int indice, List<InternetAddress> ips}) _i(String n, int idx, List<String> ips) =>
    (nombre: n, indice: idx, ips: [for (final ip in ips) InternetAddress(ip)]);

void main() {
  test('clave: 32 caracteres base64url, distinta cada vez', () {
    final a = nuevaClave(), b = nuevaClave();
    expect(a, hasLength(32));
    expect(a, matches(RegExp(r'^[A-Za-z0-9_-]+$')));
    expect(a, isNot(b));
    expect(nuevaClave(Random(1)), nuevaClave(Random(1)));
  });

  test('direcciones: la red de la casa primero, Tailscale al final; sin virtuales, enlace local ni públicas', () {
    final d = elegirDirecciones([
      _i('vEthernet (WSL)', 30, ['172.20.48.1']),
      _i('Tailscale', 12, ['100.101.2.3']),
      _i('Ethernet', 7, ['192.168.1.50', '169.254.3.4']),
      _i('Wi-Fi', 9, ['10.0.0.8']),
      _i('Raro', 3, ['181.10.20.30']),
    ]);
    expect(d.map((x) => x.ip), ['192.168.1.50', '10.0.0.8', '100.101.2.3']);
    expect(d.first.indice, 7);
    expect(d.last.tailscale, isTrue);
  });

  test('enlace del QR: lleva equipo, direcciones, puerto, clave y MAC; sin MAC no lleva «m»', () {
    final dirs = [const DireccionLocal('192.168.1.50', 'Ethernet', 7), const DireccionLocal('100.101.2.3', 'Tailscale', 12, tailscale: true)];
    final u = enlaceVinculo(equipo: 'DESKTOP-JF01', direcciones: dirs, puerto: 47811, clave: 'abc', mac: '1C:69:7A:0B:2F:4D');
    expect(u.scheme, 'wolmon');
    expect(u.host, 'vincular');
    expect(u.queryParameters, {'v': '1', 'n': 'DESKTOP-JF01', 'h': '192.168.1.50,100.101.2.3', 'p': '47811', 'k': 'abc', 'm': '1C:69:7A:0B:2F:4D'});
    final sin = enlaceVinculo(equipo: 'PC', direcciones: dirs, puerto: 1, clave: 'k');
    expect(sin.queryParameters.containsKey('m'), isFalse);
    expect(Uri.parse(u.toString()).queryParameters['n'], 'DESKTOP-JF01');
  });
}
