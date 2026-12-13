// Medidas con la fuente real de la app (Segoe UI Variable, de Windows): la fuente de prueba da 1 em por letra y no
// sirve para saber si un texto se corta. Archivo aparte: la fuente cargada vale para todo el archivo.
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/reglas.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/marco.dart';
import 'package:monitor_sistema/ui/resumen.dart';

import '../ayudas.dart';

Future<void> _cargarFuente() async {
  final f = File(r'C:\Windows\Fonts\SegUIVar.ttf');
  final l = FontLoader('Segoe UI Variable Text')..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
  await l.load();
}

void main() {
  for (final (nombre, tam, modo) in const [
    ('ventana 1100 × 720 (contenido 926 × 648)', Size(926, 648), ModoMarco.normal),
    ('íconos, ventana 960 × 640 (contenido 880 × 568)', Size(880, 568), ModoMarco.iconos),
  ]) {
    for (final (presion, gpu) in const [(Presion.elevada, false), (Presion.frenando, false), (Presion.frenando, true)]) {
      testWidgets('tarjeta Temperatura sin grados: «${presion.name} · presión térmica» no se corta en $nombre${gpu ? ', con tarjeta gráfica' : ''}', (t) async {
        await t.runAsync(_cargarFuente);
        final e = EstadoApp(proveedor: ReglasDePiso());
        for (var i = 0; i < 30; i++) {
          e.recibir(muestra(temp: null, hwOk: false, potencia: null, presion: presion,
              gpu: gpu ? const {'nombre': 'NVIDIA GeForce RTX 3060', 'carga': 15.0, 'temp': 52.0, 'memUsadaMB': 1400.0, 'memTotalMB': 12115.0} : null));
        }
        t.view.physicalSize = tam;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(envolver(AlcanceModo(modo: modo, child: Resumen(estado: e, anim: const AlwaysStoppedAnimation(1.0))), tam: tam));
        expect(t.takeException(), isNull);
        final valor = presion == Presion.elevada ? Tx.presionElevada : Tx.presionFrenando;
        final f = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith(valor));
        final rp = t.renderObject<RenderParagraph>(f);
        expect(rp.didExceedMaxLines, isFalse, reason: 'se corta «${rp.text.toPlainText()}» en ${rp.size.width} px');
        final titulo = t.renderObject<RenderParagraph>(find.text(Tx.sinTemperaturaCpu));
        expect(titulo.didExceedMaxLines, isFalse, reason: 'se corta «${Tx.sinTemperaturaCpu}»');
      });
    }
  }

  testWidgets('tarjeta gráfica: etiqueta, grados y memoria no se cortan (926 × 648); en compacto, «GPU» (720 × 448)', (t) async {
    await t.runAsync(_cargarFuente);
    final e = EstadoApp(proveedor: ReglasDePiso());
    for (var i = 0; i < 30; i++) {
      e.recibir(muestra(temp: null, hwOk: false, gpu: const {'nombre': 'NVIDIA GeForce RTX 3060', 'carga': 100.0, 'temp': 88.0, 'memUsadaMB': 11900.0, 'memTotalMB': 24576.0}));
    }
    for (final (tam, modo, etiqueta) in const [(Size(926, 648), ModoMarco.normal, 'TARJETA GRÁFICA'), (Size(720, 448), ModoMarco.compacto, 'GPU')]) {
      t.view.physicalSize = tam;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(envolver(AlcanceModo(modo: modo, child: Resumen(estado: e, anim: const AlwaysStoppedAnimation(1.0))), tam: tam));
      expect(t.takeException(), isNull);
      for (final texto in [etiqueta, '88 °C', if (modo == ModoMarco.normal) '11,6 / 24 GB']) {
        final rp = t.renderObject<RenderParagraph>(find.text(texto).first); // «GPU» también está en la leyenda
        expect(rp.didExceedMaxLines, isFalse, reason: 'se corta «$texto» en $tam');
      }
    }
  });
}
