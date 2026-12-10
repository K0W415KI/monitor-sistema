// Privacidad del historial (investigación 10 §7): el control de Ajustes para exportar a CSV y borrar todo. Lo que toca
// archivos está en privacidad_datos.dart (sin Flutter) y se reexporta acá.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../nativo.dart' as nativo;
import '../registro_local.dart';
import '../textos.dart';
import 'privacidad_datos.dart';

export 'privacidad_datos.dart';

/// Estado de las acciones de privacidad para Ajustes. `{'evento': 'historialBorrado', 'ok': bool}` lo manda el lector
/// cuando terminó de borrar; entonces se llama [alBorrar] (el motor vuelve a «aprendiendo»).
class ControlPrivacidad extends ChangeNotifier {
  ControlPrivacidad({
    required this.datos,
    required this._enviar,
    this.alBorrar,
    Future<Directory> Function()? destino,
    Future<File> Function(Directory datos, Directory destino)? exportar,
    Future<void> Function(String ruta)? abrirCarpeta,
    Future<void> Function(String ruta)? mostrarArchivo,
    this.duracionMensaje = const Duration(seconds: 6),
    this.esperaBorrado = esperaBorradoPorOmision,
  })  : _destino = destino ?? _descargas,
        _exportar = exportar ?? ((d, o) => exportarCsv(d, o)),
        _abrirCarpeta = abrirCarpeta ?? _abrirCarpetaReal,
        _mostrarArchivo = mostrarArchivo ?? _mostrarArchivoReal;

  final Directory datos;
  final void Function(Object?) _enviar;
  final void Function()? alBorrar;

  /// Cuánto se muestra el resultado de una acción antes de volver a la nota de privacidad.
  final Duration duracionMensaje;
  Timer? _vence;

  /// Tiempo límite de «Borrando…»: si el lector no contesta, se avisa el fallo (B-m6).
  final Duration esperaBorrado;
  static const esperaBorradoPorOmision = Duration(seconds: 10);
  Timer? _limiteBorrado;
  final Future<Directory> Function() _destino;
  final Future<File> Function(Directory, Directory) _exportar;
  final Future<void> Function(String) _abrirCarpeta, _mostrarArchivo;

  bool _exportando = false, _borrando = false, _error = false;
  String? _mensaje;

  /// Hay una exportación o un borrado en curso.
  bool get ocupado => _exportando || _borrando;

  /// Último resultado para mostrar (exportado en…, borrado, error); null si no hay.
  String? get mensaje => _mensaje;

  /// El último resultado fue un error.
  bool get error => _error;

  String get ruta => datos.path;

  void _resultado(String texto, {required bool fallo}) {
    _mensaje = texto;
    _error = fallo;
    _vence?.cancel();
    _vence = Timer(duracionMensaje, () {
      _mensaje = null;
      _error = false;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _vence?.cancel();
    _limiteBorrado?.cancel();
    super.dispose();
  }

  void abrirCarpeta() {
    _abrirCarpeta(datos.path).catchError((Object e) => anotar('no se pudo abrir la carpeta: ${describir(e)}', name: 'privacidad'));
  }

  Future<void> exportar() async {
    if (ocupado) return;
    _exportando = true;
    _vence?.cancel();
    _mensaje = Tx.exportando;
    _error = false;
    notifyListeners();
    try {
      final f = await _exportar(datos, await _destino());
      _resultado(Tx.exportadoEn(f.path), fallo: false);
      unawaited(_mostrarArchivo(f.path).catchError((Object e) => anotar('no se pudo abrir el Explorador: ${describir(e)}', name: 'privacidad')));
    } catch (e) {
      anotar('falló la exportación: ${describir(e)}', name: 'privacidad');
      _resultado(Tx.exportarFallo, fallo: true);
    }
    _exportando = false;
    notifyListeners();
  }

  /// Pide al lector que borre (pausa su escritor, borra, reabre). La respuesta llega por [recibirEvento].
  void borrar() {
    if (ocupado) return;
    _borrando = true;
    _vence?.cancel();
    _mensaje = Tx.borrando;
    _error = false;
    _enviar('borrarHistorial');
    _limiteBorrado?.cancel();
    _limiteBorrado = Timer(esperaBorrado, () {
      if (!_borrando) return;
      _borrando = false;
      _resultado(Tx.borrarFallo, fallo: true);
      notifyListeners();
    });
    notifyListeners();
  }

  /// Mensajes del lector; devuelve true si era de este control.
  bool recibirEvento(Map<String, Object?> m) {
    if (m['evento'] != 'historialBorrado') return false;
    _limiteBorrado?.cancel();
    _borrando = false;
    final ok = m['ok'] != false;
    if (ok) alBorrar?.call();
    _resultado(ok ? Tx.historialBorrado : Tx.borrarFallo, fallo: !ok);
    notifyListeners();
    return true;
  }

  static Future<Directory> _descargas() => Isolate.run(() => Directory(nativo.carpetaDescargas()));

  static Future<void> _abrirCarpetaReal(String ruta) => Isolate.run(() {
        nativo.abrir(ruta, mostrar: 1);
      });

  static Future<void> _mostrarArchivoReal(String ruta) => Isolate.run(() {
        nativo.abrir('explorer.exe', parametros: '/select,"$ruta"', mostrar: 1);
      });
}
