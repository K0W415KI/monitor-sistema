import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/historial/codec.dart';
import 'package:monitor_sistema/historial/rollups.dart';
import 'package:monitor_sistema/historial/segmentos.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/lector.dart' show Guardador;

import '../ayudas.dart';

Map<String, Object?> _m(DateTime t, {double cpu = 20, List<List<Object?>> apps = const []}) =>
    {...mapaMuestra(hora: t, cpu: cpu), 'apps': apps};

List<Object?> _app(String clave, {double cpu = 3}) =>
    [clave, '$clave.exe', null, 1, 200 << 20, 100 << 20, cpu, 0.5, 4.0, 2048.0, 1.0, false];

File _f(Directory d, String nivel, String nombre) => File('${d.path}/$nivel/$nombre.seg');

List<int> _tipos(File f) => [for (final (t, _) in leerSegmento(f)) t];

/// Agrega [n] muestras cada 2 s desde [t0] y vuelca cada 30.
DateTime _llenar(Almacen a, DateTime t0, int n, {double Function(int i)? cpu}) {
  var t = t0;
  for (var i = 0; i < n; i++) {
    t = t0.add(Duration(seconds: 2 * i));
    a.agregar(_m(t, cpu: cpu?.call(i) ?? 20));
    if ((i + 1) % 30 == 0) a.volcar();
  }
  return t;
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('almacen_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('carpetaDatos: MONITOR_DATOS o LOCALAPPDATA\\MonitorDelSistema\\historial', () {
    expect(carpetaDatos({'MONITOR_DATOS': r'C:\tmp\x', 'LOCALAPPDATA': r'C:\L'}).path, r'C:\tmp\x');
    expect(carpetaDatos({'LOCALAPPDATA': r'C:\L'}).path, r'C:\L\MonitorDelSistema\historial');
  });

  test('columnasDe: columnas de máquina y por disco con su cuantización', () {
    final m = mapaMuestra(discos: [
      {...discoMap(actividad: 12, latenciaMs: 0.4), 'numero': 0},
    ]);
    final cs = {for (final c in columnasDe(m)) c.nombre: c.escala};
    for (final n in ['cpu', 'ram', 'commit', 'avail', 'temp', 'potencia', 'mhz', 'bat', 'enchufada', 'activo']) {
      expect(cs, contains(n));
    }
    expect(cs['cpu'], 0.1);
    expect(cs['mhz'], 10);
    expect(cs['usado:C'], 0.01);
    expect(cs['actividad:0'], 0.1);
    expect(cs['latencia:0'], 0.01);
    expect(cs['escritoTB:0'], 0.001);
    final v = {for (final (c, x) in medidasDe(m)) c.nombre: x};
    expect(v['ram'], closeTo(40, 0.01));
    expect(v['usadoPct:0'], closeTo(2, 1e-9));
  });

  test('un bloque crudo por volcado, con diccionario de apps una sola vez', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    for (var i = 0; i < 60; i++) {
      a.agregar(_m(t0.add(Duration(seconds: 2 * i)), apps: [_app('a'), _app('b')]));
      if ((i + 1) % 30 == 0) a.volcar();
    }
    a.cerrar();
    final regs = leerSegmento(_f(dir, 'crudo', '2026-12-08')).toList();
    expect([for (final (t, _) in regs) t],
        [TipoRegistro.encabezado, TipoRegistro.diccionario, TipoRegistro.diccionario, TipoRegistro.crudo, TipoRegistro.crudo]);
    final b = decodificarBloque(regs[3].$2);
    expect(b.tiemposMs.length, 30);
    expect(b.apps.first.length, 2);
    expect(b.apps.first.first[1], closeTo(3, 0.1));
    expect(b.valores[b.columnas.indexWhere((c) => c.nombre == 'cpu')].first, closeTo(20, 0.05));
  });

  test('un salto de 2 h escribe un registro hueco y ninguna cubeta de esas 2 h', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 12, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    _llenar(a, t0, 30);
    _llenar(a, DateTime(2026, 12, 8, 12, 0), 60);
    a.cerrar();
    final minuto = _f(dir, 'minuto', '2026-12-08');
    expect(_tipos(minuto), contains(TipoRegistro.hueco));
    expect(_tipos(_f(dir, 'crudo', '2026-12-08')), contains(TipoRegistro.hueco));
    final inicios = <DateTime>[];
    for (final (tipo, pl) in leerSegmento(minuto)) {
      if (tipo == TipoRegistro.rollup) inicios.add(decodificarRollup(pl).$1);
      if (tipo == TipoRegistro.hueco) {
        final (desde, hasta) = decodificarHueco(pl);
        expect(DateTime.fromMillisecondsSinceEpoch(desde), t0.add(const Duration(seconds: 58)));
        expect(DateTime.fromMillisecondsSinceEpoch(hasta), DateTime(2026, 12, 8, 12));
      }
    }
    expect(inicios, [t0, DateTime(2026, 12, 8, 12), DateTime(2026, 12, 8, 12, 1)]);
    final hora = _f(dir, 'hora', '2026-12');
    final horas = [for (final (t, pl) in leerSegmento(hora)) if (t == TipoRegistro.rollup) decodificarRollup(pl)];
    expect(horas.length, 1);
    expect(horas.single.$1, DateTime(2026, 12, 8, 10));
    expect(horas.single.$3['cpu']!.n, 30);
    expect(horas.single.$3['cpu']!.incompleta, isTrue);
  });

  test('al arrancar marca el hueco desde el último tiempo del archivo y rearma la hora desde los minutos', () {
    var a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    _llenar(a, DateTime(2026, 12, 8, 10, 0), 90); // 10:00:00 a 10:02:58
    a.cerrar();
    a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 11, 30));
    _llenar(a, DateTime(2026, 12, 8, 11, 0), 30);
    a.cerrar();
    final huecos = [
      for (final (t, pl) in leerSegmento(_f(dir, 'crudo', '2026-12-08')))
        if (t == TipoRegistro.hueco) decodificarHueco(pl)
    ];
    expect(huecos.length, 1);
    expect(DateTime.fromMillisecondsSinceEpoch(huecos.single.$1), DateTime(2026, 12, 8, 10, 2, 58));
    final horas = [
      for (final (t, pl) in leerSegmento(_f(dir, 'hora', '2026-12')))
        if (t == TipoRegistro.rollup) decodificarRollup(pl)
    ];
    expect(horas.single.$1, DateTime(2026, 12, 8, 10));
    expect(horas.single.$3['cpu']!.n, 90);
  });

  test('retener a las 49 h borra el crudo del primer día y deja el de 1 min', () {
    var ahora = DateTime(2026, 12, 8, 23, 0);
    final a = Almacen(dir, reloj: () => ahora);
    _llenar(a, ahora, 60);
    _llenar(a, DateTime(2026, 12, 9, 10, 0), 30);
    a.volcar();
    expect(_f(dir, 'crudo', '2026-12-08').existsSync(), isTrue);
    ahora = ahora.add(const Duration(hours: 49));
    a.retener();
    expect(_f(dir, 'crudo', '2026-12-08').existsSync(), isFalse);
    expect(_f(dir, 'crudo', '2026-12-09').existsSync(), isTrue);
    expect(_f(dir, 'minuto', '2026-12-08').existsSync(), isTrue);
    a.cerrar();
  });

  test('leerSerie(dias7) devuelve puntos de minuto con min, max y media', () async {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    _llenar(a, DateTime(2026, 12, 6, 10, 0), 90, cpu: (i) => (i % 30).toDouble());
    _llenar(a, DateTime(2026, 12, 8, 10, 0), 60, cpu: (i) => 50);
    a.cerrar();
    final s = await leerSerie(dir, 'cpu', Periodo.dias7, ahora: DateTime(2026, 12, 8, 10, 5));
    final datos = [for (final p in s) if (!p.hueco) p];
    expect(datos.length, 5);
    expect(datos.first.t, DateTime(2026, 12, 6, 10, 0));
    expect(datos.first.min, 0);
    expect(datos.first.max, 29);
    expect(datos.first.media, closeTo(14.5, 1e-9));
    expect(datos.last.media, 50);
    expect(s.where((p) => p.hueco).length, 1); // entre el 6 y el 8
    final h24 = await leerSerie(dir, 'cpu', Periodo.horas24, ahora: DateTime(2026, 12, 8, 10, 5));
    expect(h24.length, 2);
    final h1 = await leerSerie(dir, 'cpu', Periodo.hora1, ahora: DateTime(2026, 12, 8, 10, 5));
    expect(h1.length, 60);
    expect(h1.first.media, closeTo(50, 0.05));
  });

  test('leerSerie(dias30) lee las cubetas de 1 h', () async {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 12, 5));
    _llenar(a, DateTime(2026, 12, 8, 10, 0), 30, cpu: (i) => 10);
    _llenar(a, DateTime(2026, 12, 8, 11, 0), 30, cpu: (i) => 30);
    _llenar(a, DateTime(2026, 12, 8, 12, 0), 30);
    a.cerrar();
    final s = await leerSerie(dir, 'cpu', Periodo.dias30, ahora: DateTime(2026, 12, 8, 12, 5));
    expect([for (final p in s) p.media], [10, 30]);
  });

  test('Guardador: un historial que falla no corta la lectura y se anota una vez', () {
    final anotadas = <String>[];
    final g = Guardador(() => throw const FileSystemException('sin carpeta'), anotar: (op, _) => anotadas.add(op));
    for (var i = 0; i < 70; i++) {
      g.agregar(_m(DateTime(2026, 12, 8, 10).add(Duration(seconds: 2 * i))));
    }
    g.cerrar();
    expect(anotadas, ['abrir']);
    // La carpeta de datos es un archivo: cada escritura falla, pero ninguna lanza.
    final archivo = File('${dir.path}/ocupado')..writeAsStringSync('x');
    final anotadas2 = <String>[];
    final g2 = Guardador(() => Almacen(Directory(archivo.path)), anotar: (op, _) => anotadas2.add(op));
    for (var i = 0; i < 70; i++) {
      g2.agregar(_m(DateTime(2026, 12, 8, 10).add(Duration(seconds: 2 * i))));
    }
    g2.cerrar();
    expect(anotadas2, contains('volcar'));
    expect(anotadas2.where((o) => o == 'volcar').length, 1);
  });

  test('registro de rollup: cuantizado con la escala de la columna, float64 sin escala', () {
    final c = Cubeta();
    for (final v in [12.3, 45.6, 7.8, 99.9]) {
      c.agregar(v);
    }
    c.incompleta = true;
    final ini = DateTime(2026, 12, 8, 10);
    final z = codificarRollup(ini, const Duration(minutes: 1), {'cpu': c, 'raro': c}, escalas: {'cpu': 0.1});
    final (t, paso, cs) = decodificarRollup(z);
    expect(t, ini);
    expect(paso, const Duration(minutes: 1));
    for (final x in [cs['cpu']!, cs['raro']!]) {
      expect(x.n, 4);
      expect(x.media, closeTo(c.media, 0.05));
      expect(x.varianza, closeTo(c.varianza, 0.05));
      expect(x.min, closeTo(7.8, 1e-9));
      expect(x.max, closeTo(99.9, 1e-9));
      expect(x.ultimo, closeTo(99.9, 1e-9));
      expect(x.incompleta, isTrue);
    }
  });

  test('las apps se guardan una muestra de cada U.appsCadaTicks', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    for (var i = 0; i < 30; i++) {
      a.agregar(_m(t0.add(Duration(seconds: 2 * i)), apps: [_app('a')]));
    }
    a.cerrar();
    final pl = [for (final (t, pl) in leerSegmento(_f(dir, 'crudo', '2026-12-08'))) if (t == TipoRegistro.crudo) pl].single;
    expect([for (final x in decodificarBloque(pl).apps) x.length], [for (var i = 0; i < 30; i++) i % U.appsCadaTicks == 0 ? 1 : 0]);
  });

  test('los scripts de prueba fijan MONITOR_DATOS en la carpeta temporal', () {
    for (final s in ['probar_ventana', 'probar_bandeja', 'probar_avisos', 'medir_oculta']) {
      expect(File('tool/$s.ps1').readAsStringSync(), contains("Environment['MONITOR_DATOS']"), reason: s);
    }
  });
}
