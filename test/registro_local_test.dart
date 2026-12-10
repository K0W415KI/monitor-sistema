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
      ('carpeta de usuario', r"no abre 'C:\Users\Ana Pérez\AppData\Local\x.log'", r"no abre 'C:\Users\<usuario>\AppData\Local\x.log'"),
      ('con barras dobles', r'C:\\Users\\ana\\x', r'C:\\Users\\<usuario>\\x'),
      ('URI', 'file:///C:/Users/ana/x.dart', 'file:///C:/Users/<usuario>/x.dart'),
      ('OneDrive de una organización', r'D:\OneDrive - Empresa SA\Descargas\a.zip', r'D:\OneDrive\Descargas\a.zip'),
      ('recurso de red', r'falló \\servidor\datos\a.txt', r'falló <red>\a.txt'),
      ('dispositivo: se deja', r'\\.\PhysicalDrive0 y \\?\C:\x', r'\\.\PhysicalDrive0 y \\?\C:\x'),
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
      expect(leer(), '2026-12-10T09:00:00.000 [motor] falló | C:\\Users\\<usuario>\\x\r\n    #0 a\r\n    #1 b\r\n');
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
