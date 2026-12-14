import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Recorre los imports (y exports) de [raiz] dentro de lib/ y devuelve los de Flutter que alcanza, con quién los trae.
List<String> _flutterAlcanzable(String raiz) {
  final malos = <String>[];
  final vistos = <String>{};
  final pendientes = [File(raiz).absolute.path];
  final directiva = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);
  final lib = Directory('lib').absolute.path;
  while (pendientes.isNotEmpty) {
    final ruta = pendientes.removeLast();
    if (!vistos.add(ruta)) continue;
    for (final m in directiva.allMatches(File(ruta).readAsStringSync())) {
      final u = m.group(1)!;
      if (u.startsWith('package:flutter/') || u.startsWith('package:material_ui/') || u == 'dart:ui') {
        malos.add('$u (desde ${ruta.substring(lib.length + 1)})');
      } else if (u.startsWith('package:monitor_sistema/')) {
        pendientes.add(File('$lib/${u.substring('package:monitor_sistema/'.length)}').absolute.path);
      } else if (!u.contains(':')) {
        pendientes.add(File(File(ruta).parent.uri.resolve(u).toFilePath()).absolute.path);
      }
    }
  }
  return malos;
}

void main() {
  test('el lector (y lo que importa) no arrastra Flutter: los scripts de tool/ corren con dart run', () {
    expect(_flutterAlcanzable('lib/lector.dart'), isEmpty);
  });

  test('el isolate de acciones tampoco: tool/probar_acciones.dart usa el código real', () {
    expect(_flutterAlcanzable('lib/acciones/isolate.dart'), isEmpty);
  });

  test('la API del celular tampoco: el servidor y el formato se prueban sin interfaz', () {
    for (final f in ['lib/remoto/api.dart', 'lib/remoto/servidor.dart', 'lib/remoto/vinculo.dart', 'lib/remoto/mac.dart']) {
      expect(_flutterAlcanzable(f), isEmpty, reason: f);
    }
  });
}
