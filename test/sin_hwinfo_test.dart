import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// La app nunca abre HWiNFO ni lo empaqueta: sólo lee su memoria compartida si ya está abierto.
void main() {
  test('ningún archivo de lib/ busca ni lanza HWiNFO64.exe', () {
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      expect(s.contains('HWiNFO64.exe'), isFalse, reason: f.path);
      expect(s.contains('lanzarHwinfo'), isFalse, reason: f.path);
    }
  });

  test('publicar.ps1 no descarga ni copia HWiNFO', () {
    final s = File('tool/publicar.ps1').readAsStringSync();
    expect(s.contains('hwi_'), isFalse);
    expect(s.contains(r'.cache\hwinfo'), isFalse);
    expect(File('empaquetado/HWiNFO64.INI').existsSync(), isFalse);
  });
}
