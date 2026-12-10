// Los últimos incidentes de la sesión, para «Crear reporte». Al registro de errores va sólo el tipo y el nivel (nunca
// el nombre del programa).
import 'incidentes_base.dart';
import 'registro_local.dart';

class EntradaBitacora {
  EntradaBitacora(Incidente i)
      : tipo = i.tipo,
        desde = i.desde,
        _ultimo = i,
        nivel = i.nivel;

  final TipoIncidente tipo;
  final DateTime desde;

  /// El mayor que alcanzó.
  Nivel nivel;

  /// null mientras sigue abierto.
  DateTime? hasta;
  Incidente _ultimo;

  /// Cómo se veía la última vez que estuvo abierto (puede nombrar programas).
  Incidente get ultimo => _ultimo;
}

class BitacoraIncidentes {
  static const maximo = 30;
  final _entradas = <EntradaBitacora>[];
  final _abiertas = <String, EntradaBitacora>{};

  /// De la más vieja a la más nueva.
  List<EntradaBitacora> get entradas => List.unmodifiable(_entradas);

  void actualizar(List<Incidente> abiertos, DateTime ahora) {
    final ids = {for (final i in abiertos) i.id};
    _abiertas.removeWhere((id, e) {
      if (ids.contains(id)) return false;
      e.hasta = ahora;
      anotar('terminó: ${e.tipo.name} (${e.nivel.name})', name: 'incidentes');
      return true;
    });
    for (final i in abiertos) {
      final e = _abiertas[i.id];
      if (e == null) {
        final nueva = _abiertas[i.id] = EntradaBitacora(i);
        _entradas.add(nueva);
        if (_entradas.length > maximo) _entradas.removeAt(0);
        anotar('empezó: ${i.tipo.name} (${i.nivel.name})', name: 'incidentes');
      } else {
        e._ultimo = i;
        if (i.nivel.index > e.nivel.index) e.nivel = i.nivel;
      }
    }
  }

  void vaciar() {
    _entradas.clear();
    _abiertas.clear();
  }
}
