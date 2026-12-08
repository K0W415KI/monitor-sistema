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

  EscritorSegmento cuatro(File f) {
    final e = EscritorSegmento(f, nivel: 0);
    for (var i = 1; i <= 4; i++) {
      e.agregar(TipoRegistro.crudo, List.filled(10, i));
    }
    e.cerrar();
    return e;
  }

  test('daño en un registro del medio: los demás se leen y el archivo no se achica', () {
    final f = File('${dir.path}/d.seg');
    cuatro(f);
    final b = f.readAsBytesSync();
    final largo = b.length;
    // Registro 2 (tras encabezado y registro 1): cada registro crudo mide 4+1+10+4.
    final enc = leerSegmento(f).first.$2.length + 9;
    b[enc + 19 + 6] ^= 0xFF;
    f.writeAsBytesSync(b);
    final v = leerSegmento(f).map((r) => r.$2.isEmpty ? 0 : r.$2.first).toList();
    expect(v.where((x) => x == 1 || x == 3 || x == 4).length, 3);
    expect(v.contains(2), isFalse);
    EscritorSegmento(f, nivel: 0).cerrar();
    expect(f.lengthSync(), largo);
    expect(File('${f.path}.corrupto').existsSync(), isFalse);
  });

  test('cola rota: se copia a .corrupto antes de truncar', () {
    final f = File('${dir.path}/e.seg');
    cuatro(f);
    final largo = f.lengthSync();
    f.writeAsBytesSync([...f.readAsBytesSync(), 1, 2, 3, 4, 5]);
    expect(recortarSegmento(f), 5);
    expect(f.lengthSync(), largo);
    expect(File('${f.path}.corrupto').readAsBytesSync(), [1, 2, 3, 4, 5]);
  });

  test('archivo sin ningún registro válido se reinicia, no se aparta', () {
    final f = File('${dir.path}/g.seg');
    f.writeAsBytesSync([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
    final e = EscritorSegmento(f, nivel: 0)..agregar(TipoRegistro.crudo, [1]);
    e.cerrar();
    expect(dir.listSync().map((x) => x.path.split(Platform.pathSeparator).last),
        isNot(contains('g.seg.esquema0')));
    expect(leerSegmento(f).map((r) => r.$1), [TipoRegistro.encabezado, TipoRegistro.crudo]);
  });

  test('colisión de .esquema7: se conserva el contenido original', () {
    final f = File('${dir.path}/h.seg');
    final previo = File('${f.path}.esquema7')..writeAsBytesSync([42, 42]);
    f.writeAsBytesSync(registroBytes(TipoRegistro.encabezado,
        payloadEncabezado(0, DateTime(2026, 12, 8), esquema: 7)));
    EscritorSegmento(f, nivel: 0).cerrar();
    expect(previo.readAsBytesSync(), [42, 42]);
    expect(File('${f.path}.esquema7.1').existsSync(), isTrue);
    expect(leerSegmento(f).length, 1);
  });

  test('volcar fallido conserva lo pendiente y no deja bytes a medias', () {
    final f = File('${dir.path}/i.seg');
    final e = EscritorSegmento(f, nivel: 0);
    e.agregar(TipoRegistro.crudo, [1]);
    expect(e.volcar(), isTrue);
    final bloqueo = f.openSync(mode: FileMode.append)
      ..lockSync(FileLock.exclusive);
    e.agregar(TipoRegistro.crudo, [2]);
    final ok = e.volcar();
    bloqueo.unlockSync();
    bloqueo.closeSync();
    expect(ok, isFalse);
    e.agregar(TipoRegistro.crudo, [3]);
    expect(e.volcar(), isTrue);
    e.cerrar();
    final datos = leerSegmento(f).skip(1).map((r) => r.$2.first).toList();
    expect(datos, [1, 2, 3]);
  }, skip: !Platform.isWindows ? 'bloqueo obligatorio sólo en Windows' : false);

  test('pendiente acotado: se descartan los más viejos', () {
    final f = File('${dir.path}/j.seg');
    final e = EscritorSegmento(f, nivel: 0);
    for (var i = 0; i < 12; i++) {
      e.agregar(TipoRegistro.crudo, List.filled(1024 * 1024, i));
    }
    e.cerrar();
    final regs = leerSegmento(f).skip(1).toList();
    expect(regs.length, lessThan(12));
    expect(regs.last.$2.first, 11);
  });

  test('basura tras el último punto bueno se quita antes de escribir', () {
    final f = File('${dir.path}/k.seg');
    final e = EscritorSegmento(f, nivel: 0);
    e.agregar(TipoRegistro.crudo, [1]);
    expect(e.volcar(), isTrue);
    final bueno = f.lengthSync();
    f.writeAsBytesSync([...f.readAsBytesSync(), 9, 9, 9], flush: true);
    e.agregar(TipoRegistro.crudo, [2]);
    expect(e.volcar(), isTrue);
    e.cerrar();
    expect(leerSegmento(f).skip(1).map((r) => r.$2.first), [1, 2]);
    expect(f.lengthSync(), bueno + registroBytes(TipoRegistro.crudo, [2]).length);
  });

  test('registro mayor al tope se descarta al escribir', () {
    final f = File('${dir.path}/l.seg');
    final e = EscritorSegmento(f, nivel: 0)
      ..agregar(TipoRegistro.crudo, List.filled(maxRegistro + 1, 1))
      ..agregar(TipoRegistro.crudo, [5]);
    e.cerrar();
    expect(leerSegmento(f).skip(1).map((r) => r.$2.first), [5]);
  });

  test('longitud absurda o tipo desconocido no es registro válido', () {
    final f = File('${dir.path}/m.seg');
    cuatro(f);
    final antes = leerSegmento(f).length;
    final malo = registroBytes(TipoRegistro.crudo, [1, 2]);
    malo[4] = 77; // tipo desconocido (CRC no cuadra tampoco)
    f.writeAsBytesSync([...f.readAsBytesSync(), ...malo]);
    expect(leerSegmento(f).length, antes);
  });
}
