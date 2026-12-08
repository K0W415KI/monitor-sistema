#ifndef RUNNER_SENSORES_COMPARTIDA_H_
#define RUNNER_SENSORES_COMPARTIDA_H_

#include <cstddef>
#include <cstdint>

// Memoria compartida donde el helper elevado publica los grados del
// procesador. La app (integridad media) sólo la lee.
//
// Protocolo de lectura (seqlock): leer `secuencia`; si es impar, reintentar;
// copiar la estructura; volver a leer `secuencia`; si cambió, reintentar.

namespace sensores {

constexpr wchar_t kNombreSeccion[] = L"Local\\MonitorDelSistema.Sensores";
constexpr wchar_t kNombreEventoSalir[] =
    L"Local\\MonitorDelSistema.Sensores.Salir";
constexpr wchar_t kNombreMutexServicio[] =
    L"Local\\MonitorDelSistema.Sensores.Servicio";
constexpr uint32_t kTamSeccion = 4096;
// SDDL de los tres objetos con nombre del helper (sección, evento de salida y
// mutex del servicio): dueño Administradores (O:BA, que el token elevado puede
// poner y uno de usuario no), todo para SYSTEM y Administradores, lectura para
// usuarios interactivos y etiqueta de integridad media con «no escribir hacia
// arriba».
constexpr wchar_t kSddlObjetos[] =
    L"O:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GR;;;IU)S:(ML;;NW;;;ME)";
constexpr const wchar_t* kSddlSeccion = kSddlObjetos;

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

// Lector (para --diagnostico; la app hace lo mismo desde Dart). Abre con
// FILE_MAP_READ | READ_CONTROL y descarta la sección si el dueño no es
// confiable. false si no existe, es ajena o no se pudo leer una copia
// consistente.
bool LeerCompartida(SensoresCompartidos* salida);

}  // namespace sensores

#endif  // RUNNER_SENSORES_COMPARTIDA_H_
