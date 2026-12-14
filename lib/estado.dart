import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'bitacora.dart';
import 'historial/almacen.dart';
import 'incidentes.dart';
import 'modelo.dart';
import 'registro_local.dart';

/// Estado único que leen todas las pantallas.
class EstadoApp extends ChangeNotifier {
  EstadoApp({required this.proveedor, this.reloj = DateTime.now, this.leerHistorico});

  /// Fuente de incidentes y reloj inyectable (para pruebas).
  final ProveedorIncidentes proveedor;
  final DateTime Function() reloj;

  /// Lee una columna del historial persistente (24 h, 7 y 30 días en Historial); null = sólo la última hora en memoria.
  final Future<List<PuntoHistorico>> Function(String columna, Periodo p)? leerHistorico;
  final _nuevos = StreamController<Incidente>.broadcast();

  final historial = Historial();

  /// Últimos incidentes de esta sesión, para «Crear reporte».
  final bitacora = BitacoraIncidentes();
  Muestra? _muestra;
  List<Incidente> _incidentes = const [];
  /// Incidentes abiertos (id → nivel) y los que ya escalaron a crítico (una escalada por incidente).
  Map<String, Nivel> _abiertos = {};
  final _escalados = <String>{};
  DateTime? _ultimaLectura;
  Seccion _seccion = Seccion.resumen;
  String? _incidenteSeleccionado;
  bool _pausado = false, _oculto = false;
  bool _atrasadaVista = false;
  int _pedidoVer = 0;
  bool _pedidoEquipo = false;
  Muestra? _ultimaMuestra;
  List<Incidente> _ultimosIncidentes = const [];

  Muestra? get muestra => _muestra;
  List<Incidente> get incidentes => _incidentes;
  /// Último estado real del proveedor, aunque la ventana esté en pausa (bandeja y notificaciones).
  List<Incidente> get incidentesVivos => _ultimosIncidentes;

  /// Última muestra real, aunque la ventana esté en pausa (la API del celular).
  Muestra? get muestraViva => _ultimaMuestra;

  /// Cuántos procesos tiene ahora ese programa, aunque la ventana esté en pausa; null si no está en la última lectura.
  int? procesosDe(String clave) => _ultimaMuestra?.apps.where((a) => a.clave == clave).firstOrNull?.procesos;

  /// Mayor nivel entre [incidentesVivos]; null si no hay ninguno.
  Nivel? get nivelVivo => _ultimosIncidentes.isEmpty ? null : _ultimosIncidentes.map((i) => i.nivel).reduce((a, b) => a.index >= b.index ? a : b);

  // proyecciones y aprendiendo se leen siempre en vivo, también en pausa.
  List<Proyeccion> get proyecciones => proveedor.proyecciones;
  (int, int)? get aprendiendo => proveedor.aprendiendo;
  /// Apps con consumo en aumento según el proveedor (vacío si no lo informa).
  Set<String> get enAumento => switch (proveedor) {
        final TendenciasApps t => t.enAumento,
        _ => const {},
      };
  DateTime? get ultimaLectura => _ultimaLectura;
  Seccion get seccion => _seccion;
  String? get incidenteSeleccionado => _incidenteSeleccionado;

  /// Cuenta los «Ver detalles» pedidos: una pantalla ya abierta reacciona aunque el id sea el mismo de antes.
  int get pedidoVer => _pedidoVer;
  bool get pausado => _pausado;
  bool get oculto => _oculto;

  /// La ventana tiene el foco (AppLifecycleState.resumed); al ocultarla pasa a false. Los avisos salen si está oculta
  /// o sin foco. No notifica: ninguna pantalla depende del foco.
  bool enfocada = true;
  /// Incidentes nuevos y los que escalaron a crítico (ver [escalado]).
  Stream<Incidente> get nuevos => _nuevos.stream;

  /// El incidente abierto [id] ya escaló a crítico (no es nuevo); queda así hasta que se cierra.
  bool escalado(String id) => _escalados.contains(id);

  set oculto(bool v) {
    if (_oculto == v) return;
    _oculto = v;
    if (v) enfocada = false;
    notifyListeners();
  }

  bool get atrasada => _ultimaLectura != null && reloj().difference(_ultimaLectura!) > const Duration(seconds: 10);

  /// Lo llama un temporizador de 1 s mientras la ventana está visible: avisa sólo cuando [atrasada] cambia, así el
  /// encabezado y la barra pasan a «Sin lecturas desde…» aunque no llegue ninguna muestra.
  void revisarAtraso() {
    final a = atrasada;
    if (a == _atrasadaVista) return;
    _atrasadaVista = a;
    notifyListeners();
  }

  int insignia(Seccion s) => _incidentes.where((i) => seccionDe(i.tipo) == s).length;

  void ir(Seccion s) {
    if (_seccion == s) return;
    _seccion = s;
    notifyListeners();
  }

  /// Lleva a Rendimiento › Equipo (tarjeta gráfica del Resumen y de la barra inferior). Rendimiento lo toma con
  /// [tomarPedidoEquipo], esté abierta o no.
  void verEquipo() {
    _pedidoEquipo = true;
    _pedidoVer++;
    _seccion = Seccion.rendimiento;
    notifyListeners();
  }

  /// true una sola vez por cada [verEquipo].
  bool tomarPedidoEquipo() {
    final r = _pedidoEquipo;
    _pedidoEquipo = false;
    return r;
  }

  void verIncidente(String id) {
    final i = _incidentes.where((i) => i.id == id).firstOrNull;
    if (i == null) return;
    _incidenteSeleccionado = id;
    _pedidoEquipo = false;
    _pedidoVer++;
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

  void recibir(Muestra m) {
    historial.agregar(m);
    _ultimaLectura = reloj();
    // La detección corre siempre, aunque la ventana esté oculta o en pausa.
    // Un error del proveedor no corta las lecturas: se registra y siguen las reglas de piso de esta muestra.
    List<Incidente> crudos;
    try {
      crudos = proveedor.actualizar(m);
    } catch (e, st) {
      anotar('El proveedor de incidentes falló: ${describir(e)}', name: 'estado', error: e, stackTrace: st);
      crudos = switch (proveedor) {
        final ConPisoDeRespaldo p => p.ultimoPiso,
        _ => const [],
      };
    }
    final lista = List<Incidente>.unmodifiable(crudos);
    bitacora.actualizar(lista, _ultimaLectura!);
    final antes = _abiertos;
    _abiertos = {for (final i in lista) i.id: i.nivel};
    // Un id queda escalado hasta que su incidente se cierra.
    _escalados.removeWhere((id) => !_abiertos.containsKey(id));
    for (final i in lista) {
      final previo = antes[i.id];
      if (previo == null) {
        _nuevos.add(i);
      } else if (i.nivel == Nivel.critico && previo != Nivel.critico && _escalados.add(i.id)) {
        // Escaló a crítico con el mismo id: se vuelve a emitir, una sola vez por incidente.
        _nuevos.add(i);
      }
    }
    _ultimaMuestra = m;
    _ultimosIncidentes = lista;
    if (_pausado) return;
    _muestra = m;
    _incidentes = lista;
    _cerrarSeleccionSiCorresponde();
    _atrasadaVista = atrasada;
    notifyListeners();
  }

  /// «Borrar historial»: los gráficos de la última hora en memoria también se vacían.
  void olvidarHistorial() {
    historial.vaciar();
    bitacora.vaciar();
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
