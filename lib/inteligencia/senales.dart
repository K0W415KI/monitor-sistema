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
      presion: m.presion,
    );
  }
}
