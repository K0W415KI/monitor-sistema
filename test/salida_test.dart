import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/main.dart';

void main() {
  group('guardarPendiente', () {
    test('vuelca el historial y guarda el motor a la vez, con la misma espera', () async {
      final historial = Completer<bool>(), motor = Completer<void>();
      final esperas = <Duration>[];
      var guardados = 0;
      var listo = false;
      final f = guardarPendiente(const Duration(seconds: 5), volcar: (e) {
        esperas.add(e);
        return historial.future;
      }, guardarMotor: () {
        guardados++;
        return motor.future;
      }).then((_) => listo = true);
      await Future<void>.delayed(Duration.zero);
      expect(esperas, [const Duration(seconds: 5)]);
      expect(guardados, 1); // empezaron los dos sin esperar uno al otro
      historial.complete(true);
      await Future<void>.delayed(Duration.zero);
      expect(listo, isFalse);
      motor.complete();
      await f;
      expect(listo, isTrue);
    });

    test('un fallo de uno no impide el otro ni lanza', () async {
      var motor = false;
      await guardarPendiente(const Duration(seconds: 1),
          volcar: (_) async => throw StateError('lector muerto'), guardarMotor: () async => motor = true);
      expect(motor, isTrue);
      var volcado = false;
      await guardarPendiente(const Duration(seconds: 1), volcar: (_) async => volcado = true, guardarMotor: () async {
        throw const FileSystemException('sin acceso');
      });
      expect(volcado, isTrue);
    });

    test('no espera más que la espera aunque uno no termine nunca', () async {
      final sw = Stopwatch()..start();
      await guardarPendiente(const Duration(milliseconds: 100),
          volcar: (_) => Completer<bool>().future, guardarMotor: () => Completer<void>().future);
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('sin motor sólo vuelca', () async {
      var volcado = false;
      await guardarPendiente(const Duration(seconds: 1), volcar: (_) async => volcado = true);
      expect(volcado, isTrue);
    });
  });
}
