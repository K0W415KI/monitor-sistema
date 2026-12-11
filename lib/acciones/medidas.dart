// Cómo estaba el equipo antes, durante y después de cada acción, para «Crear reporte». Sólo en memoria: no guarda nada ni
// mide por su cuenta, usa las muestras que ya recibe la interfaz.
import 'dart:collection';

import '../modelo.dart';
import 'modelo.dart';

/// Promedio de lo que haya: un valor que falta no cuenta, ni como 0.
class Promedio {
  int _n = 0;
  double _suma = 0;

  int get muestras => _n;
  double? get media => _n == 0 ? null : _suma / _n;

  void agregar(double? v) {
    if (v == null || !v.isFinite) return;
    _n++;
    _suma += v;
  }
}

/// Los promedios de una ventana de tiempo.
class Ventana {
  /// CPU en % del equipo entero; `resto` es la total menos la del programa.
  final total = Promedio(), propio = Promedio(), resto = Promedio();
  final potencia = Promedio(), grados = Promedio(), mhz = Promedio();

  /// De 0 (en ninguna muestra) a 1 (en todas). `enUso`: el programa estaba en primer plano.
  final enchufado = Promedio(), enUso = Promedio();

  void _sumar(Muestra m, String clave) {
    final app = _appDe(m, clave), adelante = m.ctx.claveAdelante;
    total.agregar(m.cpu);
    potencia.agregar(m.potencia);
    grados.agregar(m.cpuTemp);
    mhz.agregar(m.mhzEfectivo);
    enchufado.agregar(m.enchufada ? 1 : 0);
    enUso.agregar(adelante == null ? null : (adelante == clave ? 1 : 0));
    if (app == null) return; // no está entre los de mayor consumo: no se sabe
    propio.agregar(app.cpuPct);
    resto.agregar((m.cpu - app.cpuPct).clamp(0, double.infinity));
  }
}

App? _appDe(Muestra m, String clave) {
  for (final a in m.apps) {
    if (a.clave == clave) return a;
  }
  return null;
}

/// `paraCerrar`: se reanudó para que atienda el pedido de cierre.
enum FinAccion { deshecha, reemplazada, paraCerrar, cerrado }

class MedidaAccion {
  MedidaAccion._(this._id, this._clave, this.programa, this.nombre, this.tipo, this.origen, this.desde, this.procesos, {this.aplicada = true});

  final String? _id;
  final String _clave;

  /// Número del programa en esta sesión: distingue unos de otros sin nombrarlos.
  final int programa;

  /// Sólo para el reporte con nombres de programas.
  final String nombre;
  final TipoAccion tipo;
  Origen origen;
  final DateTime desde;

  /// Cuántos tenía al empezar; null si no estaba en la última muestra.
  final int? procesos;

  /// false: se pidió y no se pudo. Entonces no hay nada más que [resultado].
  final bool aplicada;

  /// null si el pedido venció sin respuesta y la acción apareció después.
  Resultado? resultado;

  /// Cuándo terminó; null mientras sigue.
  DateTime? hasta;

  /// En alguna muestra promediada había otra acción de la app en curso, sobre cualquier programa.
  bool get otras => _otras;
  bool _otras = false;

  /// Cómo salió deshacerla.
  Resultado? alDeshacer;
  FinAccion? _motivo;

  /// Las ventanas de antes y de después no pueden incluir otra acción sobre el mismo programa.
  DateTime? _antesDesde, _despuesHasta;

  final antes = Ventana(), durante = Ventana();
  final _despues = Ventana();

  /// null si no se deshizo.
  Ventana? get despues => fin == FinAccion.deshecha ? _despues : null;

  /// null mientras sigue.
  FinAccion? get fin => hasta == null ? null : _motivo ?? (alDeshacer == null ? FinAccion.cerrado : FinAccion.deshecha);

  double? get minutos => hasta == null ? null : hasta!.difference(desde).inMilliseconds / 60000;

  void _recibir(Muestra m, bool Function(String id, DateTime t) habiaOtra) {
    final v = _ventanaDe(m.hora);
    if (v == null) return;
    v._sumar(m, _clave);
    _otras = _otras || habiaOtra(_id!, m.hora);
  }

  /// En qué promedio entra una muestra de esa hora; null si en ninguno.
  Ventana? _ventanaDe(DateTime t) {
    if (!aplicada) return null;
    final h = hasta;
    if (!t.isAfter(desde)) return t.isAfter(_antesDesde!) ? antes : null;
    if (h == null || !t.isAfter(h)) return _enVentana(t, desde) ? durante : null;
    final cabe = _enVentana(t, h) && (_despuesHasta == null || !t.isAfter(_despuesHasta!));
    return cabe && fin == FinAccion.deshecha ? _despues : null;
  }

  static bool _enVentana(DateTime t, DateTime desde) {
    final d = t.difference(desde);
    return d > MedidasAcciones.acomodo && d <= MedidasAcciones.acomodo + MedidasAcciones.ventana;
  }
}

class MedidasAcciones {
  static const maximo = 50;

  /// Lo que dura cada promedio, y cuánto se espera después de un cambio para empezar a promediar.
  static const ventana = Duration(seconds: 60), acomodo = Duration(seconds: 10);

  final _lista = <MedidaAccion>[];
  final _recientes = ListQueue<Muestra>(); // las del último minuto
  final _numeros = <String, int>{};
  final _fines = <String, DateTime>{}; // cuándo terminó la última acción sobre cada programa

  /// Desde y hasta cuándo estuvo en curso cada acción, por id: las que siguen y las que terminaron hace menos de una ventana.
  final _tramos = <String, (DateTime, DateTime?)>{};

  /// De la más vieja a la más nueva.
  List<MedidaAccion> get lista => List.unmodifiable(_lista);

  void alRecibir(Muestra m) {
    if (_recientes.isNotEmpty && m.hora.isBefore(_recientes.last.hora)) _recientes.clear(); // se atrasó el reloj
    _recientes.add(m);
    final desde = m.hora.subtract(ventana);
    while (_recientes.first.hora.isBefore(desde)) {
      _recientes.removeFirst();
    }
    _tramos.removeWhere((_, x) => x.$2?.isBefore(desde) ?? false);
    for (final x in _lista) {
      x._recibir(m, _habiaOtra);
    }
  }

  void empezar({required String id, required String clave, required String nombre, required TipoAccion tipo, required Origen origen, required DateTime desde}) {
    for (final x in _lista) {
      if (x._clave == clave && x.hasta != null) x._despuesHasta ??= desde;
    }
    final m = MedidaAccion._(id, clave, _numero(clave), nombre, tipo, origen, desde, _recientes.isEmpty ? null : _appDe(_recientes.last, clave)?.procesos);
    final limite = desde.subtract(ventana), previa = _fines[clave]?.add(acomodo);
    m._antesDesde = previa != null && previa.isAfter(limite) ? previa : limite;
    _agregar(m);
    _tramos[id] = (desde, null);
    for (final x in _recientes) {
      m._recibir(x, _habiaOtra);
    }
  }

  bool _habiaOtra(String id, DateTime t) {
    for (final MapEntry(:key, value: (desde, hasta)) in _tramos.entries) {
      if (key != id && !t.isBefore(desde) && (hasta == null || !t.isAfter(hasta))) return true;
    }
    return false;
  }

  /// Cómo terminó un pedido hecho en [pedido]. Si no empezó ninguna acción con él, queda como no aplicada, salvo que haya
  /// salido `bien` (ya estaba puesta) o que todavía pueda hacerse ([sinConfirmar]).
  void resultado({
    required String clave,
    required String nombre,
    required TipoAccion tipo,
    required Origen origen,
    required Resultado resultado,
    required DateTime pedido,
    required bool sinConfirmar,
  }) {
    for (final x in _lista.reversed) {
      if (x.aplicada && x._clave == clave && x.tipo == tipo && x.resultado == null && !x.desde.isBefore(pedido)) {
        x.resultado = resultado;
        return;
      }
    }
    if (sinConfirmar || resultado == Resultado.bien) return;
    _agregar(MedidaAccion._(null, clave, _numero(clave), nombre, tipo, origen, pedido, null, aplicada: false)..resultado = resultado);
  }

  /// Ya no está en curso. Por qué, se dice con [deshacer] o [quitar]; si nadie lo dice, se cerró el programa.
  void terminar(String id, String clave, DateTime hasta) {
    _fines[clave] = hasta;
    if (_tramos[id] case (final desde, null)) _tramos[id] = (desde, hasta);
    _de(id)?.hasta ??= hasta;
  }

  /// Se pidió deshacerla y salió así. `terminado`: ya no estaba.
  void deshacer(String id, Resultado r) {
    if (r != Resultado.terminado) _de(id)?.alDeshacer = r;
  }

  /// Terminó por otro motivo que deshacerla. Si sigue en curso, nada.
  void quitar(String id, FinAccion motivo) {
    final m = _de(id);
    if (m?.hasta != null) m!._motivo = motivo;
  }

  void cambiarOrigen(String id, Origen o) => _de(id)?.origen = o;

  /// «Borrar historial».
  void olvidar() {
    _lista.clear();
    _recientes.clear();
    _numeros.clear();
  }

  int _numero(String clave) => _numeros[clave] ??= _numeros.length + 1;

  MedidaAccion? _de(String id) {
    for (final x in _lista) {
      if (x._id == id) return x;
    }
    return null;
  }

  void _agregar(MedidaAccion m) {
    _lista.add(m);
    if (_lista.length > maximo) _lista.removeAt(0);
  }
}
