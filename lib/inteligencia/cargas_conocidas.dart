// Tabla curada de cargas conocidas (09-ranking-atribucion §4): se muestran como «esperado», nunca como causa. Y los
// procesos del sistema que nunca son culpables (08-paginacion: «nunca culpar a Memory Compression»).
import '../modelo.dart';
import '../textos.dart';

const _cargas = {
  'msmpeng': Tx.cargaDefender,
  'tiworker': Tx.cargaUpdate,
  'trustedinstaller': Tx.cargaUpdate,
  'mousocoreworker': Tx.cargaUpdate,
  'searchindexer': Tx.cargaIndexacion,
  'searchprotocolhost': Tx.cargaIndexacion,
};

/// Compiladores y herramientas de compilación; `java` y `node` sólo cuentan si los lanzó uno de estos (el demonio de
/// Gradle es un `java` hijo de `gradle`).
const _compiladores = {'cl', 'link', 'msbuild', 'gradle'};
const _hijosDeCompilador = {'java', 'node'};

/// `dart` sólo compila cuando lo lanza un IDE o la herramienta de Flutter; suelto (por ejemplo, el servidor de análisis
/// de otro editor) no es una carga conocida.
const _dart = {'dart', 'dartaotruntime'};
const _lanzadoresDart = {'code', 'devenv', 'idea64', 'studio64', 'flutter', 'dart'};

const _nunca = {'system', 'registry', 'memory compression', 'secure system', 'monitor_sistema'};

String _imagen(String nombre) {
  final n = nombre.toLowerCase();
  return n.endsWith('.exe') ? n.substring(0, n.length - 4) : n;
}

/// Compiladores y lo que lanzan: la única carga conocida sobre la que se puede actuar.
bool esCompilacion(App a) {
  final n = _imagen(a.nombre);
  if (_compiladores.contains(n)) return true;
  final p = a.padre == null ? null : _imagen(a.padre!);
  if (p == null) return false;
  return (_hijosDeCompilador.contains(n) && _compiladores.contains(p)) || (_dart.contains(n) && _lanzadoresDart.contains(p));
}

/// Nombre de la carga conocida que representa la app (ya traducido), o null si no es una.
String? cargaConocida(App a) {
  final n = _imagen(a.nombre);
  return _cargas[n] ?? (esCompilacion(a) ? Tx.cargaCompilacion : null);
}

/// Procesos del sistema (y la propia app) que nunca se nombran como causa.
bool nuncaCulpable(App a) => _nunca.contains(_imagen(a.nombre));

/// La app ya instalada y su lector de sensores: pueden verse como causa, pero no se actúa sobre ellos.
const _propios = {'monitordelsistema', 'monitor_sensores'};

/// Programas que nunca son el objetivo de una acción, por la imagen de su clave: los que nunca son culpables, las cargas
/// conocidas del sistema (los compiladores sí pueden serlo) y los propios.
bool nuncaObjetivo(String clave) {
  final i = clave.indexOf('|');
  final n = _imagen(i < 0 ? clave : clave.substring(0, i));
  return _nunca.contains(n) || _cargas.containsKey(n) || _propios.contains(n);
}

/// Nombre de producto de una imagen («chrome» → «Chrome»); si no está en la tabla, la imagen tal cual.
String nombreVisible(String imagen) => Tx.nombresApps[_imagen(imagen)] ?? imagen;
