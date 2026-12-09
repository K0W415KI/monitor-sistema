// ignore_for_file: avoid_print
// Imprime cada fuente de sensores nativos con su costo en µs. Nunca lanza nada: HWiNFO y PawnIO sólo se detectan
// (memoria compartida y registro). Uso: dart run tool/probar_sensores.dart
import 'dart:io';

import 'package:monitor_sistema/lector.dart';
import 'package:monitor_sistema/nativo.dart';
import 'package:monitor_sistema/sensores/bateria.dart';
import 'package:monitor_sistema/sensores/discos.dart';
import 'package:monitor_sistema/sensores/gpu.dart';
import 'package:monitor_sistema/sensores/pdh.dart';

T medir<T>(String nombre, T Function() f, [String Function(T)? texto]) {
  final sw = Stopwatch()..start();
  final r = f();
  sw.stop();
  stdout.writeln('${nombre.padRight(34)} ${sw.elapsedMicroseconds.toString().padLeft(7)} µs  ${texto == null ? '$r' : texto(r)}');
  return r;
}

String n1(double? v) => v == null ? '—' : v.toStringAsFixed(1);

void main() {
  stdout.writeln('== PDH (dos muestras con 1 s de por medio) ==');
  final pdh = Pdh(const [...RutasPdh.todas, ...RutasGpu.todas]);
  pdh.recolectar();
  sleep(const Duration(seconds: 1));
  medir('recolectar', pdh.recolectar, (_) => '');
  for (final r in RutasPdh.todas) {
    if (r.contains('(*)')) {
      medir(r, () => pdh.instancias(r), (m) => m.isEmpty ? 'sin instancias' : m.entries.map((e) => '${e.key}=${n1(e.value)}').join(', '));
    } else {
      medir(r, () => pdh.valor(r), (v) => v == null ? 'sin dato' : n1(v));
    }
  }
  final l = medir('leerPdh (todo)', () => leerPdh(pdh), (l) => '');
  stdout.writeln('  potencia ${n1(l.potenciaCpuW)} W · % Performance Limit ${n1(l.limiteRendPct)} · flags ${l.limiteFlags} · '
      'MHz efectivos ${n1(l.mhzEfectivo)} · cola ${n1(l.cola)} · zona ${n1(l.zonaTermicaC)} °C');

  stdout.writeln('\n== GPU ==');
  final gpu = LectorGpu(pdh);
  medir('LectorGpu.leer (enumera)', gpu.leer, (g) => '${g.length} adaptador(es)');
  final gs = medir('LectorGpu.leer', gpu.leer, (g) => '');
  for (final g in gs) {
    stdout.writeln('  ${g.nombre} · ${g.integrada ? 'integrada' : 'dedicada'} · carga ${n1(g.cargaPct)} % · memoria ${n1(g.memUsadaMB)} / ${n1(g.memTotalMB)} MB · '
        '${n1(g.mhz)} MHz · ${n1(g.tempC)} °C · ventilador ${n1(g.ventiladorRpm)}');
  }
  medir('LectorGpu.leer (sin GPU Engine)', () => gpu.leer(completo: false), (g) => '');
  gpu.cerrar();
  pdh.cerrar();

  stdout.writeln('\n== Batería ==');
  final bat = LectorBateria();
  medir('LectorBateria.leer (enumera)', bat.leer, (b) => b == null ? 'sin batería' : '');
  final b = medir('LectorBateria.leer', bat.leer, (b) => b == null ? 'sin batería' : '');
  if (b != null) {
    stdout.writeln('  diseño ${n1(b.disenoWh)} Wh · llena ${n1(b.llenaWh)} Wh · restante ${n1(b.restanteWh)} Wh · tasa ${n1(b.tasaW)} W · '
        'desgaste ${n1(b.desgastePct)} % · ciclos ${b.ciclos ?? 'no informado'}');
  }

  stdout.writeln('\n== Discos ==');
  final discos = LectorDiscos();
  medir('LectorDiscos.leer (identifica)', () => discos.leer(DateTime.now()), (d) => '${d.length} disco(s)');
  sleep(const Duration(seconds: 1));
  final ds = medir('LectorDiscos.leer', () => discos.leer(DateTime.now()), (d) => '');
  for (final d in ds) {
    final s = d.salud, r = d.rend;
    stdout.writeln('  #${d.numero} ${d.modelo} · bus ${d.bus} · letras ${d.letras.join(' ')} · ${n1(d.tempC)} °C · '
        '${s == null ? 'sin salud' : 'salud: usado ${s.usadoPct} %, reserva ${s.reservaPct} %, escritos ${n1(s.escritoGB)} GB, fallo ${s.fallo}, adv ${s.adv}'} · '
        '${r == null ? 'sin rendimiento' : 'activo ${n1(r.activoPct)} %, latencia ${r.latenciaMs.toStringAsFixed(2)} ms, cola ${r.cola}'}');
  }

  stdout.writeln('\n== Fuentes opcionales (sólo detección) ==');
  final hw = HwInfo();
  medir('HWiNFO (memoria compartida)', hw.abrir, (ok) => ok ? 'abierto' : 'no abierto');
  hw.cerrar();
  medir('PawnIO (registro)', () => registro(r'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO', 'DisplayName'),
      (v) => v == null ? 'no detectado' : 'detectado ($v)');

  stdout.writeln('\n== Lector completo ==');
  for (final oculta in [false, true]) {
    final lector = Lector()..oculta = oculta;
    lector.leer();
    final costos = <int>[];
    for (var i = 0; i < 10; i++) {
      sleep(const Duration(seconds: 2));
      final sw = Stopwatch()..start();
      lector.leer();
      costos.add(sw.elapsedMicroseconds);
    }
    costos.sort();
    stdout.writeln('Lector.leer ${oculta ? 'oculta ' : 'visible'}: mediana ${costos[costos.length ~/ 2]} µs, máximo ${costos.last} µs (${costos.length} lecturas)');
    lector.cerrar();
  }
}
