import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/registro_local.dart';

const _env = {'USERNAME': 'ana.perez', 'COMPUTERNAME': 'EQUIPO-77', 'USERDOMAIN': 'EMPRESA'};

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('registro'));
  tearDown(() {
    cerrarRegistro();
    dir.deleteSync(recursive: true);
  });

  group('taparPrivado', () {
    for (final (nombre, entra, sale) in [
      ('carpeta de usuario', r"no abre 'C:\Users\Ana Pérez\Clientes\x.log'", r"no abre '<ruta>\x.log'"),
      ('la carpeta de la app', r"C:\Users\ana\AppData\Local\MonitorDelSistema\historial\crudo\a.seg", r'<ruta>\MonitorDelSistema\historial\crudo\a.seg'),
      ('con barras dobles', r'C:\\Users\\ana\\x', r'<ruta>\x'),
      ('URI', 'file:///C:/Users/ana/x.dart', 'file:///<ruta>/x.dart'),
      ('otra unidad', r"path = 'E:\Cliente Secreto\Descargas\a.zip' (OS Error: x)", r"path = '<ruta>\a.zip' (OS Error: x)"),
      ('recurso de red con espacios', r'falló \\srv01\Recursos compartidos\Legajos\x.csv', r'falló <ruta>\x.csv'),
      ('red con prefijo largo', r'\\?\UNC\srv01\datos\a.txt y \\?\D:\privado\b.txt', r'<ruta>\a.txt y <ruta>\b.txt'),
      ('dos rutas', r'de D:\uno\a.txt a E:\dos\b.txt', r'de <ruta>\a.txt a <ruta>\b.txt'),
      ('Windows y programas quedan', r'C:\Windows\System32\a.dll', r'C:\Windows\System32\a.dll'),
      ('una dirección web queda', 'https://github.com/a/b', 'https://github.com/a/b'),
      ('dispositivo: se deja', r'\\.\PhysicalDrive0', r'\\.\PhysicalDrive0'),
      ('nombres sueltos', r'EMPRESA\Ana.Perez en equipo-77', r'<dominio>\<usuario> en <equipo>'),
      ('parte de otra palabra: se deja', 'EMPRESARIAL', 'EMPRESARIAL'),
    ]) {
      test(nombre, () => expect(taparPrivado(entra, _env), sale));
    }
    test('un usuario de dos letras no tapa palabras', () => expect(taparPrivado('la app', {'USERNAME': 'la'}), 'la app'));
  });

  test('nombreWindows: desde la compilación 22000 es Windows 11', () {
    expect(nombreWindows('"Windows 10 Pro" 10.0 (Build 26200)'), 'Windows 11 Pro 10.0 (Build 26200)');
    expect(nombreWindows('"Windows 10 Pro" 10.0 (Build 19045)'), 'Windows 10 Pro 10.0 (Build 19045)');
  });

  group('RegistroLocal', () {
    late DateTime ahora;
    late RegistroLocal r;
    String leer() => r.archivo.readAsStringSync();
    setUp(() {
      ahora = DateTime(2026, 12, 10, 9);
      r = RegistroLocal(File('${dir.path}/$archivoRegistroApp'), reloj: () => ahora, entorno: _env, tope: 2000);
    });

    test('una línea con fecha, origen y texto, sin saltos ni datos personales; la pila debajo', () {
      r.escribir('motor', 'falló\nC:\\Users\\ana\\x', pila: StackTrace.fromString('#0 a\n#1 b'));
      expect(leer(), '2026-12-10T09:00:00.000 [motor] falló | <ruta>\\x\r\n    #0 a\r\n    #1 b\r\n');
    });

    test('lo repetido se calla 10 minutos y después dice cuántas veces fue', () {
      for (var i = 0; i < 5; i++) {
        r.escribir('lector', 'igual');
      }
      expect('\n'.allMatches(leer()), hasLength(1));
      ahora = ahora.add(const Duration(minutes: 11));
      r.escribir('lector', 'igual');
      expect(leer(), contains('igual (se repitió 4 veces desde la anterior)'));
    });

    test('el mismo texto con otra pila es otra falla', () {
      r.escribir('x', 'Null', pila: StackTrace.fromString('#0 a'));
      r.escribir('x', 'Null', pila: StackTrace.fromString('#0 b'));
      r.escribir('x', 'Null', pila: StackTrace.fromString('#0 b'));
      expect('[x]'.allMatches(leer()), hasLength(2));
    });

    test('con cadaVez se escribe siempre, aunque sea igual, pero el tope por minuto vale', () {
      r.escribir('acciones', 'eficiencia (elegida): bien', cadaVez: true);
      r.escribir('acciones', 'eficiencia (elegida): bien', cadaVez: true);
      expect('\n'.allMatches(leer()), hasLength(2));
      expect(leer(), isNot(contains('se repitió')));
      for (var i = 0; i < 100; i++) {
        r.escribir('acciones', 'eficiencia (elegida): bien', cadaVez: true);
      }
      expect('\n'.allMatches(leer()).length, lessThanOrEqualTo(RegistroLocal.maxPorMinuto));
    });

    test('si el reloj va para atrás, no queda callado', () {
      r.escribir('x', 'igual');
      ahora = ahora.subtract(const Duration(days: 1));
      r.escribir('x', 'igual');
      expect('\n'.allMatches(leer()), hasLength(2));
    });

    test('tope por minuto y tamaño acotado con una sola copia anterior', () {
      for (var i = 0; i < 500; i++) {
        r.escribir('x', 'mensaje $i');
      }
      final lineas = [for (final f in dir.listSync().whereType<File>()) ...f.readAsLinesSync()];
      expect(lineas.length, lessThanOrEqualTo(RegistroLocal.maxPorMinuto));
      for (var m = 0; m < 10; m++) {
        ahora = ahora.add(const Duration(minutes: 1));
        for (var i = 0; i < 60; i++) {
          r.escribir('x', 'otro $m $i');
        }
      }
      final archivos = dir.listSync().whereType<File>().toList();
      expect({for (final f in archivos) f.uri.pathSegments.last}, {archivoRegistroApp, 'registro-app.1.log'});
      for (final f in archivos) {
        expect(f.lengthSync(), lessThanOrEqualTo(2000));
      }
    });

    test('si no se puede escribir, no lanza', () {
      final ocupado = File('${dir.path}/archivo')..writeAsStringSync('');
      RegistroLocal(File('${ocupado.path}/adentro/x.log')).escribir('x', 'y');
    });
  });

  test('anotar sin iniciar no escribe; iniciado, sí', () {
    anotar('antes', name: 'x');
    expect(dir.listSync(), isEmpty);
    iniciarRegistro(dir, archivoRegistroLector);
    anotar('después', name: 'x');
    expect(File('${dir.path}/$archivoRegistroLector').readAsStringSync(), contains('[x] después'));
  });

  group('sesión', () {
    test('primera vez: nada; cerrada bien: nada; sin cerrar: avisa; otra versión: avisa', () {
      expect(abrirSesion(dir, '2.0.1'), isEmpty);
      cerrarSesion(dir, '2.0.1');
      expect(abrirSesion(dir, '2.0.1'), isEmpty);
      expect(abrirSesion(dir, '2.0.1').single, contains('no cerró bien'));
      cerrarSesion(dir, '2.0.1');
      expect(abrirSesion(dir, '2.0.2').single, 'La versión cambió de 2.0.1 a 2.0.2.');
    });
    test('archivo ilegible: no lanza y se rehace', () {
      File('${dir.path}/$archivoSesion').writeAsStringSync('{');
      expect(abrirSesion(dir, '2.0.1'), isEmpty);
      expect(abrirSesion(dir, '2.0.1'), hasLength(1));
    });
  });

  test('todo lo que la app anota pasa por el registro: nadie llama a dev.log por su cuenta', () {
    final sueltos = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && !f.path.endsWith('registro_local.dart') && f.readAsStringSync().contains('dev.log')) f.path
    ];
    expect(sueltos, isEmpty);
  });
}
