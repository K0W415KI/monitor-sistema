import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/reglas.dart';
import 'package:monitor_sistema/simulacion.dart';

import 'ayudas.dart';

void main() {
  test('insignia cuenta los incidentes de la sección', () {
    final e = EstadoApp(proveedor: ProveedorSimulado())..recibir(muestra());
    expect(e.insignia(Seccion.rendimiento), 1);
    expect(e.insignia(Seccion.disco), 0);
  });

  test('verIncidente cambia a la sección del tipo', () {
    final e = EstadoApp(proveedor: ProveedorSimulado())..recibir(muestra());
    e.verIncidente('memoria:');
    expect(e.seccion, Seccion.rendimiento);
    expect(e.incidenteSeleccionado, 'memoria:');
  });

  test('en pausa no cambia la muestra visible pero el proveedor sigue', () {
    final e = EstadoApp(proveedor: ReglasDePiso())..recibir(muestra());
    final visible = e.muestra;
    e.alternarPausa();
    for (var i = 0; i < ReglasDePiso.muestrasParaAbrir; i++) {
      e.recibir(muestra(ramPct: 95));
    }
    expect(e.muestra, same(visible));
    expect(e.incidentes, isEmpty);
    expect(e.historial.ram.version, ReglasDePiso.muestrasParaAbrir + 1);
    e.alternarPausa();
    expect(e.incidentes.map((i) => i.id), ['memoria:']);
  });

  test('nuevos emite y los incidentes vivos avanzan durante la pausa', () async {
    final e = EstadoApp(proveedor: ReglasDePiso())..recibir(muestra());
    final vistos = <String>[];
    e.nuevos.listen((i) => vistos.add(i.id));
    e.alternarPausa();
    expect(e.incidentesVivos, isEmpty);
    expect(e.nivelVivo, isNull);
    for (var i = 0; i < ReglasDePiso.muestrasParaAbrir; i++) {
      e.recibir(muestra(ramPct: 95));
    }
    await Future<void>.delayed(Duration.zero);
    expect(vistos, ['memoria:']);
    expect(e.incidentes, isEmpty);
    expect(e.insignia(Seccion.rendimiento), 0);
    expect(e.incidentesVivos.map((i) => i.id), ['memoria:']);
    expect(e.nivelVivo, Nivel.critico);
    expect(() => e.incidentesVivos.add(e.incidentesVivos.first), throwsUnsupportedError);
  });

  test('atrasada tras 10 s sin lectura', () {
    var ahora = DateTime(2026, 12, 8, 9);
    final e = EstadoApp(proveedor: ProveedorSimulado(), reloj: () => ahora);
    expect(e.atrasada, isFalse);
    e.recibir(muestra());
    ahora = ahora.add(const Duration(seconds: 10));
    expect(e.atrasada, isFalse);
    ahora = ahora.add(const Duration(seconds: 1));
    expect(e.atrasada, isTrue);
  });

  test('revisarAtraso avisa sólo cuando atrasada cambia', () {
    var ahora = DateTime(2026, 12, 8, 9);
    final e = EstadoApp(proveedor: ProveedorSimulado(), reloj: () => ahora);
    e.recibir(muestra());
    var avisos = 0;
    e.addListener(() => avisos++);
    e.revisarAtraso();
    expect(avisos, 0);
    ahora = ahora.add(const Duration(seconds: 11));
    e.revisarAtraso();
    e.revisarAtraso();
    expect(avisos, 1);
    e.recibir(muestra());
    expect(avisos, 2);
    e.revisarAtraso();
    expect(avisos, 2, reason: 'la muestra ya avisó que dejó de estar atrasada');
  });

  test('verIncidente cuenta cada pedido, aunque sea el mismo incidente', () {
    final e = EstadoApp(proveedor: ProveedorSimulado());
    e.recibir(muestra());
    final id = e.incidentes.first.id;
    e.verIncidente(id);
    e.verIncidente(id);
    expect(e.pedidoVer, 2);
  });

  test('nuevos emite una sola vez por incidente', () async {
    final e = EstadoApp(proveedor: ProveedorSimulado());
    final vistos = <String>[];
    e.nuevos.listen((i) => vistos.add(i.id));
    e.recibir(muestra());
    e.recibir(muestra());
    await Future<void>.delayed(Duration.zero);
    expect(vistos, ['memoria:']);
  });

  test('el incidente seleccionado se borra al cerrarse', () {
    final e = EstadoApp(proveedor: ReglasDePiso());
    for (var i = 0; i < ReglasDePiso.muestrasParaAbrir; i++) {
      e.recibir(muestra(ramPct: 95));
    }
    e.verIncidente('memoria:');
    expect(e.incidenteSeleccionado, 'memoria:');
    for (var i = 0; i < ReglasDePiso.muestrasParaCerrar; i++) {
      e.recibir(muestra(ramPct: 30));
    }
    expect(e.incidenteSeleccionado, isNull);
  });

  test('la simulación reproduce la maqueta', () {
    final p = ProveedorSimulado(reloj: () => DateTime(2026, 12, 8, 8, 42));
    final i = p.actualizar(muestra()).single;
    expect(i.desde, DateTime(2026, 12, 8, 8, 22));
    expect(i.serie.length, 1800);
    expect(i.limite, 90);
    expect(i.causa!.explicacion.map((f) => f.$2), ['+2,1 GB en 20 min', '58 %', '≈ 66 %', '30 s antes que el resto']);
    final d = p.proyecciones.firstWhere((x) => x.destacada);
    expect(d.cuantilesDias!.length, 20);
    expect(d.cuantilesDias!.every((v) => v >= 12 && v <= 20), isTrue);
    expect(p.aprendiendo, (2, 3));
  });

  test('MONITOR_SIMULAR=1 elige la simulación', () {
    expect(proveedorPorEntorno({'MONITOR_SIMULAR': '1'}), isA<ProveedorSimulado>());
    expect(proveedorPorEntorno({'MONITOR_SOLO_PISO': '1'}), isA<ReglasDePiso>());
  });

  test('enAumento: del proveedor si informa tendencias, si no vacío', () {
    expect(EstadoApp(proveedor: ReglasDePiso()).enAumento, isEmpty);
    expect(EstadoApp(proveedor: _ConTendencias()).enAumento, {'Chrome'});
  });
}

class _ConTendencias implements ProveedorIncidentes, TendenciasApps {
  @override
  List<Incidente> actualizar(Muestra m) => const [];
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
  @override
  Set<String> get enAumento => {'Chrome'};
}
