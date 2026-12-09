#ifndef RUNNER_SENSORES_COMPARTIDA_H_
#define RUNNER_SENSORES_COMPARTIDA_H_

#include <cstddef>
#include <cstdint>
#include <string>

// Memoria compartida donde el helper elevado publica los grados del
// procesador. La app (integridad media) sólo la lee.
//
// Protocolo de lectura (seqlock): leer `secuencia`; si es impar, reintentar;
// copiar la estructura; volver a leer `secuencia`; si cambió, reintentar.

namespace sensores {

// Los tres objetos con nombre del helper (sección, evento de salida y mutex
// del servicio) viven en un espacio de nombres privado y no en
// \Sessions\N\BaseNamedObjects, donde un proceso del usuario podría ocupar el
// nombre o redirigirlo con un enlace simbólico del administrador de objetos.
//
// Límite (boundary descriptor): nombre NombreLimite() = kPrefijoLimite +
// "-" + id de sesión (ProcessIdToSessionId del proceso actual), más el SID de
// BUILTIN\Administradores (S-1-5-32-544). Para crear el espacio, el token
// tiene que tener ese SID habilitado (administrador elevado); un token
// filtrado por UAC lo tiene «sólo para denegar» y recibe ERROR_ACCESS_DENIED
// (comprobado en esta máquina). Para abrirlo no se mira el límite, sólo la
// DACL del espacio (kSddlEspacio), que deja a los usuarios interactivos
// recorrerlo y consultarlo, pero no crear objetos adentro. El límite tiene
// que coincidir entero (nombre y SID) para abrir el espacio.
//
// Sesiones: un espacio privado no es por sesión. Lo identifican el nombre y
// los SID del límite, nada más (documentación de CreatePrivateNamespace: «each
// namespace is uniquely identified by its name and boundaries»; el ejemplo de
// Microsoft agrega el número de sesión al límite para aislarlo). El alias es
// local al proceso: se comprobó en esta máquina que un espacio creado con el
// alias «A» se abre con el mismo límite y el alias «B», y que «B\m» es el
// mutex creado como «A\m». Por eso el id de sesión va en el NOMBRE DEL
// LÍMITE (no alcanza con ponerlo en el alias): con el cambio rápido de
// usuario, el helper de otra sesión crea otro espacio y no se cruzan.
//
// Secuencia del lector (la app, integridad media, sin elevar):
//   ProcessIdToSessionId(GetCurrentProcessId(), &sesion);
//   b = CreateBoundaryDescriptorW(L"MonitorDelSistema-" + sesion, 0);
//   AddSIDToBoundaryDescriptor(&b, <SID de WinBuiltinAdministratorsSid>);
//   ns = OpenPrivateNamespaceW(b, kAliasEspacio);   // nullptr: sin helper
//   s = OpenFileMappingW(FILE_MAP_READ | READ_CONTROL, FALSE, kNombreSeccion);
//   ... control de dueño, MapViewOfFile, seqlock, magia/versión ...
//   ClosePrivateNamespace(ns, 0); DeleteBoundaryDescriptor(b);
// Si OpenPrivateNamespaceW falla, el nombre NO se usa: sin el espacio abierto,
// «MonitorDelSistema\Sensores» se resolvería en BaseNamedObjects, donde
// cualquiera puede crear un directorio con ese nombre.
constexpr wchar_t kPrefijoLimite[] = L"MonitorDelSistema";
constexpr wchar_t kAliasEspacio[] = L"MonitorDelSistema";
// "MonitorDelSistema-<sesión>" (decimal, sin ceros a la izquierda).
std::wstring NombreLimite(unsigned long sesion);
// NombreLimite de la sesión del proceso actual.
std::wstring NombreLimite();
constexpr wchar_t kNombreSeccion[] = L"MonitorDelSistema\\Sensores";
constexpr wchar_t kNombreEventoSalir[] = L"MonitorDelSistema\\Salir";
constexpr wchar_t kNombreMutexServicio[] = L"MonitorDelSistema\\Servicio";
constexpr uint32_t kTamSeccion = 4096;
// SDDL del espacio: dueño Administradores, todo para SYSTEM y
// Administradores, y para los usuarios interactivos sólo DIRECTORY_QUERY |
// DIRECTORY_TRAVERSE (0x3). Sin ese permiso, OpenPrivateNamespaceW da
// ERROR_ACCESS_DENIED (comprobado); sin DIRECTORY_CREATE_OBJECT no pueden
// crear ni ocupar nombres adentro.
constexpr wchar_t kSddlEspacio[] =
    L"O:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;0x3;;;IU)S:(ML;;NW;;;ME)";
// Acceso máximo que puede tener en el espacio cualquier SID que no sea SYSTEM
// ni Administradores (DIRECTORY_QUERY | DIRECTORY_TRAVERSE).
constexpr unsigned long kAccesoMaximoOtros = 0x3;
// DACL aceptable para un espacio que ya existía: presente (no nula) y sin
// ninguna ACE que permita a otro SID (usuarios interactivos, Todos, el
// usuario...) más que kAccesoMaximoOtros. Una ACE de permiso de otro tipo
// (objeto, callback) para otro SID también se rechaza. `dacl` es un PACL.
bool DaclEspacioAceptable(const void* dacl);
// Dueño confiable (SidConfiable) y DaclEspacioAceptable del espacio abierto
// en `handle` (necesita READ_CONTROL).
bool EspacioAceptable(void* handle);

// SDDL de los tres objetos: dueño Administradores (O:BA, que el token elevado
// puede poner y uno de usuario no), todo para SYSTEM y Administradores,
// lectura para usuarios interactivos y etiqueta de integridad media con «no
// escribir hacia arriba».
constexpr wchar_t kSddlObjetos[] =
    L"O:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GR;;;IU)S:(ML;;NW;;;ME)";

// Handle del espacio de nombres privado. El proceso lo tiene que tener
// abierto mientras usa los nombres de arriba (el alias es por proceso).
class EspacioPrivado {
 public:
  EspacioPrivado() = default;
  ~EspacioPrivado();
  EspacioPrivado(const EspacioPrivado&) = delete;
  EspacioPrivado& operator=(const EspacioPrivado&) = delete;

  // Helper elevado: crea el espacio con kSddlEspacio; si ya existe (lo tiene
  // abierto la app, o lo creó otra instancia; en los dos casos, alguien con
  // el SID de Administradores habilitado), lo abre y comprueba dueño y DACL
  // (EspacioAceptable); si no pasa, false con ERROR_INVALID_SECURITY_DESCR.
  // false si falla (GetLastError tiene el motivo; ERROR_ACCESS_DENIED sin
  // elevación).
  bool Crear();
  // Lector: sólo abre. false si no existe o no se puede abrir.
  bool Abrir();
  void Cerrar();
  bool Abierto() const { return espacio_ != nullptr; }

 private:
  bool PrepararLimite();
  void* limite_ = nullptr;   // HANDLE del boundary descriptor
  void* espacio_ = nullptr;  // HANDLE del espacio
};

// Defensa contra la ocupación de nombres: un proceso sin privilegios podría
// crear antes un objeto con el mismo nombre (y su propia DACL). Sólo se
// confía en un objeto cuyo dueño sea BUILTIN\Administradores (S-1-5-32-544)
// o SYSTEM (S-1-5-18).
bool SidConfiable(const void* sid);
// Lee el dueño del objeto (GetSecurityInfo, OWNER_SECURITY_INFORMATION; el
// handle necesita READ_CONTROL) y aplica SidConfiable. false si no se puede
// leer.
bool DuenoConfiable(void* handle);

enum class Creacion {
  kNuevo,      // se creó ahora
  kExistente,  // ya existía y su dueño es confiable
  kAjeno,      // ya existía con otro dueño, de otro tipo o sin acceso
  kError,      // otro error (GetLastError tiene el motivo)
};

enum class TipoObjeto { kEvento, kMutex };

// Crea (o abre) un evento de reinicio manual o un mutex con kSddlObjetos y
// comprueba el dueño. Si no es kNuevo ni kExistente, *handle queda nullptr.
Creacion CrearObjetoProtegido(TipoObjeto tipo, const wchar_t* nombre,
                              void** handle);

constexpr uint32_t kMagia = 0x5353444D;  // 'MDSS'
constexpr uint16_t kVersion = 1;
constexpr int kMaxNucleos = 64;

enum Estado : uint16_t {
  kEstadoBien = 0,
  kEstadoSinPawnIo = 1,
  kEstadoSinModulo = 2,
  kEstadoCpuNoSoportada = 3,
  kEstadoErrorIoctl = 4,
  // El módulo instalado no tiene el SHA-256 esperado: no se cargó.
  kEstadoModuloAlterado = 5,
  // AMD: Global\Access_PCI no se pudo abrir o lo retuvo otro programa más de
  // 50 ms. Los valores son los de la última lectura buena (kSinDato si no
  // hubo ninguna); la app los debe mostrar como viejos.
  kEstadoPciOcupado = 6,
};

enum Fabricante : uint32_t {
  kFabricanteDesconocido = 0,
  kFabricanteIntel = 1,
  kFabricanteAmd = 2,
};

#pragma pack(push, 1)
struct SensoresCompartidos {
  uint32_t magia;      // 'MDSS' = 0x5353444D
  uint16_t version;    // 1
  uint16_t estado;     // 0 bien, 1 sin PawnIO, 2 sin módulo, 3 CPU no
                       // soportada, 4 error IOCTL, 5 módulo alterado,
                       // 6 PCI ocupado (valores viejos)
  uint32_t secuencia;  // seqlock: impar mientras escribe
  uint32_t fabricante;  // 1 Intel, 2 AMD
  uint64_t marcaMs;     // GetTickCount64 de la última escritura
  int16_t paqueteDc, tjMaxDc;  // décimas de °C; kSinDato si falta
  uint16_t n;                  // núcleos válidos en nucleosDc (en AMD: CCD)
  int16_t nucleosDc[kMaxNucleos];
  uint16_t reservado;
};
#pragma pack(pop)

// El brief decía 152, pero los campos suman 160 (acordado con el coordinador).
static_assert(sizeof(SensoresCompartidos) == 160, "tamaño del contrato");
static_assert(offsetof(SensoresCompartidos, version) == 4, "offset");
static_assert(offsetof(SensoresCompartidos, estado) == 6, "offset");
static_assert(offsetof(SensoresCompartidos, secuencia) == 8, "offset");
static_assert(offsetof(SensoresCompartidos, fabricante) == 12, "offset");
static_assert(offsetof(SensoresCompartidos, marcaMs) == 16, "offset");
static_assert(offsetof(SensoresCompartidos, paqueteDc) == 24, "offset");
static_assert(offsetof(SensoresCompartidos, tjMaxDc) == 26, "offset");
static_assert(offsetof(SensoresCompartidos, n) == 28, "offset");
static_assert(offsetof(SensoresCompartidos, nucleosDc) == 30, "offset");
static_assert(offsetof(SensoresCompartidos, reservado) == 158, "offset");

// Datos de una lectura, sin los campos de control (magia, versión,
// secuencia, marca), que pone el publicador.
struct Lectura {
  uint16_t estado = kEstadoBien;
  uint32_t fabricante = kFabricanteDesconocido;
  int16_t paqueteDc = INT16_MIN;
  int16_t tjMaxDc = INT16_MIN;
  uint16_t n = 0;
  int16_t nucleosDc[kMaxNucleos] = {};
};

// Escritor (sólo el helper elevado). Crea la sección con kSddlObjetos.
class Publicador {
 public:
  Publicador() = default;
  ~Publicador();
  Publicador(const Publicador&) = delete;
  Publicador& operator=(const Publicador&) = delete;

  // Crea (o abre, si es de un dueño confiable) la sección. kAjeno si otro la
  // ocupó; kError si falla (GetLastError tiene el motivo).
  Creacion Crear();
  void Publicar(const Lectura& lectura);
  void Cerrar();

 private:
  void* seccion_ = nullptr;  // HANDLE
  SensoresCompartidos* vista_ = nullptr;
};

// Cabecera aceptable para reusar una sección que ya existía: en ceros (recién
// creada) o con kMagia y kVersion. Cualquier otra cosa es de otro programa y
// no se toca.
bool CabeceraAceptable(const SensoresCompartidos& cabecera);

// Lector (para --diagnostico; la app hace lo mismo desde Dart). Abre el
// espacio privado (si no puede, false sin usar ningún nombre), abre la
// sección con FILE_MAP_READ | READ_CONTROL y la descarta si el dueño no es
// confiable. false si no existe, es ajena o no se pudo leer una copia
// consistente.
bool LeerCompartida(SensoresCompartidos* salida);

}  // namespace sensores

#endif  // RUNNER_SENSORES_COMPARTIDA_H_
