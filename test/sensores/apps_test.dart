import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/nativo.dart';
import 'package:monitor_sistema/sensores/apps.dart';

const _s = 10000000; // 1 s en 100 ns
const _base = 133000000000000000; // FILETIME de un instante cualquiera (2022)

Proc _p(int pid, String n, {int creado = _base, int cpu = 0, int ppid = 0, int priv = 0, int duros = 0, int fallos = 0, int io = 0}) =>
    Proc(pid: pid, nombre: n, cpu100ns: cpu, workingSet: priv * 2, ppid: ppid, creado: creado, privados: priv, fallosDuros: duros, fallos: fallos, ioLeido: io);

String? _ruta(int pid) => pid >= 1000 ? r'C:\otra\chrome.exe' : r'C:\Program Files\chrome.exe';

DateTime _ft(int t) => DateTime.fromMicrosecondsSinceEpoch((t - 116444736000000000) ~/ 10);

void main() {
  const dt = Duration(seconds: 2);

  test('dos procesos con la misma ruta forman una app y suman CPU', () {
    final a = Agrupador(rutaDe: (_) => r'C:\x\chrome.exe', nucleos: 4);
    a.agrupar([_p(1, 'chrome', cpu: 0, priv: 100), _p(2, 'chrome', cpu: 0, priv: 50)], dt);
    final (apps, _) = a.agrupar([_p(1, 'chrome', cpu: 2 * _s, priv: 100), _p(2, 'chrome', cpu: 2 * _s, priv: 50)], dt);
    expect(apps, hasLength(1));
    expect(apps.single.procesos, 2);
    expect(apps.single.privBytes, 150);
    expect(apps.single.cpuPct, closeTo(4 / (2 * 4) * 100, 1e-9));
  });

  test('mismo nombre con rutas distintas son dos claves', () {
    final a = Agrupador(rutaDe: _ruta, nucleos: 2);
    final (apps, _) = a.agrupar([_p(1, 'chrome'), _p(1000, 'chrome')], dt);
    expect(apps.map((x) => x.clave).toSet(), hasLength(2));
  });

  test('PID reutilizado con otro creado no da delta negativo', () {
    final a = Agrupador(rutaDe: (_) => null, nucleos: 2);
    a.agrupar([_p(7, 'x', cpu: 100 * _s)], dt);
    final (apps, _) = a.agrupar([_p(7, 'x', creado: _base + 5, cpu: 1 * _s)], dt);
    expect(apps.single.cpuPct, greaterThanOrEqualTo(0));
    expect(apps.single.cpuPct, 0);
  });

  test('padre creado después del hijo no es válido; el válido sí', () {
    final a = Agrupador(rutaDe: (_) => null, nucleos: 2);
    final (malo, _) = a.agrupar([_p(1, 'padre', creado: _base + 100), _p(2, 'hijo', creado: _base, ppid: 1)], dt);
    expect(malo.firstWhere((x) => x.nombre == 'hijo').padre, isNull);
    final b = Agrupador(rutaDe: (_) => null, nucleos: 2);
    final (bueno, _) = b.agrupar([_p(1, 'padre', creado: _base), _p(2, 'hijo', creado: _base + 100, ppid: 1)], dt);
    expect(bueno.firstWhere((x) => x.nombre == 'hijo').padre, 'padre');
  });

  test('un proceso que vive 10 s genera un EventoProc con su CPU', () {
    var ahora = _ft(_base).add(const Duration(seconds: 10));
    final a = Agrupador(rutaDe: (_) => null, nucleos: 2, reloj: () => ahora);
    a.agrupar([_p(5, 'corto', cpu: 3 * _s, priv: 10), _p(9, 'sigue')], dt);
    a.agrupar([_p(5, 'corto', cpu: 5 * _s, priv: 80), _p(9, 'sigue')], dt);
    final (_, ev) = a.agrupar([_p(9, 'sigue')], dt); // una lista vacía es una lectura fallida, no «terminaron todos»
    expect(ev, hasLength(1));
    expect(ev.single.cpuSeg, closeTo(5, 1e-9));
    expect(ev.single.picoPrivBytes, 80);
    expect(ev.single.fin.difference(ev.single.inicio), const Duration(seconds: 10));
  });

  test('un proceso que vivió más de 30 s no genera evento', () {
    final ahora = _ft(_base).add(const Duration(minutes: 5));
    final a = Agrupador(rutaDe: (_) => null, nucleos: 2, reloj: () => ahora);
    a.agrupar([_p(5, 'largo'), _p(9, 'sigue')], dt);
    expect(a.agrupar([_p(9, 'sigue')], dt).$2, isEmpty);
    expect(a.tamCache, 1); // sí se purgó
  });

  test('5000 procesos cortos en 100 ticks no inflan la caché', () {
    final a = Agrupador(rutaDe: (_) => r'C:\a.exe', nucleos: 2);
    var pid = 100;
    for (var t = 0; t < 100; t++) {
      a.agrupar([_p(1, 'fijo'), for (var i = 0; i < 50; i++) _p(pid++, 'corto', creado: _base + pid)], dt);
    }
    expect(pid - 100, 5000);
    expect(a.tamCache, lessThanOrEqualTo(51));
  });

  test('con 300 procesos salen como mucho 40 apps', () {
    final a = Agrupador(rutaDe: (_) => null, nucleos: 2);
    List<Proc> tick(int k) => [for (var i = 1; i <= 300; i++) _p(i, 'app$i', cpu: k * i * _s, priv: i * 1000, duros: k * (300 - i), io: k * i * 10)];
    a.agrupar(tick(0), dt);
    final (apps, _) = a.agrupar(tick(1), dt);
    expect(apps.length, lessThanOrEqualTo(40));
    expect(apps, isNotEmpty);
  });

  test('claveAdelante: la app del proceso en primer plano aunque no entre en el top-K; null si no está o falló la lectura', () {
    final a = Agrupador(rutaDe: (pid) => 'C:\\x\\$pid.exe', nucleos: 4);
    // 300 apps con más memoria que la de adelante: queda afuera de la lista.
    final procs = [for (var i = 1; i <= 300; i++) _p(i, 'app$i', priv: 1000 + i), _p(999, 'adelante')];
    final (apps, _) = a.agrupar(procs, dt, pidPrimerPlano: 999);
    expect(apps.any((x) => x.primerPlano), isFalse);
    expect(a.claveAdelante, claveApp('adelante', r'C:\x\999.exe'));
    a.agrupar(procs, dt, pidPrimerPlano: 5000);
    expect(a.claveAdelante, isNull);
    a.agrupar(procs, dt, pidPrimerPlano: 999);
    a.agrupar(const [], dt, pidPrimerPlano: 999);
    expect(a.claveAdelante, isNull);
    a.agrupar(procs, dt, pidPrimerPlano: 999);
    a.agrupar(procs, dt);
    expect(a.claveAdelante, isNull);
  });

  test('terminadas: sólo las apps cuyo último proceso terminó, no las que salen del top-K', () {
    final a = Agrupador(rutaDe: (_) => null, nucleos: 2);
    a.agrupar([_p(1, 'editor'), _p(2, 'editor'), _p(3, 'juego')], dt);
    expect(a.terminadas, isEmpty);
    a.agrupar([_p(1, 'editor'), _p(3, 'juego')], dt); // a editor le queda un proceso
    expect(a.terminadas, isEmpty);
    a.agrupar([_p(3, 'juego')], dt);
    expect(a.terminadas, [claveApp('editor', null)]);
    a.agrupar([_p(3, 'juego')], dt);
    expect(a.terminadas, isEmpty); // una sola vez
    // 300 apps distintas: la mayoría no entra en el top-K, pero siguen vivas.
    final muchas = [for (var i = 0; i < 300; i++) _p(100 + i, 'app$i', cpu: i * _s)];
    a.agrupar(muchas, dt);
    final (apps, _) = a.agrupar([for (final p in muchas) _p(p.pid, p.nombre, cpu: p.cpu100ns + (p.pid % 7) * _s)], dt);
    expect(apps.length, lessThan(300));
    expect(a.terminadas, isEmpty);
  });

  test('un tick sin procesos (falló la lectura) no borra el estado ni marca terminadas', () {
    final a = Agrupador(rutaDe: (_) => null, nucleos: 1);
    a.agrupar([_p(1, 'editor', cpu: 0), _p(2, 'juego', cpu: 0)], dt);
    final (apps, eventos) = a.agrupar(const [], dt);
    expect(apps, isEmpty);
    expect(eventos, isEmpty);
    expect(a.terminadas, isEmpty);
    expect(a.tamCache, 2);
    // El tick siguiente sigue con los contadores de antes: hay delta sobre los 4 s y nada terminó.
    final (otra, _) = a.agrupar([_p(1, 'editor', cpu: 2 * _s), _p(2, 'juego', cpu: 0)], dt);
    expect(a.terminadas, isEmpty);
    expect(otra.firstWhere((x) => x.nombre == 'editor').cpuPct, closeTo(50, 1e-9));
    a.agrupar([_p(2, 'juego', cpu: 0)], dt);
    expect(a.terminadas, [claveApp('editor', null)]);
  });

  test('la clave no contiene \\ ni :', () {
    final k = claveApp('Chrome', r'C:\Program Files\Google\chrome.exe');
    expect(k, isNot(contains(r'\')));
    expect(k, isNot(contains(':')));
    expect(k, matches(RegExp(r'^chrome\|[0-9a-f]{8}$')));
    expect(claveApp('a', 'X'), claveApp('a', 'x'));
  });

  test('fallos blandos, I/O y privados (no working set)', () {
    final a = Agrupador(rutaDe: (_) => null, nucleos: 1);
    a.agrupar([_p(1, 'a', priv: 1000, duros: 0, fallos: 0, io: 0)], dt);
    final (apps, _) = a.agrupar([_p(1, 'a', priv: 1000, duros: 10, fallos: 110, io: 400)], dt);
    expect(apps.single.fallosDurosSeg, 5);
    expect(apps.single.fallosBlandosSeg, 50);
    expect(apps.single.ioBytesSeg, 200);
    expect(apps.single.privBytes, 1000);
  });

  test('App y EventoProc ida y vuelta por toList/fromList', () {
    final x = App(clave: 'a|0', nombre: 'a', padre: 'p', procesos: 2, privBytes: 3, wsPrivBytes: 4, cpuPct: 1.5, fallosDurosSeg: 2, fallosBlandosSeg: 3, ioBytesSeg: 4, cpuSeg: 5, primerPlano: true);
    final y = App.fromList(x.toList());
    expect((y.clave, y.padre, y.procesos, y.cpuPct, y.primerPlano), ('a|0', 'p', 2, 1.5, true));
    final e = EventoProc('a|0', DateTime.fromMillisecondsSinceEpoch(1000), DateTime.fromMillisecondsSinceEpoch(2000), 1.5, 9);
    expect(EventoProc.fromList(e.toList()).picoPrivBytes, 9);
  });

  test('nativo: procesos() devuelve el propio PID con creado y privados', () {
    final todos = procesos();
    final yo = todos.firstWhere((p) => p.pid == pid);
    expect(yo.ppid == 0 || todos.any((p) => p.pid == yo.ppid), isTrue);
    expect(yo.fallos, greaterThanOrEqualTo(yo.fallosDuros));
    expect(yo.creado, greaterThan(0));
    expect(yo.privados, greaterThan(0));
    expect(yo.ppid, greaterThan(0));
    final rss = ProcessInfo.currentRss;
    expect(yo.wsPrivado, inInclusiveRange(rss ~/ 20, rss * 2));
    expect(yo.privados, inInclusiveRange(rss ~/ 20, rss * 20));
    expect(yo.ioLeido + yo.ioEscrito + yo.ioOtro, greaterThan(0));
    expect(yo.sesion, greaterThanOrEqualTo(0));
    expect(rutaImagen(pid), isNotNull);
    expect(segundosSinEntrada(), greaterThanOrEqualTo(0));
    pidPrimerPlano();
    pantallaCompletaActiva();
  });
}
