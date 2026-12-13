import 'formato_base.dart';
import 'incidentes_base.dart';
import 'inteligencia/umbrales.dart';
import 'modelo.dart';
import 'textos.dart';

enum Metrica { cpu, memoria, temperatura, temperaturaGpu, espacio }

/// (advertencia, crítico) por métrica; espacio en % usado.
const _umbrales = {
  Metrica.cpu: (60.0, 85.0),
  Metrica.memoria: (75.0, 90.0),
  Metrica.temperatura: (75.0, 90.0),
  // Una placa de video trabaja normal hasta ~83 °C y frena cerca de 90–93 °C [propuesta].
  Metrica.temperaturaGpu: (83.0, 92.0),
  Metrica.espacio: (90.0, 95.0),
};

/// Nivel de [v] para la métrica; null si está bajo el umbral de advertencia.
Nivel? nivelDe(Metrica m, double v) {
  final (adv, crit) = _umbrales[m]!;
  if (v >= crit) return Nivel.critico;
  if (v >= adv) return Nivel.advertencia;
  return null;
}

/// Un valor rojo en la barra siempre tiene un incidente crítico detrás (spec §8).
Nivel? nivelBarra(Metrica m, double v, List<Incidente> abiertos, {String? unidad}) {
  final tipo = switch (m) {
    Metrica.cpu => TipoIncidente.cpu,
    Metrica.memoria => TipoIncidente.memoria,
    Metrica.temperatura => TipoIncidente.temperatura,
    Metrica.espacio => TipoIncidente.espacio,
    Metrica.temperaturaGpu => null, // sin incidente propio: nunca llega a rojo
  };
  final n = nivelDe(m, v);
  final hay = tipo != null && abiertos.any((i) => i.tipo == tipo && i.nivel == Nivel.critico && (m != Metrica.espacio || i.unidad == unidad));
  if (hay && n == Nivel.critico) return Nivel.critico;
  return n == null ? null : Nivel.advertencia;
}

/// Seguimiento de una métrica: serie propia, racha crítica y racha de calma.
class _Seguimiento {
  final Metrica metrica;
  final _serie = <double>[];
  int criticas = 0, calmas = 0;
  DateTime? inicioRacha;
  bool abierto = false;
  DateTime? desde;
  _Seguimiento(this.metrica);

  /// Muestra sin dato (sensor ausente): cuenta como calma para poder cerrar.
  void agregarCalma() {
    criticas = 0;
    inicioRacha = null;
    calmas++;
    _cerrarSiCorresponde();
  }

  void _cerrarSiCorresponde() {
    if (abierto && calmas >= ReglasDePiso.muestrasParaCerrar) {
      abierto = false;
      desde = null;
      calmas = 0;
    }
  }

  void agregar(double v, DateTime t) {
    _serie.add(v);
    if (_serie.length > Serie.cap) _serie.removeAt(0);
    final n = nivelDe(metrica, v);
    if (n == Nivel.critico) {
      if (criticas == 0) inicioRacha = t;
      criticas++;
      calmas = 0;
      if (!abierto && criticas >= ReglasDePiso.muestrasParaAbrir) {
        abierto = true;
        desde = inicioRacha;
      }
    } else {
      criticas = 0;
      inicioRacha = null;
      calmas = n == null ? calmas + 1 : 0;
      _cerrarSiCorresponde();
    }
  }

  List<double> get serie => List.unmodifiable(_serie.length > 1800 ? _serie.sublist(_serie.length - 1800) : _serie);
  double get limite => _umbrales[metrica]!.$2;
}

/// Reglas de umbral sin atribución: confianza baja, sin causa ni involucrados.
class ReglasDePiso implements ProveedorIncidentes {
  static const muestrasParaAbrir = 15; // 30 s a 2 s por muestra
  static const muestrasParaCerrar = 30;

  final _cpu = _Seguimiento(Metrica.cpu);
  final _memoria = _Seguimiento(Metrica.memoria);
  final _temperatura = _Seguimiento(Metrica.temperatura);
  final _espacio = <String, _Seguimiento>{};
  final _instantaneos = <String, DateTime>{};

  @override
  List<Proyeccion> get proyecciones => const [];

  @override
  (int, int)? get aprendiendo => null;

  @override
  List<Incidente> actualizar(Muestra m) {
    final out = <Incidente>[];
    final t = m.hora;

    _cpu.agregar(m.cpu, t);
    _memoria.agregar(m.ramPct, t);
    if (m.cpuTemp != null) {
      _temperatura.agregar(m.cpuTemp!, t);
    } else {
      _temperatura.agregarCalma();
    }

    if (_cpu.abierto) {
      out.add(_sostenido(_cpu, TipoIncidente.cpu, Tx.cpuAlta, Tx.sostenido(pct(m.cpu))));
    }

    if (_memoria.abierto) {
      out.add(_sostenido(_memoria, TipoIncidente.memoria, Tx.memoriaAlta, Tx.enUso(pct(m.ramPct))));
    }

    // Temperatura: freno de CPU con grados (crítico, instantáneo) > sostenida (crítica). Sin grados, el freno se deduce del
    // límite de rendimiento y es advertencia. La tarjeta gráfica no tiene fuente nativa de freno térmico.
    final tc = m.cpuTemp;
    if (m.freno && tc != null && tc >= U.tempElevada) {
      out.add(_instantaneo(t, TipoIncidente.temperatura, Nivel.critico, Tx.frenoCpu, grados(tc),
          serie: _temperatura.serie, limite: _temperatura.limite));
    } else if (_temperatura.abierto) {
      out.add(_sostenido(_temperatura, TipoIncidente.temperatura, Tx.temperaturaAlta, grados(tc ?? _temperatura.serie.last)));
    } else if (m.freno) {
      final lim = m.limiteRend;
      out.add(_instantaneo(t, TipoIncidente.temperatura, Nivel.advertencia, Tx.frenoRendimiento, lim == null ? '' : Tx.rindeAl(pct(lim))));
    } else {
      _instantaneos.remove('temperatura:');
    }

    // Discos: espacio sostenido y S.M.A.R.T. instantáneo, uno por unidad.
    final vistos = <String>{};
    final saludVista = <String>{};
    for (final d in m.discos) {
      final unidad = d.letras.isEmpty ? d.nombre : d.letras.first;
      if (d.total > 0) {
        vistos.add(unidad);
        final s = _espacio.putIfAbsent(unidad, () => _Seguimiento(Metrica.espacio));
        s.agregar(d.usoPct, t);
        if (s.abierto) {
          out.add(_sostenido(s, TipoIncidente.espacio, Tx.discoCasiLleno(unidad), Tx.quedanLibres(gb(d.libre)), unidad: unidad));
        }
      }
      if (d.fallo || d.adv) {
        saludVista.add('saludDisco:$unidad');
        out.add(_instantaneo(t, TipoIncidente.saludDisco, Nivel.critico, Tx.saludDisco(d.nombre), d.letras.isEmpty ? d.nombre : d.unidades, unidad: unidad));
      }
    }
    _espacio.removeWhere((k, _) => !vistos.contains(k));
    _instantaneos.removeWhere((k, _) => k.startsWith('saludDisco:') && !saludVista.contains(k));
    return out;
  }

  Incidente _sostenido(_Seguimiento s, TipoIncidente tipo, String titulo, String dato, {String? unidad}) => Incidente(
        id: '${tipo.name}:${unidad ?? ''}',
        tipo: tipo,
        nivel: Nivel.critico,
        desde: s.desde!,
        titulo: titulo,
        dato: dato,
        unidad: unidad,
        serie: s.serie,
        limite: s.limite,
      );

  Incidente _instantaneo(DateTime t, TipoIncidente tipo, Nivel nivel, String titulo, String dato,
      {String? unidad, List<double> serie = const [], double? limite}) {
    final id = '${tipo.name}:${unidad ?? ''}';
    return Incidente(
      id: id,
      tipo: tipo,
      nivel: nivel,
      desde: _instantaneos.putIfAbsent(id, () => t),
      titulo: titulo,
      dato: dato,
      unidad: unidad,
      serie: serie,
      limite: limite,
    );
  }
}
