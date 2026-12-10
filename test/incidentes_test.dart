import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/incidentes_base.dart';

Incidente _inc(TipoIncidente tipo, List<double> serie, {MedidaSerie? medida, double? limite}) =>
    Incidente(id: 'x', tipo: tipo, nivel: Nivel.advertencia, desde: DateTime(2026), titulo: '', dato: '', serie: serie, medida: medida, limite: limite);

void main() {
  test('rango del gráfico del incidente según la medida de su serie', () {
    expect(rangoSerie(_inc(TipoIncidente.cpu, const [50, 60])), (0.0, 100.0));
    expect(rangoSerie(_inc(TipoIncidente.temperatura, const [70])), (30.0, 100.0));
    expect(medidaDe(_inc(TipoIncidente.temperatura, const [])), MedidaSerie.grados);
    // Potencia en W: máximo × 1,25 entre 20 y 400.
    expect(rangoSerie(_inc(TipoIncidente.cpu, const [10, 40], medida: MedidaSerie.vatios)), (0.0, 50.0));
    expect(rangoSerie(_inc(TipoIncidente.cpu, const [5, 8], medida: MedidaSerie.vatios)), (0.0, 20.0));
    expect(rangoSerie(_inc(TipoIncidente.cpu, const [500], medida: MedidaSerie.vatios)), (0.0, 400.0));
    // Fuga en MB: adaptativo (máximo × 1,25), nunca menos de 64 MB.
    expect(rangoSerie(_inc(TipoIncidente.fuga, const [800, 1200], medida: MedidaSerie.megabytes)), (0.0, 1500.0));
    expect(rangoSerie(_inc(TipoIncidente.fuga, const [10, 20], medida: MedidaSerie.megabytes)), (0.0, 64.0));
    expect(rangoSerie(_inc(TipoIncidente.fuga, const [], medida: MedidaSerie.megabytes)), (0.0, 64.0));
  });
}
