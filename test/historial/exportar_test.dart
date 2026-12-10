import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/historial/exportar.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/inteligencia/lineas_base.dart';
import 'package:monitor_sistema/inteligencia/motor.dart';
import 'package:monitor_sistema/inteligencia/senales.dart';
import 'package:monitor_sistema/lector.dart' show Guardador;
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/nativo.dart' show carpetaDescargas;
import 'package:monitor_sistema/textos.dart';

import '../ayudas.dart';

List<Object?> _app(String clave, String nombre, double cpu) =>
    [clave, nombre, null, 1, 200 << 20, 100 << 20, cpu, 0.5, 4.0, 2048.0, 1.0, false];

/// Graba [horas] h de muestras cada 2 s con dos apps y cierra.
void _grabar(Directory dir, {int horas = 2}) {
  final a = Almacen(dir);
  final t0 = DateTime(2026, 12, 10, 8);
  for (var i = 0; i < horas * 1800; i++) {
    final t = t0.add(Duration(seconds: 2 * i));
    a.agregar({
      ...mapaMuestra(hora: t, cpu: 10 + (i % 50).toDouble()),
      'apps': [_app('chrome.exe|0a0b0c0d', 'chrome.exe', 12.5), _app('code.exe|01020304', 'code.exe', 3)],
    });
    if ((i + 1) % 30 == 0) a.volcar();
  }
  a.cerrar();
}

/// Borra la carpeta de datos al ir a leer el primer segmento (ya listado): desaparece de verdad en medio de la lectura.
void _borraDatosAlLeer(String segmento) {
  final datos = File(segmento).parent.parent;
  if (datos.existsSync()) datos.deleteSync(recursive: true);
}

/// Leer un segmento falla por permisos (no es «no existe»).
void _sinPermiso(String segmento) =>
    throw FileSystemException('Acceso denegado', segmento, const OSError('Acceso denegado.', 5));

void _fallaEnMedio(String _) => throw StateError('falla simulada');

void main() {
  late Directory dir, destino;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('exportar_test');
    destino = Directory.systemTemp.createTempSync('exportar_destino');
  });
  tearDown(() {
    dir.deleteSync(recursive: true);
    destino.deleteSync(recursive: true);
  });

  test('exportarCsv: encabezado exacto, nombre con la hora, ≥ 120 filas de 1 min y las apps por nombre', () async {
    _grabar(dir);
    final f = await exportarCsv(dir, destino, ahora: DateTime(2026, 12, 10, 14, 5));
    expect(f.uri.pathSegments.last, 'monitor-historial-20261210-1405.csv');
    final lineas = f.readAsLinesSync();
    expect(lineas.first, 'nivel;inicio;columna;n;media;min;max;ultimo');
    expect(lineas.where((l) => l.startsWith('1min;') && l.contains(';cpu;')).length, greaterThanOrEqualTo(120 - 1));
    expect(lineas.where((l) => l.startsWith('1min;')).length, greaterThanOrEqualTo(120));
    expect(lineas.where((l) => l.startsWith('1h;')), isNotEmpty);
    final apps = lineas.where((l) => l.startsWith('app;')).toList();
    expect(apps.map((l) => l.split(';')[2]), ['chrome.exe', 'code.exe']);
    expect(lineas.skip(1).every((l) => l.split(';').length == 8), isTrue);
    expect(lineas.join('\n').contains('|'), isFalse, reason: 'ni claves ni huellas de ruta');
    expect(File('${f.path}.tmp').existsSync(), isFalse);
  });

  test('exportarCsv: texto que una planilla tomaría por fórmula lleva un apóstrofo; los números no', () async {
    final a = Almacen(dir);
    final t0 = DateTime(2026, 12, 10, 8);
    for (var i = 0; i < 90; i++) {
      a.agregar({
        ...mapaMuestra(hora: t0.add(Duration(seconds: 2 * i)), cpu: -5),
        'apps': [_app('x|1', '=1+1.exe', 4), _app('y|2', '@cmd.exe', 4), _app('z|3', '-2+3.exe', 4), _app('w|4', '+1.exe', 4)],
      });
      if ((i + 1) % 30 == 0) a.volcar();
    }
    a.cerrar();
    final f = await exportarCsv(dir, destino, ahora: DateTime(2026, 12, 10, 9));
    final lineas = f.readAsLinesSync();
    final nombres = [for (final l in lineas) if (l.startsWith('app;')) l.split(';')[2]];
    expect(nombres, unorderedEquals(["'=1+1.exe", "'@cmd.exe", "'-2+3.exe", "'+1.exe"]));
    expect(lineas.any((l) => l.contains(';=') || l.contains(';@') || l.contains(';+')), isFalse);
    expect(lineas.any((l) => l.startsWith('1min;') && l.split(';')[3] != '' && l.split(';')[4].startsWith('-')), isTrue,
        reason: 'los números negativos no se tocan');
  });

  test('exportarCsv: en el mismo minuto no pisa el archivo anterior (-2, -3) y no deja .tmp', () async {
    _grabar(dir, horas: 1);
    final ahora = DateTime(2026, 12, 10, 14, 5);
    final a = await exportarCsv(dir, destino, ahora: ahora);
    final b = await exportarCsv(dir, destino, ahora: ahora);
    final c = await exportarCsv(dir, destino, ahora: ahora);
    expect([a, b, c].map((f) => f.uri.pathSegments.last),
        ['monitor-historial-20261210-1405.csv', 'monitor-historial-20261210-1405-2.csv', 'monitor-historial-20261210-1405-3.csv']);
    expect(destino.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('exportarCsv: ante cualquier fallo con el temporal ya abierto no queda ningún .tmp', () async {
    List<String> tmps() => [for (final e in destino.listSync(recursive: true)) if (e.path.endsWith('.tmp')) e.path];
    // 1) Falla algo que no es un error de archivo, después de abrir el .tmp.
    await expectLater(exportarCsv(dir, destino, ahora: DateTime(2026, 1, 2, 3, 4), alEscribir: _fallaEnMedio), throwsStateError);
    expect(tmps(), isEmpty);
    // 2) Falla el renombrado: una carpeta ocupa el nombre final (File.existsSync no la ve, así que no cambia el nombre).
    Directory('${destino.path}/monitor-historial-20260102-0305.csv').createSync();
    await expectLater(exportarCsv(dir, destino, ahora: DateTime(2026, 1, 2, 3, 5)), throwsA(isA<FileSystemException>()));
    expect(tmps(), isEmpty);
    // 3) El destino no es una carpeta: falla antes de abrir nada.
    final noEsCarpeta = File('${destino.path}/archivo')..writeAsStringSync('x');
    await expectLater(exportarCsv(dir, Directory(noEsCarpeta.path)), throwsA(isA<FileSystemException>()));
    expect(tmps(), isEmpty);
  });

  test('exportarCsv: si la carpeta de datos desaparece tras listar los segmentos y antes de leerlos, exporta lo que pudo', () async {
    _grabar(dir, horas: 1);
    addTearDown(() => dir.createSync()); // el tearDown la borra; se recrea aunque falle un expect
    expect(Directory('${dir.path}/minuto').listSync().where((e) => e.path.endsWith('.seg')), isNotEmpty);
    final f = await exportarCsv(dir, destino, ahora: DateTime(2026, 1, 2, 3, 6), alLeer: _borraDatosAlLeer);
    expect(dir.existsSync(), isFalse);
    expect(f.readAsLinesSync(), [encabezadoCsv]);
    expect(destino.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('exportarCsv: un error de permisos al leer un segmento hace fallar la exportación y no deja .tmp', () async {
    _grabar(dir, horas: 1);
    await expectLater(
      exportarCsv(dir, destino, ahora: DateTime(2026, 1, 2, 3, 7), alLeer: _sinPermiso),
      throwsA(isA<FileSystemException>().having((e) => e, 'no es «no existe»', isNot(isA<PathNotFoundException>()))),
    );
    expect(destino.listSync(), isEmpty, reason: 'ni CSV ni .tmp');
  });

  test('Directory.listSync sobre una carpeta que no existe lanza PathNotFoundException (lo que _segs ignora)', () async {
    final falta = Directory('${dir.path}/no-existe');
    expect(falta.listSync, throwsA(isA<PathNotFoundException>()));
    final f = await exportarCsv(falta, destino, ahora: DateTime(2026, 1, 2, 3, 8));
    expect(f.readAsLinesSync(), [encabezadoCsv]);
  });

  test('exportarCsv sin historial: sólo el encabezado, y crea el destino', () async {
    final nuevo = Directory('${destino.path}/a/b');
    final f = await exportarCsv(dir, nuevo, ahora: DateTime(2026, 1, 2, 3, 4));
    expect(f.readAsLinesSync(), [encabezadoCsv]);
  });

  test('borrarHistorial: un archivo ocupado se reintenta dos veces; si sigue ocupado, falla', () async {
    File('${dir.path}/motor.json').writeAsStringSync('x');
    var intentos = 0;
    Future<void> ocupadoDos(FileSystemEntity e) async {
      if (++intentos <= 2) throw FileSystemException('ocupado', e.path);
      await e.delete(recursive: true);
    }

    await borrarHistorial(dir, borrar: ocupadoDos);
    expect(intentos, 3);
    expect(File('${dir.path}/motor.json').existsSync(), isFalse);
    File('${dir.path}/motor.json').writeAsStringSync('x');
    intentos = 0;
    await expectLater(borrarHistorial(dir, borrar: (e) async => throw FileSystemException('ocupado', e.path)), throwsA(isA<FileSystemException>()));
  });

  test('borrarHistorial: sin .seg ni .bin; deja lo que no es del historial', () async {
    _grabar(dir, horas: 1);
    for (final n in ['lineas-base.bin', 'lineas-base.bin.tmp', 'motor.json', 'evaluacion.json']) {
      File('${dir.path}/$n').writeAsStringSync('x');
    }
    File('${dir.path}/otro.txt').writeAsStringSync('x');
    expect(dir.listSync(recursive: true).whereType<File>().any((f) => f.path.endsWith('.seg')), isTrue);
    await borrarHistorial(dir);
    final quedan = [for (final e in dir.listSync(recursive: true)) if (e is File) e.uri.pathSegments.last];
    expect(quedan, ['otro.txt']);
    await borrarHistorial(dir); // ya vacío: no falla
    await borrarHistorial(Directory('${dir.path}/no-existe'));
  });

  test('reiniciar(): el motor vuelve a «aprendiendo» (1, 3) y quita lo guardado', () async {
    final t0 = DateTime(2026, 12, 10, 10);
    Muestra m(DateTime t, double cpu) {
      final x = mapaMuestra(cpu: cpu, hora: t, temp: 50, potencia: 10);
      x['com'] = [8 << 30, 24 << 30];
      (x['sen'] as Map)['hardRate'] = 0;
      x['ctx'] = {'activo': true, 'pantallaCompleta': false};
      return Muestra.desde(x);
    }

    final lb = LineasBase(reloj: () => t0);
    final calc = CalculadorSenales(nucleos: 4);
    final r = math.Random(7);
    for (var t = t0.subtract(const Duration(hours: 73)); t.isBefore(t0); t = t.add(const Duration(minutes: 1))) {
      final x = m(t, 20 + r.nextDouble() * 4 - 2);
      lb.agregar(x, calc.calcular(x));
    }
    expect(lb.aprendiendo, isNull);
    File('${dir.path}/lineas-base.bin').writeAsBytesSync(lb.guardar());
    final motor = MotorInteligente(datos: dir, reloj: () => t0, evaluador: (_, _, _) async => null);
    await motor.cargar();
    expect(motor.aprendiendo, isNull);
    await motor.guardar();
    expect(File('${dir.path}/motor.json').existsSync(), isTrue);

    final fin = motor.reiniciar();
    expect(motor.aprendiendo, (1, 3));
    expect(motor.actualizar(m(t0, 20)), isA<List<Incidente>>()); // sigue funcionando
    await fin;
    expect(File('${dir.path}/lineas-base.bin').existsSync(), isFalse);
    expect(File('${dir.path}/motor.json').existsSync(), isFalse);
  });

  test('Guardador.borrar: cierra su escritor, borra todo, descarta lo que llega mientras tanto y reabre después', () async {
    final g = Guardador(() => Almacen(dir), carpeta: dir);
    final t0 = DateTime(2026, 12, 10, 8);
    for (var i = 0; i < 60; i++) {
      g.agregar(mapaMuestra(hora: t0.add(Duration(seconds: 2 * i))));
    }
    List<File> segs() => [for (final f in dir.listSync(recursive: true).whereType<File>()) if (f.path.endsWith('.seg')) f];
    expect(segs(), isNotEmpty);
    final fin = g.borrar();
    g.agregar(mapaMuestra(hora: t0.add(const Duration(minutes: 5)))); // llega con el borrado en curso: se descarta
    expect(await fin, isTrue);
    expect(segs(), isEmpty);
    for (var i = 0; i < 60; i++) {
      g.agregar(mapaMuestra(hora: t0.add(Duration(minutes: 10, seconds: 2 * i))));
    }
    expect(segs(), isNotEmpty, reason: 'el lector sigue grabando tras borrar');
    g.cerrar();
    expect(await Guardador(() => Almacen(dir)).borrar(), isFalse, reason: 'sin carpeta no hay nada que borrar');
  });

  test('Guardador: salir en mitad de un borrado no reabre el historial', () async {
    final g = Guardador(() => Almacen(dir), carpeta: dir);
    final t0 = DateTime(2026, 12, 10, 8);
    for (var i = 0; i < 60; i++) {
      g.agregar(mapaMuestra(hora: t0.add(Duration(seconds: 2 * i))));
    }
    final fin = g.borrar();
    g.cerrar(); // 'salir' llega con el borrado en curso
    await fin;
    for (var i = 0; i < 60; i++) {
      g.agregar(mapaMuestra(hora: t0.add(Duration(minutes: 10, seconds: 2 * i))));
    }
    expect(dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.seg')), isEmpty);
  });

  test('carpetaDescargas: SHGetKnownFolderPath da una ruta absoluta de Descargas', () {
    final r = carpetaDescargas();
    expect(r.substring(1, 3), ':${Platform.pathSeparator}');
    expect(Directory(r).existsSync(), isTrue);
  });

  group('ControlPrivacidad', () {
    test('exportar: usa el destino, avisa y muestra el archivo; un fallo se anota sin lanzar', () async {
      final mostrados = <String>[];
      final c = ControlPrivacidad(
        datos: dir,
        enviar: (_) {},
        duracionMensaje: const Duration(milliseconds: 50),
        destino: () async => destino,
        mostrarArchivo: (r) async => mostrados.add(r),
      );
      final vistos = <String?>[];
      c.addListener(() => vistos.add(c.mensaje));
      await c.exportar();
      expect(c.mensaje, startsWith('Exportado en '));
      expect(c.mensaje, Tx.exportadoEn(mostrados.single));
      expect(File(mostrados.single).existsSync(), isTrue);
      expect(vistos.first, Tx.exportando);
      expect(c.ocupado, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(c.mensaje, isNull, reason: 'el resultado se muestra un rato y vuelve la nota');
      c.dispose();

      final malo = ControlPrivacidad(datos: dir, enviar: (_) {}, destino: () async => throw const FileSystemException('x'));
      await malo.exportar();
      expect(malo.mensaje, Tx.exportarFallo);
      expect(malo.error, isTrue);
      malo.dispose();
    });

    test('exportar: un error de permisos al leer el historial muestra exportarFallo y no deja .tmp', () async {
      _grabar(dir, horas: 1);
      final mostrados = <String>[];
      final c = ControlPrivacidad(
        datos: dir,
        enviar: (_) {},
        destino: () async => destino,
        exportar: (d, o) => exportarCsv(d, o, alLeer: _sinPermiso),
        mostrarArchivo: (r) async => mostrados.add(r),
      );
      addTearDown(c.dispose);
      await c.exportar();
      expect(c.mensaje, Tx.exportarFallo);
      expect(c.error, isTrue);
      expect(c.ocupado, isFalse);
      expect(mostrados, isEmpty);
      expect(destino.listSync(), isEmpty, reason: 'ni CSV ni .tmp');
    });

    test('borrar: manda «borrarHistorial» y reinicia el motor sólo cuando el lector avisa que terminó', () {
      final enviados = <Object?>[];
      var reinicios = 0;
      final c = ControlPrivacidad(datos: dir, enviar: enviados.add, alBorrar: () => reinicios++);
      addTearDown(c.dispose);
      c.borrar();
      expect(enviados, ['borrarHistorial']);
      expect(c.ocupado, isTrue);
      c.borrar(); // ocupado: no repite
      expect(enviados.length, 1);
      expect(c.recibirEvento({'evento': 'pawnio'}), isFalse);
      expect(reinicios, 0);
      expect(c.recibirEvento({'evento': 'historialBorrado', 'ok': true}), isTrue);
      expect(reinicios, 1);
      expect(c.mensaje, Tx.historialBorrado);
      expect(c.ocupado, isFalse);
      c.borrar();
      c.recibirEvento({'evento': 'historialBorrado', 'ok': false});
      expect(reinicios, 1, reason: 'si no se pudo borrar, el motor conserva lo aprendido');
      expect(c.error, isTrue);
    });

    test('borrar: si el lector no contesta en el tiempo límite, deja «Borrando…» y avisa el fallo', () async {
      final c = ControlPrivacidad(datos: dir, enviar: (_) {}, esperaBorrado: const Duration(milliseconds: 50));
      addTearDown(c.dispose);
      c.borrar();
      expect(c.mensaje, Tx.borrando);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(c.ocupado, isFalse);
      expect(c.mensaje, Tx.borrarFallo);
      expect(c.error, isTrue);
      expect(ControlPrivacidad.esperaBorradoPorOmision, const Duration(seconds: 10));
    });
  });
}
