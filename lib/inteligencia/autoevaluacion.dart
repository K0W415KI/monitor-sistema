// Autoevaluación de las proyecciones (tarea 1.16). La tarea 15 sólo define el resultado que consume `proyectar`: una
// proyección con MASE >= 1 (no le gana a «todo sigue igual») no se muestra. El backtest lo agrega la tarea 16.

class ResultadoEvaluacion {
  const ResultadoEvaluacion({required this.mase, required this.pinball10, required this.pinball90, required this.cobertura, required this.fecha});

  final double mase, pinball10, pinball90, cobertura;
  final DateTime fecha;

  Map<String, Object> toJson() =>
      {'mase': mase, 'pinball10': pinball10, 'pinball90': pinball90, 'cobertura': cobertura, 'fecha': fecha.millisecondsSinceEpoch};
}
