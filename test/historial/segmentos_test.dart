import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/segmentos.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('seg_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('archivo cortado a la mitad de un registro: se recorta y se sigue escribiendo', () {
    final f = File('${dir.path}/a.seg');
    var e = EscritorSegmento(f, nivel: 0);
    e.agregar(TipoRegistro.crudo, [1, 2, 3]);
    e.agregar(TipoRegistro.crudo, [4, 5, 6, 7]);
    e.cerrar();
    expect(leerSegmento(f).length, 3); // encabezado + 2
    final bytes = f.readAsBytesSync();
    f.writeAsBytesSync(bytes.sublist(0, bytes.length - 3));
    expect(leerSegmento(f).length, 2);
    e = EscritorSegmento(f, nivel: 0);
    e.agregar(TipoRegistro.hueco, [9]);
    e.cerrar();
    final regs = leerSegmento(f).toList();
    expect(regs.length, 3);
    expect(regs.last.$1, TipoRegistro.hueco);
    expect(regs[1].$2, [1, 2, 3]);
  });

  test('recortarSegmento devuelve los bytes descartados', () {
    final f = File('${dir.path}/b.seg');
    final e = EscritorSegmento(f, nivel: 1)..agregar(TipoRegistro.crudo, [1, 2]);
    e.cerrar();
    final largo = f.lengthSync();
    f.writeAsBytesSync([...f.readAsBytesSync(), 5, 0, 0]);
    expect(recortarSegmento(f), 3);
    expect(f.lengthSync(), largo);
  });

  test('esquema distinto se aparta y se crea uno nuevo', () {
    final f = File('${dir.path}/c.seg');
    f.writeAsBytesSync(registroBytes(TipoRegistro.encabezado,
        payloadEncabezado(0, DateTime(2026, 12, 8), esquema: 7)));
    final e = EscritorSegmento(f, nivel: 0)..agregar(TipoRegistro.crudo, [1]);
    e.cerrar();
    expect(File('${f.path}.esquema7').existsSync(), isTrue);
    expect(leerSegmento(f).map((r) => r.$1), [TipoRegistro.encabezado, TipoRegistro.crudo]);
  });
}
