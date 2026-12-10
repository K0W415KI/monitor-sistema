import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/bitacora.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/registro_local.dart';
import 'package:monitor_sistema/reporte.dart';
import 'package:monitor_sistema/reporte_control.dart';
import 'package:monitor_sistema/zip.dart';

import 'ayudas.dart';

final _t = DateTime(2026, 12, 10, 9, 30);

Incidente _inc(String id, Nivel n, {String app = 'Programa Secreto'}) => Incidente(
    id: id,
    tipo: TipoIncidente.cpu,
    nivel: n,
    desde: _t,
    titulo: 'CPU alta',
    dato: '$app usa 80 %',
    causa: Causa(app, 1, '80 %', const []),
    involucrados: [Involucrado(app, 1, '80 %', Papel.causa)]);

DatosReporte _datos({Map<String, Object?>? muestra, List<EntradaBitacora> incidentes = const []}) => DatosReporte(
    version: '2.0.1',
    windows: 'Windows 11',
    equipo: 'Fabricante X',
    ahora: _t,
    inicio: _t,
    muestra: muestra,
    incidentes: incidentes,
    pawnio: (instalado: true, version: '2.2.0', instalador: true, modulos: true, habilitado: false, codigo: null));

/// Extrae el zip con Windows (PowerShell), no con código propio.
Map<String, String> _extraer(File zip, Directory dir) {
  final sale = '${dir.path}\\sale';
  final r = Process.runSync('powershell', ['-NoProfile', '-Command', 'Expand-Archive -LiteralPath "${zip.path}" -DestinationPath "$sale"']);
  expect(r.exitCode, 0, reason: '${r.stderr}');
  return {for (final f in Directory(sale).listSync().whereType<File>()) f.uri.pathSegments.last: utf8.decode(f.readAsBytesSync())};
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('reporte'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('el zip lo abre Windows: nombres, acentos, vacío y contenido repetido', () {
    final largo = 'ñandú ' * 5000;
    final f = File('${dir.path}\\a.zip')..writeAsBytesSync(crearZip({'uno.txt': utf8.encode(largo), 'vacío.txt': const []}, _t));
    expect(f.lengthSync(), lessThan(2000));
    expect(_extraer(f, dir), {'uno.txt': largo, 'vacío.txt': ''});
  });

  group('textoReporte', () {
    final b = BitacoraIncidentes()..actualizar([_inc('a', Nivel.critico)], _t);
    final m = {
      ...mapaMuestra(topCpu: [
        ['Programa Secreto', 12, 80.0]
      ]),
      'ctx': {'app': 'Programa Secreto'}
    };

    test('sin la casilla no hay ningún nombre de programa', () {
      final s = textoReporte(_datos(muestra: m, incidentes: b.entradas), nombres: false);
      expect(s, isNot(contains('Secreto')));
      expect(s, contains('cpu, critico'));
      expect(s, contains('Versión: 2.0.1'));
      expect(s, contains('Temperatura del procesador: 61.0 °C'));
      expect(s, contains('Instalado: sí, versión 2.2.0'));
    });

    test('con la casilla, los de los incidentes', () {
      expect(textoReporte(_datos(muestra: m, incidentes: b.entradas), nombres: true), contains('Programa Secreto (causa): 80 %'));
    });

    test('acciones: una línea por tipo y origen, con la cantidad y los resultados', () {
      final s = textoReporte(
          DatosReporte(version: '2', windows: 'W', equipo: 'E', ahora: _t, inicio: _t, acciones: const [
            (que: 'eficiencia', origen: Origen.automatica, resultados: {'bien': 2, 'fallo': 1}),
            (que: 'cerrar', origen: Origen.elegida, resultados: {'cerrado': 1}),
          ]),
          nombres: false);
      expect(s, contains('eficiencia (automatica): 3 (bien 2, fallo 1)\r\n'));
      expect(s, contains('cerrar (elegida): 1 (cerrado 1)\r\n'));
      expect(textoReporte(_datos(), nombres: false), contains('Acciones sobre programas en esta sesión'));
    });

    test('sin muestra o con una vacía no lanza', () {
      expect(textoReporte(_datos(), nombres: false), contains('Todavía no llegó ninguna.'));
      expect(textoReporte(_datos(muestra: const {}), nombres: false), contains('CPU: sin dato'));
    });
  });

  test('crearReporte: texto y registros, con lo privado tapado; el segundo no pisa al primero', () async {
    final datos = Directory('${dir.path}\\datos')..createSync();
    File('${datos.path}\\$archivoRegistroLector').writeAsStringSync('falló C:\\Users\\persona\\x\r\n');
    File('${datos.path}\\motor.json').writeAsStringSync('no va');
    final destino = Directory('${dir.path}\\d');
    final f = await crearReporte(datos, destino, r'Hola C:\Users\persona\y', ahora: _t);
    expect(f.path, endsWith('monitor-reporte-20261210-0930.zip'));
    final x = _extraer(f, dir);
    expect(x.keys, unorderedEquals(['reporte.txt', archivoRegistroLector]));
    expect(x.values.join(), isNot(contains('persona')));
    expect((await crearReporte(datos, destino, 'x', ahora: _t)).path, endsWith('-0930-2.zip'));
    expect(destino.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  group('BitacoraIncidentes', () {
    test('guarda el mayor nivel y cuándo terminó; uno que vuelve es otro; tope', () {
      final b = BitacoraIncidentes();
      b.actualizar([_inc('a', Nivel.critico)], _t);
      b.actualizar([_inc('a', Nivel.advertencia)], _t);
      expect(b.entradas.single.nivel, Nivel.critico);
      expect(b.entradas.single.hasta, isNull);
      final fin = _t.add(const Duration(minutes: 1));
      b.actualizar([], fin);
      expect(b.entradas.single.hasta, fin);
      b.actualizar([_inc('a', Nivel.advertencia)], fin);
      expect(b.entradas, hasLength(2));
      for (var i = 0; i < 50; i++) {
        b.actualizar([_inc('x$i', Nivel.advertencia)], fin);
      }
      expect(b.entradas, hasLength(BitacoraIncidentes.maximo));
    });

    test('al registro va el tipo y el nivel, nunca el programa ni el id', () {
      iniciarRegistro(dir, archivoRegistroApp);
      addTearDown(cerrarRegistro);
      BitacoraIncidentes()
        ..actualizar([_inc('fuga:programa', Nivel.advertencia)], _t)
        ..actualizar([], _t);
      final s = File('${dir.path}\\$archivoRegistroApp').readAsStringSync();
      expect(s, allOf(contains('empezó: cpu (advertencia)'), contains('terminó: cpu'), isNot(contains('rograma'))));
    });
  });

  group('ControlReporte', () {
    ControlReporte ctl({bool falla = false, List<String>? vistos, List<String>? urls}) => ControlReporte(
        datos: dir,
        texto: ({required nombres}) => '$nombres',
        destino: () async => dir,
        crear: (d, o, t) async => falla ? throw const FileSystemException('lleno') : File('${o.path}\\$t.zip'),
        mostrarArchivo: (r) async => vistos?.add(r),
        abrirUrl: (u) async => urls?.add(u));

    test('bien: queda la ruta y se muestra; GitHub se abre sólo si se pide y sin datos en la dirección', () async {
      final vistos = <String>[], urls = <String>[];
      final c = ctl(vistos: vistos, urls: urls);
      addTearDown(c.dispose);
      await c.crear(nombres: true);
      expect(c.fase, FaseReporte.listo);
      expect(vistos, [c.ruta]);
      expect(c.ruta, endsWith('true.zip'));
      expect(urls, isEmpty);
      c.abrirGitHub();
      expect(urls, [urlIssues]);
      expect(Uri.parse(urlIssues).hasQuery, isFalse);
    });

    test('si falla, lo dice y se puede reintentar', () async {
      final c = ctl(falla: true);
      addTearDown(c.dispose);
      await c.crear(nombres: false);
      expect(c.fase, FaseReporte.error);
      c.reiniciar();
      expect(c.fase, FaseReporte.inicial);
    });

    test('cerrar la app mientras se crea no lanza', () async {
      final c = ctl();
      final f = c.crear(nombres: false);
      c.dispose();
      await f;
    });
  });
}
