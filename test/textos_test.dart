import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/formato_base.dart';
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

  test('días en singular y plural (0, 1 y 2)', () {
    expect(Tx.dias(1), '1 día');
    expect(Tx.dias(2), '2 días');
    expect(Tx.enDias(0), Tx.enMenosDeUnDia);
    expect(Tx.enDias(1), 'en ≈ 1 día');
    expect(Tx.enDias(2), 'en ≈ 2 días');
    expect(Tx.entreDias(0, 0), Tx.enMenosDeUnDia);
    expect(Tx.entreDias(0, 1), 'en menos de 1 día');
    expect(Tx.entreDias(0, 2), 'en menos de 2 días');
    expect(Tx.entreDias(1, 1), 'en ≈ 1 día');
    expect(Tx.entreDias(1, 2), 'entre 1 y 2 días');
    expect(Tx.masProbable(0), 'más probable: menos de un día');
    expect(Tx.masProbable(1), 'más probable: 1 día');
    expect(Tx.masProbable(2), 'más probable: 2 días');
    expect(Tx.enMasDeDias(0), Tx.enMenosDeUnDia);
    expect(Tx.enMasDeDias(1), 'en más de 1 día');
    expect(Tx.enMasDeDias(2), 'en más de 2 días');
    expect(Tx.podriaLlenarseEn(0), 'podría llenarse en menos de un día');
    expect(Tx.podriaLlenarseEn(1), 'podría llenarse en ≈ 1 día');
    expect(Tx.podriaLlenarseEn(2), 'podría llenarse en ≈ 2 días');
  });

  test('revisión final: años, salud de la batería, rango del límite y minúscula tras el punto medio', () {
    expect(Tx.anios(0), 'menos de un año');
    expect(Tx.anios(1), '≈ 1 año');
    expect(Tx.anios(4), '≈ 4 años');
    expect(Tx.bateriaTasa(80, 0), '80 %');
    expect(Tx.bateriaTasa(80, 2), '80 % · −2 %/mes');
    expect(Tx.limiteEntre(rangoDuracion(const Duration(minutes: 12), const Duration(minutes: 25))), 'llega al límite en 12 a 25 min');
    expect(rangoDuracion(const Duration(minutes: 50), const Duration(minutes: 90)), '50 min a 1 h 30 min');
    expect(Tx.posibleEnDias(0), 'posible en menos de un día');
    expect(Tx.posibleEnDias(3), 'posible en ≈ 3 días');
    final tras = Tx.sinPotencia.split(sepPunto)[1];
    expect(tras[0], tras[0].toLowerCase());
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
    expect(Tx.entreDias(3, 5), 'entre 3 y 5 días');
    expect(Tx.masProbable(4), 'más probable: 4 días');
    expect(Tx.abrirAlIniciar, 'Abrir al iniciar sesión');
    expect(Tx.abrirAlIniciarDesc, 'Se abre sola cuando inicias sesión en Windows.');
  });
}
