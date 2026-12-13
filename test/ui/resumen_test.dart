import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/formato.dart';
import 'package:monitor_sistema/graficos.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/reglas.dart';
import 'package:monitor_sistema/simulacion.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/comunes.dart';
import 'package:monitor_sistema/ui/marco.dart';
import 'package:monitor_sistema/ui/resumen.dart';

import '../ayudas.dart';

const _gb = 1 << 30;

const _gpu = <String, Object?>{'nombre': 'NVIDIA GeForce RTX 3060', 'carga': 37.0, 'temp': 64.0, 'memUsadaMB': 2048.0, 'memTotalMB': 12288.0};

EstadoApp _estado(ProveedorIncidentes prov, {Presion presion = Presion.normal, double? limiteRend, int n = 30, double ramPct = 40, double? temp = 61, double? potencia = 9.4, List<List<Object>>? topMem, Map<String, Object?>? gpu}) {
  final e = EstadoApp(proveedor: prov);
  for (var i = 0; i < n; i++) {
    e.recibir(muestra(ramPct: ramPct, temp: temp, potencia: potencia, hwOk: temp != null, presion: presion, limiteRend: limiteRend, topMem: topMem ?? const [], gpu: gpu));
  }
  return e;
}

Future<void> _montar(WidgetTester t, EstadoApp e, {Paleta p = Paleta.oscura, Size tam = const Size(1100, 720), bool compacto = false}) async {
  t.view.physicalSize = tam;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  Widget w = Resumen(estado: e, anim: const AlwaysStoppedAnimation(1.0));
  if (compacto) w = AlcanceModo(modo: ModoMarco.compacto, child: w);
  await t.pumpWidget(envolver(w, p: p, tam: tam));
}

Valor _valor(WidgetTester t, String numero) => t.widget<Valor>(find.byWidgetPredicate((w) => w is Valor && w.numero == numero));

/// Proveedor sin incidentes que informa apps en aumento (por clave).
class _ConAumento implements ProveedorIncidentes, TendenciasApps {
  _ConAumento(this.enAumento);
  @override
  final Set<String> enAumento;
  @override
  List<Incidente> actualizar(Muestra m) => const [];
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

App _app(String n, double cpu, int priv, {int procesos = 1}) => App(
    clave: '${n.toLowerCase()}|00000000',
    nombre: n,
    procesos: procesos,
    privBytes: priv,
    wsPrivBytes: priv,
    cpuPct: cpu,
    fallosDurosSeg: 0,
    fallosBlandosSeg: 0,
    ioBytesSeg: 0,
    cpuSeg: 0,
    primerPlano: false);

Muestra _conApps(List<App> apps) => Muestra.desde({...mapaMuestra(), 'apps': [for (final a in apps) a.toList()]});

class _Mut implements ProveedorIncidentes {
  List<Incidente> lista = const [];
  @override
  List<Incidente> actualizar(Muestra m) => lista;
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

void main() {
  testWidgets('la franja de un incidente sin dato no deja separador colgado', (t) async {
    final prov = _Mut()..lista = [incidente(TipoIncidente.temperatura, Nivel.advertencia)];
    await _montar(t, _estado(prov));
    expect(find.text(TipoIncidente.temperatura.name), findsOneWidget);
    expect(find.textContaining(sepPunto), findsNothing);
  });

  testWidgets('sólo flags de límite con presión frenando: la tarjeta muestra Frenando, no Sin datos', (t) async {
    await _montar(t, _estado(ReglasDePiso(), presion: Presion.frenando, temp: null, potencia: null));
    expect(find.textContaining('${Tx.presionFrenando} · ${Tx.presionTermicaDetalle}', findRichText: true), findsOneWidget);
    expect(find.textContaining('${Tx.sinDatos} · ${Tx.presionTermicaDetalle}', findRichText: true), findsNothing);
  });

  testWidgets('sin incidentes no hay franja', (t) async {
    await _montar(t, _estado(ReglasDePiso()));
    expect(find.text(Tx.verDetalles), findsNothing);
    expect(find.text(Tx.ultimos15.toUpperCase()), findsOneWidget);
    expect(find.text(Tx.mayorConsumo.toUpperCase()), findsOneWidget);
  });

  testWidgets('con ProveedorSimulado la franja muestra el aviso y Ver detalles lleva a Rendimiento', (t) async {
    final e = _estado(ProveedorSimulado());
    await _montar(t, e);
    expect(find.text('Uso de memoria alto · Chrome aumentó 2,1 GB en 20 min'), findsOneWidget);
    expect(find.text(Tx.advertencia), findsOneWidget);
    await t.tap(find.text(Tx.verDetalles));
    expect(e.seccion, Seccion.rendimiento);
    expect(e.incidenteSeleccionado, 'memoria:');
  });

  testWidgets('sin temperatura ni potencia: explica qué falta y «Ver cómo» lleva a Ajustes', (t) async {
    final e = _estado(ReglasDePiso(), temp: null, potencia: null);
    await _montar(t, e);
    expect(find.text(Tx.sinTemperaturaCpu), findsOneWidget);
    expect(find.text(Tx.sinPotencia), findsOneWidget);
    await t.tap(find.text(Tx.verComo));
    expect(e.seccion, Seccion.ajustes);
  });

  testWidgets('sin grados: la tarjeta Temperatura muestra la presión térmica; frenando en warn', (t) async {
    await _montar(t, _estado(ReglasDePiso(), temp: null, potencia: null));
    expect(find.textContaining(Tx.presionTermicaDetalle, findRichText: true), findsOneWidget);
    expect(find.textContaining('${Tx.sinDatos} · ${Tx.presionTermicaDetalle}', findRichText: true), findsOneWidget);
    expect(find.textContaining(Tx.presionNormal, findRichText: true), findsNothing);
    await _montar(t, _estado(ReglasDePiso(), presion: Presion.frenando, limiteRend: 60, temp: null, potencia: null));
    final p = Paleta.oscura;
    final r = t.widget<RichText>(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(Tx.presionFrenando)));
    final hojas = <TextSpan>[];
    r.text.visitChildren((x) {
      if (x is TextSpan && x.text == Tx.presionFrenando) hojas.add(x);
      return true;
    });
    expect(hojas.single.style!.color, p.warn);
    expect(find.text(Tx.sinTemperaturaCpu), findsOneWidget);
  });

  testWidgets('800 × 520 con el estado más largo (Frenando): sin desbordes', (t) async {
    await _montar(t, _estado(ReglasDePiso(), presion: Presion.frenando, limiteRend: 60, temp: null, potencia: null), tam: const Size(800, 520), compacto: true);
    expect(t.takeException(), isNull);
    expect(find.textContaining(Tx.presionFrenando, findRichText: true), findsOneWidget);
  });

  testWidgets('sin temperatura ni potencia a 800 × 520 (compacto): sin excepciones y con «Ver cómo»', (t) async {
    await _montar(t, _estado(ReglasDePiso(), temp: null, potencia: null), tam: const Size(800, 520), compacto: true);
    expect(t.takeException(), isNull);
    expect(find.text(Tx.sinTemperaturaCpu), findsOneWidget);
    expect(find.text(Tx.verComo), findsOneWidget);
  });

  testWidgets('sin grados, fuera de compacto «Sin temperatura del procesador» puede ocupar dos líneas (no se corta)', (t) async {
    for (final tam in const [Size(1100, 720), Size(1084, 681)]) {
      await _montar(t, _estado(ReglasDePiso(), presion: Presion.frenando, limiteRend: 60, temp: null, potencia: null), tam: tam);
      expect(t.takeException(), isNull);
      expect(t.widget<Text>(find.text(Tx.sinTemperaturaCpu)).maxLines, 2);
    }
    await _montar(t, _estado(ReglasDePiso(), temp: null, potencia: null), tam: const Size(800, 520), compacto: true);
    expect(t.widget<Text>(find.text(Tx.sinTemperaturaCpu)).maxLines, 1);
  });

  testWidgets('sin grados: el valor de la presión va primero; en compacto, sin el «presión térmica»', (t) async {
    for (final (tam, modo) in const [(Size(926, 648), false), (Size(720, 448), true)]) {
      await _montar(t, _estado(ReglasDePiso(), presion: Presion.elevada, temp: null, potencia: null), tam: tam, compacto: modo);
      final r = t.widget<RichText>(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith(Tx.presionElevada)));
      expect(r.text.toPlainText(), modo ? Tx.presionElevada : '${Tx.presionElevada}$sepPunto${Tx.presionTermicaDetalle}');
    }
  });

  testWidgets('con Energy Meter la potencia se muestra aunque no haya grados', (t) async {
    await _montar(t, _estado(ReglasDePiso(), temp: null, potencia: 9.4));
    expect(find.text(Tx.sinPotencia), findsNothing);
    expect(find.text(Tx.sinTemperaturaCpu), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Valor && w.numero == '9,4'), findsOneWidget);
  });

  testWidgets('con ramPct 86 el valor de memoria va en warn; CPU en tx', (t) async {
    await _montar(t, _estado(ReglasDePiso(), ramPct: 86));
    expect(_valor(t, '86').color, Paleta.oscura.warn);
    expect(_valor(t, '18').color, isNull);
  });

  testWidgets('Mayor consumo usa topMem con memoria; la causa no se marca «en aumento» si el proveedor no lo dice', (t) async {
    final e = _estado(ProveedorSimulado(), ramPct: 86, topMem: [
      ['Chrome', 12, (6.2 * _gb).round()],
      ['Visual Studio Code', 9, (1.8 * _gb).round()],
      ['Teams', 6, (1.1 * _gb).round()],
    ]);
    await _montar(t, e);
    expect(find.text('Chrome'), findsOneWidget);
    expect(find.text('Teams'), findsOneWidget);
    expect(find.text('1,8 GB'), findsOneWidget);
    expect(find.text('6,2 GB'), findsOneWidget);
    expect(find.textContaining(Tx.enAumento, findRichText: true), findsNothing);
  });

  testWidgets('Mayor consumo usa m.apps con el nombre visible y «en aumento» en warn para las apps en aumento', (t) async {
    final e = EstadoApp(proveedor: _ConAumento({'chrome|00000000'}));
    e.recibir(_conApps([_app('chrome', 40, 2 * _gb, procesos: 12), _app('ms-teams', 10, _gb), _app('rara', 5, _gb)]));
    await _montar(t, e);
    expect(find.text('chrome'), findsNothing);
    expect(find.text('Chrome'), findsOneWidget);
    expect(find.text('Microsoft Teams'), findsOneWidget);
    expect(find.text('rara'), findsOneWidget);
    final fila = t.widget<Text>(find.byWidgetPredicate((w) => w is Text && (w.textSpan?.toPlainText() ?? '') == '40 % · ${Tx.enAumento}'));
    final spans = (fila.textSpan! as TextSpan).children!.cast<TextSpan>();
    expect(spans.last.style!.color, Paleta.oscura.warn);
    expect(find.text('10 %'), findsOneWidget); // Teams no está en aumento
    double y(String n) => t.getTopLeft(find.text(n)).dy;
    expect(y('Chrome'), lessThan(y('Microsoft Teams')));
  });

  for (final (nombre, p) in [('oscura', Paleta.oscura), ('clara', Paleta.clara)]) {
    for (final tam in const [Size(800, 520), Size(1100, 720)]) {
      testWidgets('sin desbordes: $nombre ${tam.width.toInt()}x${tam.height.toInt()}', (t) async {
        final topMem = [for (var i = 0; i < 8; i++) ['App $i', 2, (i + 1) * _gb]];
        await _montar(t, _estado(ProveedorSimulado(), ramPct: 86, topMem: topMem), p: p, tam: tam, compacto: tam.width < 960);
        expect(t.takeException(), isNull);
        await _montar(t, _estado(ReglasDePiso(), temp: null, potencia: null, topMem: topMem), p: p, tam: tam, compacto: tam.width < 960);
        expect(t.takeException(), isNull);
        await _montar(t, _estado(ReglasDePiso(), temp: null, topMem: topMem, gpu: _gpu), p: p, tam: tam, compacto: tam.width < 960);
        expect(t.takeException(), isNull);
        expect(find.text((tam.width < 960 ? Tx.gpu : Tx.tarjetaGrafica).toUpperCase()), findsWidgets);
      });
    }
  }

  testWidgets('con menos de 30 muestras Últimos 15 minutos dice «Juntando datos…»; minicurvas con 2 puntos o más', (t) async {
    await _montar(t, _estado(ReglasDePiso(), n: 1));
    expect(find.text(Tx.juntandoDatos), findsOneWidget);
    expect(find.byType(Grafico), findsNothing, reason: 'con 1 punto tampoco hay minicurvas');
    await _montar(t, _estado(ReglasDePiso(), n: 2));
    expect(find.text(Tx.juntandoDatos), findsOneWidget);
    expect(find.byType(Grafico), findsNWidgets(4));
    await _montar(t, _estado(ReglasDePiso(), n: 30));
    expect(find.text(Tx.juntandoDatos), findsNothing);
    expect(find.byType(Grafico), findsNWidgets(5));
  });

  testWidgets('modo compacto: sin minigráficos y tarjetas bajas', (t) async {
    await _montar(t, _estado(ReglasDePiso()), tam: const Size(800, 520), compacto: true);
    final alto = t.getSize(find.byType(Tarjeta).first).height;
    expect(alto, lessThan(70));
    expect(find.byType(Grafico), findsOneWidget); // sólo el de 15 minutos
  });

  testWidgets('modo normal: minigráfico en cada tarjeta con dato', (t) async {
    await _montar(t, _estado(ReglasDePiso()));
    expect(find.byType(Grafico), findsNWidgets(5));
  });

  testWidgets('el gráfico de 15 minutos sigue al tipo de incidente y no reutiliza el caché', (t) async {
    final prov = _Mut();
    final e = EstadoApp(proveedor: prov);
    for (var i = 0; i < 30; i++) {
      e.recibir(muestra(cpu: 10.0 + i * 10, ramPct: 40.0 + i));
    }
    await _montar(t, e);
    Grafico g() => t.widget<Grafico>(find.byType(Grafico).last);
    bool es(Serie s) => listEquals(g().datos, s.ventana(450).$1);
    final h = e.historial;
    final casos = <(TipoIncidente?, Serie, Color)>[
      (null, h.ram, Paleta.oscura.chart),
      (TipoIncidente.memoria, h.ram, Paleta.oscura.warn),
      (TipoIncidente.cpu, h.cpu, Paleta.oscura.warn),
      (TipoIncidente.fuga, h.ram, Paleta.oscura.warn),
      (TipoIncidente.espacio, h.ram, Paleta.oscura.chart),
      (TipoIncidente.saludDisco, h.ram, Paleta.oscura.chart),
    ];
    State? anterior;
    for (final (tipo, serie, color) in casos) {
      prov.lista = tipo == null ? const [] : [incidente(tipo, Nivel.advertencia)];
      e.recibir(muestra(cpu: 10, ramPct: 40)); // ram y cpu suben de versión juntas
      await t.pump();
      expect(es(serie), isTrue, reason: '$tipo');
      expect(g().linea, color, reason: '$tipo');
      final estado = t.state(find.byType(Grafico).last);
      if (anterior != null && tipo == TipoIncidente.cpu) expect(identical(estado, anterior), isFalse);
      anterior = estado;
    }
    // temperatura: serie de temperatura
    prov.lista = [incidente(TipoIncidente.temperatura, Nivel.advertencia)];
    e.recibir(muestra(temp: 80));
    await t.pump();
    expect(es(h.temp), isTrue);
    expect(g().datos2, isNull);
  });

  testWidgets('incidente de potencia: el gráfico de 15 minutos resalta la potencia en W', (t) async {
    final prov = _Mut();
    final e = EstadoApp(proveedor: prov);
    for (var i = 0; i < 30; i++) {
      e.recibir(muestra(potencia: i < 25 ? 10 : 10.0 + 5 * (i - 25)));
    }
    prov.lista = [
      Incidente(
          id: 'cpu:',
          tipo: TipoIncidente.cpu,
          nivel: Nivel.advertencia,
          desde: DateTime(2026, 12, 8),
          titulo: Tx.potenciaAlta,
          dato: '',
          medida: MedidaSerie.vatios)
    ];
    e.recibir(muestra(potencia: 40));
    await _montar(t, e);
    final g = t.widget<Grafico>(find.byType(Grafico).last);
    expect(listEquals(g.datos, e.historial.pot.ventana(450).$1), isTrue);
    expect(g.linea, Paleta.oscura.warn);
    expect(g.datos2, isNull);
    expect(g.hi, 50);
  });

  testWidgets('con varios incidentes la franja muestra el de mayor nivel', (t) async {
    final prov = _Mut()..lista = [incidente(TipoIncidente.cpu, Nivel.advertencia), incidente(TipoIncidente.memoria, Nivel.critico), incidente(TipoIncidente.espacio, Nivel.info)];
    final e = EstadoApp(proveedor: prov)..recibir(muestra());
    await _montar(t, e);
    expect(find.text(Tx.critico), findsOneWidget);
    expect(find.textContaining('memoria'), findsOneWidget);
    await t.tap(find.text(Tx.verDetalles));
    expect(e.incidenteSeleccionado, 'memoria:');
  });

  testWidgets('con tarjeta gráfica: quinta tarjeta con carga, grados y memoria; sin ella, cuatro', (t) async {
    await _montar(t, _estado(ReglasDePiso()));
    expect(find.text(Tx.tarjetaGrafica.toUpperCase()), findsNothing);
    await _montar(t, _estado(ReglasDePiso(), gpu: _gpu));
    expect(find.text(Tx.tarjetaGrafica.toUpperCase()), findsOneWidget);
    expect(_valor(t, '37').color, isNull);
    expect(find.text('64 °C'), findsOneWidget);
    expect(find.text('2,0 / 12 GB'), findsOneWidget);
    expect(find.byType(Grafico), findsNWidgets(6));
  });

  testWidgets('tarjeta gráfica caliente: grados en warn, nunca en rojo sin incidente', (t) async {
    for (final temp in [85.0, 97.0]) {
      await _montar(t, _estado(ReglasDePiso(), gpu: {..._gpu, 'temp': temp}));
      final txt = t.widget<Text>(find.text('${temp.round()} °C'));
      expect(txt.style!.color, Paleta.oscura.warn);
    }
  });

  testWidgets('sin carga informada la tarjeta gráfica lo explica; compacto sin minigráfico ni memoria', (t) async {
    await _montar(t, _estado(ReglasDePiso(), gpu: {..._gpu, 'carga': null}));
    expect(find.text(Tx.sinCargaGrafica), findsOneWidget);
    await _montar(t, _estado(ReglasDePiso(), gpu: _gpu), tam: const Size(800, 520), compacto: true);
    expect(find.text('2,0 / 12 GB'), findsNothing);
    expect(find.byType(Grafico), findsOneWidget);
  });

  testWidgets('tocar la tarjeta gráfica lleva a Rendimiento › Equipo', (t) async {
    final e = _estado(ReglasDePiso(), gpu: _gpu);
    await _montar(t, e);
    await t.tap(find.text(Tx.tarjetaGrafica.toUpperCase()));
    expect(e.seccion, Seccion.rendimiento);
    expect(e.tomarPedidoEquipo(), isTrue);
    expect(e.tomarPedidoEquipo(), isFalse);
  });

  testWidgets('Últimos 15 minutos: la GPU reemplaza a la CPU sólo si estuvo claramente más cargada; con leyenda', (t) async {
    final e = _estado(ReglasDePiso(), gpu: {..._gpu, 'carga': 80.0});
    await _montar(t, e);
    var g = t.widget<Grafico>(find.byType(Grafico).last);
    expect(listEquals(g.datos2, e.historial.gpu.ventana(450).$1), isTrue);
    expect(find.text(Tx.gpu), findsOneWidget);
    expect(find.text(Tx.memoria), findsWidgets);
    final e2 = _estado(ReglasDePiso(), gpu: {..._gpu, 'carga': 22.0});
    await _montar(t, e2);
    g = t.widget<Grafico>(find.byType(Grafico).last);
    expect(listEquals(g.datos2, e2.historial.cpu.ventana(450).$1), isTrue, reason: '22 % no supera a la CPU (18 %) por 10 puntos');
    expect(find.text(Tx.gpu), findsNothing);
  });
}
