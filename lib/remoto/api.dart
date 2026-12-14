// Lo que ve el celular vinculado (Ajustes › Privacidad › Celular): una foto del estado, sólo lectura. Sin Flutter.
import '../incidentes_base.dart';
import '../modelo.dart';

/// Versión del formato. Un cambio que rompa a los clientes sube este número y la ruta (`/api/v2/...`).
const versionApi = 1;

/// Programas que se mandan, ordenados por CPU.
const appsEnApi = 5;

/// La última hora de cada serie se resume en puntos de este paso (Serie guarda un dato cada 2 s).
const pasoSerieSeg = 30;

/// Arma la respuesta de `GET /api/v1/estado`. [m] es null mientras no llegó la primera lectura.
Map<String, Object?> estadoApi({
  required Muestra? m,
  required List<Incidente> incidentes,
  required Historial historial,
  required String equipo,
  required String version,
  required DateTime ahora,
  (int, int)? aprendiendo,
}) =>
    {
      'api': versionApi,
      'app': 'monitor-sistema',
      'version': version,
      'equipo': equipo,
      'hora': ahora.toUtc().toIso8601String(),
      'lectura': m?.hora.toUtc().toIso8601String(),
      'aprendiendo': aprendiendo == null ? null : {'dia': aprendiendo.$1, 'de': aprendiendo.$2},
      if (m != null) ...{
        'cpu': {
          'uso': _r(m.cpu),
          'temp': _r(m.cpuTemp),
          'potencia': _r(m.potencia),
          'ghz': _r(m.ghz, 2),
          'presion': m.presion.name,
        },
        'memoria': {'usada': m.ramUsada, 'total': m.ramTotal, 'comprometida': m.comUsada, 'comprometidaTotal': m.comTotal},
        'gpus': [
          for (final g in m.gpus)
            {
              'nombre': g.nombre,
              'integrada': g.integrada,
              'carga': _r(g.carga),
              'temp': _r(g.temp),
              'memUsadaMB': _r(g.memUsadaMB, 0),
              'memTotalMB': _r(g.memTotalMB, 0),
            }
        ],
        'bateria': m.tieneBateria ? {'porcentaje': m.batPct, 'enchufada': m.enchufada, 'segundos': m.batSeg} : null,
        'discos': [
          for (final d in m.discos)
            {
              'nombre': d.nombre,
              'unidades': d.letras,
              'libre': d.libre,
              'total': d.total,
              'temp': _r(d.temp),
              'vida': _r(d.vida),
              'fallo': d.fallo,
            }
        ],
        'apps': [
          for (final a in ([...m.apps]..sort((x, y) => y.cpuPct.compareTo(x.cpuPct))).take(appsEnApi))
            {'nombre': a.nombre, 'procesos': a.procesos, 'cpu': _r(a.cpuPct), 'memoria': a.privBytes}
        ],
      },
      'incidentes': [
        for (final i in incidentes)
          {
            'id': i.id,
            'tipo': i.tipo.name,
            'nivel': i.nivel.name,
            'desde': i.desde.toUtc().toIso8601String(),
            'titulo': i.titulo,
            'dato': i.dato,
            'causa': i.causa?.app,
            'unidad': i.unidad,
          }
      ],
      'serie': {
        'pasoSeg': pasoSerieSeg,
        'cpu': _serie(historial.cpu),
        'ram': _serie(historial.ram),
        'temp': _serie(historial.temp),
        'gpu': _serie(historial.gpu),
      },
    };

/// La última hora en puntos de [pasoSerieSeg] (como mucho 120).
List<double?> _serie(Serie s) => [for (final v in s.ventana(3600 ~/ 2, maxPuntos: 3600 ~/ pasoSerieSeg).$1) _r(v)];

/// Redondea y deja fuera NaN e infinitos, que JSON no admite.
double? _r(double? v, [int dec = 1]) {
  if (v == null || !v.isFinite) return null;
  final f = switch (dec) { 0 => 1, 2 => 100, _ => 10 };
  return (v * f).round() / f;
}
