// Formato de cifras sin dependencias de la interfaz (lo usan el motor y las herramientas de `tool/` con `dart run`).

/// Unidades y separador de las cifras (formato, no prosa).
const uPct = '%', uGrados = '°C', uVatios = 'W', uMhz = 'MHz', uGhz = 'GHz', uGrado = '°', uRpm = 'RPM', uWh = 'Wh', uGb = 'GB', uTb = 'TB', uMs = 'ms', uSeg = 's', uMbSeg = 'MB/s', sepPunto = ' · ';

/// Valor ausente en tablas y filas de datos.
const sinDato = '—';

String f1(num v) => v.toStringAsFixed(1).replaceAll('.', ',');

String gb(num bytes, {int dec = 1}) => '${(bytes / (1 << 30)).toStringAsFixed(dec).replaceAll('.', ',')} GB';

String pct(num v) => '${v.round()} $uPct';

String grados(num v) => '${v.round()} $uGrados';

String vatios(num v) => '${f1(v)} $uVatios';

/// Cifra de una latencia en ms: dos decimales por debajo de 1 ms, uno hasta 10 ms y entera desde ahí.
String cifraMs(num v) => (v < 1 ? v.toStringAsFixed(2) : v < 10 ? v.toStringAsFixed(1) : v.round().toString()).replaceAll('.', ',');

String _dos(int n) => n.toString().padLeft(2, '0');

/// `10 s`
String segundos(int n) => '$n $uSeg';

/// `12,3 MB/s` (bytes por segundo).
String porSegundo(num bytes) => '${f1(bytes / (1 << 20))} $uMbSeg';

/// `20 min` o `1 h 05 min`.
String duracion(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60;
  return h > 0 ? '$h h ${_dos(m)} min' : '$m min';
}

/// Rango de duraciones con la unidad una sola vez si las dos son de minutos: «12 a 25 min»; si no, «50 min a 1 h 30 min».
String rangoDuracion(Duration a, Duration b) =>
    a.inHours == 0 && b.inHours == 0 ? '${a.inMinutes} a ${b.inMinutes} min' : '${duracion(a)} a ${duracion(b)}';

/// `08:42:16`
String hora(DateTime t) => '${_dos(t.hour)}:${_dos(t.minute)}:${_dos(t.second)}';

/// `08:22`
String horaCorta(DateTime t) => '${_dos(t.hour)}:${_dos(t.minute)}';
