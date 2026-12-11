import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/medidas.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/modelo.dart';

import '../ayudas.dart';

const _a = 'secreto|1', _b = 'otro|2';
final _t0 = DateTime(2026, 12, 10, 14);

DateTime _en(num seg) => _t0.add(Duration(milliseconds: (seg * 1000).round()));

/// [propio] null: el programa no está entre los que trae la muestra.
Muestra _m(num seg, {double cpu = 80, double? propio = 50, double? potencia = 20, double? temp = 70, double? mhz = 3000, String? adelante = _b, bool enchufada = true}) {
  final m = mapaMuestra(hora: _en(seg), cpu: cpu, potencia: potencia, temp: temp, enchufada: enchufada);
  (m['sen'] as Map<String, Object?>)['mhzEfectivo'] = mhz;
  return Muestra.desde({
    ...m,
    'ctx': {'clave': adelante},
    'apps': [
      if (propio != null) [_a, 'Programa Secreto', null, 3, 0, 0, propio, 0.0, 0.0, 0.0, 0.0, false]
    ],
  });
}

void main() {
  late MedidasAcciones x;
  setUp(() => x = MedidasAcciones());

  void recibir(int desde, int hasta, Muestra Function(int s) f) {
    for (var s = desde; s <= hasta; s += 2) {
      x.alRecibir(f(s));
    }
  }

  void empezar(num seg, {String id = '1', String clave = _a, TipoAccion tipo = TipoAccion.eficiencia}) =>
      x.empezar(id: id, clave: clave, nombre: 'Programa Secreto', tipo: tipo, origen: Origen.elegida, desde: _en(seg));

  test('promedia los 60 s de antes y los 60 s que siguen a los 10 de acomodarse', () {
    recibir(0, 100, (s) => _m(s, cpu: s <= 40 ? 10 : 80, propio: 50)); // lo de hasta los 40 s queda afuera
    empezar(101);
    recibir(102, 110, (s) => _m(s, cpu: 99));
    recibir(112, 170, (s) => _m(s, cpu: 60, propio: 20, potencia: 15, temp: 65, mhz: 2000));
    recibir(172, 300, (s) => _m(s, cpu: 5));
    final m = x.lista.single;
    expect((m.antes.total.media, m.antes.total.muestras), (80, 30));
    expect((m.antes.propio.media, m.antes.resto.media, m.antes.potencia.media, m.antes.grados.media, m.antes.mhz.media), (50, 30, 20, 70, 3000));
    expect((m.durante.total.media, m.durante.total.muestras), (60, 30));
    expect((m.durante.propio.media, m.durante.resto.media, m.durante.potencia.media, m.durante.grados.media, m.durante.mhz.media), (20, 40, 15, 65, 2000));
    expect((m.procesos, m.hasta, m.minutos), (3, null, null));
    expect((m.antes.enchufado.media, m.antes.enUso.media), (1, 0));
    expect(m.despues, isNull);
  });

  test('una muestra sin el programa, o sin un sensor, no cuenta como 0', () {
    recibir(0, 8, (s) => _m(s, cpu: 80, propio: s < 4 ? 40 : null, potencia: null, temp: null, mhz: null, adelante: null));
    empezar(9);
    final a = x.lista.single.antes;
    expect((a.total.muestras, a.propio.muestras, a.resto.muestras), (5, 2, 2));
    expect((a.propio.media, a.resto.media), (40, 40));
    for (final p in [a.potencia, a.grados, a.mhz, a.enUso, x.lista.single.durante.total]) {
      expect((p.media, p.muestras), (null, 0));
    }
    expect(x.lista.single.procesos, isNull);
  });

  test('deshecha: dura hasta ahí, y se miden los 60 s que siguen a los 10 de deshacerla', () {
    empezar(0);
    recibir(2, 30, (s) => _m(s, cpu: 60));
    x.terminar('1', _a, _en(31));
    x.deshacer('1', Resultado.bien);
    recibir(32, 40, (s) => _m(s, cpu: 99));
    recibir(42, 100, (s) => _m(s, cpu: 85));
    recibir(102, 140, (s) => _m(s, cpu: 5));
    final m = x.lista.single;
    expect((m.durante.total.media, m.durante.total.muestras), (60, 10), reason: 'no sigue después de deshacerla');
    expect((m.fin, m.alDeshacer, m.minutos), (FinAccion.deshecha, Resultado.bien, 31 / 60));
    expect((m.despues!.total.media, m.despues!.total.muestras), (85, 30));
  });

  test('si el programa se cerró, no hay un después', () {
    empezar(0);
    x.terminar('1', _a, _en(20));
    x.deshacer('1', Resultado.terminado);
    recibir(22, 60, _m);
    expect((x.lista.single.fin, x.lista.single.despues), (FinAccion.cerrado, null));
  });

  test('un deshacer que falló y sigue en curso no la da por terminada', () {
    empezar(0);
    x.deshacer('1', Resultado.fallo);
    expect((x.lista.single.hasta, x.lista.single.fin), (null, null));
  });

  test('otra acción sobre el mismo programa no ensucia los promedios de ninguna', () {
    empezar(0);
    recibir(2, 20, (s) => _m(s, cpu: 60));
    x.terminar('1', _a, _en(21));
    x.deshacer('1', Resultado.bien);
    recibir(22, 40, (s) => _m(s, cpu: 85));
    empezar(41, id: '2');
    recibir(42, 120, (s) => _m(s, cpu: 50));
    final [uno, dos] = x.lista;
    expect((uno.despues!.total.media, uno.despues!.total.muestras), (85, 5));
    expect((dos.antes.total.media, dos.antes.total.muestras), (85, 5), reason: 'ni lo frenado ni lo que se acomodaba');
    expect((uno.programa, dos.programa), (1, 1));
    empezar(130, id: '3', clave: _b);
    expect(x.lista.last.programa, 2);
  });

  test('reemplazada por otra: el motivo, sin un después', () {
    empezar(0);
    x.quitar('1', FinAccion.reemplazada);
    expect(x.lista.single.fin, isNull, reason: 'sigue puesta');
    x.terminar('1', _a, _en(20));
    x.quitar('1', FinAccion.reemplazada);
    expect((x.lista.single.fin, x.lista.single.despues), (FinAccion.reemplazada, null));
  });

  test('el resultado va a la que empezó con ese pedido; si no empezó ninguna, queda como no aplicada', () {
    void resultado(Resultado r, num seg, {bool sinConfirmar = false}) => x.resultado(
        clave: _a, nombre: 'n', tipo: TipoAccion.eficiencia, origen: Origen.elegida, resultado: r, pedido: _en(seg), sinConfirmar: sinConfirmar);
    resultado(Resultado.fallo, 0, sinConfirmar: true);
    expect(x.lista, isEmpty, reason: 'todavía puede hacerse');
    empezar(5);
    resultado(Resultado.parcial, 4);
    resultado(Resultado.bien, 9); // repetida
    expect(x.lista.single.resultado, Resultado.parcial);
    resultado(Resultado.requiereAdmin, 12);
    expect((x.lista.last.aplicada, x.lista.last.resultado, x.lista.last.desde), (false, Resultado.requiereAdmin, _en(12)));
  });

  test('guarda las últimas 50; olvidar borra todo, y lo que sigue en curso no lanza', () {
    for (var i = 0; i < 60; i++) {
      empezar(i, id: '$i', clave: 'p|$i');
    }
    expect((x.lista.length, x.lista.first.desde), (MedidasAcciones.maximo, _en(10)));
    x.olvidar();
    expect(x.lista, isEmpty);
    x
      ..alRecibir(_m(70))
      ..terminar('59', 'p|59', _en(71))
      ..deshacer('59', Resultado.bien);
    empezar(72, clave: _b);
    expect(x.lista.single.programa, 1);
  });

  group('otras acciones a la vez', () {
    test('sola, o con otra que terminó antes de lo promediado: no', () {
      empezar(0, id: 'b', clave: _b);
      x.terminar('b', _b, _en(10));
      recibir(12, 80, _m);
      empezar(81);
      recibir(82, 160, _m);
      expect(x.lista.map((m) => m.otras), [false, false]);
    });

    test('con una en curso en el antes, o que empezó durante: sí, en las dos', () {
      empezar(0, id: 'b', clave: _b);
      recibir(2, 40, _m);
      empezar(41);
      recibir(42, 60, _m);
      expect(x.lista.map((m) => m.otras), [true, true]);
    });

    test('deshecha dentro del antes: sí; en los 10 s que no se promedian, no', () {
      empezar(0, id: 'b', clave: _b);
      recibir(2, 20, _m);
      x.terminar('b', _b, _en(21));
      x.deshacer('b', Resultado.bien);
      recibir(22, 50, _m);
      empezar(51);
      expect(x.lista.last.otras, isTrue);
      x = MedidasAcciones();
      empezar(0);
      empezar(1, id: 'b', clave: _b);
      x.terminar('b', _b, _en(9));
      recibir(10, 70, _m);
      expect(x.lista.first.otras, isFalse);
    });

    test('una que sigue en curso cuenta aunque se haya borrado el historial', () {
      empezar(0, id: 'b', clave: _b);
      x.olvidar();
      recibir(2, 20, _m);
      empezar(21);
      expect(x.lista.single.otras, isTrue);
    });
  });

  test('si el reloj se atrasa, lo de antes no se mezcla', () {
    recibir(100, 120, _m);
    recibir(0, 10, _m);
    empezar(11);
    expect(x.lista.single.antes.total.muestras, 6);
  });
}
