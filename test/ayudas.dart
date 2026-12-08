import 'package:monitor_sistema/incidentes.dart';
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
  double? pl1,
  int batPct = 82,
  bool enchufada = true,
  List<Map<String, Object?>>? discos,
  bool hwOk = true,
  bool freno = false,
  Map<String, Object?>? gpu,
  DateTime? hora,
}) {
  _t = hora ?? _t.add(const Duration(seconds: 2));
  const total = 16 * _gb;
  return Muestra.desde({
    't': _t.millisecondsSinceEpoch,
    'remoto': false,
    'cpu': cpu,
    'logicos': <double>[cpu, cpu, cpu, cpu],
    'ram': [(total * ramPct / 100).round(), total],
    'com': [8 * _gb, 24 * _gb],
    'wsl': 0,
    'topCpu': <List<Object>>[],
    'topMem': <List<Object>>[],
    'energia': [enchufada, batPct, 3600],
    'discos': discos ?? [discoMap()],
    'hw': {
      'ok': hwOk,
      'cpuTemp': temp,
      'potencia': potencia,
      'pl1': pl1,
      'gpuTemp': null,
      'pchTemp': null,
      'freno': freno,
      'nucleos': <List<Object?>>[],
      'gpu': gpu,
      'bateria': {'desgaste': 5.0, 'wh': 40.0, 'tasaCarga': null, 'tasaDescarga': null},
    },
  });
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
