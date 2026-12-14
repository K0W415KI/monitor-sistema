// Lado de la interfaz del acceso desde el celular (Ajustes › Privacidad › Celular).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../preferencias.dart';
import '../registro_local.dart';
import 'mac.dart';
import 'servidor.dart';
import 'vinculo.dart';

enum ErrorRemoto { puertoOcupado, otro }

class ControlRemoto extends ChangeNotifier {
  ControlRemoto({
    required this.estado,
    required this.equipo,
    this.almacen,
    this.puerto = puertoRemoto,
    Future<List<DireccionLocal>> Function()? direcciones,
    Map<int, String> Function()? macs,
    DateTime Function()? reloj,
  })  : _direcciones = direcciones ?? direccionesLocales,
        _macs = macs ?? macsPorIndice,
        _reloj = reloj ?? DateTime.now;

  /// La respuesta de la API (ver estadoApi), armada en el momento de cada consulta.
  final Map<String, Object?> Function() estado;
  final String equipo;
  final AlmacenPref? almacen;
  final int puerto;
  final Future<List<DireccionLocal>> Function() _direcciones;
  final Map<int, String> Function() _macs;
  final DateTime Function() _reloj;

  ServidorRemoto? _srv;
  bool _activo = false, _ocupado = false;
  ErrorRemoto? _error;
  List<DireccionLocal> _dirs = const [];
  String? _mac;
  Uri? _enlace;
  bool _muerto = false;

  bool get activo => _activo;
  bool get ocupado => _ocupado;
  ErrorRemoto? get error => _error;
  List<DireccionLocal> get direcciones => _dirs;
  String? get mac => _mac;

  /// Lo que lleva el código QR; null si está apagado.
  Uri? get enlace => _enlace;
  Acceso? get ultimoAcceso => _srv?.ultimoAcceso;
  int? get puertoReal => _srv?.puertoReal;

  /// Al arrancar la app: si quedó activado, vuelve a escuchar.
  Future<void> iniciar() async {
    if (leerCelularActivo(almacen)) await activar();
  }

  Future<void> activar() async {
    if (_ocupado) return;
    _cambiar(() => _ocupado = true);
    var clave = leerCelularClave(almacen);
    if (clave == null || clave.isEmpty) {
      clave = nuevaClave();
      guardarCelularClave(clave, almacen);
    }
    final srv = ServidorRemoto(clave: clave, estado: estado, puerto: puerto, reloj: _reloj, alAcceder: (_) => _avisar());
    try {
      await srv.iniciar();
      _srv = srv;
      _activo = true;
      _error = null;
      guardarCelularActivo(true, almacen);
      await _refrescarVinculo(clave);
      anotar('acceso del celular activado en el puerto ${srv.puertoReal}', name: 'celular');
    } on SocketException catch (e) {
      _error = ErrorRemoto.puertoOcupado;
      anotar('no se pudo abrir el puerto $puerto: ${describir(e)}', name: 'celular');
    } catch (e) {
      _error = ErrorRemoto.otro;
      anotar('no se pudo activar el acceso del celular: ${describir(e)}', name: 'celular');
    }
    _cambiar(() => _ocupado = false);
  }

  Future<void> desactivar() async {
    await _srv?.detener();
    _srv = null;
    _activo = false;
    _error = null;
    _enlace = null;
    guardarCelularActivo(false, almacen);
    anotar('acceso del celular desactivado', name: 'celular');
    _avisar();
  }

  /// Clave nueva: los celulares vinculados dejan de entrar hasta escanear el código otra vez.
  Future<void> cambiarClave() async {
    final c = nuevaClave();
    guardarCelularClave(c, almacen);
    _srv?.clave = c;
    if (_activo) await _refrescarVinculo(c);
    anotar('clave del celular cambiada', name: 'celular');
    _avisar();
  }

  /// Vuelve a leer las direcciones (cambió la red) y arma el enlace.
  Future<void> refrescar() async {
    final c = leerCelularClave(almacen);
    if (_activo && c != null) await _refrescarVinculo(c);
  }

  Future<void> _refrescarVinculo(String clave) async {
    try {
      _dirs = await _direcciones();
    } catch (_) {
      _dirs = const [];
    }
    final macs = _macs();
    final lan = _dirs.where((d) => !d.tailscale).firstOrNull;
    _mac = lan == null ? null : macs[lan.indice];
    _enlace = enlaceVinculo(equipo: equipo, direcciones: _dirs, puerto: _srv?.puertoReal ?? puerto, clave: clave, mac: _mac);
    _avisar();
  }

  void _cambiar(void Function() f) {
    f();
    _avisar();
  }

  void _avisar() {
    if (!_muerto) notifyListeners();
  }

  @override
  void dispose() {
    _muerto = true;
    unawaited(_srv?.detener());
    super.dispose();
  }
}
