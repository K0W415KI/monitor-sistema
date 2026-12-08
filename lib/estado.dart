import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'incidentes.dart';
import 'modelo.dart';

/// Estado único que leen todas las pantallas.
class EstadoApp extends ChangeNotifier {
  EstadoApp({required ProveedorIncidentes proveedor, DateTime Function() reloj = DateTime.now})
      : _proveedor = proveedor,
        _reloj = reloj;

  final ProveedorIncidentes _proveedor;
  final DateTime Function() _reloj;
  final _nuevos = StreamController<Incidente>.broadcast();

  final historial = Historial();
  Muestra? _muestra;
  List<Incidente> _incidentes = const [];
  Set<String> _abiertos = {};
  DateTime? _ultimaLectura;
  Seccion _seccion = Seccion.resumen;
  String? _incidenteSeleccionado;
  bool _pausado = false, _oculto = false;

  Muestra? get muestra => _muestra;
  List<Incidente> get incidentes => _incidentes;
  List<Proyeccion> get proyecciones => _proveedor.proyecciones;
  (int, int)? get aprendiendo => _proveedor.aprendiendo;
  DateTime? get ultimaLectura => _ultimaLectura;
  Seccion get seccion => _seccion;
  String? get incidenteSeleccionado => _incidenteSeleccionado;
  bool get pausado => _pausado;
  bool get oculto => _oculto;
  Stream<Incidente> get nuevos => _nuevos.stream;

  set oculto(bool v) {
    if (_oculto == v) return;
    _oculto = v;
    notifyListeners();
  }

  bool get atrasada => _ultimaLectura != null && _reloj().difference(_ultimaLectura!) > const Duration(seconds: 10);

  int insignia(Seccion s) => _incidentes.where((i) => seccionDe(i.tipo) == s).length;

  void ir(Seccion s) {
    if (_seccion == s) return;
    _seccion = s;
    notifyListeners();
  }

  void verIncidente(String id) {
    final i = _incidentes.where((i) => i.id == id).firstOrNull;
    if (i == null) return;
    _incidenteSeleccionado = id;
    _seccion = seccionDe(i.tipo);
    notifyListeners();
  }

  void alternarPausa() {
    _pausado = !_pausado;
    if (!_pausado && _ultimaMuestra != null) {
      _muestra = _ultimaMuestra;
      _incidentes = _ultimosIncidentes;
      _cerrarSeleccionSiCorresponde();
    }
    notifyListeners();
  }

  Muestra? _ultimaMuestra;
  List<Incidente> _ultimosIncidentes = const [];

  void recibir(Muestra m) {
    historial.agregar(m);
    _ultimaLectura = _reloj();
    // La detección corre siempre, aunque la ventana esté oculta o en pausa.
    final lista = List<Incidente>.unmodifiable(_proveedor.actualizar(m));
    final antes = _abiertos;
    _abiertos = {for (final i in lista) i.id};
    for (final i in lista) {
      if (!antes.contains(i.id)) _nuevos.add(i);
    }
    _ultimaMuestra = m;
    _ultimosIncidentes = lista;
    if (_pausado) return;
    _muestra = m;
    _incidentes = lista;
    _cerrarSeleccionSiCorresponde();
    notifyListeners();
  }

  void _cerrarSeleccionSiCorresponde() {
    if (_incidenteSeleccionado != null && !_incidentes.any((i) => i.id == _incidenteSeleccionado)) {
      _incidenteSeleccionado = null;
    }
  }

  @override
  void dispose() {
    _nuevos.close();
    super.dispose();
  }
}
