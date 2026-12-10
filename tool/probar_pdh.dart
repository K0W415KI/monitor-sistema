// Imprime la lectura PDH dos veces con un segundo de por medio. Uso: dart run tool/probar_pdh.dart
import 'dart:io';

import 'package:monitor_sistema/sensores/pdh.dart';

void main() {
  final p = Pdh(RutasPdh.todas)..recolectar();
  sleep(const Duration(seconds: 1));
  p.recolectar();
  final l = leerPdh(p);
  stdout.writeln('potenciaCpuW=${l.potenciaCpuW} mhzEfectivo=${l.mhzEfectivo} perf=${l.perfPct} limite=${l.limiteRendPct} flags=${l.limiteFlags} '
      'cola=${l.cola} zonaC=${l.zonaTermicaC} pagLeidas=${l.paginasLeidasSeg} transicion=${l.fallosTransicionSeg}');
  stdout.writeln('instancias energia: ${p.instancias(RutasPdh.energia)}');
  p.cerrar();
}
