import 'dart:io';
import 'dart:typed_data';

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

  test('nucleos: los procesadores lógicos de la muestra (o los de logicos) se guardan en cada tick', () {
    double? nucleos(Map<String, Object?> m) => medidasDe(m).where((x) => x.$1.nombre == 'nucleos').single.$2;
    expect(nucleos({...mapaMuestra(), 'nucleosLogicos': 8}), 8);
    expect(nucleos(mapaMuestra()), 4); // sin el campo: los de `logicos`
    expect(nucleos({...mapaMuestra(), 'logicos': <double>[]}), isNull);
    expect(columnasDe(mapaMuestra()).where((c) => c.nombre == 'nucleos').single.escala, 1);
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
    expect(b.apps.first.first, filaInstantanea); // primer tick: instantánea
    expect(b.apps.first.where((f) => f[0] != filaWs).length, 3); // marca + 2 apps (más sus filas de working set)
    expect(b.apps.first.where((f) => f[0] == filaWs).length, 2);
    expect(b.apps.first[1][1], closeTo(3, 0.1));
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

  test('retener pasados 7 días borra el crudo del primer día y deja el de 1 min', () {
    var ahora = DateTime(2026, 12, 8, 23, 0);
    var mono = Duration.zero;
    final a = Almacen(dir, reloj: () => ahora, monotono: () => mono);
    _llenar(a, ahora, 60);
    _llenar(a, DateTime(2026, 12, 9, 10, 0), 30);
    a.volcar();
    expect(_f(dir, 'crudo', '2026-12-08').existsSync(), isTrue);
    for (var h = 0; h < 169; h++) {
      if (h == 167) expect(_f(dir, 'crudo', '2026-12-08').existsSync(), isTrue, reason: 'una semana entera queda');
      ahora = ahora.add(const Duration(hours: 1));
      mono += const Duration(hours: 1);
      a.retener();
    }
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

  test('dosCifras', () {
    expect(dosCifras(1234), 1200);
    expect(dosCifras(0.0567), closeTo(0.057, 1e-12));
    expect(dosCifras(0), 0);
    expect(dosCifras(-3), 0);
  });

  test('apps en cada tick: las U.appsTopHistorial de más CPU y las que cambiaron 32 MB o más de privada', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    List<Object?> app(String c, double cpu, int privMB) => [c, '$c.exe', null, 1, privMB << 20, 0, cpu, 0.0, 0.0, 0.0, 0.0, false];
    for (var i = 0; i < 3; i++) {
      a.agregar(_m(t0.add(Duration(seconds: 2 * i)), apps: [
        for (var k = 0; k < 15; k++) app('top$k', 50.0 - k, 100), // top0..top9 por CPU
        app('quieta', 0, 100),
        app('crece', 0, 100 + 40 * i), // +40 MB por tick
        app('poco', 0, 100 + 10 * i), // +10 MB por tick: no alcanza
      ]));
    }
    a.cerrar();
    final regs = leerSegmento(_f(dir, 'crudo', '2026-12-08')).toList();
    final dic = {for (final (t, pl) in regs) if (t == TipoRegistro.diccionario) decodificarDiccionario(pl).$1: decodificarDiccionario(pl).$2};
    final b = decodificarBloque([for (final (t, pl) in regs) if (t == TipoRegistro.crudo) pl].single);
    Set<String> claves(int tick) => {for (final f in b.apps[tick]) if (f[0] >= 0) dic[f[0].toInt()]!};
    expect(claves(0).length, 18); // la primera vez entran todas
    expect(claves(1), {for (var k = 0; k < 10; k++) 'top$k', 'crece'});
    expect(claves(2), {for (var k = 0; k < 10; k++) 'top$k', 'crece'});
    expect(U.appsTopHistorial, 10);
  });

  test('instantánea de todas las apps en el primer tick de cada minuto', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    final apps = [for (var k = 0; k < 15; k++) _app('app$k', cpu: k.toDouble())];
    for (var i = 0; i < 90; i++) {
      a.agregar(_m(t0.add(Duration(seconds: 2 * i)), apps: apps));
    }
    a.cerrar();
    final b = [
      for (final (t, pl) in leerSegmento(_f(dir, 'crudo', '2026-12-08')))
        if (t == TipoRegistro.crudo) decodificarBloque(pl)
    ].single;
    final instantaneas = [
      for (var i = 0; i < b.apps.length; i++)
        if (b.apps[i].isNotEmpty && b.apps[i].first[0] == -1) i
    ];
    expect(instantaneas, [0, 30, 60]);
    for (final i in instantaneas) {
      expect(b.apps[i].where((f) => f[0] != filaWs).length, 16);
    }
    expect(b.apps[1].length, U.appsTopHistorial);
  });

  test('una app que entra y sale de la lista no lleva marcas; una que termina lleva exactamente una', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    final top = [for (var k = 0; k < 10; k++) _app('top$k', cpu: 50.0 - k)];
    // «va-y-viene» entra y sale de la lista del lector sin terminar; «chica» termina en el tick 3 y vuelve en el 5.
    final ticks = <(List<List<Object?>>, List<String>)>[
      ([...top, _app('va-y-viene', cpu: 0), _app('chica', cpu: 0)], []),
      ([...top, _app('chica', cpu: 0)], []),
      ([...top, _app('va-y-viene', cpu: 0), _app('chica', cpu: 0)], []),
      ([...top], ['chica']),
      ([...top, _app('va-y-viene', cpu: 0)], []),
      ([...top, _app('chica', cpu: 0)], []),
    ];
    for (var i = 0; i < ticks.length; i++) {
      a.agregar({..._m(t0.add(Duration(seconds: 2 * i)), apps: ticks[i].$1), 'appsFin': ticks[i].$2});
    }
    a.cerrar();
    final regs = leerSegmento(_f(dir, 'crudo', '2026-12-08')).toList();
    final dic = {for (final (t, pl) in regs) if (t == TipoRegistro.diccionario) decodificarDiccionario(pl).$2: decodificarDiccionario(pl).$1};
    final b = decodificarBloque([for (final (t, pl) in regs) if (t == TipoRegistro.crudo) pl].single);
    List<num>? fila(int tick, String clave) => b.apps[tick].where((f) => f[0] == dic[clave]).firstOrNull;
    final marcas = [
      for (var i = 0; i < b.apps.length; i++)
        for (final f in b.apps[i])
          if (f[1] == cpuTerminada) (i, f[0])
    ];
    expect(marcas, [(3, dic['chica'])]);
    expect(fila(1, 'chica'), isNull); // no es top ni cambió: se lleva el valor
    expect(fila(5, 'chica'), isNotNull); // tras terminar vuelve a guardarse aunque no sea top
    expect(fila(5, 'chica')![1], 0);
  });

  test('un tick sin apps (falló la lectura de procesos) no es instantánea ni consume la del minuto', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    final apps = [for (var k = 0; k < 15; k++) _app('app$k', cpu: k.toDouble())];
    // Ticks 0 (10:00:00) y 30 (10:01:00) sin apps: la instantánea de cada minuto pasa al tick siguiente.
    for (var i = 0; i < 40; i++) {
      a.agregar(_m(t0.add(Duration(seconds: 2 * i)), apps: i == 0 || i == 30 ? const [] : apps));
    }
    a.cerrar();
    final b = [
      for (final (t, pl) in leerSegmento(_f(dir, 'crudo', '2026-12-08')))
        if (t == TipoRegistro.crudo) decodificarBloque(pl)
    ].single;
    final instantaneas = [
      for (var i = 0; i < b.apps.length; i++)
        if (b.apps[i].isNotEmpty && b.apps[i].first[0] == -1) i
    ];
    expect(b.apps[0], isEmpty);
    expect(instantaneas, [1, 31]);
    expect(b.apps[31].where((f) => f[0] != filaWs).length, 16);
  });

  test('una app que falta en una instantánea se olvida: al volver se guarda aunque no sea top ni cambie', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    final top = [for (var k = 0; k < 10; k++) _app('top$k', cpu: 50.0 - k)];
    // «rara» está en la instantánea de las 10:00, falta en la de las 10:01 (salió de la lista) y vuelve a las 10:01:02.
    for (var i = 0; i < 32; i++) {
      final conRara = i < 30 || i == 31;
      a.agregar(_m(t0.add(Duration(seconds: 2 * i)), apps: [...top, if (conRara) _app('rara', cpu: 0)]));
    }
    expect(a.appsRecordadas, 11);
    a.cerrar();
    final regs = leerSegmento(_f(dir, 'crudo', '2026-12-08')).toList();
    final dic = {for (final (t, pl) in regs) if (t == TipoRegistro.diccionario) decodificarDiccionario(pl).$2: decodificarDiccionario(pl).$1};
    final b = decodificarBloque([for (final (t, pl) in regs) if (t == TipoRegistro.crudo) pl].single);
    bool tiene(int tick) => b.apps[tick].any((f) => f[0] == dic['rara']);
    expect(tiene(0), isTrue);
    expect(tiene(1), isFalse); // ni top ni cambió: se lleva el valor
    expect(tiene(30), isFalse); // instantánea sin ella: su reproducción se corta
    expect(tiene(31), isTrue); // vuelve: tiene que guardarse para reanudarla
  });

  test('el registro de privados queda acotado a las apps de la última instantánea', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    // 30 apps distintas por tick durante un minuto (900 en total); en la instantánea siguiente sólo hay 30.
    for (var i = 0; i < 31; i++) {
      a.agregar(_m(t0.add(Duration(seconds: 2 * i)), apps: [for (var k = 0; k < 30; k++) _app('t$i-$k')]));
    }
    expect(a.appsRecordadas, 30);
    a.cerrar();
  });

  test('tras un hueco: instantánea y sin marcas de terminadas por las apps de antes', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 12, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0, 30);
    a.agregar(_m(t0, apps: [_app('vieja')]));
    a.agregar(_m(t0.add(const Duration(minutes: 5)), apps: [_app('nueva')])); // mismo minuto no: hueco de 5 min
    a.cerrar();
    final bloques = [
      for (final (t, pl) in leerSegmento(_f(dir, 'crudo', '2026-12-08')))
        if (t == TipoRegistro.crudo) decodificarBloque(pl)
    ];
    final ultimo = bloques.last.apps.last;
    expect(ultimo.first, filaInstantanea);
    expect(ultimo.where((f) => f[1] == cpuTerminada), isEmpty);
  });

  test('una retención no avanza más de un día sobre la anterior', () {
    var ahora = DateTime(2026, 12, 8, 23, 0);
    var mono = Duration.zero;
    final a = Almacen(dir, reloj: () => ahora, monotono: () => mono);
    _llenar(a, ahora, 30);
    _llenar(a, DateTime(2026, 12, 9, 10, 0), 30);
    // Un salto de 169 h que el tiempo monótono también ve (por ejemplo, suspendido una semana): un día por vez.
    ahora = ahora.add(const Duration(hours: 169));
    mono += const Duration(hours: 169);
    a.retener();
    expect(_f(dir, 'crudo', '2026-12-08').existsSync(), isTrue);
    for (var i = 0; i < 7; i++) {
      a.retener();
    }
    expect(_f(dir, 'crudo', '2026-12-08').existsSync(), isFalse);
    a.cerrar();
  });

  test('si falla la escritura de 1 min al retroceder el reloj, las cubetas no se pierden', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    for (var i = 0; i < 10; i++) {
      a.agregar(_m(t0.add(Duration(seconds: 2 * i))));
    }
    final tapon = File('${dir.path}/minuto')..writeAsStringSync('x'); // la carpeta de 1 min no se puede crear
    expect(() => a.agregar(_m(DateTime(2026, 12, 8, 9, 0))), throwsA(isA<FileSystemException>()));
    tapon.deleteSync();
    a.cerrar();
    final minutos = [
      for (final (t, pl) in leerSegmento(_f(dir, 'minuto', '2026-12-08')))
        if (t == TipoRegistro.rollup) decodificarRollup(pl)
    ];
    expect(minutos.single.$1, t0);
    expect(minutos.single.$3['cpu']!.n, 10);
  });

  test('un retroceso grande del reloj es un reinicio: hueco y se sigue; uno chico se descarta', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    _llenar(a, t0, 30); // hasta 10:00:58
    a.agregar(_m(t0.add(const Duration(seconds: 55)))); // 3 s atrás: repetida, se descarta
    final atras = DateTime(2026, 12, 8, 9, 0);
    _llenar(a, atras, 30); // una hora atrás
    a.cerrar();
    final regs = leerSegmento(_f(dir, 'crudo', '2026-12-08')).toList();
    final huecos = [for (final (t, pl) in regs) if (t == TipoRegistro.hueco) decodificarHueco(pl)];
    expect(huecos.single, (t0.add(const Duration(seconds: 58)).millisecondsSinceEpoch, atras.millisecondsSinceEpoch));
    final ticks = [for (final (t, pl) in regs) if (t == TipoRegistro.crudo) ...decodificarBloque(pl).tiemposMs];
    expect(ticks.length, 60);
    final minutos = [
      for (final (t, pl) in leerSegmento(_f(dir, 'minuto', '2026-12-08')))
        if (t == TipoRegistro.rollup) decodificarRollup(pl).$1
    ];
    expect(minutos, containsAll([t0, atras]));
    // La hora de las 10 se cerró al retroceder (ya no se va a completar).
    final horas = [
      for (final (t, pl) in leerSegmento(_f(dir, 'hora', '2026-12')))
        if (t == TipoRegistro.rollup) decodificarRollup(pl).$1
    ];
    expect(horas, [DateTime(2026, 12, 8, 10)]);
    // Al volver a arrancar, el último tiempo es el de después del retroceso (no el mayor del archivo).
    final b = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 9, 5));
    b.agregar(_m(atras.add(const Duration(seconds: 62))));
    b.cerrar();
    final huecos2 = [
      for (final (t, pl) in leerSegmento(_f(dir, 'crudo', '2026-12-08')))
        if (t == TipoRegistro.hueco) decodificarHueco(pl)
    ];
    expect(huecos2.length, 1); // 2 s después del último: sin hueco nuevo
  });

  test('un salto del reloj hacia adelante no aplica la retención', () {
    var ahora = DateTime(2026, 12, 8, 23, 0);
    var mono = Duration.zero;
    final a = Almacen(dir, reloj: () => ahora, monotono: () => mono);
    _llenar(a, ahora, 30);
    _llenar(a, DateTime(2026, 12, 9, 10, 0), 30); // el archivo abierto pasa a ser el del 9
    ahora = ahora.add(const Duration(hours: 169)); // el reloj saltó; el tiempo monótono, no
    mono += const Duration(minutes: 1);
    a.retener();
    expect(_f(dir, 'crudo', '2026-12-08').existsSync(), isTrue);
    // Desde la nueva referencia, coherente: la retención vuelve a avanzar, a lo sumo un día por vez.
    for (var i = 0; i < 8; i++) {
      ahora = ahora.add(const Duration(hours: 1));
      mono += const Duration(hours: 1);
      a.retener();
    }
    expect(_f(dir, 'crudo', '2026-12-08').existsSync(), isFalse);
    a.cerrar();
  });

  test('si no se puede escribir, las filas se conservan y salen en el próximo volcado', () {
    final ocupado = File('${dir.path}/ocupado')..writeAsStringSync('x');
    final raiz = Directory('${ocupado.path}/historial');
    final a = Almacen(raiz, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    for (var i = 0; i < 30; i++) {
      a.agregar(_m(t0.add(Duration(seconds: 2 * i))));
    }
    expect(a.volcar, throwsA(isA<FileSystemException>()));
    ocupado.deleteSync();
    a.volcar();
    a.cerrar();
    final ticks = [
      for (final (t, pl) in leerSegmento(File('${raiz.path}/crudo/2026-12-08.seg')))
        if (t == TipoRegistro.crudo) ...decodificarBloque(pl).tiemposMs
    ];
    expect(ticks.length, 30);
  });

  test('volcar: si falla el crudo, igual se escriben las cubetas de 1 min (cada paso por su lado)', () {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    final t0 = DateTime(2026, 12, 8, 10, 0);
    for (var i = 0; i < 40; i++) {
      a.agregar(_m(t0.add(Duration(seconds: 2 * i))));
    }
    final tapon = File('${dir.path}/crudo')..writeAsStringSync('x'); // la carpeta del crudo no se puede crear
    expect(a.volcar, throwsA(isA<FileSystemException>()));
    final minutos = [
      for (final (t, pl) in leerSegmento(_f(dir, 'minuto', '2026-12-08')))
        if (t == TipoRegistro.rollup) decodificarRollup(pl)
    ];
    expect(minutos.map((m) => m.$1), [t0]);
    tapon.deleteSync();
    a.cerrar();
  });

  test('las cubetas abiertas tienen tope: si no se pueden escribir, se olvidan las más viejas', () {
    final r = Rollup(const Duration(minutes: 1), maxAbiertas: 3);
    final t0 = DateTime(2026, 12, 8, 10);
    for (var i = 0; i < 5; i++) {
      r.agregar(t0.add(Duration(minutes: i)), {'cpu': 1});
    }
    expect(r.cerrarTodo().map((c) => c.$1), [for (var i = 2; i < 5; i++) t0.add(Duration(minutes: i))]);
  });

  test('ids del diccionario: el mayor + 1 (un archivo con huecos no repite ids)', () {
    final t0 = DateTime(2026, 12, 8, 10);
    var a = Almacen(dir, reloj: () => t0);
    a.agregar(_m(t0, apps: [_app('a'), _app('b'), _app('c')]));
    a.cerrar();
    // Se pierde el registro de diccionario de «b» (id 1): quedan 0 y 2.
    final f = _f(dir, 'crudo', '2026-12-08');
    final regs = leerSegmento(f).toList();
    f.deleteSync();
    final e = EscritorSegmento(f, nivel: Niveles.crudo);
    for (final (t, pl) in regs) {
      if (t == TipoRegistro.encabezado) continue;
      if (t == TipoRegistro.diccionario && decodificarEntrada(pl).$2 == 'b') continue;
      e.agregar(t, pl);
    }
    e.cerrar();
    a = Almacen(dir, reloj: () => t0);
    a.agregar(_m(t0.add(const Duration(seconds: 2)), apps: [_app('a'), _app('d')]));
    a.cerrar();
    final ids = [for (final (t, pl) in leerSegmento(f)) if (t == TipoRegistro.diccionario) decodificarEntrada(pl)];
    expect(ids.firstWhere((x) => x.$2 == 'd').$1, 3);
  });

  test('la cola del escritor nunca descarta registros de diccionario', () {
    final f = File('${dir.path}/x.seg');
    final e = EscritorSegmento(f, nivel: Niveles.crudo);
    e.agregar(TipoRegistro.diccionario, [1, 2, 3]);
    final grande = Uint8List(4 << 20);
    for (var i = 0; i < 4; i++) {
      e.agregar(TipoRegistro.crudo, grande); // pasa el tope de 10 MB pendientes: se descartan los crudos más viejos
    }
    expect(e.volcar(), isTrue);
    e.cerrar();
    expect(_tipos(f), [TipoRegistro.encabezado, TipoRegistro.diccionario, TipoRegistro.crudo, TipoRegistro.crudo]);
  });

  test('al arrancar no se toma el último tiempo de un archivo fechado más de un día en el futuro', () {
    final hoy = DateTime(2026, 12, 8, 10);
    final a = Almacen(dir, reloj: () => DateTime(2027, 3, 1));
    a.agregar(_m(DateTime(2027, 3, 1)));
    a.cerrar();
    final b = Almacen(dir, reloj: () => hoy);
    b.agregar(_m(hoy));
    b.cerrar();
    final ticks = [
      for (final (t, pl) in leerSegmento(_f(dir, 'crudo', '2026-12-08')))
        if (t == TipoRegistro.crudo) ...decodificarBloque(pl).tiemposMs
    ];
    expect(ticks, [hoy.millisecondsSinceEpoch]);
    expect(_tipos(_f(dir, 'crudo', '2026-12-08')), isNot(contains(TipoRegistro.hueco)), reason: 'no es un retroceso del reloj');
  });

  test('leerSerie salta un registro con CRC válido y contenido dañado (RangeError)', () async {
    final a = Almacen(dir, reloj: () => DateTime(2026, 12, 8, 10, 5));
    _llenar(a, DateTime(2026, 12, 8, 10, 0), 30);
    a.cerrar();
    final o = BytesBuilder();
    for (final v in [1, 1, 200]) {
      escribirVarint(o, v); // un tick, una columna, nombre de 200 bytes que no están
    }
    final malo = ZLibCodec().encode(o.toBytes());
    expect(() => decodificarBloque(Uint8List.fromList(malo)), throwsA(isA<RangeError>()));
    final e = EscritorSegmento(_f(dir, 'crudo', '2026-12-08'), nivel: 0)..agregar(TipoRegistro.crudo, malo);
    e.cerrar();
    final s = await leerSerie(dir, 'cpu', Periodo.hora1, ahora: DateTime(2026, 12, 8, 10, 5));
    expect(s.length, 30);
  });

  test('los scripts de prueba fijan MONITOR_DATOS en la carpeta temporal', () {
    for (final s in ['probar_ventana', 'probar_bandeja', 'probar_avisos', 'medir_oculta']) {
      expect(File('tool/$s.ps1').readAsStringSync(), contains("Environment['MONITOR_DATOS']"), reason: s);
    }
  });
}
