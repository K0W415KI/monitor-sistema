import 'dart:math' as math;

import 'formato_base.dart';
import 'modelo.dart';

/// Modelo de incidentes que comparten todas las pantallas y las capas de inteligencia.
enum Nivel { info, advertencia, critico }

enum TipoIncidente { cpu, memoria, temperatura, espacio, saludDisco, fuga }

enum Seccion { resumen, rendimiento, disco, historial, ajustes }

enum Papel { causa, afectado, estable, esperado }

enum Confianza { alta, media, baja }

Seccion seccionDe(TipoIncidente t) => switch (t) {
      TipoIncidente.cpu || TipoIncidente.memoria || TipoIncidente.temperatura || TipoIncidente.fuga => Seccion.rendimiento,
      TipoIncidente.espacio || TipoIncidente.saludDisco => Seccion.disco,
    };


/// En qué se mide la serie del gráfico de un incidente.
enum MedidaSerie { porcentaje, grados, vatios, megabytes }

class Involucrado {
  final String app;
  final int procesos;
  final String consumo;
  final Papel papel;
  const Involucrado(this.app, this.procesos, this.consumo, this.papel);
}

class Causa {
  final String app;
  final int procesos;
  final String consumo;

  /// Filas etiqueta-valor ya formateadas.
  final List<(String, String)> explicacion;
  const Causa(this.app, this.procesos, this.consumo, this.explicacion);
}

/// Sobre qué programa actúan las acciones de un incidente. Es un dato aparte de la causa que se muestra: cerrar no se
/// deshace, así que ante la duda el incidente no lleva ninguno.
class Objetivo {
  /// Clave de la app (imagen|huella de la ruta) y su nombre visible.
  final String clave, nombre;

  /// Si la acción se ofrece también en el aviso, y si el modo automático puede actuar sobre él (con sus propias reglas).
  final bool enAviso, automatico;
  const Objetivo(this.clave, this.nombre, {this.enAviso = false, this.automatico = false});
}

class Incidente {
  final String id;
  final TipoIncidente tipo;
  final Nivel nivel;
  final DateTime desde;
  final String titulo, dato;
  final Confianza confianza;
  final Causa? causa;
  final bool cargaRepartida;
  final List<Involucrado> involucrados;

  /// Letra de disco para espacio/saludDisco.
  final String? unidad;

  /// Última hora de la métrica, para el gráfico; [limite] es el umbral crítico.
  final List<double> serie;
  final double? limite;

  /// Medida de [serie] cuando no es la del tipo (% o, en temperatura, °C): potencia en W, fuga en MB.
  final MedidaSerie? medida;

  /// Programa de las acciones; null: sólo se puede ignorar.
  final Objetivo? objetivo;

  const Incidente({
    required this.id,
    required this.tipo,
    required this.nivel,
    required this.desde,
    required this.titulo,
    required this.dato,
    this.confianza = Confianza.baja,
    this.causa,
    this.cargaRepartida = false,
    this.involucrados = const [],
    this.unidad,
    this.serie = const [],
    this.limite,
    this.medida,
    this.objetivo,
  });
}

/// Medida de la serie del incidente: la propia o la de su tipo.
MedidaSerie medidaDe(Incidente i) => i.medida ?? (i.tipo == TipoIncidente.temperatura ? MedidaSerie.grados : MedidaSerie.porcentaje);

/// Ejes del gráfico del incidente (lo, hi): % de 0 a 100, °C de 30 a 100, W de 0 al máximo × 1,25 (entre 20 y 400) y MB
/// de 0 al máximo × 1,25 (al menos 64 MB).
(double, double) rangoSerie(Incidente i) {
  double maximo() => i.serie.where((x) => x.isFinite).fold(0.0, math.max);
  return switch (medidaDe(i)) {
    MedidaSerie.porcentaje => (0.0, 100.0),
    MedidaSerie.grados => (30.0, 100.0),
    MedidaSerie.vatios => (0.0, (maximo() * 1.25).clamp(20.0, 400.0)),
    MedidaSerie.megabytes => (0.0, math.max(64.0, maximo() * 1.25)),
  };
}

class Proyeccion {
  final String id, titulo, valor;
  final Nivel? nivel;
  final bool destacada, mostrar;
  final Confianza confianza;

  /// 20 valores para el gráfico de puntos, sólo si [destacada].
  final List<double>? cuantilesDias;
  final double? p10Dias, p90Dias, medianaDias;

  /// La proyección pide abrir un incidente aunque su p10 no caiga dentro de 3 días (commit a punto de agotarse, freno
  /// térmico inminente).
  final bool pideIncidente;

  const Proyeccion({
    required this.id,
    required this.titulo,
    required this.valor,
    this.nivel,
    this.destacada = false,
    this.mostrar = true,
    this.confianza = Confianza.baja,
    this.cuantilesDias,
    this.p10Dias,
    this.p90Dias,
    this.medianaDias,
    this.pideIncidente = false,
  });
}

abstract interface class ProveedorIncidentes {
  /// Incidentes abiertos tras procesar la muestra.
  List<Incidente> actualizar(Muestra m);
  List<Proyeccion> get proyecciones;

  /// (día, de) o null si ya aprendió.
  (int, int)? get aprendiendo;
}

/// Proveedor que evalúa las reglas de piso antes que lo demás: si [ProveedorIncidentes.actualizar] falla, quien llama
/// sigue con [ultimoPiso] (los incidentes de piso de esa misma muestra).
abstract interface class ConPisoDeRespaldo {
  List<Incidente> get ultimoPiso;
}

/// Apps con consumo en aumento (para «Mayor consumo»). Interfaz aparte: los proveedores que no la implementan no
/// cambian.
abstract interface class TendenciasApps {
  Set<String> get enAumento;
}

/// «Título · dato», sin el separador cuando el incidente no tiene dato.
String tituloYDato(Incidente i) => i.dato.isEmpty ? i.titulo : '${i.titulo}$sepPunto${i.dato}';

/// Cuerpo de un aviso del sistema: el dato, o el título si no hay (nunca vacío).
String cuerpoAviso(Incidente i) => i.dato.isEmpty ? i.titulo : i.dato;
