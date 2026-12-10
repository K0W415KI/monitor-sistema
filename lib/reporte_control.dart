// Lado de la interfaz de «Crear reporte» (Ajustes → Privacidad).
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'nativo.dart' as nativo;
import 'registro_local.dart';
import 'reporte.dart';

/// Issue nuevo en el repo, sin ningún dato en la dirección.
const urlIssues = 'https://github.com/K0W415KI/monitor-sistema/issues/new';

enum FaseReporte { inicial, creando, listo, error }

class ControlReporte extends ChangeNotifier {
  ControlReporte({
    required this.datos,
    required this._texto,
    Future<Directory> Function()? destino,
    Future<File> Function(Directory datos, Directory destino, String texto)? crear,
    Future<void> Function(String ruta)? mostrarArchivo,
    Future<void> Function(String url)? abrirUrl,
  })  : _destino = destino ?? _descargas,
        _crear = crear ?? ((d, o, t) => crearReporte(d, o, t)),
        _mostrarArchivo = mostrarArchivo ?? _mostrarReal,
        _abrirUrl = abrirUrl ?? _abrirReal;

  final Directory datos;
  final String Function({required bool nombres}) _texto;
  final Future<Directory> Function() _destino;
  final Future<File> Function(Directory, Directory, String) _crear;
  final Future<void> Function(String) _mostrarArchivo, _abrirUrl;

  FaseReporte _fase = FaseReporte.inicial;
  String? _ruta;
  bool _muerto = false;

  FaseReporte get fase => _fase;

  /// El último .zip creado.
  String? get ruta => _ruta;

  /// Al abrir el diálogo se empieza de nuevo.
  void reiniciar() {
    if (_fase == FaseReporte.creando) return;
    _fase = FaseReporte.inicial;
    _ruta = null;
  }

  Future<void> crear({required bool nombres}) async {
    if (_fase == FaseReporte.creando) return;
    _pasar(FaseReporte.creando);
    try {
      final f = await _crear(datos, await _destino(), _texto(nombres: nombres));
      _ruta = f.path;
      _pasar(FaseReporte.listo);
      mostrar();
    } catch (e, pila) {
      anotar('no se pudo crear el reporte: ${describir(e)}', name: 'reporte', stackTrace: pila);
      _pasar(FaseReporte.error);
    }
  }

  void mostrar() {
    if (_ruta case final r?) _mostrarArchivo(r).catchError((Object e) => anotar('no se pudo abrir el Explorador: ${describir(e)}', name: 'reporte'));
  }

  void abrirGitHub() =>
      _abrirUrl(urlIssues).catchError((Object e) => anotar('no se pudo abrir GitHub: ${describir(e)}', name: 'reporte'));

  void _pasar(FaseReporte f) {
    if (_muerto) return;
    _fase = f;
    notifyListeners();
  }

  @override
  void dispose() {
    _muerto = true;
    super.dispose();
  }

  static Future<Directory> _descargas() => Isolate.run(() => Directory(nativo.carpetaDescargas()));
  static Future<void> _mostrarReal(String ruta) => Isolate.run(() {
        nativo.abrir('explorer.exe', parametros: '/select,"$ruta"', mostrar: 1);
      });
  static Future<void> _abrirReal(String url) => Isolate.run(() {
        nativo.abrir(url, mostrar: 1);
      });
}
