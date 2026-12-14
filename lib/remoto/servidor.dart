// Servidor HTTP de la API del celular. Sólo responde a la red local (o Tailscale) y con la clave del vínculo. Sin Flutter.
import 'dart:convert';
import 'dart:io';

/// Puerto TCP fijo, para que el celular lo encuentre aunque cambie la IP.
const puertoRemoto = 47811;

/// Tras tantos intentos con clave equivocada en [ventanaFallos], esa IP espera [ventanaFallos] sin respuesta útil.
const maxFallos = 10;
const ventanaFallos = Duration(minutes: 1);

/// Quién consultó por última vez.
typedef Acceso = ({String ip, DateTime hora});

class ServidorRemoto {
  ServidorRemoto({
    required this._clave,
    required this.estado,
    this.puerto = puertoRemoto,
    InternetAddress? direccion,
    DateTime Function()? reloj,
    this.alAcceder,
  })  : _direccion = direccion ?? InternetAddress.anyIPv4,
        _reloj = reloj ?? DateTime.now;

  final Map<String, Object?> Function() estado;
  final int puerto;
  final InternetAddress _direccion;
  final DateTime Function() _reloj;

  /// Se llama después de cada consulta respondida.
  final void Function(Acceso)? alAcceder;
  String _clave;
  HttpServer? _srv;
  Acceso? _ultimo;
  final _fallos = <String, List<DateTime>>{};

  /// Cambiar la clave deja afuera a los celulares vinculados con la anterior.
  set clave(String c) => _clave = c;
  bool get escuchando => _srv != null;

  /// Puerto real (con [puerto] 0, el que eligió el sistema; para pruebas).
  int? get puertoReal => _srv?.port;
  Acceso? get ultimoAcceso => _ultimo;

  /// Lanza [SocketException] si el puerto está ocupado.
  Future<void> iniciar() async {
    if (_srv != null) return;
    final s = await HttpServer.bind(_direccion, puerto);
    s.autoCompress = true;
    s.idleTimeout = const Duration(seconds: 15);
    _srv = s;
    s.listen(_atender, onError: (_) {});
  }

  Future<void> detener() async {
    final s = _srv;
    _srv = null;
    await s?.close(force: true);
  }

  Future<void> _atender(HttpRequest q) async {
    final r = q.response;
    r.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..contentType = ContentType.json;
    final ip = q.connectionInfo?.remoteAddress;
    try {
      if (ip == null || !direccionPermitida(ip)) return await _responder(r, HttpStatus.forbidden, 'fuera-de-la-red-local');
      if (_bloqueada(ip.address)) return await _responder(r, HttpStatus.tooManyRequests, 'demasiados-intentos');
      if (!claveCorrecta(q.headers.value(HttpHeaders.authorizationHeader), _clave)) {
        _fallos.putIfAbsent(ip.address, () => []).add(_reloj());
        return await _responder(r, HttpStatus.unauthorized, 'clave');
      }
      _fallos.remove(ip.address);
      if (q.method != 'GET') return await _responder(r, HttpStatus.methodNotAllowed, 'metodo');
      if (q.uri.path != '/api/v1/estado') return await _responder(r, HttpStatus.notFound, 'ruta');
      r.write(jsonEncode(estado()));
      // Se anota antes de cerrar: cuando el celular tiene la respuesta, el acceso ya figura.
      final a = (ip: ip.address, hora: _reloj());
      _ultimo = a;
      alAcceder?.call(a);
      await r.close();
    } catch (_) {
      await _responder(r, HttpStatus.internalServerError, 'interno').catchError((_) {});
    }
  }

  Future<void> _responder(HttpResponse r, int codigo, String error) async {
    r.statusCode = codigo;
    r.write(jsonEncode({'error': error}));
    await r.close();
  }

  bool _bloqueada(String ip) {
    final l = _fallos[ip];
    if (l == null) return false;
    final limite = _reloj().subtract(ventanaFallos);
    l.removeWhere((t) => t.isBefore(limite));
    if (l.isEmpty) _fallos.remove(ip);
    return l.length >= maxFallos;
  }
}

/// `Authorization: Bearer <clave>`, comparado en tiempo constante.
bool claveCorrecta(String? encabezado, String clave) {
  if (encabezado == null || !encabezado.startsWith('Bearer ')) return false;
  final a = utf8.encode(encabezado.substring(7).trim()), b = utf8.encode(clave);
  if (a.length != b.length || b.isEmpty) return false;
  var dif = 0;
  for (var i = 0; i < a.length; i++) {
    dif |= a[i] ^ b[i];
  }
  return dif == 0;
}

/// Red local, enlace local o Tailscale (100.64.0.0/10 y fd7a:115c:a1e0::/48). Una IP pública queda afuera aunque
/// alguien abra el puerto en el router.
bool direccionPermitida(InternetAddress a) {
  if (a.isLoopback || a.isLinkLocal) return true;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) {
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 100 && b[1] >= 64 && b[1] <= 127);
  }
  return (b[0] & 0xFE) == 0xFC; // fc00::/7 (ULA, incluye la de Tailscale)
}
