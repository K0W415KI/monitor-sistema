import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/textos.dart';

final voseo = RegExp(
    r'(?<![\p{L}])(abrí|revisá|conectá|entrás|tenés|podés|querés|hacé|mirá|elegí|fijate)(?![\p{L}])',
    unicode: true,
    caseSensitive: false);

void main() {
  test('sin voseo en textos.dart', () {
    final s = File('lib/textos.dart').readAsStringSync();
    expect(voseo.allMatches(s).map((m) => m.group(0)), isEmpty);
  });

  test('la guardia de voseo detecta palabras acentuadas', () {
    expect(voseo.hasMatch('Abrí HWiNFO'), isTrue);
    expect(voseo.hasMatch('cuando entrás'), isTrue);
    expect(voseo.hasMatch('Abrir HWiNFO'), isFalse);
  });

  test('sin textos visibles fuera de textos.dart en lib/ui', () {
    final dir = Directory('lib/ui');
    if (!dir.existsSync()) return;
    for (final f in dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))) {
      final s = f.readAsStringSync();
      expect(RegExp(r"Text\(\s*'").hasMatch(s), isFalse, reason: f.path);
    }
  });

  test('textos con datos', () {
    expect(Tx.sinLecturasDesde('10:42'), 'Sin lecturas desde 10:42');
    expect(Tx.confianza(Tx.alta), 'Confianza: alta');
    expect(Tx.desde('10:42', '5 min'), 'desde 10:42 · 5 min');
    expect(Tx.yMas(3), 'y 3 más');
    expect(Tx.aprendiendo(2, 3),
        'Aprendiendo lo normal de este equipo · día 2 de 3');
    expect(Tx.cadaPunto(10), 'cada punto: 10 % de probabilidad');
    expect(Tx.libres('120 GB'), '120 GB libres');
    expect(Tx.discoCasiLleno('C:'), 'Disco C: casi lleno');
    expect(Tx.saludDisco('C:'),
        'El disco C: reporta un problema S.M.A.R.T.');
    expect(Tx.enUso('86 %'), '86 % en uso');
    expect(Tx.sostenido('90 %'), '90 % sostenido');
    expect(Tx.quedanLibres('4 GB'), 'Quedan 4 GB libres');
    expect(Tx.sinApp('Chrome'), 'Sin Chrome, la memoria estaría en');
    expect(Tx.antesQueElResto('3 min'), '3 min antes que el resto');
    expect(Tx.sinAppCpu('Chrome'), 'Sin Chrome, la CPU estaría en');
    expect(Tx.esperado(Tx.cargaUpdate), 'esperado: Windows Update');
    expect(Tx.papelEsperado, 'esperado');
    expect(Tx.entreDias('3', '5'), 'entre 3 y 5 días');
    expect(Tx.masProbable('4'), 'más probable: 4 días');
    expect(Tx.abrirAlIniciar, 'Abrir al iniciar sesión');
    expect(Tx.abrirAlIniciarDesc, 'Se abre sola cuando inicias sesión en Windows.');
  });
}
