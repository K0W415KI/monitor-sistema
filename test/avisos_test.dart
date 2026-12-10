import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/avisos.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ventana_nativa.dart';

import 'ayudas.dart';

class _Variable implements ProveedorIncidentes {
  List<Incidente> lista = const [];
  @override
  List<Incidente> actualizar(Muestra m) => lista;
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

/// Ventana falsa: anota lo que se le pide y deja mandar eventos como si vinieran de C++.
class _Ventana extends VentanaNativa {
  _Ventana() : super(const MethodChannel('prueba/avisos'));
  final notificados = <Map<String, Object?>>[];
  final globos = <Map<String, Object?>>[];
  var mostradas = 0;
  var toastDisponible = true;
  var toastDeshabilitado = false;
  var globoDisponible = true;
  final _ev = StreamController<EventoVentana>.broadcast();

  @override
  Stream<EventoVentana> get eventos => _ev.stream;
  void emitir(EventoVentana e) => _ev.add(e);

  @override
  Future<ResultadoToast> notificar({required String id, required String titulo, required String cuerpo, List<Map<String, String>> botones = const []}) async {
    notificados.add({'id': id, 'titulo': titulo, 'cuerpo': cuerpo, 'botones': botones});
    if (toastDeshabilitado) return ResultadoToast.deshabilitado;
    return toastDisponible ? ResultadoToast.mostrado : ResultadoToast.noDisponible;
  }

  @override
  Future<bool> globo({required String titulo, required String cuerpo, String id = ''}) async {
    globos.add({'id': id, 'titulo': titulo, 'cuerpo': cuerpo});
    return globoDisponible;
  }

  @override
  Future<void> mostrar() async => mostradas++;
}

Incidente _inc(TipoIncidente t, Nivel n, {String? unidad, String titulo = 'Uso de memoria alto', String dato = 'Chrome aumentó 2,1 GB en 20 min'}) => Incidente(
      id: '${t.name}:${unidad ?? ''}',
      tipo: t,
      nivel: n,
      desde: DateTime(2026, 12, 8, 8, 22),
      titulo: titulo,
      dato: dato,
      unidad: unidad,
    );

/// Deja correr los microtasks y los eventos de los streams.
Future<void> _vaciar() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Variable proveedor;
  late EstadoApp estado;
  late _Ventana ventana;
  late DateTime ahora;
  late PrefAvisos prefs;
  late bool pantallaCompleta;
  late Avisos avisos;

  setUp(() {
    proveedor = _Variable();
    ahora = DateTime(2026, 12, 8, 9);
    estado = EstadoApp(proveedor: proveedor, reloj: () => ahora);
    ventana = _Ventana();
    prefs = const PrefAvisos();
    pantallaCompleta = false;
    avisos = Avisos(estado, ventana, () => prefs, reloj: () => ahora, pantallaCompleta: () async => pantallaCompleta);
  });
  tearDown(() => avisos.dispose());

  /// Abre (o cierra) incidentes con una muestra nueva.
  Future<void> abrir(List<Incidente> lista) async {
    proveedor.lista = lista;
    estado.recibir(muestra());
    await _vaciar();
  }

  test('con la ventana visible y con foco no notifica', () async {
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, isEmpty);
    expect(ventana.globos, isEmpty);
  });

  test('con la ventana oculta notifica una vez, con título, dato y «Ver detalles»', () async {
    estado.oculto = true;
    final i = _inc(TipoIncidente.memoria, Nivel.advertencia);
    await abrir([i]);
    await abrir([i]); // sigue abierto: no es nuevo
    expect(ventana.notificados, [
      {
        'id': 'memoria:',
        'titulo': 'Uso de memoria alto',
        'cuerpo': 'Chrome aumentó 2,1 GB en 20 min',
        'botones': [
          {'id': Avisos.botonVer, 'texto': Tx.verDetalles},
        ],
      }
    ]);
    expect(ventana.globos, isEmpty);
  });

  test('un incidente sin dato avisa con el título como cuerpo, nunca vacío', () async {
    estado.oculto = true;
    await abrir([_inc(TipoIncidente.temperatura, Nivel.advertencia, titulo: 'Rendimiento limitado', dato: '')]);
    expect(ventana.notificados.single['cuerpo'], 'Rendimiento limitado');
    expect(cuerpoAviso(_inc(TipoIncidente.cpu, Nivel.info, dato: '')), isNotEmpty);
  });

  test('visible pero sin foco también notifica', () async {
    estado.enfocada = false;
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, hasLength(1));
  });

  test('ocultar la ventana le saca el foco', () {
    expect(estado.enfocada, isTrue);
    estado.oculto = true;
    expect(estado.enfocada, isFalse);
  });

  test('con nivel mínimo crítico no notifica una advertencia pero sí un crítico', () async {
    estado.oculto = true;
    prefs = const PrefAvisos(minimo: Nivel.critico);
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, isEmpty);
    await abrir([_inc(TipoIncidente.temperatura, Nivel.critico)]);
    expect(ventana.notificados.single['id'], 'temperatura:');
  });

  test('con los avisos desactivados no notifica', () async {
    estado.oculto = true;
    prefs = const PrefAvisos(activos: false);
    await abrir([_inc(TipoIncidente.memoria, Nivel.critico)]);
    expect(ventana.notificados, isEmpty);
  });

  test('dentro de la pausa no notifica y después sí', () async {
    estado.oculto = true;
    avisos.pausar(const Duration(hours: 1));
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, isEmpty);
    ahora = ahora.add(const Duration(minutes: 61));
    await abrir([]);
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, hasLength(1));
  });

  test('«Pausar avisos» del menú pausa una hora', () async {
    estado.oculto = true;
    ventana.emitir(const PausarAvisos());
    await _vaciar();
    ahora = ahora.add(const Duration(minutes: 59));
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, isEmpty);
    ahora = ahora.add(const Duration(minutes: 2));
    await abrir([_inc(TipoIncidente.cpu, Nivel.advertencia)]);
    expect(ventana.notificados.single['id'], 'cpu:');
  });

  test('dos incidentes del mismo tipo en 5 min: un solo aviso', () async {
    estado.oculto = true;
    await abrir([_inc(TipoIncidente.espacio, Nivel.advertencia, unidad: 'C')]);
    ahora = ahora.add(const Duration(minutes: 4));
    await abrir([_inc(TipoIncidente.espacio, Nivel.advertencia, unidad: 'C'), _inc(TipoIncidente.espacio, Nivel.advertencia, unidad: 'D')]);
    expect(ventana.notificados.map((n) => n['id']), ['espacio:C']);
    // Otro tipo no espera.
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados.map((n) => n['id']), ['espacio:C', 'memoria:']);
    // Pasados los 5 min, el mismo tipo vuelve a avisar.
    ahora = ahora.add(const Duration(minutes: 2));
    await abrir([]);
    await abrir([_inc(TipoIncidente.espacio, Nivel.advertencia, unidad: 'D')]);
    expect(ventana.notificados.map((n) => n['id']), ['espacio:C', 'memoria:', 'espacio:D']);
  });

  test('una advertencia que escala a crítico con el mismo id avisa una vez más, aunque no pasaron 5 min', () async {
    estado.oculto = true;
    final adv = _inc(TipoIncidente.temperatura, Nivel.advertencia, titulo: 'Temperatura alta', dato: '82 °C');
    final crit = _inc(TipoIncidente.temperatura, Nivel.critico, titulo: 'Temperatura alta', dato: '92 °C');
    await abrir([adv]);
    ahora = ahora.add(const Duration(minutes: 1));
    await abrir([crit]); // llega el crítico del piso con el mismo id
    await abrir([crit]); // sigue crítico: no es otra escalada
    expect(ventana.notificados.map((n) => n['cuerpo']), ['82 °C', '92 °C']);
    expect(ventana.notificados.where((n) => n['cuerpo'] == '92 °C'), hasLength(1));
    // Baja a advertencia y vuelve a escalar: una escalada por incidente como máximo (revisión final 2.0.0).
    await abrir([adv]);
    await abrir([crit]);
    expect(ventana.notificados, hasLength(2));
    // El mismo crítico que cierra y reabre enseguida no vuelve a avisar (lo último avisado de ese tipo fue él, crítico).
    await abrir([]);
    await abrir([crit]);
    expect(ventana.notificados, hasLength(2));
  });

  test('un crítico nuevo no espera los 5 min del tipo tras una advertencia', () async {
    estado.oculto = true;
    // Potencia (tipo cpu, advertencia) y enseguida el crítico de CPU del piso.
    await abrir([Incidente(id: 'potencia:', tipo: TipoIncidente.cpu, nivel: Nivel.advertencia, desde: ahora, titulo: 'Consumo del procesador alto', dato: '30 W')]);
    ahora = ahora.add(const Duration(minutes: 1));
    await abrir([_inc(TipoIncidente.cpu, Nivel.critico, titulo: 'Uso de CPU alto', dato: '95 % sostenido')]);
    expect(ventana.notificados.map((n) => n['id']), ['potencia:', 'cpu:']);
  });

  test('una advertencia de temperatura cierra y el crítico reabre el mismo id: avisa', () async {
    estado.oculto = true;
    await abrir([_inc(TipoIncidente.temperatura, Nivel.advertencia)]);
    await abrir([]);
    ahora = ahora.add(const Duration(minutes: 1));
    await abrir([_inc(TipoIncidente.temperatura, Nivel.critico)]);
    expect(ventana.notificados.map((n) => n['id']), ['temperatura:', 'temperatura:']);
  });

  test('S.M.A.R.T. de C y después de D: avisan los dos', () async {
    estado.oculto = true;
    await abrir([_inc(TipoIncidente.saludDisco, Nivel.critico, unidad: 'C')]);
    ahora = ahora.add(const Duration(minutes: 1));
    await abrir([_inc(TipoIncidente.saludDisco, Nivel.critico, unidad: 'C'), _inc(TipoIncidente.saludDisco, Nivel.critico, unidad: 'D')]);
    expect(ventana.notificados.map((n) => n['id']), ['saludDisco:C', 'saludDisco:D']);
  });

  test('dos incidentes del mismo tipo en la misma muestra: un solo aviso', () async {
    estado.oculto = true;
    await abrir([_inc(TipoIncidente.espacio, Nivel.advertencia, unidad: 'C'), _inc(TipoIncidente.espacio, Nivel.advertencia, unidad: 'D')]);
    expect(ventana.notificados, hasLength(1));
  });

  test('en pantalla completa no molesta (si está activado) y no gasta los 5 min', () async {
    estado.oculto = true;
    pantallaCompleta = true;
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, isEmpty);
    pantallaCompleta = false;
    await abrir([]);
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, hasLength(1));
  });

  test('en pantalla completa avisa igual si no molestar está apagado', () async {
    estado.oculto = true;
    pantallaCompleta = true;
    prefs = const PrefAvisos(noMolestarPantallaCompleta: false);
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, hasLength(1));
  });

  test('sin toast (desarrollo, sin AUMID) usa el globo con el id del incidente', () async {
    estado.oculto = true;
    ventana.toastDisponible = false;
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, hasLength(1));
    expect(ventana.globos, [
      {'id': 'memoria:', 'titulo': 'Uso de memoria alto', 'cuerpo': 'Chrome aumentó 2,1 GB en 20 min'}
    ]);
  });

  test('con los avisos de la app apagados en Windows no usa el globo', () async {
    estado.oculto = true;
    ventana.toastDeshabilitado = true;
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.notificados, hasLength(1));
    expect(ventana.globos, isEmpty);
  });

  test('si no salió ni el toast ni el globo, no gasta los 5 min', () async {
    estado.oculto = true;
    ventana.toastDisponible = false;
    ventana.globoDisponible = false;
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    ventana.globoDisponible = true;
    await abrir([]);
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    expect(ventana.globos, hasLength(2));
    expect(ventana.globos.last['id'], 'memoria:');
  });

  test('las preferencias se leen en cada aviso', () async {
    estado.oculto = true;
    prefs = const PrefAvisos(activos: false);
    await abrir([_inc(TipoIncidente.memoria, Nivel.advertencia)]);
    prefs = const PrefAvisos();
    await abrir([_inc(TipoIncidente.cpu, Nivel.advertencia)]);
    expect(ventana.notificados.single['id'], 'cpu:');
  });

  test('el clic (cuerpo o «Ver detalles») abre la ventana en la sección del incidente', () async {
    estado.oculto = true;
    await abrir([_inc(TipoIncidente.espacio, Nivel.advertencia, unidad: 'C')]);
    expect(estado.seccion, Seccion.resumen);
    ventana.emitir(const ClicNotificacion('espacio:C', Avisos.botonVer));
    await _vaciar();
    expect(ventana.mostradas, 1);
    expect(estado.seccion, Seccion.disco);
    expect(estado.incidenteSeleccionado, 'espacio:C');

    estado.ir(Seccion.resumen);
    ventana.emitir(const ClicNotificacion('espacio:C', ''));
    await _vaciar();
    expect(ventana.mostradas, 2);
    expect(estado.seccion, Seccion.disco);
  });

  test('el clic con la vista en pausa la reanuda y abre el incidente', () async {
    estado.oculto = true;
    await abrir([]);
    estado.alternarPausa();
    await abrir([_inc(TipoIncidente.espacio, Nivel.advertencia, unidad: 'C')]);
    expect(ventana.notificados, hasLength(1));
    ventana.emitir(const ClicNotificacion('espacio:C', Avisos.botonVer));
    await _vaciar();
    expect(estado.pausado, isFalse);
    expect(ventana.mostradas, 1);
    expect(estado.seccion, Seccion.disco);
    expect(estado.incidenteSeleccionado, 'espacio:C');
  });

  test('el clic de un incidente que ya se cerró sólo abre la ventana', () async {
    ventana.emitir(const ClicNotificacion('memoria:', ''));
    await _vaciar();
    expect(ventana.mostradas, 1);
    expect(estado.seccion, Seccion.resumen);
    expect(estado.incidenteSeleccionado, isNull);
  });
}
