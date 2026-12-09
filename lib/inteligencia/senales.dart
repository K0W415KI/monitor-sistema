import '../modelo.dart';
import 'estadistica.dart';
import 'umbrales.dart';

/// Señales derivadas de memoria, CPU y thrashing sobre una ventana de muestras.
class Senales {
  /// Null si el total es <= 0 (sin dato): los consumidores lo tratan como «sin dato», no como 0.
  final double? commitRatio, availRatio;
  final double hardRate, softRate, compGrowth, memStall, colaPorCpu, cpuP90;
  final bool saturacionCpu;
  final int nucleosSaturados;

  /// R_i = S / L_i por app con fallos duros en la ventana (> 1: espera páginas más de lo que computa).
  final Map<String, double> rPorApp;

  /// Apps con working set privado en baja y fallos blandos sobre su mediana.
  final Set<String> churn;
  final Presion presion;
  const Senales({
    required this.commitRatio,
    required this.availRatio,
    required this.hardRate,
    required this.softRate,
    required this.compGrowth,
    required this.memStall,
    required this.colaPorCpu,
    required this.cpuP90,
    required this.saturacionCpu,
    required this.nucleosSaturados,
    required this.rPorApp,
    required this.churn,
    required this.presion,
  });
}

class CalculadorSenales {
  final int nucleos;
  final _ventana = <Muestra>[];
  CalculadorSenales({required this.nucleos});

  static double? _finito(double? x) => x == null || x.isNaN || x.isInfinite ? null : x;

  /// Latencia media (s) del disco de C; si falta, la típica de su bus.
  static double latenciaS(Muestra m) {
    final c = m.discos.where((d) => d.letras.contains('C')).firstOrNull ?? m.discos.firstOrNull;
    if (c == null) return U.latenciaOtroBus;
    if (c.latenciaMs != null && c.latenciaMs!.isFinite && c.latenciaMs! > 0) return c.latenciaMs! / 1000;
    return U.latenciaPorBus[c.bus] ?? U.latenciaOtroBus;
  }

  Senales calcular(Muestra m) {
    _ventana.add(m);
    if (_ventana.length > U.ventanaSenales) _ventana.removeAt(0);
    final v = _ventana;
    final t0 = v.first.hora.millisecondsSinceEpoch;
    final tiempos = [for (final x in v) (x.hora.millisecondsSinceEpoch - t0) / 1000];
    final comp = theilSen(tiempos, [for (final x in v) x.comprimidaBytes.toDouble()]).pendiente;

    final s = latenciaS(m);
    final hard = _finito(m.hardRate) ?? 0;
    final cola = mediana([for (final x in v) if (_finito(x.cola) != null) x.cola!]);
    final colaCpu = nucleos > 0 ? cola / nucleos : 0.0;
    final p90 = percentil([for (final x in v) if (x.cpu.isFinite) x.cpu], 0.9);

    return Senales(
      commitRatio: m.comTotal <= 0 ? null : _finito(m.comUsada / m.comTotal),
      availRatio: m.ramTotal <= 0 ? null : _finito((m.ramTotal - m.ramUsada) / m.ramTotal),
      hardRate: hard,
      softRate: _finito(m.softRate) ?? 0,
      compGrowth: comp,
      memStall: (hard * s).clamp(0.0, 1.0),
      colaPorCpu: colaCpu,
      cpuP90: p90,
      saturacionCpu: colaCpu > U.colaPorCpuSatura && p90 > U.cpuP90Satura,
      nucleosSaturados: mediana([for (final x in v) x.nucleosSaturados.toDouble()]).round(),
      rPorApp: rPorAppDe(v, s),
      churn: _churn(v),
      presion: m.presion,
    );
  }

  /// L_i = Σ CPU_i / Σ fallos duros_i en la ventana (los valores de App son por intervalo); R_i = S / L_i.
  static Map<String, double> rPorAppDe(List<Muestra> v, double s) {
    if (!s.isFinite || s < 0) s = 0; // latencia no válida: sin espera medible
    final cpu = <String, double>{}, duros = <String, double>{};
    for (var i = 0; i < v.length; i++) {
      // dt real entre muestras (Muestra.hora); la primera de la ventana no tiene anterior y usa los 2 s nominales.
      // Una muestra duplicada o fuera de orden (dt <= 0) no aporta: no hay intervalo que medir, y por diseño se descartan
      // también sus contadores (cpuSeg y fallos de esa muestra). Un hueco largo (suspensión) se topa en 3600 s.
      final dtCrudo = i == 0 ? U.intervaloDefecto : v[i].hora.difference(v[i - 1].hora).inMilliseconds / 1000;
      if (dtCrudo <= 0) continue;
      final dt = dtCrudo > 3600 ? 3600.0 : dtCrudo;
      for (final a in v[i].apps) {
        if (!a.cpuSeg.isFinite || !a.fallosDurosSeg.isFinite) continue;
        cpu[a.clave] = (cpu[a.clave] ?? 0) + a.cpuSeg;
        duros[a.clave] = (duros[a.clave] ?? 0) + a.fallosDurosSeg * dt;
      }
    }
    final r = <String, double>{};
    duros.forEach((k, d) {
      if (d <= 0) return;
      final c = cpu[k] ?? 0;
      // Sin CPU consumida, L = 0: espera pura (R = rMax) sólo si hay latencia; sin ella no hay espera (R = 0).
      r[k] = c <= 0 ? (s > 0 ? U.rMax : 0.0) : (s / (c / d)).clamp(0.0, U.rMax).toDouble();
    });
    return r;
  }

  /// Working set privado en baja (último < primero de la ventana) con fallos blandos del último tick sobre su mediana.
  /// Una sola pasada por la ventana, agrupando por clave (antes era apps × ventana × apps).
  static Set<String> _churn(List<Muestra> v) {
    if (v.length < 2) return {};
    final ult = {for (final a in v.last.apps) a.clave: a};
    final primerWs = <String, int>{}, ultimoWs = <String, int>{}, cuantos = <String, int>{};
    final blandos = <String, List<double>>{};
    for (final x in v) {
      for (final b in x.apps) {
        final k = b.clave;
        if (!ult.containsKey(k)) continue;
        primerWs.putIfAbsent(k, () => b.wsPrivBytes);
        ultimoWs[k] = b.wsPrivBytes;
        cuantos[k] = (cuantos[k] ?? 0) + 1;
        if (b.fallosBlandosSeg.isFinite) (blandos[k] ??= []).add(b.fallosBlandosSeg);
      }
    }
    final out = <String>{};
    for (final a in ult.values) {
      final k = a.clave;
      if ((cuantos[k] ?? 0) < 2) continue;
      final bl = blandos[k];
      if (bl == null || bl.isEmpty || !a.fallosBlandosSeg.isFinite) continue;
      if (ultimoWs[k]! < primerWs[k]! && a.fallosBlandosSeg > mediana(bl)) out.add(k);
    }
    return out;
  }
}
