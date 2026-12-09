import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/estado.dart';
import 'package:monitor_sistema/formato.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/reglas.dart';
import 'package:monitor_sistema/textos.dart';
import 'package:monitor_sistema/ui/comunes.dart';
import 'package:monitor_sistema/ui/disco.dart';

import '../ayudas.dart';

const _gb = 1 << 30;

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

Map<String, Object?> _disco97({String nombre = 'NVMe 512 GB', List<String> letras = const ['C']}) =>
    discoMap(nombre: nombre, letras: letras, libre: 15 * _gb, total: 500 * _gb);

EstadoApp _estado(ProveedorIncidentes prov, List<Map<String, Object?>> discos, {int muestras = 3}) {
  final e = EstadoApp(proveedor: prov);
  for (var i = 0; i < muestras; i++) {
    e.recibir(muestra(discos: discos));
  }
  return e;
}

Future<void> _montar(WidgetTester t, EstadoApp e,
    {Paleta p = Paleta.oscura, Size tam = const Size(1100, 720), void Function(String)? alUri}) async {
  t.view.physicalSize = tam;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(envolver(DiscoPantalla(estado: e, onAbrirUri: alUri), p: p, tam: tam));
}

Color? _colorRico(WidgetTester t, String numero) {
  Color? buscar(InlineSpan s) {
    if (s is! TextSpan) return null;
    if (s.text == numero) return s.style?.color;
    for (final c in s.children ?? const <InlineSpan>[]) {
      final r = buscar(c);
      if (r != null) return r;
    }
    return null;
  }

  for (final w in t.widgetList<RichText>(find.byType(RichText))) {
    final r = buscar(w.text);
    if (r != null) return r;
  }
  return null;
}

void main() {
  testWidgets('97 % con ReglasDePiso: Libre en crítico sólo con el incidente abierto', (t) async {
    final e = _estado(ReglasDePiso(), [_disco97()], muestras: 3);
    await _montar(t, e);
    expect(e.incidentes.any((i) => i.tipo == TipoIncidente.espacio), isFalse);
    expect(_colorRico(t, '15,0'), isNot(Paleta.oscura.crit));
    for (var i = 0; i < 15; i++) {
      e.recibir(muestra(discos: [_disco97()]));
    }
    await t.pump();
    expect(e.incidentes.any((i) => i.tipo == TipoIncidente.espacio && i.nivel == Nivel.critico), isTrue);
    expect(_colorRico(t, '15,0'), Paleta.oscura.crit);
    expect(find.textContaining('Disco C casi lleno'), findsOneWidget);
  });

  testWidgets('tarjetas: Libre con total y uso, Salud con vida; sin Actividad ni Latencia sin dato', (t) async {
    await _montar(t, _estado(ReglasDePiso(), [discoMap()]));
    expect(find.text(Tx.libre.toUpperCase()), findsNWidgets(2)); // tarjeta + cabecera de la lista
    expect(find.text(Tx.salud.toUpperCase()), findsNWidgets(2));
    expect(find.text('de 500 GB · 60 % usado'), findsOneWidget);
    expect(find.text(Tx.actividad.toUpperCase()), findsNothing);
    expect(find.text(Tx.latencia.toUpperCase()), findsNothing);
    expect(find.textContaining('1,0 TB escritos'), findsOneWidget);
  });

  testWidgets('con rendimiento (rend) aparecen Actividad y Latencia', (t) async {
    await _montar(t, _estado(ReglasDePiso(), [discoMap(actividad: 12, latenciaMs: 0.42)]));
    expect(find.text(Tx.actividad.toUpperCase()), findsOneWidget);
    expect(find.text(Tx.latencia.toUpperCase()), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Valor && w.numero == '12'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Valor && w.numero == '0,42'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('modelo y bus del disco elegido en el encabezado', (t) async {
    await _montar(t, _estado(ReglasDePiso(), [discoMap(nombre: 'Samsung SSD 980', bus: 'nvme')]));
    expect(find.text('Samsung SSD 980$sepPunto${Tx.busDisco('nvme')}'), findsOneWidget);
  });

  testWidgets('sin botones de la tanda 3', (t) async {
    await _montar(t, _estado(ReglasDePiso(), [_disco97()]));
    expect(find.textContaining('Analizar como administrador'), findsNothing);
    expect(find.textContaining('Se puede liberar'), findsNothing);
  });

  testWidgets('selector: por defecto el disco de sistema, cambia y conserva la elección entre muestras', (t) async {
    final ds = [
      discoMap(nombre: 'Datos', letras: ['D'], libre: 100 * _gb, total: 1000 * _gb),
      discoMap(nombre: 'Sistema', letras: ['C'], libre: 200 * _gb, total: 500 * _gb),
    ];
    final e = _estado(ReglasDePiso(), ds);
    await _montar(t, e);
    expect(find.text('de 500 GB · 60 % usado'), findsOneWidget);
    await t.tap(find.text('D:').first);
    await t.pump();
    expect(find.text('de 1000 GB · 90 % usado'), findsOneWidget);
    e.recibir(muestra(discos: ds));
    await t.pump();
    expect(find.text('de 1000 GB · 90 % usado'), findsOneWidget);
    // El disco elegido desaparece: vuelve al de sistema.
    e.recibir(muestra(discos: [ds[1]]));
    await t.pump();
    expect(find.text('de 500 GB · 60 % usado'), findsOneWidget);
  });

  testWidgets('«Ver detalles» de un incidente de disco elige ese disco, también con la sección abierta', (t) async {
    final ds = [
      discoMap(nombre: 'Sistema', letras: ['C']),
      discoMap(nombre: 'Datos', letras: ['D'], libre: 100 * _gb, total: 1000 * _gb),
    ];
    final e = _estado(_Fijo([incidente(TipoIncidente.espacio, Nivel.critico, unidad: 'D')]), ds);
    e.verIncidente('espacio:D');
    await _montar(t, e);
    expect(find.text('de 1000 GB · 90 % usado'), findsOneWidget);
    await t.tap(find.text('C:').first);
    await t.pump();
    expect(find.text('de 500 GB · 60 % usado'), findsOneWidget);
    e.verIncidente('espacio:D');
    await t.pump();
    expect(find.text('de 1000 GB · 90 % usado'), findsOneWidget);
  });

  testWidgets('tocar una fila de la lista elige ese disco', (t) async {
    final ds = [
      discoMap(nombre: 'Sistema', letras: ['C']),
      discoMap(nombre: 'Externo USB', letras: ['E'], libre: 1 * _gb, total: 2000 * _gb),
    ];
    await _montar(t, _estado(ReglasDePiso(), ds));
    await t.tap(find.text('Externo USB'));
    await t.pump();
    expect(find.text('de 2000 GB · 100 % usado'), findsOneWidget);
  });

  testWidgets('S.M.A.R.T.: Correcto o Revisar', (t) async {
    final ds = [discoMap(), discoMap(nombre: 'Malo', letras: ['E'], fallo: true)];
    await _montar(t, _estado(ReglasDePiso(), ds));
    expect(find.text(Tx.saludCorrecta), findsOneWidget);
    expect(find.text(Tx.saludRevisar), findsOneWidget);
  });

  testWidgets('incidente de espacio: botón de almacenamiento llama onAbrirUri', (t) async {
    final inc = Incidente(
        id: 'espacio:C',
        tipo: TipoIncidente.espacio,
        nivel: Nivel.critico,
        desde: DateTime(2026, 12, 8, 8, 22),
        titulo: Tx.discoCasiLleno('C'),
        dato: Tx.quedanLibres('15,0 GB'),
        unidad: 'C');
    String? uri;
    await _montar(t, _estado(_Fijo([inc]), [_disco97()]), alUri: (u) => uri = u);
    expect(find.text(Tx.abrirAlmacenamiento), findsOneWidget);
    await t.tap(find.text(Tx.abrirAlmacenamiento));
    expect(uri, 'ms-settings:storagesense');
  });

  testWidgets('incidente de salud: sin botón de almacenamiento', (t) async {
    await _montar(t, _estado(_Fijo([incidente(TipoIncidente.saludDisco, Nivel.critico, unidad: 'C')]), [discoMap(fallo: true)]));
    expect(find.text(Tx.abrirAlmacenamiento), findsNothing);
  });

  testWidgets('con 12 discos la lista pagina', (t) async {
    final ds = [for (var i = 0; i < 12; i++) discoMap(nombre: 'Disco $i', letras: [String.fromCharCode(67 + i)])];
    await _montar(t, _estado(ReglasDePiso(), ds), tam: const Size(800, 420));
    expect(find.textContaining(RegExp(r'^y \d+ más$')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final tam in [const Size(800, 520), const Size(1100, 720)]) {
    for (final (nom, p) in [('oscura', Paleta.oscura), ('clara', Paleta.clara)]) {
      for (final n in [1, 12]) {
        testWidgets('sin desbordes: $n discos, ${tam.width.round()}x${tam.height.round()}, $nom', (t) async {
          final ds = [
            for (var i = 0; i < n; i++)
              discoMap(
                  nombre: 'Disco de prueba con nombre largo número $i',
                  letras: n == 1 ? ['C'] : (i.isEven ? [String.fromCharCode(67 + i)] : const []),
                  libre: (i + 1) * 10 * _gb,
                  total: 500 * _gb,
                  fallo: i == 3),
          ];
          final incs = [
            incidente(TipoIncidente.espacio, Nivel.critico, unidad: n == 1 ? 'C' : 'E'),
            incidente(TipoIncidente.saludDisco, Nivel.critico, unidad: 'C'),
            incidente(TipoIncidente.espacio, Nivel.advertencia, unidad: 'G'),
          ];
          await _montar(t, _estado(_Fijo(incs), ds), p: p, tam: tam);
          expect(t.takeException(), isNull);
        });
      }
    }
  }
}
