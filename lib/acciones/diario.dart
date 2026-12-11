// El archivo `acciones.json`: qué procesos cambió la app y cómo estaban, para deshacerlo aunque la app falle, y la
// memoria del modo automático. Nunca lleva nombres de programas, sólo la huella de su clave.
import 'dart:convert';
import 'dart:io';

import '../registro_local.dart';
import '../sensores/apps.dart' show fnv1a64, hex8;
import 'modelo.dart';

/// Huella de la clave de un programa, para el archivo.
String huellaDe(String clave) => hex8(fnv1a64(clave));

/// Un proceso al que la app le cambió el modo eficiencia: cómo estaba y qué le puso.
class EntradaDiario {
  const EntradaDiario({required this.id, required this.huella, required this.antes, required this.puso});
  final IdProceso id;
  final String huella;
  final EstadoEco antes, puso;

  Map<String, Object?> _json() => {
        'pid': id.pid,
        'creado': id.creado,
        'huella': huella,
        'antes': [antes.control, antes.estado],
        'puso': [puso.control, puso.estado],
      };

  /// null si está dañada.
  static EntradaDiario? _de(Object? j) {
    if (j case {'pid': final int pid, 'creado': final int creado, 'huella': final String huella, 'antes': final Object antes, 'puso': final Object puso}) {
      final a = _eco(antes), p = _eco(puso);
      if (a != null && p != null) return EntradaDiario(id: (pid: pid, creado: creado), huella: huella, antes: a, puso: p);
    }
    return null;
  }

  static EstadoEco? _eco(Object j) => switch (j) {
        [final int c && (0 || 1), final int e && (0 || 1)] => (control: c, estado: e),
        _ => null,
      };
}

/// Lo que el modo automático recuerda de un programa.
class MemoriaPrograma {
  const MemoriaPrograma({this.automaticasMs = const [], this.deshechoDia});

  /// Cuándo actuó sola la app, en milisegundos desde 1970.
  final List<int> automaticasMs;

  /// Día en que el dueño deshizo una acción automática: 'AAAA-MM-DD', hora local.
  final String? deshechoDia;
}

class Diario {
  Diario(this.carpeta, {DateTime Function()? reloj}) : _reloj = reloj ?? DateTime.now;

  final Directory carpeta;
  final DateTime Function() _reloj;
  static const version = 1;

  List<EntradaDiario> procesos = [];

  /// Por huella de la clave. Al cargar y al guardar se descarta lo que ya no sirve a ninguna regla.
  Map<String, MemoriaPrograma> programas = {};

  /// Se sabe qué hay en el archivo. Con false puede haber algo por deshacer: no se guarda hasta que [cargar] lo lea.
  bool get leido => _leido;
  bool _leido = true;

  /// [olvidar] no pudo leer el archivo, o no pudo borrar la copia dañada: se completa al leer o guardar.
  bool _olvidarAlLeer = false, _borrarCopia = false;

  File get _archivo => File('${carpeta.path}${Platform.pathSeparator}acciones.json');

  /// Reemplaza lo que hay en memoria por lo del archivo. Nunca lanza. Si no existe, queda vacío; si su contenido no sirve
  /// o es de otra versión, también, con una copia en `acciones.json.malo`. false si no se pudo leer (otro programa lo tiene
  /// tomado): queda vacío y sin poder guardar hasta que otra llamada lo lea.
  bool cargar() {
    procesos = [];
    programas = {};
    final List<int> bytes;
    try {
      bytes = _archivo.readAsBytesSync();
    } on PathNotFoundException {
      return _leido = true;
    } catch (e) {
      anotar('No se pudo leer el archivo de acciones, se vuelve a intentar: ${describir(e)}', name: 'acciones');
      return _leido = false;
    }
    _leido = true;
    try {
      if (jsonDecode(utf8.decode(bytes)) case {'v': version, 'procesos': final List<Object?> ps, 'programas': final Map<String, Object?> gs}) {
        procesos = [for (final p in ps) ?EntradaDiario._de(p)];
        for (final MapEntry(:key, :value) in gs.entries) {
          if (value case {'automaticas': final List<Object?> ms, 'deshecho': final String? dia}) {
            programas[key] = MemoriaPrograma(automaticasMs: [...ms.whereType<int>()], deshechoDia: dia);
          }
        }
        _descartarViejo();
      } else {
        _apartar(bytes, 'tiene otro formato o versión');
      }
    } catch (e) {
      _apartar(bytes, 'está dañado: ${describir(e)}');
    }
    if (_olvidarAlLeer) {
      _olvidarAlLeer = false;
      programas = {};
      _borrarCopia = true; // la pudo dejar esta misma lectura
      _quitarCopia();
    }
    return true;
  }

  /// «Borrar historial»: olvida la memoria por programa y borra la copia dañada, que también la tiene. Lo que falte
  /// deshacer queda. No guarda. Si el archivo no se pudo leer, vale para lo que se lea después.
  void olvidar() {
    programas = {};
    _olvidarAlLeer = !_leido;
    _borrarCopia = true;
    _quitarCopia();
  }

  void _quitarCopia() {
    if (!_borrarCopia) return;
    try {
      File('${_archivo.path}.malo').deleteSync();
    } on PathNotFoundException {
      // no había
    } catch (e) {
      anotar('No se pudo borrar la copia del archivo de acciones: ${describir(e)}', name: 'acciones');
      return;
    }
    _borrarCopia = false;
  }

  void _apartar(List<int> bytes, String motivo) {
    var copia = 'queda una copia';
    try {
      File('${_archivo.path}.malo').writeAsBytesSync(bytes, flush: true);
    } catch (e) {
      copia = 'no se pudo copiar (${describir(e)})';
    }
    anotar('El archivo de acciones $motivo. Se empieza uno nuevo; $copia', name: 'acciones');
  }

  /// Escribe todo en un temporal, lo baja al disco y recién ahí reemplaza el archivo: un corte deja el anterior entero.
  /// false si no se pudo, o si no se sabe qué se estaría pisando ([leido]).
  bool guardar() {
    if (!_leido) return false;
    _quitarCopia();
    _descartarViejo();
    try {
      carpeta.createSync(recursive: true);
      File('${_archivo.path}.tmp')
        ..writeAsStringSync(
            jsonEncode({
              'v': version,
              'procesos': [for (final p in procesos) p._json()],
              'programas': {
                for (final MapEntry(:key, :value) in programas.entries) key: {'automaticas': value.automaticasMs, 'deshecho': value.deshechoDia},
              },
            }),
            flush: true)
        ..renameSync(_archivo.path);
      return true;
    } catch (e) {
      anotar('No se pudo guardar el archivo de acciones: ${describir(e)}', name: 'acciones');
      return false;
    }
  }

  /// El tope mira la última hora y el «Deshacer», el día de hoy: más de un día atrás no cuenta para nada. Tampoco lo que
  /// quedó con fecha futura porque el reloj estaba mal, que si no contaría para siempre.
  void _descartarViejo() {
    final t = _reloj(), hoy = t.toIso8601String().substring(0, 10);
    const dia = Duration.millisecondsPerDay;
    programas = {
      for (final MapEntry(:key, :value) in programas.entries)
        if (MemoriaPrograma(
          automaticasMs: [
            for (final ms in value.automaticasMs)
              if ((t.millisecondsSinceEpoch - ms).abs() <= dia) ms
          ],
          deshechoDia: value.deshechoDia == hoy ? hoy : null,
        )
            case final m when m.automaticasMs.isNotEmpty || m.deshechoDia != null)
          key: m,
    };
  }
}
