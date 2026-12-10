// Registro local de errores: un archivo chico por isolate, junto al historial, para poder saber qué falló en la versión
// instalada. Sin Flutter: lo usa también el lector. Nunca lleva nombres de programas y tapa usuario, equipo y rutas
// personales antes de escribir.
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:io';

/// Archivos del registro en la carpeta de datos: uno por isolate (así dos isolates nunca escriben el mismo).
const archivoRegistroApp = 'registro-app.log', archivoRegistroLector = 'registro-lector.log';

/// La copia anterior de [archivo] (`registro-app.1.log`).
String anteriorDe(String archivo) => archivo.replaceFirst(RegExp(r'\.log$'), '.1.log');

/// Todos los archivos que puede haber, del más viejo al más nuevo de cada isolate.
final archivosRegistro = [
  for (final a in const [archivoRegistroApp, archivoRegistroLector]) ...[anteriorDe(a), a]
];

/// Estado de la última sesión: si quedó «abierta», la app no llegó a cerrar bien.
const archivoSesion = 'sesion.json';

RegistroLocal? _vigente;

/// Desde acá, [anotar] de este isolate escribe en [archivo] dentro de [datos]. Sin llamarla (pruebas, scripts de
/// tool/), [anotar] sólo va al depurador.
void iniciarRegistro(Directory datos, String archivo) => _vigente = RegistroLocal(File('${datos.path}${Platform.pathSeparator}$archivo'));

/// Deja de escribir en el archivo (pruebas).
void cerrarRegistro() => _vigente = null;

/// Anota en el depurador y en el registro local. Nunca lanza.
void anotar(String texto, {required String name, Object? error, StackTrace? stackTrace}) {
  dev.log(texto, name: name, error: error, stackTrace: stackTrace);
  _vigente?.escribir(name, texto, pila: stackTrace);
}

/// Un error para el registro. `FormatException` agrega a su texto un pedazo de lo que se estaba leyendo (que puede traer
/// nombres de programas): se deja sólo el mensaje y la posición.
String describir(Object? e) => e is FormatException ? 'FormatException: ${e.message}${e.offset == null ? '' : ' (posición ${e.offset})'}' : '$e';

/// Windows 11 se presenta como «Windows 10» con un número de compilación desde 22000: se corrige el nombre.
String nombreWindows([String? version]) {
  final v = (version ?? Platform.operatingSystemVersion).replaceAll('"', '');
  final n = int.tryParse(RegExp(r'Build (\d+)').firstMatch(v)?[1] ?? '') ?? 0;
  return n >= 22000 ? v.replaceFirst('Windows 10', 'Windows 11') : v;
}

final _rxUsuario = RegExp(r'([A-Za-z]:[\\/]+(?:Users|Usuarios)[\\/]+)[^\\/:*?"<>|\r\n]+', caseSensitive: false);
final _rxOneDrive = RegExp(r'OneDrive - [^\\/:*?"<>|\r\n]+', caseSensitive: false);
final _rxUnc = RegExp(r'(^|[\s"' "'" r'(=])\\\\(?![?.]\\)[^\\\s"]+\\[^\\\s"]+');

/// Tapa lo que identifica a la persona o al equipo: carpeta de usuario, OneDrive de una organización, recursos de red, y
/// el nombre de usuario, de dominio y del equipo donde aparezcan sueltos.
String taparPrivado(String s, [Map<String, String>? entorno]) {
  var t = s
      .replaceAllMapped(_rxUsuario, (m) => '${m[1]}<usuario>')
      .replaceAll(_rxOneDrive, 'OneDrive')
      .replaceAllMapped(_rxUnc, (m) => '${m[1]}<red>');
  final e = entorno ?? Platform.environment;
  for (final (clave, cambio) in const [('COMPUTERNAME', '<equipo>'), ('USERDOMAIN', '<dominio>'), ('USERNAME', '<usuario>')]) {
    final v = e[clave]?.trim() ?? '';
    if (v.length < 3) continue; // demasiado corto: taparía partes de otras palabras
    t = t.replaceAll(RegExp('(?<![\\p{L}\\p{N}_])${RegExp.escape(v)}(?![\\p{L}\\p{N}_])', caseSensitive: false, unicode: true), cambio);
  }
  return t;
}

class RegistroLocal {
  RegistroLocal(this.archivo, {DateTime Function()? reloj, this.tope = 256 << 10, this.entorno}) : _reloj = reloj ?? DateTime.now;

  final File archivo;

  /// Al pasarlo, el archivo queda como copia anterior y se empieza otro.
  final int tope;
  final Map<String, String>? entorno;
  final DateTime Function() _reloj;

  /// Un mismo mensaje se escribe una vez cada [_silencio]; después se dice cuántas veces se repitió.
  static const _silencio = Duration(minutes: 10);
  static const maxPorMinuto = 60, _maxTexto = 2000, _maxPila = 6000;
  final _vistos = <String, (DateTime, int)>{};
  DateTime? _minuto;
  int _enMinuto = 0;

  void escribir(String origen, String texto, {StackTrace? pila}) {
    try {
      final ahora = _reloj();
      final clave = '$origen|$texto';
      var repetidas = 0;
      if (_vistos[clave] case (final desde, final n)) {
        final paso = ahora.difference(desde);
        if (!paso.isNegative && paso < _silencio) {
          _vistos[clave] = (desde, n + 1);
          return;
        }
        repetidas = n;
      }
      if (_minuto == null || ahora.difference(_minuto!).abs() >= const Duration(minutes: 1)) {
        _minuto = ahora;
        _enMinuto = 0;
      }
      if (++_enMinuto > maxPorMinuto) return;
      if (_vistos.length >= 200) _vistos.clear();
      _vistos[clave] = (ahora, 0);

      String corto(String s, int max) => s.length <= max ? s : '${s.substring(0, max)}…';
      final b = StringBuffer('${ahora.toIso8601String()} [$origen] ${_unaLinea(corto(texto, _maxTexto))}');
      if (repetidas > 0) b.write(' (se repitió $repetidas veces desde la anterior)');
      b.write('\r\n');
      if (pila != null) {
        for (final l in const LineSplitter().convert(corto(pila.toString().trimRight(), _maxPila))) {
          b.write('    $l\r\n');
        }
      }
      final bytes = utf8.encode(taparPrivado(b.toString(), entorno));
      archivo.parent.createSync(recursive: true);
      if (archivo.existsSync() && archivo.lengthSync() + bytes.length > tope) {
        archivo.renameSync('${archivo.parent.path}${Platform.pathSeparator}${anteriorDe(archivo.uri.pathSegments.last)}');
      }
      archivo.writeAsBytesSync(bytes, mode: FileMode.append);
    } catch (_) {
      // El registro es una ayuda: si el disco no deja escribir, la app sigue igual.
    }
  }

  static String _unaLinea(String s) => s.replaceAll(RegExp(r'\s*[\r\n]+\s*'), ' | ');
}

/// Marca la sesión como abierta y devuelve lo que conviene anotar de la anterior: que no cerró bien y que la versión
/// cambió. Nunca lanza.
List<String> abrirSesion(Directory datos, String version, {DateTime? ahora}) {
  final avisos = <String>[];
  final f = File('${datos.path}${Platform.pathSeparator}$archivoSesion');
  try {
    if (f.existsSync()) {
      if (jsonDecode(f.readAsStringSync()) case {'abierta': final bool abierta, 'version': final String previa, 'desde': final String desde}) {
        if (abierta) avisos.add('La sesión anterior (versión $previa, iniciada $desde) no cerró bien: falla de la app, cierre forzado o corte de energía.');
        if (previa != version) avisos.add('La versión cambió de $previa a $version.');
      }
    }
  } catch (_) {
    // Ilegible: se pisa.
  }
  _guardarSesion(f, version, ahora ?? DateTime.now(), abierta: true);
  return avisos;
}

/// La app cerró bien. Nunca lanza.
void cerrarSesion(Directory datos, String version, {DateTime? ahora}) =>
    _guardarSesion(File('${datos.path}${Platform.pathSeparator}$archivoSesion'), version, ahora ?? DateTime.now(), abierta: false);

void _guardarSesion(File f, String version, DateTime t, {required bool abierta}) {
  try {
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode({'abierta': abierta, 'version': version, 'desde': t.toIso8601String()}));
  } catch (_) {}
}
