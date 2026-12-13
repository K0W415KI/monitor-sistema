import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/formato.dart';
import 'package:monitor_sistema/graficos.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/simulacion.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/comunes.dart';
import 'package:monitor_sistema/ui/marco.dart';
import 'package:monitor_sistema/ui/rendimiento.dart';

import '../ayudas.dart';

const _gb = 1 << 30;

EstadoApp _estado(ProveedorIncidentes prov, {Map<String, Object?>? gpu, int batPct = 82, List<List<Object?>> nucleos = const [], List<List<Object>> topCpu = const [], List<List<Object>> topMem = const []}) {
  final e = EstadoApp(proveedor: prov);
  for (var i = 0; i < 3; i++) {
    e.recibir(muestra(gpu: gpu, batPct: batPct, nucleos: nucleos, topCpu: topCpu, topMem: topMem));
  }
  return e;
}

Future<void> _montar(WidgetTester t, EstadoApp e, {Paleta p = Paleta.oscura, Size tam = const Size(1100, 720), bool compacto = false}) async {
  t.view.physicalSize = tam;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  Widget w = Rendimiento(estado: e, anim: const AlwaysStoppedAnimation(1.0));
  if (compacto) w = AlcanceModo(modo: ModoMarco.compacto, child: w);
  await t.pumpWidget(envolver(w, p: p, tam: tam));
}

class _ConAumento extends _Fijo implements TendenciasApps {
  _ConAumento(this.enAumento) : super(const []);
  @override
  final Set<String> enAumento;
}

App _app(String n, double cpu, int priv, {double io = 0, int procesos = 1}) => App(
    clave: '${n.toLowerCase()}|00000000',
    nombre: n,
    procesos: procesos,
    privBytes: priv,
    wsPrivBytes: priv,
    cpuPct: cpu,
    fallosDurosSeg: 0,
    fallosBlandosSeg: 0,
    ioBytesSeg: io,
    cpuSeg: 0,
    primerPlano: false);

class _Mut implements ProveedorIncidentes {
  List<Incidente> lista = const [];
  @override
  List<Incidente> actualizar(Muestra m) => lista;
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

class _Fijo implements ProveedorIncidentes {
  _Fijo(this.lista);
  final List<Incidente> lista;
  @override
  List<Incidente> actualizar(Muestra m) => lista;
  @override
  List<Proyeccion> get proyecciones => const [];
  @override
  (int, int)? get aprendiendo => null;
}

const _nucleos = <List<Object?>>[
  ['P-core 0', 62.0, 3.4],
  ['P-core 1', 80.0, 3.2],
  ['E-core 0', null, 2.1],
  ['E-core 1', 55.0, 0.0],
];

const _gpu = <String, Object?>{
  'nombre': 'NVIDIA RTX',
  'temp': 61.0,
  'caliente': 70.0,
  'carga': 30.0,
  'potencia': 40.0,
  'memUsadaMB': 2048.0,
  'memLibreMB': 6144.0,
  'relojMHz': 1500.0,
  'ventiladorRpm': 0.0,
  'freno': false,
};

void _sinAcciones() {
  for (final s in ['Modo eficiencia', 'Pausar', 'Cerrar']) {
    expect(find.textContaining(s), findsNothing);
  }
}

void main() {
  testWidgets('con ProveedorSimulado abre en Incidentes: causa, explicación y píldora', (t) async {
    await _montar(t, _estado(ProveedorSimulado()));
    expect(find.text(Tx.incidentesN(1)), findsOneWidget);
    expect(find.text(Tx.causaProbable.toUpperCase()), findsOneWidget);
    expect(find.text('Chrome'), findsNWidgets(2)); // causa y tabla
    for (final k in [Tx.aumento, Tx.parteDelAumento, Tx.sinApp('Chrome'), Tx.empezo]) {
      expect(find.text(k), findsOneWidget);
    }
    expect(find.text(Tx.causa), findsOneWidget);
    expect(find.text(Tx.procesosInvolucrados.toUpperCase()), findsOneWidget);
    expect(find.byType(Grafico), findsOneWidget);
    _sinAcciones();
  });

  testWidgets('el gráfico lleva la serie del incidente, el límite y ValueKey(id)', (t) async {
    await _montar(t, _estado(ProveedorSimulado()));
    final g = t.widget<Grafico>(find.byType(Grafico));
    expect(g.key, const ValueKey('memoria:'));
    expect(g.umbral, 90);
    expect(g.datos.length, 1800);
  });

  testWidgets('incidente de potencia: gráfico en W (hasta máx × 1,25) con el título de potencia', (t) async {
    final inc = Incidente(
        id: 'cpu:',
        tipo: TipoIncidente.cpu,
        nivel: Nivel.advertencia,
        desde: DateTime(2026, 12, 8, 8, 22),
        titulo: Tx.potenciaAlta,
        dato: '40 W',
        serie: const [10, 20, 40],
        medida: MedidaSerie.vatios);
    await _montar(t, _estado(_Fijo([inc])));
    final g = t.widget<Grafico>(find.byType(Grafico));
    expect(g.lo, 0);
    expect(g.hi, 50);
    expect(find.text('${Tx.potencia}$sepPunto${Tx.ultimaHora}'.toUpperCase()), findsOneWidget);
  });

  testWidgets('incidente de fuga: gráfico en MB con tope adaptativo', (t) async {
    final inc = Incidente(
        id: 'fuga:app',
        tipo: TipoIncidente.fuga,
        nivel: Nivel.advertencia,
        desde: DateTime(2026, 12, 8, 8, 22),
        titulo: 'Fuga',
        dato: '',
        serie: const [800, 1000, 1200],
        medida: MedidaSerie.megabytes);
    await _montar(t, _estado(_Fijo([inc])));
    final g = t.widget<Grafico>(find.byType(Grafico));
    expect(g.hi, 1500);
  });

  testWidgets('la caché del gráfico del incidente cambia con cada serie nueva, aunque largo y último coincidan', (t) async {
    Incidente inc(List<double> serie) =>
        Incidente(id: 'cpu:', tipo: TipoIncidente.cpu, nivel: Nivel.advertencia, desde: DateTime(2026, 12, 8, 8, 22), titulo: 'CPU', dato: '', serie: serie);
    final prov = _Mut()..lista = [inc([10, 20, 30])];
    final e = _estado(prov);
    await _montar(t, e);
    final v1 = t.widget<Grafico>(find.byType(Grafico)).version;
    prov.lista = [inc([50, 60, 30])];
    e.recibir(muestra());
    await t.pump();
    expect(t.widget<Grafico>(find.byType(Grafico)).version, isNot(v1));
  });

  testWidgets('el papel causa va en advertencia y el resto neutro', (t) async {
    await _montar(t, _estado(ProveedorSimulado()));
    expect(t.widget<Pildora>(find.widgetWithText(Pildora, Tx.causa)).nivel, Nivel.advertencia);
    expect(t.widget<Pildora>(find.widgetWithText(Pildora, Tx.afectado)).nivel, isNull);
  });

  testWidgets('sin incidentes abre en Procesos', (t) async {
    await _montar(t, _estado(_Fijo(const []), topCpu: [['Chrome', 3, 12.0]]));
    expect(find.text(Tx.incidentesN(0)), findsOneWidget);
    expect(find.text(Tx.proceso.toUpperCase()), findsOneWidget);
    expect(find.text('Chrome'), findsOneWidget);
  });

  testWidgets('los incidentes de disco no se listan aquí', (t) async {
    await _montar(t, _estado(_Fijo([incidente(TipoIncidente.espacio, Nivel.critico, unidad: 'C')])));
    expect(find.text(Tx.incidentesN(0)), findsOneWidget);
    expect(find.text(Tx.proceso.toUpperCase()), findsOneWidget);
  });

  testWidgets('si el incidente seleccionado es de la sección abre en él', (t) async {
    final a = incidente(TipoIncidente.cpu, Nivel.advertencia), b = incidente(TipoIncidente.memoria, Nivel.critico);
    final e = _estado(_Fijo([a, b]));
    e.verIncidente(b.id);
    await _montar(t, e);
    expect(find.text('memoria'), findsNWidgets(2)); // título del seleccionado y su fila de la lista
    expect(find.text('cpu'), findsOneWidget); // sólo en la lista compacta
  });

  testWidgets('un segundo «Ver detalles» del mismo incidente vuelve de Procesos a Incidentes', (t) async {
    final a = incidente(TipoIncidente.cpu, Nivel.advertencia);
    final e = _estado(_Fijo([a]));
    e.verIncidente(a.id);
    await _montar(t, e);
    await t.tap(find.text(Tx.procesos));
    await t.pump();
    expect(find.text(Tx.proceso.toUpperCase()), findsOneWidget);
    e.verIncidente(a.id);
    await t.pump();
    expect(find.text(Tx.proceso.toUpperCase()), findsNothing);
    expect(find.text('cpu'), findsWidgets);
  });

  testWidgets('sin causa: carga repartida o mayor consumo', (t) async {
    final inc = Incidente(id: 'cpu:', tipo: TipoIncidente.cpu, nivel: Nivel.advertencia, desde: DateTime(2026, 12, 8, 8), titulo: 'cpu alta', dato: '', cargaRepartida: true);
    await _montar(t, _estado(_Fijo([inc])));
    expect(find.text(Tx.cargaRepartida), findsOneWidget);
    await _montar(t, _estado(_Fijo([Incidente(id: 'cpu:', tipo: TipoIncidente.cpu, nivel: Nivel.advertencia, desde: DateTime(2026, 12, 8, 8), titulo: 'cpu alta', dato: '', cargaRepartida: true)]), topCpu: [['Zoom', 2, 33.0]]));
    expect(find.text(Tx.cargaRepartida), findsOneWidget);
    expect(find.text('Zoom'), findsOneWidget); // los mayores consumos, sin nombrarlos como causa
    expect(find.text(Tx.mayorConsumo.toUpperCase()), findsOneWidget); // subrótulo sobre las filas
    expect(find.text(Tx.causaProbable.toUpperCase()), findsOneWidget);
    final inc2 = Incidente(id: 'cpu:', tipo: TipoIncidente.cpu, nivel: Nivel.advertencia, desde: DateTime(2026, 12, 8, 8), titulo: 'cpu alta', dato: '');
    await _montar(t, _estado(_Fijo([inc2]), topCpu: [['Zoom', 2, 33.0]]));
    expect(find.text(Tx.mayorConsumo.toUpperCase()), findsOneWidget);
    expect(find.text('Zoom'), findsOneWidget);
  });

  testWidgets('Procesos: une topCpu y topMem, orden por CPU y por tocar el encabezado', (t) async {
    final e = _estado(_Fijo(const []), topCpu: [
      ['Chrome', 3, 10.0],
      ['Chrome', 2, 5.0],
      ['Zoom', 1, 40.0],
    ], topMem: [
      ['Chrome', 12, 6 * _gb],
      ['Teams', 6, 1 * _gb],
    ]);
    await _montar(t, e);
    expect(find.text('40 $uPct'), findsOneWidget);
    expect(find.text('15 $uPct'), findsOneWidget); // suma de Chrome
    expect(find.text(sinDato), findsNWidgets(5)); // Zoom sin memoria, Teams sin CPU y los 3 sin disco (topCpu/topMem no lo traen)
    double y(String n) => t.getTopLeft(find.text(n)).dy;
    expect(y('Zoom'), lessThan(y('Chrome')));
    expect(y('Chrome'), lessThan(y('Teams')));
    await t.tap(find.textContaining(Tx.memoria.toUpperCase()));
    await t.pump();
    expect(y('Chrome'), lessThan(y('Teams')));
    expect(y('Teams'), lessThan(y('Zoom'))); // Zoom sin dato, al final
    await t.tap(find.textContaining(Tx.proceso.toUpperCase()));
    await t.pump();
    expect(y('Chrome'), lessThan(y('Teams')));
    expect(y('Teams'), lessThan(y('Zoom')));
  });

  testWidgets('Procesos desde m.apps: nombre visible, CPU, memoria, disco y «en aumento»', (t) async {
    final e = EstadoApp(proveedor: _ConAumento({'chrome|00000000'}));
    e.recibir(Muestra.desde({
      ...mapaMuestra(),
      'apps': [
        _app('chrome', 12, 6 * _gb, io: 3 * 1024 * 1024, procesos: 12).toList(),
        _app('Zoom', 40, _gb ~/ 2).toList(),
        _app('ms-teams', 2, _gb).toList(),
      ],
    }));
    await _montar(t, e);
    expect(find.text('chrome'), findsNothing);
    expect(find.text('Chrome'), findsOneWidget);
    expect(find.text('Microsoft Teams'), findsOneWidget);
    expect(find.text(Tx.disco.toUpperCase()), findsOneWidget);
    expect(find.text(porSegundo(3 * 1024 * 1024)), findsOneWidget);
    expect(find.text('6,0 GB'), findsOneWidget);
    final aumento = t.widget<Text>(find.text(Tx.enAumento));
    expect(aumento.style!.color, Paleta.oscura.warn);
    double y(String n) => t.getTopLeft(find.text(n)).dy;
    expect(y('Zoom'), lessThan(y('Chrome'))); // por CPU
    await t.tap(find.textContaining(Tx.memoria.toUpperCase()));
    await t.pump();
    expect(y('Chrome'), lessThan(y('Microsoft Teams')));
    await t.tap(find.textContaining(Tx.disco.toUpperCase()));
    await t.pump();
    expect(y('Chrome'), lessThan(y('Zoom')));
  });

  testWidgets('Equipo sin GPU ni batería sólo muestra Núcleos', (t) async {
    await _montar(t, _estado(_Fijo(const []), batPct: 255, nucleos: _nucleos));
    await t.tap(find.text(Tx.equipo));
    await t.pump();
    expect(find.text(Tx.nucleos.toUpperCase()), findsOneWidget);
    expect(find.text(Tx.tarjetaGrafica.toUpperCase()), findsNothing);
    expect(find.text(Tx.bateria.toUpperCase()), findsNothing);
    expect(find.textContaining('GHz'), findsWidgets);
  });

  testWidgets('Equipo con GPU y batería; compacto sin GHz', (t) async {
    await _montar(t, _estado(_Fijo(const []), gpu: _gpu, nucleos: _nucleos), compacto: true);
    await t.tap(find.text(Tx.equipo));
    await t.pump();
    expect(find.text(Tx.tarjetaGrafica.toUpperCase()), findsOneWidget);
    expect(find.text(Tx.bateria.toUpperCase()), findsOneWidget);
    expect(find.textContaining('GHz'), findsNothing);
  });

  for (final (nombre, p) in [('oscura', Paleta.oscura), ('clara', Paleta.clara)]) {
    for (final tam in const [Size(800, 520), Size(1100, 720)]) {
      testWidgets('sin desbordes: $nombre ${tam.width.toInt()}x${tam.height.toInt()}', (t) async {
        final topMem = [for (var i = 0; i < 8; i++) ['App $i', 2, (i + 1) * _gb]];
        final extra = incidente(TipoIncidente.cpu, Nivel.advertencia);
        final e = _estado(_Fijo([...ProveedorSimulado().actualizar(muestra()), extra]), gpu: _gpu, nucleos: _nucleos, topMem: topMem);
        for (final vista in [null, Tx.procesos, Tx.equipo, Tx.incidentesN(2)]) {
          await _montar(t, e, p: p, tam: tam, compacto: tam.width < 960);
          if (vista != null) {
            await t.tap(find.text(vista));
            await t.pump();
          }
          expect(t.takeException(), isNull, reason: '$vista');
        }
      });
    }
  }

  testWidgets('tocar una fila de la lista cambia el detalle', (t) async {
    final cpu = Incidente(id: 'cpu:', tipo: TipoIncidente.cpu, nivel: Nivel.advertencia, desde: DateTime(2026, 12, 8, 8), titulo: 'Titulo cpu', dato: '', serie: const [10, 20, 30], limite: 90);
    final mem = ProveedorSimulado().actualizar(muestra()).first;
    await _montar(t, _estado(_Fijo([mem, cpu])));
    expect(t.widget<Grafico>(find.byType(Grafico)).key, const ValueKey('memoria:'));
    await t.tap(find.text('Titulo cpu'));
    await t.pump();
    expect(t.widget<Grafico>(find.byType(Grafico)).key, const ValueKey('cpu:'));
    expect(find.text('Titulo cpu'), findsNWidgets(2)); // fila y encabezado del detalle
    expect(find.text(Tx.causaProbable.toUpperCase()), findsNothing);
  });

  testWidgets('el encabezado muestra desde, duración y confianza', (t) async {
    final e = EstadoApp(proveedor: ProveedorSimulado(reloj: () => DateTime(2026, 12, 8, 8, 42)), reloj: () => DateTime(2026, 12, 8, 8, 42));
    for (var i = 0; i < 3; i++) {
      e.recibir(muestra());
    }
    final desde = e.incidentes.first.desde;
    await _montar(t, e);
    expect(find.text(Tx.desde(horaCorta(desde), duracion(DateTime(2026, 12, 8, 8, 42).difference(desde)))), findsOneWidget);
    expect(find.text(Tx.confianza(Tx.alta)), findsOneWidget);
  });

  testWidgets('Procesos y Equipo tampoco muestran acciones', (t) async {
    await _montar(t, _estado(ProveedorSimulado(), gpu: _gpu, nucleos: _nucleos));
    for (final v in [Tx.procesos, Tx.equipo]) {
      await t.tap(find.text(v));
      await t.pump();
      _sinAcciones();
    }
  });

  testWidgets('al cambiar de estado el listener pasa al nuevo y el viejo no falla', (t) async {
    final a = _estado(_Fijo(const [])), b = _estado(ProveedorSimulado());
    t.view.physicalSize = const Size(1100, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Widget con(EstadoApp e) => envolver(Rendimiento(estado: e, anim: const AlwaysStoppedAnimation(1.0)));
    await t.pumpWidget(con(a));
    await t.pumpWidget(con(b));
    a.verIncidente('memoria:'); // notifica al estado viejo: ya no hay listener
    b.verIncidente('memoria:');
    await t.pump();
    expect(t.takeException(), isNull);
    expect(find.text(Tx.causaProbable.toUpperCase()), findsOneWidget);
  });

  testWidgets('Segmentado cambia de opción', (t) async {
    var v = 1;
    await t.pumpWidget(envolver(StatefulBuilder(
        builder: (c, set) => Segmentado<int>(opciones: const [(1, 'Uno'), (2, 'Dos')], valor: v, onCambio: (x) => set(() => v = x)))));
    await t.tap(find.text('Dos'));
    expect(v, 2);
  });

  testWidgets('verEquipo abre la vista Equipo, recién montada o ya abierta', (t) async {
    final e = _estado(_Fijo(const []), gpu: _gpu, nucleos: _nucleos)..verEquipo();
    await _montar(t, e);
    expect(find.text(Tx.tarjetaGrafica.toUpperCase()), findsOneWidget);
    await t.pumpWidget(const SizedBox()); // otro State: el de antes ya quedó en Equipo
    final e2 = _estado(_Fijo(const []), gpu: _gpu, nucleos: _nucleos);
    await _montar(t, e2);
    expect(find.text(Tx.tarjetaGrafica.toUpperCase()), findsNothing);
    e2.verEquipo();
    await t.pump();
    expect(find.text(Tx.tarjetaGrafica.toUpperCase()), findsOneWidget);
  });
}
