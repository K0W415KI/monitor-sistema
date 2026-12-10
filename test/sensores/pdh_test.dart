import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/sensores/pdh.dart';

class _FalsaPdh implements FuentePdh {
  final Map<String, double> _valores;
  final Map<String, Map<String, double>> _inst;
  _FalsaPdh(this._valores, this._inst);
  @override
  void recolectar() {}
  @override
  double? valor(String ruta) => _valores[ruta];
  @override
  Map<String, double> instancias(String rutaComodin) => _inst[rutaComodin] ?? const {};
  @override
  void cerrar() {}
}

void main() {
  test('mapea rutas y calcula el clock efectivo', () {
    final f = _FalsaPdh({RutasPdh.perf: 120, RutasPdh.frecuencia: 2500, RutasPdh.limite: 64, RutasPdh.flags: 2},
        {RutasPdh.energia: {'RAPL_Package0_PKG': 9400, 'RAPL_Package0_PP0': 7000}, RutasPdh.zonas: {r'\_TZ.TZ00': 320.15}});
    final l = leerPdh(f);
    expect(l.mhzEfectivo, 3000);
    expect(l.limiteRendPct, 64);
    expect(l.limiteFlags, 2);
    expect(l.potenciaCpuW, closeTo(9.4, 1e-9));
    expect(l.zonaTermicaC, closeTo(47, 1e-9));
  });

  test('contadores ausentes dan null, no excepción', () {
    final l = leerPdh(_FalsaPdh({}, {}));
    expect([l.perfPct, l.mhzEfectivo, l.potenciaCpuW, l.zonaTermicaC, l.cola], everyElement(isNull));
  });

  test('CStatus 0 y 1 (datos nuevos) son válidos; el resto no', () {
    expect([estadoPdhValido(0), estadoPdhValido(1)], everyElement(isTrue));
    expect([estadoPdhValido(2), estadoPdhValido(0x80000000), estadoPdhValido(-1)], everyElement(isFalse));
  });

  test('flags no finito da null y no lanza', () {
    expect(leerPdh(_FalsaPdh({RutasPdh.flags: double.nan}, {})).limiteFlags, isNull);
    expect(leerPdh(_FalsaPdh({RutasPdh.flags: double.infinity}, {})).limiteFlags, isNull);
  });

  test('Pdh real: cerrar es idempotente y luego no lee', () {
    final p = Pdh(RutasPdh.todas)..recolectar();
    p.cerrar();
    p.cerrar();
    expect(p.valor(RutasPdh.perf), isNull);
    expect(p.instancias(RutasPdh.energia), isEmpty);
    p.recolectar();
  }, tags: ['nativo']);

  test('Pdh real con Windows en español', () {
    final p = Pdh(RutasPdh.todas)..recolectar();
    sleep(const Duration(seconds: 1));
    p.recolectar();
    expect(p.valor(RutasPdh.perf), greaterThan(0));
    expect(p.valor(r'\No\Existe'), isNull);
    p.cerrar();
  }, tags: ['nativo']);
}
