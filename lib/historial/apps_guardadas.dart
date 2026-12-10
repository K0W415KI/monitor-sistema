// Apps tal como las guarda el historial crudo (contrato de reproducción en `Almacen`), compartido por quien escribe
// (Almacen), por el motor en vivo (para atribuir sólo con lo que se guarda) y por la reproducción (para dar lo mismo).
//
// - [SelectorApps] decide qué filas de apps se guardan en cada tick (instantánea por minuto, top de CPU, cambios de
//   memoria) y es el mismo código en vivo y al escribir.
// - [guardada] cuantiza una app igual que el codec del bloque (CPU 0,1 %, privados en MB enteros, duros 0,01/s, E/S con
//   dos cifras en KB/s con 0,1) y [VistaApps] reconstruye la vista con arrastre que ve la reproducción.
// - [reproducirCrudo] arma esa misma vista leyendo un archivo crudo.
import 'dart:io';

import '../inteligencia/umbrales.dart';
import '../modelo.dart';
import 'almacen.dart' show cpuTerminada, decodificarEntrada, decodificarHueco, dosCifras, filaInstantanea, filaWs, columnaPrimerPlano;
import 'codec.dart';
import 'segmentos.dart';

const _mb = 1024 * 1024;

double _q(double v, int div) => (v * div).round() / div;

/// Nombre que se guarda: la imagen de la clave (minúsculas, sin `.exe`).
String nombreDeClave(String clave) {
  final i = clave.indexOf('|');
  return i < 0 ? clave : clave.substring(0, i);
}

/// Valores de una fila guardada (ya cuantizados como los decodifica el codec): CPU %, privados MB, duros/s, E/S KB/s.
typedef FilaGuardada = ({String clave, double cpu, double privMB, double duros, double ioKBs});

double _f(double x) => x.isFinite ? x : 0;

/// Cuantiza los valores de una app como los guarda el crudo (un valor no finito se guarda como 0, igual que `Almacen`).
FilaGuardada guardada(String clave, double cpu, int privBytes, double duros, double ioBytesSeg) => (
      clave: clave,
      cpu: _q(_f(cpu), 10),
      privMB: (privBytes / _mb).roundToDouble(),
      duros: _q(_f(duros), 100),
      ioKBs: _q(dosCifras(_f(ioBytesSeg) / 1024), 10),
    );

/// Elige qué apps del tick se guardan. Genérico sobre la fila del lector (`List`) o la `App` ya armada.
class SelectorApps<T> {
  SelectorApps({required this.clave, required this.cpu, required this.privBytes});
  final String Function(T) clave;
  final double Function(T) cpu;
  final int Function(T) privBytes;

  /// Último privado guardado de cada app (por clave), para guardar también las que cambiaron mucho de memoria. Se
  /// borra la entrada cuando la app termina o falta en una instantánea.
  final _privGuardada = <String, double>{};
  int? _minutoInstantanea;

  int get recordadas => _privGuardada.length;

  /// La próxima selección es instantánea (tras un hueco o al arrancar).
  void hueco() => _minutoInstantanea = null;

  /// Apps de un tick que se guardan: una vez por minuto (y la primera tras un hueco) todas; si no, las
  /// [U.appsTopHistorial] de más CPU y las que cambiaron de privados en [U.cambioPrivHistorialMB] o más desde su última
  /// fila guardada (o que todavía no tienen ninguna). [apps] ya viene ordenada por CPU descendente.
  (List<T>, bool) seleccionar(int t, List<T> apps, List<String> fin) {
    final minuto = t ~/ 60000;
    // Sin apps (falló la lectura de procesos) no hay instantánea: no se marca ni se gasta la del minuto.
    final instantanea = apps.isNotEmpty && _minutoInstantanea != minuto;
    if (instantanea) {
      _minutoInstantanea = minuto;
      final presentes = {for (final a in apps) clave(a)};
      _privGuardada.removeWhere((k, _) => !presentes.contains(k));
    }
    final out = <T>[];
    for (var i = 0; i < apps.length; i++) {
      final a = apps[i];
      final c = clave(a);
      final priv = privBytes(a) / _mb;
      final ant = _privGuardada[c];
      if (instantanea || i < U.appsTopHistorial || ant == null || (priv - ant).abs() >= U.cambioPrivHistorialMB) {
        _privGuardada[c] = priv;
        out.add(a);
      }
    }
    for (final c in fin) {
      _privGuardada.remove(c);
    }
    return (out, instantanea);
  }
}

/// Lo que se sabe de una app en la vista reproducible.
class _EnVista {
  FilaGuardada f;
  double? wsMB;
  _EnVista(this.f);
}

/// Vista de apps con arrastre: cada app conserva su última fila guardada hasta la próxima, una instantánea que no la
/// trae, una marca de terminada o un hueco. Da las `App` que ve el motor, en vivo y al reprocesar.
class VistaApps {
  final _v = <String, _EnVista>{};

  /// Padre actual de cada app según el diccionario del archivo del día (alta y cambios de padre).
  final _padres = <String, String?>{};
  String? _dia;

  void hueco() => _v.clear();

  /// Cambio de archivo (día): el diccionario empieza de cero.
  void nuevoDia(String dia) {
    if (dia == _dia) return;
    _dia = dia;
    _padres.clear();
  }

  /// Padre de [clave] desde ahora (`Almacen` registra el alta y cada cambio cuando la guarda o está en primer plano).
  void padre(String clave, String? padre) => _padres[clave] = padre;

  void tick({required bool instantanea, required List<FilaGuardada> filas, Map<String, double> ws = const {}, List<String> terminadas = const []}) {
    if (instantanea) {
      final presentes = {for (final f in filas) f.clave};
      _v.removeWhere((k, _) => !presentes.contains(k));
    }
    for (final f in filas) {
      final e = _v[f.clave];
      e == null ? _v[f.clave] = _EnVista(f) : e.f = f;
    }
    ws.forEach((k, w) => _v[k]?.wsMB = w);
    for (final c in terminadas) {
      _v.remove(c);
    }
  }

  /// Apps de la vista, con [primerPlano] (clave) y los procesos que se conozcan (sólo para mostrar; no se guardan).
  List<App> apps({String? primerPlano, Map<String, int> procesos = const {}}) => [
        for (final MapEntry(key: c, value: e) in _v.entries)
          App(
            clave: c,
            nombre: nombreDeClave(c),
            padre: _padres[c],
            procesos: procesos[c] ?? 0,
            privBytes: (e.f.privMB * _mb).round(),
            wsPrivBytes: ((e.wsMB ?? e.f.privMB) * _mb).round(),
            cpuPct: e.f.cpu,
            fallosDurosSeg: e.f.duros,
            fallosBlandosSeg: 0,
            ioBytesSeg: e.f.ioKBs * 1024,
            cpuSeg: 0,
            primerPlano: c == primerPlano,
          ),
      ];
}

String _diaDe(DateTime t) => '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

/// En vivo: lo mismo que guarda `Almacen` (selección, cuantización, arrastre, huecos) para las apps de la muestra.
class AppsComoGuardadas {
  final _sel = SelectorApps<App>(clave: (a) => a.clave, cpu: (a) => a.cpuPct.isFinite ? a.cpuPct : 0, privBytes: (a) => a.privBytes);
  final vista = VistaApps();
  int? _ultimoT;
  List<App> _ultimas = const [];

  /// La muestra con las apps de la vista guardada. Repetidas o un retroceso chico (que `Almacen` descarta) dan la
  /// vista anterior.
  Muestra aplicar(Muestra m) {
    final t = m.hora.millisecondsSinceEpoch;
    final ant = _ultimoT;
    if (ant != null && t <= ant && ant - t <= U.huecoHistorial.inMilliseconds) return m.conApps(_ultimas);
    if (ant != null && (t < ant || t - ant > U.huecoHistorial.inMilliseconds)) {
      _sel.hueco();
      vista.hueco();
    }
    _ultimoT = t;
    vista.nuevoDia(_diaDe(m.hora));
    final ordenadas = [...m.apps]..sort((a, b) => (b.cpuPct.isFinite ? b.cpuPct : 0).compareTo(a.cpuPct.isFinite ? a.cpuPct : 0));
    final (elegidas, instantanea) = _sel.seleccionar(t, ordenadas, m.appsFin);
    final filas = <FilaGuardada>[];
    for (final a in elegidas) {
      filas.add(guardada(a.clave, a.cpuPct, a.privBytes, a.fallosDurosSeg, a.ioBytesSeg));
      vista.padre(a.clave, a.padre);
    }
    String? pp;
    for (final a in m.apps) {
      if (a.primerPlano) {
        pp = a.clave;
        vista.padre(a.clave, a.padre);
        break;
      }
    }
    vista.tick(
      instantanea: instantanea,
      filas: filas,
      ws: instantanea ? {for (final a in elegidas) a.clave: (a.wsPrivBytes / _mb).roundToDouble()} : const {},
      terminadas: m.appsFin,
    );
    return m.conApps(_ultimas = vista.apps(primerPlano: pp, procesos: {for (final a in m.apps) a.clave: a.procesos}), fin: m.appsFin);
  }
}

/// Un tick reproducido del crudo: hora y apps de la vista.
typedef TickApps = ({DateTime t, List<App> apps});

/// Un tick del crudo: hora, valores de las columnas con dato (salvo el primer plano), apps de la vista y claves de las
/// apps que terminaron en el tick.
typedef TickCrudo = ({DateTime t, Map<String, double> valores, List<App> apps, List<String> fin});

/// Reproduce las apps de un archivo crudo, tick por tick, con la misma vista que arma el motor en vivo.
List<TickApps> reproducirCrudo(File f) => [for (final x in recorrerCrudo(f)) (t: x.t, apps: x.apps)];

/// Recorre un archivo crudo tick por tick: columnas y apps con la vista que arma el motor en vivo. Con [vista] se sigue
/// la de los archivos anteriores (el replay de varios días, como la vista en vivo, que no se vacía a medianoche).
Iterable<TickCrudo> recorrerCrudo(File f, {VistaApps? vista}) sync* {
  final dic = <int, String>{};
  final v = vista ?? VistaApps();
  // Cambios de padre (hora, clave, padre) que valen desde un tick del bloque que sigue.
  final cambios = <(int, String, String?)>[];
  v.nuevoDia(f.path);
  for (final (tipo, pl) in leerSegmento(f)) {
    if (tipo == TipoRegistro.diccionario) {
      final (id, clave, _, padre, desde) = decodificarEntrada(pl);
      dic[id] = clave;
      desde == null ? v.padre(clave, padre) : cambios.add((desde, clave, padre));
    } else if (tipo == TipoRegistro.hueco) {
      decodificarHueco(pl);
      v.hueco();
    } else if (tipo == TipoRegistro.crudo) {
      final b = decodificarBloque(pl);
      final colPp = b.columnas.indexWhere((c) => c.nombre == columnaPrimerPlano);
      for (var i = 0; i < b.tiemposMs.length; i++) {
        while (cambios.isNotEmpty && cambios.first.$1 <= b.tiemposMs[i]) {
          final (_, c, p) = cambios.removeAt(0);
          v.padre(c, p);
        }
        final rows = b.apps[i];
        final instantanea = rows.isNotEmpty && rows.first[0] == filaInstantanea[0];
        final filas = <FilaGuardada>[];
        final ws = <String, double>{};
        final fin = <String>[];
        for (final r in rows) {
          final id = r[0].toInt();
          if (id == filaInstantanea[0]) continue;
          if (id == filaWs) {
            final c = dic[r[1].round()];
            if (c != null) ws[c] = r[2].toDouble();
            continue;
          }
          final c = dic[id];
          if (c == null) continue;
          if (r[1] == cpuTerminada) {
            fin.add(c);
            continue;
          }
          filas.add((clave: c, cpu: r[1].toDouble(), privMB: r[2].toDouble(), duros: r[3].toDouble(), ioKBs: r[4].toDouble()));
        }
        v.tick(instantanea: instantanea, filas: filas, ws: ws, terminadas: fin);
        final ppId = colPp < 0 ? null : b.valores[colPp][i];
        final valores = <String, double>{};
        for (var k = 0; k < b.columnas.length; k++) {
          final x = b.valores[k][i];
          if (x != null && k != colPp) valores[b.columnas[k].nombre] = x;
        }
        yield (
          t: DateTime.fromMillisecondsSinceEpoch(b.tiemposMs[i]),
          valores: valores,
          apps: v.apps(primerPlano: ppId == null ? null : dic[ppId.round()]),
          fin: fin,
        );
      }
    }
  }
}
