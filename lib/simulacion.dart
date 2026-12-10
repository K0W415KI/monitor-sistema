import 'dart:io';
import 'dart:math' as math;

import 'acciones/canal.dart';
import 'acciones/isolate.dart';
import 'formato.dart';
import 'historial/almacen.dart' show carpetaDatos;
import 'incidentes.dart';
import 'inteligencia/motor.dart';
import 'modelo.dart';
import 'reglas.dart';
import 'textos.dart';

/// Elige la fuente de incidentes: la simulada con MONITOR_SIMULAR=1, sólo las reglas de piso con MONITOR_SOLO_PISO=1;
/// si no, el motor con inteligencia (líneas base en la carpeta de datos).
ProveedorIncidentes proveedorPorEntorno(Map<String, String> env) {
  if (env['MONITOR_SIMULAR'] == '1') return ProveedorSimulado();
  if (env['MONITOR_SOLO_PISO'] == '1') return ReglasDePiso();
  return MotorInteligente(datos: carpetaDatos(env));
}

/// El isolate de acciones; con MONITOR_SIMULAR=1, uno simulado que nunca actúa sobre un programa.
Future<CanalAcciones> canalPorEntorno(Map<String, String> env, Directory datos) async =>
    env['MONITOR_SIMULAR'] == '1' ? CanalSimulado() : await iniciarAcciones(datos);

/// Inversa de la normal estándar (Abramowitz-Stegun 26.2.23), para los cuantiles de la maqueta.
double _z(double p) {
  final q = p < 0.5 ? p : 1 - p;
  final t = math.sqrt(-2 * math.log(q));
  final z = t - (2.515517 + 0.802853 * t + 0.010328 * t * t) / (1 + 1.432788 * t + 0.189269 * t * t + 0.001308 * t * t * t);
  return p < 0.5 ? -z : z;
}

/// Reproduce los datos de las maquetas de Rendimiento e Historial, sin leer el sistema.
class ProveedorSimulado implements ProveedorIncidentes {
  ProveedorSimulado({DateTime Function() reloj = DateTime.now}) : _desde = reloj().subtract(const Duration(minutes: 20));

  final DateTime _desde;

  late final Incidente _memoria = Incidente(
    id: 'memoria:',
    tipo: TipoIncidente.memoria,
    nivel: Nivel.advertencia,
    desde: _desde,
    titulo: Tx.memoriaAlta,
    dato: Tx.aumentoDe('Chrome', gb(2.1 * (1 << 30)), Tx.enMinutos(20)),
    confianza: Confianza.alta,
    causa: Causa('Chrome', 12, gb(6.2 * (1 << 30)), [
      (Tx.aumento, Tx.aumentoEn(gb(2.1 * (1 << 30)), Tx.enMinutos(20))),
      (Tx.parteDelAumento, pct(58)),
      (Tx.sinApp('Chrome'), Tx.aproximado(pct(66))),
      (Tx.empezo, Tx.antesQueElResto('30 s')),
    ]),
    involucrados: [
      Involucrado('Chrome', 12, gb(6.2 * (1 << 30)), Papel.causa),
      Involucrado('Teams', 6, gb(1.1 * (1 << 30)), Papel.afectado),
      Involucrado('Visual Studio Code', 9, gb(1.8 * (1 << 30)), Papel.estable),
      Involucrado('Windows Update', 2, gb(0.4 * (1 << 30)), Papel.esperado),
    ],
    serie: _serieMemoria(),
    limite: 90,
    // Una huella que ninguna ruta puede dar: en la simulación no hay programa real sobre el que actuar.
    objetivo: const Objetivo('chrome|simulado', 'Chrome', enAviso: true, automatico: true),
  );

  /// 1800 valores (20 min a 1 s): sube de ~66 a ~86 con un temblor determinista.
  static List<double> _serieMemoria() => List.generate(1800, (i) {
        final f = i / 1799;
        return 66 + 20 * f + 0.8 * math.sin(i / 23) + 0.4 * math.sin(i / 7);
      });

  late final List<Proyeccion> _proyecciones = [
    Proyeccion(
      id: 'espacio:C',
      titulo: Tx.discoSeLlena('C'),
      valor: Tx.entreDias(12, 20),
      nivel: Nivel.advertencia,
      destacada: true,
      confianza: Confianza.media,
      cuantilesDias: List.generate(20, (i) {
        final z = _z((i + 0.5) / 20);
        return (15 + z * (z < 0 ? 1.5 : 2.5)).clamp(12.0, 20.0);
      }),
      p10Dias: 12,
      p90Dias: 20,
      medianaDias: 15,
    ),
    Proyeccion(id: 'fuga:Teams', titulo: Tx.posibleFuga('Teams'), valor: '+40 MB/h', nivel: Nivel.advertencia),
    Proyeccion(id: 'ssd', titulo: Tx.vidaSsd, valor: Tx.anios(6)),
    Proyeccion(id: 'bateria', titulo: Tx.saludBateria, valor: Tx.bateriaTasa(60, 1)),
    Proyeccion(id: 'freno', titulo: Tx.frenoTemperatura, valor: Tx.sinRiesgo),
  ];

  @override
  List<Incidente> actualizar(Muestra m) => [_memoria];

  @override
  List<Proyeccion> get proyecciones => _proyecciones;

  @override
  (int, int)? get aprendiendo => (2, 3);
}
