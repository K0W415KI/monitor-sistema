import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/formato.dart';

void main() {
  test('números con coma decimal', () {
    expect(f1(2.14), '2,1');
    expect(gb(2.1 * (1 << 30)), '2,1 GB');
    expect(gb(2.1 * (1 << 30), dec: 0), '2 GB');
    expect(pct(86.4), '86 %');
    expect(grados(61.2), '61 °C');
    expect(vatios(9.43), '9,4 W');
  });

  test('duración', () {
    expect(duracion(const Duration(minutes: 20)), '20 min');
    expect(duracion(const Duration(minutes: 65)), '1 h 05 min');
  });

  test('hora', () {
    expect(hora(DateTime(2026, 12, 8, 8, 42, 16)), '08:42:16');
    expect(horaCorta(DateTime(2026, 12, 8, 8, 22)), '08:22');
  });

  test('tabulares activa cifras tabulares', () {
    expect(tabulares, hasLength(1));
  });
}
