// Datos para vincular el celular: la clave, las direcciones de este equipo y el enlace del código QR. Sin Flutter.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Una dirección IPv4 por la que el celular puede llegar a este equipo.
class DireccionLocal {
  final String ip, interfaz;
  final int indice;

  /// Tailscale: sirve fuera de casa.
  final bool tailscale;
  const DireccionLocal(this.ip, this.interfaz, this.indice, {this.tailscale = false});
}

/// 24 bytes al azar en base64url, sin relleno (32 caracteres).
String nuevaClave([Random? azar]) {
  final r = azar ?? Random.secure();
  return base64Url.encode(List.generate(24, (_) => r.nextInt(256))).replaceAll('=', '');
}

/// Adaptadores que no llevan a la red de la casa: Hyper-V, WSL, máquinas virtuales, Bluetooth.
final _virtual = RegExp(r'vEthernet|Hyper-V|WSL|VirtualBox|VMware|Loopback|Bluetooth|Npcap|Docker', caseSensitive: false);

/// Primero la red local (192.168, 10, 172.16) y al final Tailscale; sin virtuales, enlace local ni loopback.
List<DireccionLocal> elegirDirecciones(Iterable<({String nombre, int indice, List<InternetAddress> ips})> interfaces) {
  final out = <DireccionLocal>[];
  for (final i in interfaces) {
    final ts = i.nombre.toLowerCase().contains('tailscale');
    if (!ts && _virtual.hasMatch(i.nombre)) continue;
    for (final a in i.ips) {
      if (a.type != InternetAddressType.IPv4 || a.isLoopback || a.isLinkLocal) continue;
      final b = a.rawAddress;
      final cgnat = b[0] == 100 && b[1] >= 64 && b[1] <= 127;
      final privada = b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168);
      if (!privada && !cgnat) continue;
      out.add(DireccionLocal(a.address, i.nombre, i.indice, tailscale: ts || cgnat));
    }
  }
  int orden(DireccionLocal d) => d.tailscale ? 3 : (d.ip.startsWith('192.168.') ? 0 : (d.ip.startsWith('10.') ? 1 : 2));
  return out..sort((a, b) => orden(a).compareTo(orden(b)));
}

Future<List<DireccionLocal>> direccionesLocales() async {
  final l = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return elegirDirecciones([for (final i in l) (nombre: i.name, indice: i.index, ips: i.addresses)]);
}

/// Lo que lleva el código QR: `wolmon://vincular?v=1&n=<equipo>&h=<ip,ip>&p=<puerto>&k=<clave>&m=<MAC>`.
Uri enlaceVinculo({
  required String equipo,
  required List<DireccionLocal> direcciones,
  required int puerto,
  required String clave,
  String? mac,
}) =>
    Uri(scheme: 'wolmon', host: 'vincular', queryParameters: {
      'v': '1',
      'n': equipo,
      'h': direcciones.map((d) => d.ip).join(','),
      'p': '$puerto',
      'k': clave,
      'm': ?mac,
    });
