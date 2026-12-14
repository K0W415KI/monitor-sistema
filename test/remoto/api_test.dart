import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/incidentes_base.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/remoto/api.dart';

import '../ayudas.dart';

void main() {
  final ahora = DateTime.utc(2026, 12, 14, 12);

  test('antes de la primera lectura: sólo la cabecera, las series vacías y sin incidentes', () {
    final r = estadoApi(m: null, incidentes: const [], historial: Historial(), equipo: 'PC', version: '2.3.0', ahora: ahora);
    expect(r['api'], versionApi);
    expect(r['equipo'], 'PC');
    expect(r['lectura'], isNull);
    expect(r.containsKey('cpu'), isFalse);
    expect((r['serie'] as Map)['cpu'], isEmpty);
    expect(jsonEncode(r), isNotEmpty);
  });

  test('con una lectura: métricas redondeadas, incidentes y la última hora; se puede pasar a JSON', () {
    final h = Historial();
    late Muestra m;
    for (var i = 0; i < 1800; i++) {
      m = muestra(cpu: 20 + (i % 10), temp: 60.123, gpu: {'nombre': 'GPU', 'carga': 33.333, 'temp': 50.0}, batPct: 255);
      h.agregar(m);
    }
    final inc = incidente(TipoIncidente.cpu, Nivel.advertencia);
    final r = estadoApi(m: m, incidentes: [inc], historial: h, equipo: 'PC', version: 'x', ahora: ahora, aprendiendo: (2, 3));
    final cpu = r['cpu'] as Map;
    expect(cpu['temp'], 60.1);
    expect(cpu['presion'], isA<String>());
    expect(r['bateria'], isNull, reason: 'sin batería');
    expect((r['gpus'] as List).single['carga'], 33.3);
    expect(r['aprendiendo'], {'dia': 2, 'de': 3});
    final i = (r['incidentes'] as List).single as Map;
    expect(i['tipo'], 'cpu');
    expect(i['nivel'], 'advertencia');
    final serie = r['serie'] as Map;
    expect(serie['pasoSeg'], pasoSerieSeg);
    expect((serie['cpu'] as List).length, lessThanOrEqualTo(120));
    expect((serie['cpu'] as List).length, greaterThan(100));
    expect(() => jsonEncode(r), returnsNormally);
  });

  test('sin temperatura (NaN o null) manda null, nunca NaN: JSON no lo admite', () {
    final h = Historial();
    final m = muestra(temp: null);
    h.agregar(m);
    final r = estadoApi(m: m, incidentes: const [], historial: h, equipo: 'PC', version: 'x', ahora: ahora);
    expect((r['cpu'] as Map)['temp'], isNull);
    expect(() => jsonEncode(r), returnsNormally);
  });
}
