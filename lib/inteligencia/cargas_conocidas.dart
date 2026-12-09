// Tabla curada de cargas conocidas (09-ranking-atribucion §4): se muestran como «esperado», nunca como causa. Y los
// procesos del sistema que nunca son culpables (08-paginacion: «nunca culpar a Memory Compression»).
import '../modelo.dart';
import '../textos.dart';

const _cargas = {
  'msmpeng': Tx.cargaDefender,
  'tiworker': Tx.cargaUpdate,
  'trustedinstaller': Tx.cargaUpdate,
  'wuauserv': Tx.cargaUpdate,
  'mousocoreworker': Tx.cargaUpdate,
  'searchindexer': Tx.cargaIndexacion,
  'searchprotocolhost': Tx.cargaIndexacion,
};

/// Compiladores y herramientas de compilación; `java` y `node` sólo cuentan si los lanzó uno de estos.
const _compiladores = {'cl', 'link', 'msbuild', 'dart', 'dartaotruntime', 'gradle'};
const _hijosDeCompilador = {'java', 'node'};

const _nunca = {'system', 'registry', 'memory compression', 'secure system', 'monitor_sistema'};

String _imagen(String nombre) {
  final n = nombre.toLowerCase();
  return n.endsWith('.exe') ? n.substring(0, n.length - 4) : n;
}

/// Nombre de la carga conocida que representa la app (ya traducido), o null si no es una.
String? cargaConocida(App a) {
  final n = _imagen(a.nombre);
  final c = _cargas[n];
  if (c != null) return c;
  if (_compiladores.contains(n)) return Tx.cargaCompilacion;
  final p = a.padre;
  if (_hijosDeCompilador.contains(n) && p != null && _compiladores.contains(_imagen(p))) return Tx.cargaCompilacion;
  return null;
}

/// Procesos del sistema (y la propia app) que nunca se nombran como causa.
bool nuncaCulpable(App a) => _nunca.contains(_imagen(a.nombre));

/// Nombre de producto de una imagen («chrome» → «Chrome»); si no está en la tabla, la imagen tal cual.
String nombreVisible(String imagen) => Tx.nombresApps[_imagen(imagen)] ?? imagen;
