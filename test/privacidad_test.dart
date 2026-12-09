// Privacidad (investigación 10 §7): nunca líneas de comando, títulos de ventana, usuario ni SID.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/historial/almacen.dart';
import 'package:monitor_sistema/historial/codec.dart';
import 'package:monitor_sistema/historial/segmentos.dart';
import 'package:monitor_sistema/sensores/apps.dart' show claveApp;

import 'ayudas.dart';

void main() {
  test('el código no usa nada que lea líneas de comando, títulos de ventana ni cuentas', () {
    final prohibidos = ['GetWindowText', 'CommandLine', 'PEB', 'LookupAccountSid'];
    final hallazgos = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final texto = f.readAsStringSync();
      for (final p in prohibidos) {
        if (texto.contains(p)) hallazgos.add('${f.path}: $p');
      }
    }
    expect(hallazgos, isEmpty);
  });

  test('lo grabado: el diccionario de apps sólo tiene appId, clave y nombre, sin rutas; sin títulos ni líneas de comando', () {
    final dir = Directory.systemTemp.createTempSync('privacidad_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final clave = claveApp('Chrome.exe', r'C:\Users\jonatan\AppData\Local\Chrome\chrome.exe');
    expect(clave.contains(r'\'), isFalse);
    const titulo = 'Banco - Mi cuenta - Google Chrome';
    const comando = r'chrome.exe --user-data-dir=C:\Users\jonatan\secreto';
    final a = Almacen(dir);
    final t0 = DateTime(2026, 12, 10, 8);
    for (var i = 0; i < 90; i++) {
      final t = t0.add(Duration(seconds: 2 * i));
      a.agregar({
        ...mapaMuestra(hora: t),
        // Campos que NO deben llegar al disco aunque alguien los agregue a la muestra.
        'titulo': titulo,
        'comando': comando,
        'usuario': 'jonatan',
        'apps': [
          [clave, 'Chrome.exe', null, 3, 200 << 20, 100 << 20, 12.0, 0.5, 4.0, 2048.0, 1.0, false]
        ],
      });
      if ((i + 1) % 30 == 0) a.volcar();
    }
    a.cerrar();
    var diccionarios = 0;
    final cadenas = <String>[]; // todo texto que sale de decodificar los registros
    for (final f in dir.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.seg'))) {
      for (final (tipo, pl) in leerSegmento(f)) {
        switch (tipo) {
          case TipoRegistro.diccionario:
            diccionarios++;
            final (id, k, nombre, padre) = decodificarDiccionario(pl);
            expect(id, isA<int>());
            expect(k, clave);
            expect(k.contains(r'\'), isFalse);
            expect(nombre, 'Chrome.exe');
            expect(padre == null || !padre.contains(r'\'), isTrue);
            cadenas.addAll([k, nombre, ?padre]);
          case TipoRegistro.crudo:
            cadenas.addAll(decodificarBloque(pl).columnas.map((c) => c.nombre));
          case TipoRegistro.rollup:
            cadenas.addAll(decodificarRollup(pl).$3.keys);
          default:
            break;
        }
      }
    }
    expect(cadenas, isNotEmpty);
    for (final c in cadenas) {
      for (final s in [titulo, comando, 'jonatan', 'secreto', r'C:\Users', 'Banco']) {
        expect(c.contains(s), isFalse, reason: 'una cadena grabada contiene «$s»: $c');
      }
    }
    expect(diccionarios, 1);
  });
}
