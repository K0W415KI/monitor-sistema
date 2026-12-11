import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/canal.dart';
import 'package:monitor_sistema/acciones/control.dart';
import 'package:monitor_sistema/acciones/diario.dart' show huellaDe;
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/acciones/pedidos.dart';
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

/// No toca ningún programa: contesta lo que se le diga y anota lo que se le pidió.
class _Canal extends CanalSimulado {
  final pedidos = <String>[];
  Tocable? tocable = Tocable.si;
  Resultado alAplicar = Resultado.bien, alRevertir = Resultado.bien;
  Set<String> trabados = {};
  Completer<void>? demora;
  Completer<Tocable>? respuesta;

  @override
  Future<Tocable> evaluar(String clave) async => await respuesta?.future ?? tocable ?? await Completer<Tocable>().future;

  @override
  Future<Hecho> aplicar(String clave, TipoAccion t) async {
    pedidos.add('aplicar $clave ${t.name}');
    await demora?.future;
    if (alAplicar == Resultado.bien || alAplicar == Resultado.parcial) await super.aplicar(clave, t);
    return (resultado: alAplicar, codigo: null);
  }

  @override
  Future<Hecho> revertir(String clave, {int? accion}) async {
    pedidos.add('revertir $clave');
    if (alRevertir != Resultado.bien) return (resultado: alRevertir, codigo: null);
    return super.revertir(clave, accion: accion);
  }

  @override
  Future<HechoTodo> revertirTodo() async {
    pedidos.add('revertirTodo');
    await super.revertirTodo();
    return (sinDeshacer: trabados, codigo: null);
  }
}

const _a = Objetivo('handbrake|a1b2c3d4', 'HandBrake', enAviso: true), _b = Objetivo('blender|e5f6a7b8', 'Blender', enAviso: true);
final _desde = DateTime(2026, 12, 8, 8, 22);

Incidente _con(Objetivo? o, {TipoIncidente tipo = TipoIncidente.cpu, Nivel nivel = Nivel.critico, DateTime? desde, String dato = '95 % sostenido', String? id}) => Incidente(
    id: id ?? '${tipo.name}:',
    tipo: tipo,
    nivel: nivel,
    desde: desde ?? _desde,
    titulo: 'Uso de CPU alto',
    dato: dato,
    causa: o == null ? null : Causa(o.nombre, 1, '78 %', const []),
    objetivo: o);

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

  group('acciones', () {
    late _Canal canal;
    late ControlAcciones control;
    late PedidosAcciones pedidos;

    setUp(() {
      avisos.dispose(); // el de las demás pruebas, sin acciones
      canal = _Canal();
      control = ControlAcciones(canal, reloj: () => ahora);
      pedidos = PedidosAcciones(control);
      avisos = Avisos(estado, ventana, () => prefs,
          reloj: () => ahora, pantallaCompleta: () async => pantallaCompleta, acciones: pedidos, esperaTocable: const Duration(milliseconds: 20));
      estado.oculto = true;
    });
    tearDown(() => pedidos.dispose());

    /// Como main.dart: la muestra llega al estado, al control y a los avisos.
    Future<void> recibir(List<Incidente> lista) async {
      proveedor.lista = lista;
      final m = muestra();
      estado.recibir(m);
      control.alRecibir(m, estado.incidentesVivos);
      avisos.alRecibir();
      await _vaciar();
    }

    List<String> botones([int? n]) => [for (final b in (n == null ? ventana.notificados.last : ventana.notificados[n])['botones']! as List<Map<String, String>>) b['id']!];
    List<String> textos() => [for (final b in ventana.notificados.last['botones']! as List<Map<String, String>>) b['texto']!];
    String deEficiencia(Objetivo o, [DateTime? desde]) => 'eficiencia@${(desde ?? _desde).millisecondsSinceEpoch}@${huellaDe(o.clave)}';
    Future<void> clic(String boton, {String id = 'cpu:'}) async {
      ventana.emitir(ClicNotificacion(id, boton));
      await _vaciar();
    }

    /// Espera lo que haga falta: los plazos reales se estiran con el equipo ocupado.
    Future<void> hasta(bool Function() listo) async {
      final r = Stopwatch()..start();
      while (!listo() && r.elapsed < const Duration(seconds: 20)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    /// No se tocó nada, se abrió la ventana en Rendimiento y ahí lo dice.
    void noCorresponde(String texto) {
      expect(ventana.mostradas, 1);
      expect(estado.seccion, Seccion.rendimiento);
      expect(pedidos.avisoFuera(null)?.texto, texto);
    }

    group('el botón', () {
      for (final tipo in [TipoIncidente.cpu, TipoIncidente.temperatura]) {
        test('${tipo.name} con causa clara: «Modo eficiencia» y «Ver detalles», y el aviso nombra al programa', () async {
          await recibir([_con(_a, tipo: tipo)]);
          expect(botones(), [deEficiencia(_a), Avisos.botonVer]);
          expect(textos(), [Tx.modoEficiencia, Tx.verDetalles]);
          expect(ventana.notificados.single['cuerpo'], '95 % sostenido · HandBrake usa el 78 % de la CPU');
        });
      }

      test('en los argumentos no van ni la clave ni el nombre del programa', () async {
        await recibir([_con(_a)]);
        expect(botones().join(), isNot(contains('a1b2c3d4')));
        expect(botones().join().toLowerCase(), isNot(contains('handbrake')));
      });

      for (final (que, i, t) in [
        ('sin objetivo', _con(null), Tocable.si),
        ('objetivo que no va en el aviso', _con(const Objetivo('handbrake|1', 'HandBrake')), Tocable.si),
        ('memoria', _con(_a, tipo: TipoIncidente.memoria), Tocable.si),
        ('fuga', _con(_a, tipo: TipoIncidente.fuga), Tocable.si),
        ('programa que no se toca', _con(_a), Tocable.nunca),
        ('requiere administrador', _con(_a), Tocable.requiereAdmin),
        ('todavía no se sabe', _con(_a), null),
      ]) {
        test('$que: sólo «Ver detalles»', () async {
          canal.tocable = t;
          await recibir([i]);
          await Future<void>.delayed(const Duration(milliseconds: 40));
          expect(botones(), [Avisos.botonVer]);
          expect(ventana.notificados.single['cuerpo'], '95 % sostenido');
        });
      }

      test('con una acción ya puesta en ese programa no se ofrece otra', () async {
        await control.elegir(_a, TipoAccion.eficiencia);
        await recibir([_con(_a)]);
        expect(botones(), [Avisos.botonVer]);
      });

      test('si mientras se averigua lo ignoran, no avisa', () async {
        canal.tocable = null;
        await recibir([_con(_a)]);
        pedidos.ignorar(_con(_a));
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(ventana.notificados, isEmpty);
      });

      test('el globo no tiene botones: sigue igual', () async {
        ventana.toastDisponible = false;
        await recibir([_con(_a)]);
        expect(ventana.globos.single, {'id': 'cpu:', 'titulo': 'Uso de CPU alto', 'cuerpo': '95 % sostenido'});
      });
    });

    group('clic en «Modo eficiencia»', () {
      test('lo pone sin abrir la ventana, y queda como elegida', () async {
        await recibir([_con(_a)]);
        await clic(botones().first);
        expect(canal.pedidos, ['aplicar ${_a.clave} eficiencia']);
        expect(control.enCurso.single.origen, Origen.elegida);
        expect(ventana.mostradas, 0);
        expect(ventana.notificados, hasLength(1));
      });

      test('vale aunque el incidente haya escalado o la vista esté en pausa', () async {
        await recibir([_con(_a, nivel: Nivel.advertencia)]);
        final boton = botones().first;
        estado.alternarPausa();
        await recibir([_con(_a, dato: '99 %')]);
        await clic(boton);
        expect(canal.pedidos, hasLength(1));
      });

      for (final (que, despues, t) in [
        ('el incidente terminó', <Incidente>[], Tocable.si),
        ('es otro incidente del mismo tipo', [_con(_a, desde: DateTime(2026, 12, 8, 9))], Tocable.si),
        ('la causa es otro programa', [_con(_b)], Tocable.si),
        ('ya no tiene un programa', [_con(null)], Tocable.si),
        ('ya no se lo puede tocar', [_con(_a)], Tocable.requiereAdmin),
      ]) {
        test('$que: no toca nada, abre la ventana y lo dice', () async {
          await recibir([_con(_a)]);
          final boton = botones().first;
          canal.tocable = t;
          ahora = ahora.add(const Duration(minutes: 1));
          await recibir(despues);
          await clic(boton);
          expect(canal.pedidos, isEmpty);
          noCorresponde(Tx.avisoVencido);
        });
      }

      for (final (que, tipo) in [('la pausa', TipoAccion.pausa), ('el modo eficiencia', TipoAccion.eficiencia)]) {
        test('si mientras tanto se puso $que en ese programa, no cambia nada y abre el incidente', () async {
          await recibir([_con(_a)]);
          final boton = botones().first;
          await control.elegir(_a, tipo);
          final curso = control.enCurso.single;
          canal.pedidos.clear();
          await clic(boton);
          expect(canal.pedidos, isEmpty);
          expect(control.enCurso.single, same(curso));
          expect(ventana.mostradas, 1);
          expect(estado.incidenteSeleccionado, 'cpu:');
          expect(pedidos.avisoFuera(null), isNull);
        });
      }

      test('también si se puso mientras se averiguaba si se lo puede tocar', () async {
        await recibir([_con(_a)]);
        final boton = botones().first;
        await recibir([]); // se olvida lo averiguado
        final respuesta = canal.respuesta = Completer<Tocable>();
        ahora = ahora.add(const Duration(minutes: 1));
        await recibir([_con(_a)]);
        await clic(boton);
        await control.elegir(_a, TipoAccion.pausa);
        canal.pedidos.clear();
        respuesta.complete(Tocable.si);
        await _vaciar();
        expect(canal.pedidos, isEmpty);
        expect(control.enCurso.single.tipo, TipoAccion.pausa);
        expect(estado.incidenteSeleccionado, 'cpu:');
      });

      test('si no se llega a saber si se lo puede tocar, no dice que venció: abre el incidente y lo explica', () async {
        await recibir([_con(_a)]);
        final boton = botones().first;
        await recibir([]);
        canal.tocable = null;
        ahora = ahora.add(const Duration(minutes: 1));
        await recibir([_con(_a)]);
        await clic(boton);
        await hasta(() => ventana.mostradas > 0);
        expect(canal.pedidos, isEmpty);
        noCorresponde(Tx.sinComprobar('HandBrake'));
        expect(estado.incidenteSeleccionado, 'cpu:');
      });

      test('si en esa espera el incidente termina, sí venció', () async {
        await recibir([_con(_a)]);
        final boton = botones().first;
        await recibir([]);
        canal.tocable = null;
        ahora = ahora.add(const Duration(minutes: 1));
        await recibir([_con(_a)]);
        ventana.emitir(ClicNotificacion('cpu:', boton));
        // Sólo microtareas: el clic llega a esperar, y el plazo no puede vencer antes de que termine el incidente.
        for (var i = 0; i < 20; i++) {
          await Future<void>.value();
        }
        expect(ventana.mostradas, 0);
        proveedor.lista = [];
        estado.recibir(muestra());
        await hasta(() => ventana.mostradas > 0);
        expect(canal.pedidos, isEmpty);
        noCorresponde(Tx.avisoVencido);
      });

      for (final b in ['eficiencia@', 'eficiencia@x', 'eficiencia@1@2@3', 'eficiencia@@']) {
        test('argumentos raros ($b): no toca nada', () async {
          await recibir([_con(_a)]);
          await clic(b);
          expect(canal.pedidos, isEmpty);
          expect(ventana.mostradas, 1);
        });
      }

      test('con otro pedido en vuelo sobre ese programa no repite: abre la ventana', () async {
        await recibir([_con(_a)]);
        final d = canal.demora = Completer<void>();
        final boton = botones().first;
        await clic(boton);
        await clic(boton);
        expect(canal.pedidos, hasLength(1));
        expect(ventana.mostradas, 1);
        d.complete();
        await _vaciar();
      });

      for (final (r, texto) in [
        (Resultado.parcial, Tx.accionParcial('HandBrake')),
        (Resultado.requiereAdmin, Tx.accionAdmin('HandBrake')),
        (Resultado.nunca, Tx.accionNunca('HandBrake')),
        (Resultado.terminado, Tx.yaNoAbierto('HandBrake')),
        (Resultado.noSePudoAnotar, Tx.accionSinAnotar('HandBrake')),
        (Resultado.fallo, Tx.accionFallo('HandBrake')),
      ]) {
        test('${r.name}: otro aviso, en el lugar del primero, dice qué pasó', () async {
          await recibir([_con(_a)]);
          canal.alAplicar = r;
          await clic(botones().first);
          expect(ventana.notificados, hasLength(2)); // aunque no pasaron 5 min
          expect(ventana.notificados.last['id'], 'cpu:');
          expect(ventana.notificados.last['titulo'], Tx.modoEficiencia);
          expect(ventana.notificados.last['cuerpo'], texto);
          expect(botones(), [if (r == Resultado.parcial) 'deshacer@${control.enCurso.single.id}', Avisos.botonVer]);
          expect(ventana.mostradas, 0);
        });
      }

      for (final (que, cambiar) in <(String, void Function())>[
        ('avisos apagados', () => prefs = const PrefAvisos(activos: false)),
        ('pausa', () => avisos.pausar(const Duration(hours: 1))),
        ('pantalla completa', () => pantallaCompleta = true),
      ]) {
        test('con $que no hay segundo aviso, pero queda dicho en la ventana', () async {
          await recibir([_con(_a)]);
          canal.alAplicar = Resultado.fallo;
          cambiar();
          await clic(botones().first);
          expect(ventana.notificados, hasLength(1));
          expect(pedidos.avisoDe(_a.clave)?.texto, Tx.accionFallo('HandBrake'));
        });
      }

      test('con la ventana en uso, en lugar del segundo aviso lo muestra ahí', () async {
        await recibir([_con(_a)]);
        canal.alAplicar = Resultado.fallo;
        estado
          ..oculto = false
          ..enfocada = true;
        await clic(botones().first);
        expect(ventana.notificados, hasLength(1));
        expect(estado.seccion, Seccion.rendimiento);
        expect(estado.incidenteSeleccionado, 'cpu:');
      });

      test('«Ver detalles» de un resultado, con el incidente ya cerrado, lleva a donde se lee', () async {
        await recibir([_con(_a)]);
        canal.alAplicar = Resultado.fallo;
        await clic(botones().first);
        await recibir([]);
        await clic(Avisos.botonVer);
        expect(estado.seccion, Seccion.rendimiento);
      });
    });

    group('clic en «Deshacer»', () {
      test('deshace ésa, sin abrir la ventana', () async {
        await control.actuar(_a, TipoAccion.eficiencia, Origen.automatica);
        await clic('deshacer@${control.enCurso.single.id}');
        expect(control.enCurso, isEmpty);
        expect(ventana.mostradas, 0);
        expect(ventana.notificados, isEmpty);
      });

      test('si ya se deshizo, o la reemplazó otra, no toca nada y lo dice', () async {
        await control.elegir(_a, TipoAccion.eficiencia);
        final vieja = control.enCurso.single.id;
        await control.deshacer(vieja);
        await control.elegir(_a, TipoAccion.eficiencia);
        canal.pedidos.clear();
        await clic('deshacer@$vieja');
        expect(canal.pedidos, isEmpty);
        expect(control.enCurso, hasLength(1));
        noCorresponde(Tx.deshacerVencido);
      });

      test('si no sale, otro aviso lo dice y deja volver a intentar', () async {
        await control.elegir(_a, TipoAccion.eficiencia);
        final id = control.enCurso.single.id;
        canal.alRevertir = Resultado.fallo;
        await clic('deshacer@$id');
        expect(ventana.notificados.single['titulo'], Tx.deshacer);
        expect(ventana.notificados.single['cuerpo'], Tx.siguePuesto('HandBrake'));
        expect(botones(), ['deshacer@$id', Avisos.botonVer]);
      });
    });

    group('ignorado', () {
      Future<void> minutos(int n, List<Incidente> lista) async {
        ahora = ahora.add(Duration(minutes: n));
        await recibir(lista);
      }

      test('no avisa, ni al reabrir ni al pasar a crítico', () async {
        control.ignorar(_con(_a));
        await recibir([_con(_a, nivel: Nivel.advertencia)]);
        await minutos(6, [_con(_a)]);
        expect(ventana.notificados, isEmpty);
        await minutos(1, []);
        await minutos(1, [_con(_a)]);
        expect(ventana.notificados, isEmpty);
      });

      test('si la causa pasa a ser otro programa, avisa una vez', () async {
        await recibir([_con(_a)]);
        control.ignorar(_con(_a));
        await minutos(6, [_con(_a)]);
        await minutos(0, [_con(null)]); // un rato sin causa clara no es otra causa
        expect(ventana.notificados, hasLength(1));
        await minutos(0, [_con(_b)]);
        await minutos(6, [_con(_b)]);
        expect(ventana.notificados, hasLength(2));
        expect(botones(), [deEficiencia(_b), Avisos.botonVer]);
      });

      test('dentro de los 5 minutos espera, y avisa después si sigue siendo el otro', () async {
        await recibir([_con(_a)]);
        control.ignorar(_con(_a));
        await minutos(1, [_con(_b)]);
        await minutos(1, [_con(_b)]);
        expect(ventana.notificados, hasLength(1));
        await minutos(4, [_con(_b)]);
        expect(ventana.notificados, hasLength(2));
      });

      test('si va y viene entre los dos no insiste', () async {
        control.ignorar(_con(_a));
        await recibir([_con(_a)]);
        for (var i = 0; i < 3; i++) {
          await minutos(6, [_con(_b)]);
          await minutos(6, [_con(_a)]);
        }
        expect(ventana.notificados, hasLength(1));
      });

      test('si cambia de programa y escala en la misma muestra, un solo aviso', () async {
        control.ignorar(_con(_a));
        await recibir([_con(_a, nivel: Nivel.advertencia)]);
        await minutos(6, [_con(_b)]);
        await minutos(6, [_con(_b)]);
        expect(ventana.notificados, hasLength(1));
      });

      test('cuando vence no avisa por lo que ya estaba', () async {
        control.ignorar(_con(_a));
        await recibir([_con(_a)]);
        await minutos(61, [_con(_a)]);
        await minutos(6, [_con(_b)]);
        expect(ventana.notificados, isEmpty);
      });

      test('sin ignorar, un cambio de programa no avisa', () async {
        await recibir([_con(_a)]);
        await minutos(6, [_con(_b)]);
        expect(ventana.notificados, hasLength(1));
      });
    });

    group('aviso de una acción automática', () {
      Future<EnCurso> actuar() async {
        await control.actuar(_a, TipoAccion.eficiencia, Origen.automatica);
        return control.enCurso.single;
      }

      test('sale al minuto del anterior, en su lugar, con «Deshacer»', () async {
        await recibir([_con(_a)]);
        ahora = ahora.add(const Duration(minutes: 1));
        final e = await actuar();
        await avisos.avisarAutomatica(_con(_a), e);
        expect(ventana.notificados, hasLength(2));
        expect(ventana.notificados.last, {
          'id': 'cpu:',
          'titulo': 'Uso de CPU alto',
          'cuerpo': 'Se puso HandBrake en modo eficiencia.',
          'botones': [
            {'id': 'deshacer@${e.id}', 'texto': Tx.deshacer},
            {'id': Avisos.botonVer, 'texto': Tx.verDetalles},
          ],
        });
      });

      test('no cuenta para los 5 minutos de otro incidente', () async {
        await avisos.avisarAutomatica(_con(_a), await actuar());
        await recibir([_con(null, nivel: Nivel.advertencia, id: 'potencia:')]);
        expect(ventana.notificados, hasLength(2));
      });

      test('si el del incidente estaba por salir, no lo tapa', () async {
        canal.tocable = null;
        await recibir([_con(_a)]);
        await avisos.avisarAutomatica(_con(_a), await actuar());
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(ventana.notificados.single['cuerpo'], Tx.sePusoEnEficiencia('HandBrake'));
      });

      for (final (que, cambiar) in <(String, void Function())>[
        ('avisos apagados', () => prefs = const PrefAvisos(activos: false)),
        ('nivel insuficiente', () => prefs = const PrefAvisos(minimo: Nivel.critico)),
        ('pausa', () => avisos.pausar(const Duration(hours: 1))),
        ('pantalla completa', () => pantallaCompleta = true),
        ('la ventana con foco', () => estado
          ..oculto = false
          ..enfocada = true),
      ]) {
        test('con $que no sale', () async {
          final e = await actuar();
          cambiar();
          await avisos.avisarAutomatica(_con(_a, nivel: Nivel.advertencia), e);
          expect(ventana.notificados, isEmpty);
          expect(ventana.globos, isEmpty);
        });
      }
    });

    group('«Deshacer todo» del ícono', () {
      test('deshace todo sin abrir la ventana', () async {
        await control.elegir(_a, TipoAccion.eficiencia);
        await control.elegir(_b, TipoAccion.pausa);
        ventana.emitir(const DeshacerTodo());
        await _vaciar();
        expect(control.enCurso, isEmpty);
        expect(ventana.mostradas, 0);
      });

      test('si alguno no se pudo, abre la ventana donde dice cuál', () async {
        await control.elegir(_a, TipoAccion.eficiencia);
        canal.trabados = {_a.clave};
        ventana.emitir(const DeshacerTodo());
        await _vaciar();
        noCorresponde(Tx.deshacerFallo('HandBrake'));
      });
    });
  });
}
