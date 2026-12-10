import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/actualizador.dart';
import 'package:monitor_sistema/textos.dart';

void main() {
  test('las versiones se buscan en la descarga pública, no en la API de GitHub', () {
    expect(fuenteActualizaciones, 'https://github.com/K0W415KI/monitor-sistema/releases/latest/download');
    // La API sin cuenta permite 60 consultas por hora por IP, compartidas con todo lo que salga por ella.
    final codigo = File('lib/actualizador.dart').readAsStringSync();
    expect(codigo, isNot(contains('vpkc_new_source_github')));
    expect(codigo, isNot(contains('https://api.github.com')));
  });

  group('el error se explica en palabras', () {
    for (final (crudo, texto) in [
      ('Network error: Network(Http(StatusCode(403)))', Tx.actLimite),
      ('Network(Http(StatusCode(403)))', Tx.actLimite),
      ('Network(Http(StatusCode(429)))', Tx.actLimite),
      ('Network(Http(StatusCode(503)))', Tx.actRespuesta(503)),
      ('Network(Http(StatusCode(404)))', Tx.actRespuesta(404)),
      ('Network(Http(HostNotFound))', Tx.actSinConexion),
      ('Network(Http(Io(Os { code: 10060, kind: TimedOut })))', Tx.actSinConexion),
      ('Size did not match', Tx.actError('Size did not match')),
      (null, Tx.actError(Tx.actErrorDesconocido)),
      ('', Tx.actError(Tx.actErrorDesconocido)),
    ]) {
      test('$crudo', () => expect(textoErrorAct(crudo), texto));
    }
  });
}
