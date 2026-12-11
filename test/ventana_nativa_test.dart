import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ventana_nativa.dart';

import 'ayudas.dart';

const _canal = MethodChannel('monitor/ventana');

/// Simula una llamada de C++ a Dart por el canal.
Future<void> _desdeNativo(String metodo, [Object? argumentos]) async {
  final mensaje = const StandardMethodCodec().encodeMethodCall(MethodCall(metodo, argumentos));
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(_canal.name, mensaje, (_) {});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final llamadas = <MethodCall>[];
  Object? Function(MethodCall c)? respuesta;

  setUp(() {
    llamadas.clear();
    respuesta = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_canal, (c) async {
      llamadas.add(c);
      return respuesta?.call(c);
    });
  });
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_canal, null));

  test('traduce las llamadas de C++ a eventos', () async {
    final v = VentanaNativa();
    final eventos = <EventoVentana>[];
    final sub = v.eventos.listen(eventos.add);
    await _desdeNativo('cerrada');
    await _desdeNativo('pausarAvisos');
    await _desdeNativo('notificacion', {'id': 'mem-1', 'boton': 'ignorar'});
    await _desdeNativo('notificacion', {'id': 'mem-2', 'boton': ''});
    await _desdeNativo('mostrada');
    await _desdeNativo('deshacerTodo');
    await _desdeNativo('desconocido');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();
    expect(eventos, hasLength(6));
    expect(eventos[0], isA<Cerrada>());
    expect(eventos[1], isA<PausarAvisos>());
    expect(eventos[2], isA<ClicNotificacion>().having((e) => e.id, 'id', 'mem-1').having((e) => e.boton, 'boton', 'ignorar'));
    expect(eventos[3], isA<ClicNotificacion>().having((e) => e.id, 'id', 'mem-2').having((e) => e.boton, 'boton', ''));
    expect(eventos[4], isA<Mostrada>());
    expect(eventos[5], isA<DeshacerTodo>());
  });

  test('envía notificar con el mapa exacto', () async {
    final v = VentanaNativa();
    await v.notificar(id: 'mem-1', titulo: 'Memoria alta', cuerpo: 'chrome.exe · 6,2 GB', botones: const [
      {'id': 'ver', 'texto': 'Ver'},
      {'id': 'ignorar', 'texto': 'Ignorar'},
    ]);
    expect(llamadas.single.method, 'notificar');
    expect(llamadas.single.arguments, {
      'id': 'mem-1',
      'titulo': 'Memoria alta',
      'cuerpo': 'chrome.exe · 6,2 GB',
      'botones': [
        {'id': 'ver', 'texto': 'Ver'},
        {'id': 'ignorar', 'texto': 'Ignorar'},
      ],
    });
  });

  test('«saliendo» llega como evento con la espera, y listoParaSalir contesta', () async {
    final v = VentanaNativa();
    final eventos = <EventoVentana>[];
    final sub = v.eventos.listen(eventos.add);
    await _desdeNativo('saliendo', {'espera': 3000});
    await Future<void>.delayed(Duration.zero);
    expect((eventos.single as Saliendo).espera, const Duration(seconds: 3));
    await v.listoParaSalir();
    expect(llamadas.single.method, 'listoParaSalir');
    await sub.cancel();
  });

  test('envía el resto de los métodos con sus argumentos', () async {
    final v = VentanaNativa();
    await v.mostrar();
    await v.salir();
    await v.bandeja(tooltip: 'Monitor', nivel: 'critico', deshacer: true);
    await v.textosBandeja(abrir: 'Abrir', deshacer: 'Deshacer', pausar: 'Pausar', salir: 'Salir');
    await v.globo(titulo: 'Hola', cuerpo: 'Chau');
    expect(llamadas.map((c) => c.method), ['mostrar', 'salir', 'bandeja', 'textosBandeja', 'globo']);
    expect(llamadas[2].arguments, {'tooltip': 'Monitor', 'nivel': 'critico', 'deshacer': true});
    expect(llamadas[3].arguments, {'abrir': 'Abrir', 'deshacer': 'Deshacer', 'pausar': 'Pausar', 'salir': 'Salir'});
    expect(llamadas[4].arguments, {'titulo': 'Hola', 'cuerpo': 'Chau'});
  });

  test('notificar: mostrado sólo si C++ mostró el toast; deshabilitado si el usuario apagó los avisos', () async {
    final v = VentanaNativa();
    respuesta = (_) => true;
    expect(await v.notificar(id: 'a', titulo: 't', cuerpo: 'c'), ResultadoToast.mostrado);
    respuesta = (_) => false;
    expect(await v.notificar(id: 'a', titulo: 't', cuerpo: 'c'), ResultadoToast.noDisponible);
    respuesta = (_) => 'deshabilitado';
    expect(await v.notificar(id: 'a', titulo: 't', cuerpo: 'c'), ResultadoToast.deshabilitado);
    respuesta = (_) => throw PlatformException(code: 'error');
    expect(await v.notificar(id: 'a', titulo: 't', cuerpo: 'c'), ResultadoToast.noDisponible);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_canal, null);
    expect(await v.notificar(id: 'a', titulo: 't', cuerpo: 'c'), ResultadoToast.noDisponible);
  });

  test('globo de un incidente manda el id', () async {
    await VentanaNativa().globo(titulo: 'Uso de memoria alto', cuerpo: 'dato', id: 'memoria:');
    expect(llamadas.single.arguments, {'titulo': 'Uso de memoria alto', 'cuerpo': 'dato', 'id': 'memoria:'});
  });

  test('pantallaCompleta devuelve lo que contesta C++', () async {
    respuesta = (_) => true;
    expect(await VentanaNativa().pantallaCompleta(), isTrue);
    respuesta = (_) => false;
    expect(await VentanaNativa().pantallaCompleta(), isFalse);
  });

  test('un método sin implementar en C++ no falla', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_canal, null);
    final v = VentanaNativa();
    await v.bandeja(tooltip: 'x');
    await v.globo(titulo: 'x', cuerpo: '');
    expect(await v.pantallaCompleta(), isFalse);
  });

  test('un error de C++ no falla', () async {
    respuesta = (_) => throw PlatformException(code: 'error');
    final v = VentanaNativa();
    await v.mostrar();
    expect(await v.pantallaCompleta(), isFalse);
  });

  test('globo devuelve true sólo si C++ lo mostró', () async {
    final v = VentanaNativa();
    expect(await v.globo(titulo: 'x', cuerpo: ''), isTrue);
    respuesta = (_) => throw PlatformException(code: 'error');
    expect(await v.globo(titulo: 'x', cuerpo: ''), isFalse);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_canal, null);
    expect(await v.globo(titulo: 'x', cuerpo: ''), isFalse);
  });

  test('si el globo no se pudo mostrar no se recuerda el aviso', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_canal, null);
    final almacen = AlmacenMemoria();
    await avisarPrimerCierre(VentanaNativa(), almacen);
    expect(leerAvisoCerrar(almacen), isFalse);
    expect(almacen.leer('AvisoCerrar'), isNull);
  });

  test('el globo de «sigue funcionando» sale una sola vez por instalación', () async {
    final v = VentanaNativa();
    final almacen = AlmacenMemoria();
    expect(leerAvisoCerrar(almacen), isFalse);
    await avisarPrimerCierre(v, almacen);
    await avisarPrimerCierre(v, almacen);
    expect(llamadas.where((c) => c.method == 'globo'), hasLength(1));
    expect(llamadas.single.arguments, {'titulo': Tx.sigueFuncionando, 'cuerpo': ''});
    expect(leerAvisoCerrar(almacen), isTrue);
  });
  test('tooltip del ícono: CPU, RAM y temperatura; sin temperatura si no hay', () {
    expect(tooltipBandeja(muestra(cpu: 18.4, ramPct: 86, temp: 61.2)), 'CPU 18 % · RAM 86 % · 61 °C');
    expect(tooltipBandeja(muestra(cpu: 5, ramPct: 40, temp: null)), 'CPU 5 % · RAM 40 %');
    expect(tooltipBandeja(muestra()).length, lessThanOrEqualTo(127));
  });

  test('nivel del ícono: info y sin incidentes no llevan punto', () {
    expect(nivelBandeja(null), '');
    expect(nivelBandeja(Nivel.info), '');
    expect(nivelBandeja(Nivel.advertencia), 'advertencia');
    expect(nivelBandeja(Nivel.critico), 'critico');
  });

  test('la bandeja sólo se actualiza si cambió el texto o el nivel', () async {
    final s = SincroBandeja(VentanaNativa());
    await s.actualizar(muestra(cpu: 18, ramPct: 86, temp: 61), null);
    await s.actualizar(muestra(cpu: 18.2, ramPct: 86, temp: 61), null); // mismo texto
    await s.actualizar(muestra(cpu: 18, ramPct: 86, temp: 61), Nivel.info); // info = sin punto
    await s.actualizar(muestra(cpu: 18, ramPct: 86, temp: 61), Nivel.advertencia);
    await s.actualizar(muestra(cpu: 19, ramPct: 86, temp: 61), Nivel.advertencia);
    expect(llamadas.map((c) => c.arguments), [
      {'tooltip': 'CPU 18 % · RAM 86 % · 61 °C', 'nivel': '', 'deshacer': false},
      {'tooltip': 'CPU 18 % · RAM 86 % · 61 °C', 'nivel': 'advertencia', 'deshacer': false},
      {'tooltip': 'CPU 19 % · RAM 86 % · 61 °C', 'nivel': 'advertencia', 'deshacer': false},
    ]);
  });

  test('«Deshacer todo» del menú aparece y se va enseguida, sin esperar la próxima muestra', () async {
    final s = SincroBandeja(VentanaNativa());
    await s.deshacer(true); // antes de la primera muestra no hay qué mandar
    expect(llamadas, isEmpty);
    await s.actualizar(muestra(cpu: 18, ramPct: 86, temp: 61), null);
    await s.deshacer(true);
    await s.deshacer(false);
    expect(llamadas.map((c) => (c.arguments as Map)['deshacer']), [true, false]);
    expect((llamadas.last.arguments as Map)['tooltip'], 'CPU 18 % · RAM 86 % · 61 °C');
  });
}
