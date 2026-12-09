import '../modelo.dart';
import 'estadistica.dart';
import 'umbrales.dart';

/// Señales derivadas de memoria, CPU y thrashing sobre una ventana de muestras.
class Senales {
  final double commitRatio, availRatio, hardRate, softRate, compGrowth, memStall, colaPorCpu, cpuP90;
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

  /// Latencia media (s) del disco de C; si falta, la típica de su bus.
  static double latenciaS(Muestra m) {
    final c = m.discos.where((d) => d.letras.contains('C')).firstOrNull ?? m.discos.firstOrNull;
    if (c == null) return U.latenciaOtroBus;
    if (c.latenciaMs != null && c.latenciaMs! > 0) return c.latenciaMs! / 1000;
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
    final hard = m.hardRate ?? 0;
    final cola = mediana([for (final x in v) if (x.cola != null) x.cola!]);
    final colaCpu = nucleos > 0 ? cola / nucleos : 0.0;
    final p90 = percentil([for (final x in v) x.cpu], 0.9);

    return Senales(
      commitRatio: m.comTotal == 0 ? 0 : m.comUsada / m.comTotal,
      availRatio: m.ramTotal == 0 ? 0 : (m.ramTotal - m.ramUsada) / m.ramTotal,
      hardRate: hard,
      softRate: m.softRate ?? 0,
      compGrowth: comp,
      memStall: (hard * s).clamp(0.0, 1.0),
      colaPorCpu: colaCpu,
      cpuP90: p90,
      saturacionCpu: colaCpu > U.colaPorCpuSatura && p90 > U.cpuP90Satura,
      nucleosSaturados: mediana([for (final x in v) x.nucleosSaturados.toDouble()]).round(),
      rPorApp: _rPorApp(v, s),
      churn: _churn(v),
      presion: m.presion,
    );
  }

  /// L_i = Σ CPU_i / Σ fallos duros_i en la ventana (los valores de App son por intervalo); R_i = S / L_i.
  static Map<String, double> _rPorApp(List<Muestra> v, double s) {
    final cpu = <String, double>{}, duros = <String, double>{};
    for (var i = 0; i < v.length; i++) {
      // dt real entre muestras (Muestra.hora); la primera de la ventana no tiene anterior y usa los 2 s nominales.
      final dt = i == 0 ? U.intervaloDefecto : (v[i].hora.difference(v[i - 1].hora).inMilliseconds / 1000).clamp(0.001, 3600).toDouble();
      for (final a in v[i].apps) {
        cpu[a.clave] = (cpu[a.clave] ?? 0) + a.cpuSeg;
        duros[a.clave] = (duros[a.clave] ?? 0) + a.fallosDurosSeg * dt;
      }
    }
    final r = <String, double>{};
    duros.forEach((k, d) {
      if (d <= 0) return;
      final c = cpu[k] ?? 0;
      // Sin CPU consumida, L = 0: espera pura; R se acota en U.rMax para que siga siendo finito.
      r[k] = c <= 0 ? U.rMax : (s / (c / d)).clamp(0.0, U.rMax).toDouble();
    });
    return r;
  }

  /// Working set privado en baja (último < primero de la ventana) con fallos blandos del último tick sobre su mediana.
  static Set<String> _churn(List<Muestra> v) {
    if (v.length < 2) return {};
    final ult = {for (final a in v.last.apps) a.clave: a};
    final out = <String>{};
    for (final a in ult.values) {
      final ws = <int>[], blandos = <double>[];
      for (final x in v) {
        for (final b in x.apps) {
          if (b.clave == a.clave) {
            ws.add(b.wsPrivBytes);
            blandos.add(b.fallosBlandosSeg);
          }
        }
      }
      if (ws.length < 2) continue;
      if (ws.last < ws.first && a.fallosBlandosSeg > mediana(blandos)) out.add(a.clave);
    }
    return out;
  }
}
