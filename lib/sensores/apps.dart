// Agrupa procesos por aplicación con identidad (pid, hora de creación): el PID solo se reutiliza.
// Nunca se leen líneas de comandos ni títulos de ventana.
import 'dart:convert';

import '../inteligencia/umbrales.dart';
import '../modelo.dart';
import '../nativo.dart' show Proc, rutaImagen;

/// FNV-1a de 64 bits sobre los bytes UTF-8 (la aritmética de Dart envuelve en 64 bits).
int fnv1a64(String s) {
  var h = 0xcbf29ce484222325;
  for (final b in utf8.encode(s)) {
    h ^= b;
    h *= 0x100000001b3;
  }
  return h;
}

/// 8 dígitos hexadecimales: los 64 bits se pliegan en 32.
String hex8(int h) => (((h >>> 32) ^ h) & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');

final _prohibidos = RegExp(r'[\\:|]');

/// Identidad estable de una app: imagen en minúsculas + huella de la ruta (sin `\` ni `:`).
String claveApp(String imagen, String? ruta) {
  final img = imagen.toLowerCase().replaceAll(_prohibidos, '_');
  return '$img|${hex8(fnv1a64((ruta ?? '').toLowerCase()))}';
}

class _Vivo {
  final String clave;
  final DateTime visto;
  final int creado;
  int cpu, fallosDuros, fallos, io, privados, pico;
  Duration observado = Duration.zero;
  _Vivo(this.clave, this.visto, this.creado, this.cpu, this.fallosDuros, this.fallos, this.io, this.privados) : pico = privados;
}

class _Grupo {
  final String clave, nombre;
  int procesos = 0, priv = 0, wsPriv = 0, dCpu = 0, dDuros = 0, dBlandos = 0, dIo = 0;
  bool primerPlano = false;
  Proc? masViejo;
  _Grupo(this.clave, this.nombre);
}

class Agrupador {
  Agrupador({this.rutaDe = rutaImagen, required this.nucleos, this.reloj = DateTime.now});

  final String? Function(int pid) rutaDe;
  final int nucleos;
  final DateTime Function() reloj;
  final _vivos = <(int, int), _Vivo>{};

  /// Claves de las apps con algún proceso vivo en el último [agrupar] (todas, no sólo las del top-K).
  Set<String> _clavesVivas = {};

  /// Apps cuyo último proceso terminó en el último [agrupar]: tenían algún proceso vivo en el anterior y ya no tienen
  /// ninguno. Salir del top-K no cuenta.
  List<String> terminadas = const [];

  /// Clave de la app del proceso en primer plano del último [agrupar], aunque no entre en el top-K; null si no hay o no se
  /// pudo leer.
  String? claveAdelante;

  /// Procesos con identidad conocida (ruta y contadores): se purga con los que desaparecen.
  int get tamCache => _vivos.length;

  /// Tiempo de los ticks sin procesos (lectura fallida): se suma al intervalo del próximo tick con procesos, porque sus
  /// deltas cubren también ese tiempo.
  Duration _dtPendiente = Duration.zero;

  (List<App>, List<EventoProc>) agrupar(List<Proc> procs, Duration dt, {int? pidPrimerPlano}) {
    terminadas = const []; // si algo lanza más abajo, no queda la lista del tick anterior
    claveAdelante = null;
    if (procs.isEmpty) {
      // Falló la lectura de procesos (una máquina viva siempre tiene alguno): se conserva el estado anterior; nada
      // terminó ni desapareció por eso.
      _dtPendiente += dt;
      return (const <App>[], const <EventoProc>[]);
    }
    dt += _dtPendiente;
    _dtPendiente = Duration.zero;
    final ahora = reloj();
    final seg = dt.inMicroseconds / 1e6, dt100 = dt.inMicroseconds * 10;
    final grupos = <String, _Grupo>{};
    final porPid = <int, Proc>{};
    final claveDe = <(int, int), String>{};
    final presentes = <(int, int)>{};

    for (final p in procs) {
      if (p.pid == 0) continue;
      porPid[p.pid] = p;
      final id = (p.pid, p.creado);
      presentes.add(id);
      var v = _vivos[id];
      final io = p.ioLeido + p.ioEscrito + p.ioOtro;
      var dCpu = 0, dDuros = 0, dBlandos = 0, dIo = 0;
      if (v == null) {
        v = _Vivo(claveApp(p.nombre, rutaDe(p.pid)), ahora, p.creado, p.cpu100ns, p.fallosDuros, p.fallos, io, p.privados);
        _vivos[id] = v;
      } else {
        // Mismo (pid, creado) en el tick anterior: recién ahí hay delta; nunca negativo.
        dCpu = _pos(p.cpu100ns - v.cpu);
        dDuros = _pos(p.fallosDuros - v.fallosDuros);
        dBlandos = _pos((p.fallos - p.fallosDuros) - (v.fallos - v.fallosDuros));
        dIo = _pos(io - v.io);
        v.observado += dt;
        v.cpu = p.cpu100ns;
        v.fallosDuros = p.fallosDuros;
        v.fallos = p.fallos;
        v.io = io;
        v.privados = p.privados;
        if (p.privados > v.pico) v.pico = p.privados;
      }
      claveDe[id] = v.clave;
      final g = grupos.putIfAbsent(v.clave, () => _Grupo(v!.clave, p.nombre));
      g.procesos++;
      g.priv += p.privados;
      g.wsPriv += p.wsPrivado;
      g.dCpu += dCpu;
      g.dDuros += dDuros;
      g.dBlandos += dBlandos;
      g.dIo += dIo;
      if (pidPrimerPlano != null && p.pid == pidPrimerPlano) {
        g.primerPlano = true;
        claveAdelante = v.clave;
      }
      final m = g.masViejo;
      if (m == null || p.creado < m.creado) g.masViejo = p;
    }

    // Procesos que desaparecieron: eventos si vivieron poco, y se libera su entrada.
    final eventos = <EventoProc>[];
    for (final id in _vivos.keys.where((k) => !presentes.contains(k)).toList()) {
      final v = _vivos.remove(id)!;
      final desdeCreado = _desdeFiletime(v.creado);
      final plausible = desdeCreado != null && !desdeCreado.isAfter(ahora);
      final inicio = plausible ? desdeCreado : v.visto;
      final vida = plausible ? ahora.difference(desdeCreado) : v.observado;
      if (vida < U.vidaCorta) eventos.add(EventoProc(v.clave, inicio, ahora, v.cpu / 1e7, v.pico));
    }

    terminadas = [for (final c in _clavesVivas) if (!grupos.containsKey(c)) c];
    _clavesVivas = grupos.keys.toSet();

    double pct(int d) => dt100 <= 0 ? 0 : d / (dt100 * nucleos) * 100;
    double porSeg(int d) => seg <= 0 ? 0 : d / seg;
    final todas = <_Grupo, App>{};
    for (final g in grupos.values) {
      String? padre;
      final h = g.masViejo!;
      final pp = porPid[h.ppid];
      if (pp != null && pp.pid != h.pid && pp.creado < h.creado) {
        final cp = claveDe[(pp.pid, pp.creado)];
        if (cp != null && cp != g.clave) padre = grupos[cp]?.nombre;
      }
      todas[g] = App(
        clave: g.clave,
        nombre: g.nombre,
        padre: padre,
        procesos: g.procesos,
        privBytes: g.priv,
        wsPrivBytes: g.wsPriv,
        cpuPct: pct(g.dCpu),
        fallosDurosSeg: porSeg(g.dDuros),
        fallosBlandosSeg: porSeg(g.dBlandos),
        ioBytesSeg: porSeg(g.dIo),
        cpuSeg: g.dCpu / 1e7,
        primerPlano: g.primerPlano,
      );
    }

    return (_topK(todas), eventos);
  }

  static int _pos(int x) => x < 0 ? 0 : x;

  static DateTime? _desdeFiletime(int t) {
    if (t <= 0) return null;
    const epoca = 116444736000000000; // 1601 -> 1970 en 100 ns
    final us = (t - epoca) ~/ 10;
    return us < 0 ? null : DateTime.fromMicrosecondsSinceEpoch(us);
  }

  /// Unión de los mejores por CPU, privados, fallos duros e I/O; el reparto es por turnos para respetar el tope.
  static List<App> _topK(Map<_Grupo, App> todas) {
    final apps = todas.values.toList();
    if (apps.length <= U.maxApps) return apps..sort((a, b) => b.cpuPct.compareTo(a.cpuPct));
    List<App> top(num Function(App) f, int k, {bool soloPositivos = false}) {
      final l = [for (final a in apps) if (!soloPositivos || f(a) > 0) a]..sort((a, b) => f(b).compareTo(f(a)));
      return l.take(k).toList();
    }

    final listas = [
      top((a) => a.cpuPct, U.topKCpu, soloPositivos: true),
      top((a) => a.privBytes, U.topKPriv),
      top((a) => a.fallosDurosSeg, U.topKDuros, soloPositivos: true),
      top((a) => a.ioBytesSeg, U.topKIo, soloPositivos: true),
    ];
    final elegidas = <String, App>{};
    for (var i = 0; elegidas.length < U.maxApps; i++) {
      var hubo = false;
      for (final l in listas) {
        if (i < l.length) {
          hubo = true;
          if (elegidas.length < U.maxApps) elegidas.putIfAbsent(l[i].clave, () => l[i]);
        }
      }
      if (!hubo) break;
    }
    return elegidas.values.toList()..sort((a, b) => b.cpuPct.compareTo(a.cpuPct));
  }
}
