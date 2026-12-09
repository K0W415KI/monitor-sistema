import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/sensores/presion.dart';

Presion _repetir(EvaluadorPresion e, int n, {double cpu = 80, double? limite = 60, int? flags, double? temp, double? zona}) {
  var p = Presion.normal;
  for (var i = 0; i < n; i++) {
    p = e.agregar(cpu: cpu, limiteRend: limite, flags: flags, cpuTemp: temp, zonaC: zona);
  }
  return p;
}

void main() {
  test('15 muestras con CPU alta y límite bajo: frenando', () {
    expect(_repetir(EvaluadorPresion(), 15), Presion.frenando);
  });

  test('con CPU baja el límite es ahorro de energía: normal', () {
    expect(_repetir(EvaluadorPresion(), 15, cpu: 20), Presion.normal);
  });

  test('flags distintos de cero cuentan como limitada', () {
    expect(_repetir(EvaluadorPresion(), 15, limite: 100, flags: 4), Presion.frenando);
  });

  test('4 de 15 limitadas: elevada', () {
    final e = EvaluadorPresion();
    _repetir(e, 11, limite: 100);
    expect(_repetir(e, 4), Presion.elevada);
  });

  test('tras frenando, una muestra normal no vuelve a normal', () {
    final e = EvaluadorPresion();
    expect(_repetir(e, 15), Presion.frenando);
    expect(_repetir(e, 1, limite: 100), isNot(Presion.normal));
  });

  test('vuelve a normal sólo cuando la ventana entera tiene menos de 10 % limitada', () {
    final e = EvaluadorPresion();
    _repetir(e, 15);
    expect(_repetir(e, 13, limite: 100), Presion.elevada);
    expect(_repetir(e, 1, limite: 100), Presion.normal);
  });

  test('todo null: normal', () {
    final e = EvaluadorPresion();
    var p = Presion.frenando;
    for (var i = 0; i < 20; i++) {
      p = e.agregar(cpu: 90);
    }
    expect(p, Presion.normal);
  });

  test('con grados: 85 o más es elevada; tjMax menos 10 sostenido 10 muestras es frenando', () {
    expect(_repetir(EvaluadorPresion(), 3, cpu: 10, limite: null, temp: 86), Presion.elevada);
    expect(_repetir(EvaluadorPresion(), 3, cpu: 10, limite: null, zona: 86), Presion.elevada);
    final e = EvaluadorPresion();
    var p = Presion.normal;
    for (var i = 0; i < 9; i++) {
      p = e.agregar(cpu: 10, cpuTemp: 92);
    }
    expect(p, Presion.elevada);
    expect(e.agregar(cpu: 10, cpuTemp: 92), Presion.frenando);
    expect(_repetir(EvaluadorPresion(), 10, cpu: 10, limite: null, temp: 88), Presion.elevada);
  });

  test('calor de 85 °C o más necesita tres muestras seguidas; una intermitente no hace parpadear', () {
    final e = EvaluadorPresion();
    expect(e.agregar(cpu: 10, cpuTemp: 86), Presion.normal);
    expect(e.agregar(cpu: 10, cpuTemp: 86), Presion.normal);
    expect(e.agregar(cpu: 10, cpuTemp: 70), Presion.normal);
    expect(e.agregar(cpu: 10, cpuTemp: 86), Presion.normal);
    expect(e.agregar(cpu: 10, cpuTemp: 86), Presion.normal);
    expect(e.agregar(cpu: 10, cpuTemp: 86), Presion.elevada);
  });

  test('histéresis de frenando: entra con 50 % y sale por debajo de 40 %', () {
    final e = EvaluadorPresion();
    _repetir(e, 15);
    expect(_repetir(e, 7, limite: 100), Presion.frenando); // 8 de 15 = 53 %
    expect(_repetir(e, 1, limite: 100), Presion.frenando); // 7 de 15 = 47 %: se mantiene
    expect(_repetir(e, 1, limite: 100), Presion.frenando); // 6 de 15 = 40 %: se mantiene
    expect(_repetir(e, 1, limite: 100), Presion.elevada); // 5 de 15 = 33 %: sale
  });

  test('sólo flags o sólo zona (sin límite ni grados) también alcanzan', () {
    expect(_repetir(EvaluadorPresion(), 15, limite: null, flags: 1), Presion.frenando);
    expect(_repetir(EvaluadorPresion(), 3, cpu: 5, limite: null, zona: 90), Presion.elevada);
  });
}
