import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/modelo.dart';

const _gb = 1 << 30;

/// Disco tal como lo arma el lector (el `Map` que espera `Muestra.desde`).
Map<String, Object?> discoMap({
  String nombre = 'NVMe 512 GB',
  List<String> letras = const ['C'],
  int libre = 200 * _gb,
  int total = 500 * _gb,
  bool fallo = false,
  bool adv = false,
  double? actividad,
  double? latenciaMs,
  String bus = 'nvme',
}) =>
    {
      'nombre': nombre,
      'letras': letras,
      'libre': libre,
      'total': total,
      'temp': 40.0,
      'tempMax': 70.0,
      'vida': 98.0,
      'reserva': 100.0,
      'escritoGB': 1000.0,
      'leidoGB': 2000.0,
      'actividad': actividad,
      'latenciaMs': latenciaMs,
      'bus': bus,
      'fallo': fallo,
      'adv': adv,
    };

DateTime _t = DateTime(2026, 12, 8, 8, 0, 0);

/// Muestra con el formato del lector. Cada llamada avanza 2 s. Con `batPct: 255` no hay batería.
Muestra muestra({
  double cpu = 18,
  double ramPct = 40,
  double? temp = 61,
  double? potencia = 9.4,
  int batPct = 82,
  bool enchufada = true,
  List<Map<String, Object?>>? discos,
  bool hwOk = true,
  bool freno = false,
  Presion? presion,
  double? limiteRend,
  int? limiteFlags,
  Map<String, Object?>? gpu,
  List<Map<String, Object?>>? gpus,
  int? batCiclos,
  List<List<Object?>> nucleos = const [],
  DateTime? hora,
  List<List<Object>> topCpu = const [],
  List<List<Object>> topMem = const [],
}) =>
    Muestra.desde(mapaMuestra(
        cpu: cpu, ramPct: ramPct, temp: temp, potencia: potencia, batPct: batPct, enchufada: enchufada,
        discos: discos, hwOk: hwOk, freno: freno, presion: presion, limiteRend: limiteRend, limiteFlags: limiteFlags, gpu: gpu, gpus: gpus, batCiclos: batCiclos, nucleos: nucleos, hora: hora,
        topCpu: topCpu, topMem: topMem));

/// Lo mismo que [muestra] pero como `Map` crudo, tal como lo manda el lector por el `Stream`.
Map<String, Object?> mapaMuestra({
  double cpu = 18,
  double ramPct = 40,
  double? temp = 61,
  double? potencia = 9.4,
  int batPct = 82,
  bool enchufada = true,
  List<Map<String, Object?>>? discos,
  bool hwOk = true,
  bool freno = false,
  Presion? presion,
  double? limiteRend,
  int? limiteFlags,
  Map<String, Object?>? gpu,
  List<Map<String, Object?>>? gpus,
  int? batCiclos,
  List<List<Object?>> nucleos = const [],
  DateTime? hora,
  List<List<Object>> topCpu = const [],
  List<List<Object>> topMem = const [],
}) {
  _t = hora ?? _t.add(const Duration(seconds: 2));
  const total = 16 * _gb;
  return {
    't': _t.millisecondsSinceEpoch,
    'remoto': false,
    'cpu': cpu,
    'logicos': <double>[cpu, cpu, cpu, cpu],
    'ram': [(total * ramPct / 100).round(), total],
    'com': [8 * _gb, 24 * _gb],
    'wsl': 0,
    'topCpu': topCpu,
    'topMem': topMem,
    'energia': [enchufada, batPct, 3600],
    'discos': discos ?? [discoMap()],
    // Grados de HWiNFO (si está abierto). `freno: true` equivale a presión frenando.
    'hw': {
      'ok': hwOk,
      'cpuTemp': temp,
      'nucleos': nucleos,
    },
    'sen': {
      'presion': (presion ?? (freno ? Presion.frenando : Presion.normal)).name,
      'limiteRend': limiteRend,
      'limiteFlags': limiteFlags,
      'potencia': potencia,
      'bat': {'desgaste': 5.0, 'wh': 40.0, 'tasaCarga': null, 'tasaDescarga': null, 'ciclos': batCiclos, 'disenoWh': null},
    },
    'gpus': gpus ?? [?gpu],
  };
}

/// Incidente mínimo para pruebas de pantallas y de [nivelBarra].
Incidente incidente(TipoIncidente t, Nivel n, {String? unidad}) => Incidente(
      id: '${t.name}:${unidad ?? ''}',
      tipo: t,
      nivel: n,
      desde: DateTime(2026, 12, 8, 8, 22),
      titulo: t.name,
      dato: '',
      unidad: unidad,
    );

/// Envuelve [w] en MaterialApp con el tema de [p], dentro de una caja [tam] (recortada a 800x600, la ventana de test).
/// Un Align interno suelta las restricciones, así un SizedBox del test manda sobre el tamaño de [w].
Widget envolver(Widget w, {Paleta p = Paleta.oscura, Size tam = const Size(1100, 720)}) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: temaDe(p, identical(p, Paleta.clara) ? Brightness.light : Brightness.dark),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
              width: tam.width,
              height: tam.height,
              child: Align(alignment: Alignment.topLeft, child: w)),
        ),
      ),
    );

/// Memoria compartida del helper (160 bytes, empaquetado 1, little-endian), como la publica la tarea 7.
Uint8List compartida({
  int magia = 0x5353444D,
  int version = 1,
  int estado = 0,
  int secuencia = 4,
  int fabricante = 1,
  int marcaMs = 100000,
  int paqueteDc = 610,
  int tjMaxDc = 1000,
  List<int> nucleosDc = const [600, 610, 620, 630, 580, 590, 605, 615],
}) {
  final b = ByteData(160);
  b.setUint32(0, magia, Endian.little);
  b.setUint16(4, version, Endian.little);
  b.setUint16(6, estado, Endian.little);
  b.setUint32(8, secuencia, Endian.little);
  b.setUint32(12, fabricante, Endian.little);
  b.setUint64(16, marcaMs, Endian.little);
  b.setInt16(24, paqueteDc, Endian.little);
  b.setInt16(26, tjMaxDc, Endian.little);
  b.setUint16(28, nucleosDc.length, Endian.little);
  for (var i = 0; i < 64; i++) {
    b.setInt16(30 + 2 * i, i < nucleosDc.length ? nucleosDc[i] : -32768, Endian.little);
  }
  return b.buffer.asUint8List();
}
