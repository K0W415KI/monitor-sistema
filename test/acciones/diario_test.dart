import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/diario.dart';
import 'package:monitor_sistema/registro_local.dart';

void main() {
  late Directory carpeta;
  final ahora = DateTime(2026, 12, 10, 15);
  setUp(() => carpeta = Directory.systemTemp.createTempSync('diario_'));
  tearDown(() {
    cerrarRegistro();
    carpeta.deleteSync(recursive: true);
  });

  File archivo() => File('${carpeta.path}${Platform.pathSeparator}acciones.json');
  Diario nuevo() => Diario(carpeta, reloj: () => ahora);

  const clave = 'handbrake.exe|1234abcd';
  EntradaDiario entrada(int pid) =>
      EntradaDiario(id: (pid: pid, creado: 134000000000000000 + pid), huella: huellaDe(clave), antes: (control: 1, estado: 0), puso: (control: 1, estado: 1));

  test('guarda y vuelve a leer los procesos, sin perder precisión en la hora de creación', () {
    final d = nuevo()..procesos = [entrada(8), entrada(12)];
    expect(d.guardar(), isTrue);
    final otro = nuevo()..cargar();
    expect([for (final e in otro.procesos) (e.id, e.huella, e.antes, e.puso)], [for (final e in d.procesos) (e.id, e.huella, e.antes, e.puso)]);
  });

  test('la memoria por programa sobrevive y lo que ya no sirve a ninguna regla se descarta', () {
    int hace(Duration d) => ahora.subtract(d).millisecondsSinceEpoch;
    final d = nuevo()
      ..programas = {
        'a': MemoriaPrograma(automaticasMs: [hace(const Duration(days: 2)), hace(const Duration(minutes: 5))], deshechoDia: '2026-12-10'),
        'b': MemoriaPrograma(automaticasMs: [hace(const Duration(hours: 25))], deshechoDia: '2026-12-08'),
        'c': const MemoriaPrograma(deshechoDia: '2026-12-10'),
        // El reloj estuvo adelantado: no puede contar para siempre.
        'd': MemoriaPrograma(automaticasMs: [hace(const Duration(days: -30))], deshechoDia: '2027-01-09'),
      };
    expect(d.guardar(), isTrue);
    for (final x in [d, nuevo()..cargar()]) {
      expect(x.programas.keys, ['a', 'c']);
      expect(x.programas['a']!.automaticasMs, [hace(const Duration(minutes: 5))]);
      expect(x.programas['a']!.deshechoDia, '2026-12-10');
      expect(x.programas['c']!.automaticasMs, isEmpty);
    }
    // Al leer también se descarta, si entre tanto cambió el día.
    final despues = Diario(carpeta, reloj: () => ahora.add(const Duration(days: 1, minutes: 1)))..cargar();
    expect(despues.programas, isEmpty);
  });

  test('sin archivo arranca vacío', () {
    final d = nuevo()..cargar();
    expect(d.procesos, isEmpty);
    expect(d.programas, isEmpty);
  });

  test('un archivo ilegible o de otra versión da vacío y deja una línea en el registro', () {
    for (final (i, texto) in ['', '{', '[]', '{"v":99}', '{"v":1,"procesos":3,"programas":[]}', 'null'].indexed) {
      final registro = File('${carpeta.path}${Platform.pathSeparator}r$i.log');
      iniciarRegistro(carpeta, 'r$i.log');
      archivo().writeAsStringSync(texto);
      final d = nuevo()
        ..procesos = [entrada(8)]
        ..cargar();
      expect(d.procesos, isEmpty, reason: texto);
      expect(d.programas, isEmpty, reason: texto);
      expect(registro.existsSync(), isTrue, reason: texto);
      expect(const LineSplitter().convert(registro.readAsStringSync()), hasLength(1), reason: texto);
    }
  });

  test('lo que no se entiende queda en una copia antes de pisarlo', () {
    final malo = File('${archivo().path}.malo');
    for (final texto in ['{"v":1,"proc', '{"v":99,"procesos":[1]}']) {
      archivo().writeAsStringSync(texto);
      final d = nuevo()..cargar();
      expect(d.guardar(), isTrue);
      expect(malo.readAsStringSync(), texto);
      expect((nuevo()..cargar()).procesos, isEmpty);
    }
    malo.deleteSync();
    nuevo().cargar();
    expect(malo.existsSync(), isFalse, reason: 'un archivo bueno no se copia');
  });

  test('si otro programa lo tiene tomado no se sabe qué hay: no se puede guardar hasta leerlo', () {
    nuevo()
      ..procesos = [entrada(8)]
      ..guardar();
    final bloqueo = archivo().openSync(mode: FileMode.append)..lockSync(FileLock.exclusive);
    final d = nuevo();
    try {
      expect(d.cargar(), isFalse);
      expect(d.leido, isFalse);
      expect(d.procesos, isEmpty);
      d.procesos = [entrada(12)];
      expect(d.guardar(), isFalse);
    } finally {
      bloqueo.closeSync();
    }
    expect(d.guardar(), isFalse, reason: 'sigue sin haberlo leído');
    expect(d.cargar(), isTrue);
    expect(d.procesos.single.id.pid, 8);
    expect(d.guardar(), isTrue);
    expect(File('${archivo().path}.malo').existsSync(), isFalse);
  });

  test('olvidar borra la memoria y la copia dañada, pero no lo que falte deshacer', () {
    final malo = File('${archivo().path}.malo')..writeAsStringSync('viejo');
    final d = nuevo()
      ..procesos = [entrada(8)]
      ..programas = {'a': const MemoriaPrograma(deshechoDia: '2026-12-10')}
      ..guardar()
      ..olvidar();
    expect(d.guardar(), isTrue);
    expect(malo.existsSync(), isFalse);
    final otro = nuevo()..cargar();
    expect(otro.programas, isEmpty);
    expect(otro.procesos, hasLength(1));
  });

  test('olvidar sin haber podido leer vale para lo que se lea después, una sola vez', () {
    nuevo()
      ..procesos = [entrada(8)]
      ..programas = {'a': const MemoriaPrograma(deshechoDia: '2026-12-10')}
      ..guardar();
    final bloqueo = archivo().openSync(mode: FileMode.append)..lockSync(FileLock.exclusive);
    final d = nuevo()..cargar();
    d.olvidar();
    expect(d.cargar(), isFalse);
    bloqueo.closeSync();
    expect(d.cargar(), isTrue);
    expect(d.programas, isEmpty);
    expect(d.procesos, hasLength(1));
    d.programas = {'b': const MemoriaPrograma(deshechoDia: '2026-12-10')};
    expect(d.guardar(), isTrue);
    d.cargar();
    expect(d.programas.keys, ['b']);
  });

  test('bytes que no son texto: no lanza', () {
    archivo().writeAsBytesSync([0xFF, 0xFE, 0, 1, 0x80]);
    expect((nuevo()..cargar()).procesos, isEmpty);
  });

  test('cortado en cada byte: no lanza ni inventa procesos', () {
    final d = nuevo()
      ..procesos = [entrada(8), entrada(12)]
      ..programas = {'a': const MemoriaPrograma(deshechoDia: '2026-12-10')};
    expect(d.guardar(), isTrue);
    final bytes = archivo().readAsBytesSync();
    for (var n = 0; n < bytes.length; n++) {
      archivo().writeAsBytesSync(bytes.sublist(0, n));
      final otro = nuevo()..cargar();
      expect(otro.procesos, isEmpty, reason: 'corte en $n');
      expect(otro.programas, isEmpty, reason: 'corte en $n');
    }
  });

  test('una entrada dañada no arrastra a las demás', () {
    nuevo()
      ..procesos = [entrada(8)]
      ..guardar();
    final j = jsonDecode(archivo().readAsStringSync()) as Map<String, Object?>;
    final buena = (j['procesos'] as List).single as Map<String, Object?>;
    j['procesos'] = [
      3,
      {...buena, 'pid': 'x'},
      {
        ...buena,
        'antes': [0]
      },
      {
        ...buena,
        'puso': [1, 7]
      },
      {...buena}..remove('huella'),
      buena,
    ];
    j['programas'] = {
      'a': 4,
      'b': {'automaticas': 'x', 'deshecho': 5},
      'c': {'automaticas': <int>[], 'deshecho': '2026-12-10'}
    };
    archivo().writeAsStringSync(jsonEncode(j));
    final d = nuevo()..cargar();
    expect(d.procesos.single.id, entrada(8).id);
    expect(d.programas.keys, ['c']);
  });

  test('si falla la escritura devuelve false y el archivo anterior sigue sirviendo', () {
    final d = nuevo()..procesos = [entrada(8)];
    expect(d.guardar(), isTrue);
    // Una carpeta con el nombre del temporal: no se puede escribir.
    final estorbo = Directory('${archivo().path}.tmp')..createSync();
    d.procesos = [entrada(8), entrada(12)];
    expect(d.guardar(), isFalse);
    expect((nuevo()..cargar()).procesos.single.id.pid, 8);
    estorbo.deleteSync();
    // Un temporal a medias, de un corte de energía: no se lee, y el guardado siguiente lo pisa.
    File('${archivo().path}.tmp').writeAsStringSync('{"v":1,"proc');
    expect((nuevo()..cargar()).procesos.single.id.pid, 8);
    expect(d.guardar(), isTrue);
    expect((nuevo()..cargar()).procesos, hasLength(2));
    expect(File('${archivo().path}.tmp').existsSync(), isFalse);
  });

  test('crea la carpeta si falta; si no se puede, false', () {
    expect(Diario(Directory('${carpeta.path}/nueva')).guardar(), isTrue);
    File('${carpeta.path}/ocupado').writeAsStringSync('');
    expect(Diario(Directory('${carpeta.path}/ocupado')).guardar(), isFalse);
  });
}
