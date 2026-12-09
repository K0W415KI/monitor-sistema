// monitor_sensores.exe: helper que lee los grados del procesador con PawnIO
// (si el usuario lo instaló) y los publica en memoria compartida para la app.
//
// Modos:
//   --instalar "<dir de la app>"  (elevado, lo lanza la app con runas)
//   --quitar                      (elevado, lo lanza la app con runas)
//   --servicio "<dir de la app>"  (lo arranca la tarea programada)
//   --diagnostico                 (sin elevar; imprime el estado)
//
// Códigos de salida: 0 bien, 2 uso incorrecto, 10 PawnIO no instalado,
// 11 falta un módulo o su SHA-256 no coincide, 12 error de la tarea, 13 error
// al copiar, 14 sin elevación, 15 CPU no soportada, 16 un objeto con nombre
// del helper (mutex del servicio, evento de salida o sección) lo ocupa otro
// dueño (no Administradores ni SYSTEM): el servicio no arranca, 17 no se pudo
// crear el espacio de nombres privado o un objeto con nombre del servicio
// (queda en el registro de depuración; ver Registrar). El servicio reintenta
// 16 y 17 con espera creciente hasta 5 min antes de salir.
//
// --instalar también sale con 11 si el exe que está en la ruta ya no es el
// archivo de la imagen en ejecución (lo renombraron y pusieron otro).

#include <windows.h>
#include <intrin.h>
#include <objbase.h>
#include <shellapi.h>
#include <shlobj.h>

#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

#include "compartida.h"
#include "cpu_temp.h"
#include "pawnio.h"
#include "tarea.h"
#include "verificacion.h"

namespace {

using namespace sensores;

enum Salida : int {
  kBien = 0,
  kSinPawnIo = 10,
  kFaltanModulos = 11,
  kErrorTarea = 12,
  kErrorCopia = 13,
  kSinElevacion = 14,
  kCpuNoSoportada = 15,
  kObjetoAjeno = 16,
  kErrorObjetos = 17,
  kUso = 2,
};

static_assert(kFaltanModulos == kCodigoModuloInvalido, "código 11");
static_assert(kErrorCopia == kCodigoErrorCopia, "código 13");

constexpr wchar_t kClavePawnIo[] =
    L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\PawnIO";
constexpr wchar_t kMutexApp[] = L"Local\\MonitorDelSistema";
// Mutex del ecosistema para el par índice/dato de PCI (lo usan
// LibreHardwareMonitor, FanControl y otros).
constexpr wchar_t kMutexPci[] = L"Global\\Access_PCI";
constexpr wchar_t kNombreExe[] = L"monitor_sensores.exe";
constexpr wchar_t kCarpetaModulos[] = L"pawnio-modulos";
constexpr wchar_t kModuloIntel[] = L"IntelMSR.bin";
constexpr wchar_t kModuloAmd[] = L"AMDFamily17.bin";

constexpr DWORD kSondeoAppMs = 5000;
constexpr DWORD kLecturaMs = 2000;
// Reintento de Iniciar tras un error: 5 s, 10 s, 20 s, 40 s, 60 s, 60 s...
constexpr ULONGLONG kReintentoMinMs = 5000;
constexpr ULONGLONG kReintentoMaxMs = 60000;
// Sondeos seguidos sin <dir> (ni el exe de la app ni la app abierta) antes
// de quitarse solo.
constexpr int kFaltasParaQuitar = 3;
constexpr DWORD kEsperaPciMs = 50;
constexpr DWORD kEsperaServicioMs = 10000;
// Reintentos del servicio si no puede crear el espacio privado, el mutex, el
// evento o la sección (códigos 16/17): 1 s, 2 s, 4 s... hasta 60 s entre
// intentos y 5 min en total; después sale con el código.
constexpr DWORD kReintentoObjetosMinMs = 1000;
constexpr DWORD kReintentoObjetosMaxMs = 60000;
constexpr ULONGLONG kReintentoObjetosMs = 5 * 60 * 1000;

// --- Salida de texto (subsistema WIN32: sin ventana de consola) ----------

HANDLE SalidaEstandar() {
  static HANDLE salida = nullptr;
  if (salida != nullptr) return salida;
  HANDLE h = ::GetStdHandle(STD_OUTPUT_HANDLE);
  if (h == nullptr || h == INVALID_HANDLE_VALUE) {
    // Lanzado desde una consola sin redirección: se escribe en la de quien
    // lo lanzó.
    if (::AttachConsole(ATTACH_PARENT_PROCESS)) {
      h = ::CreateFileW(L"CONOUT$", GENERIC_WRITE, FILE_SHARE_WRITE, nullptr,
                        OPEN_EXISTING, 0, nullptr);
    }
  }
  salida = (h == nullptr) ? INVALID_HANDLE_VALUE : h;
  return salida;
}

void Imprimir(const std::wstring& texto) {
  const std::wstring linea = texto + L"\r\n";
  HANDLE h = SalidaEstandar();
  if (h == INVALID_HANDLE_VALUE) return;
  DWORD modo = 0;
  DWORD escritos = 0;
  if (::GetConsoleMode(h, &modo)) {
    ::WriteConsoleW(h, linea.c_str(), static_cast<DWORD>(linea.size()),
                    &escritos, nullptr);
    return;
  }
  const int n = ::WideCharToMultiByte(CP_UTF8, 0, linea.c_str(),
                                      static_cast<int>(linea.size()), nullptr,
                                      0, nullptr, nullptr);
  if (n <= 0) return;
  std::string utf8(static_cast<size_t>(n), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, linea.c_str(),
                        static_cast<int>(linea.size()), utf8.data(), n,
                        nullptr, nullptr);
  ::WriteFile(h, utf8.data(), static_cast<DWORD>(utf8.size()), &escritos,
              nullptr);
}

std::wstring Hex(uint32_t valor) {
  wchar_t buffer[16];
  swprintf_s(buffer, L"0x%X", valor);
  return buffer;
}

std::wstring Grados(int16_t decimas) {
  if (decimas == kSinDato) return L"sin dato";
  wchar_t buffer[32];
  swprintf_s(buffer, L"%.1f °C", decimas / 10.0);
  return buffer;
}

// --- Sistema ---------------------------------------------------------------

bool Elevado() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return false;
  }
  TOKEN_ELEVATION elevacion{};
  DWORD tam = 0;
  const bool ok = ::GetTokenInformation(token, TokenElevation, &elevacion,
                                        sizeof(elevacion), &tam) != FALSE;
  ::CloseHandle(token);
  return ok && elevacion.TokenIsElevated != 0;
}

bool LeerValorRegistro(HKEY clave, const wchar_t* nombre, std::wstring* valor) {
  wchar_t buffer[1024];
  DWORD tam = sizeof(buffer);
  DWORD tipo = 0;
  if (::RegQueryValueExW(clave, nombre, nullptr, &tipo,
                         reinterpret_cast<BYTE*>(buffer), &tam) !=
          ERROR_SUCCESS ||
      (tipo != REG_SZ && tipo != REG_EXPAND_SZ)) {
    return false;
  }
  buffer[(tam / sizeof(wchar_t)) < 1024 ? tam / sizeof(wchar_t) : 1023] = 0;
  *valor = buffer;
  return true;
}

// PawnIO instalado según su clave Uninstall. Devuelve también la carpeta de
// instalación y la versión, si están.
bool PawnIoInstalado(std::wstring* carpeta, std::wstring* version) {
  HKEY clave = nullptr;
  if (::RegOpenKeyExW(HKEY_LOCAL_MACHINE, kClavePawnIo, 0,
                      KEY_READ | KEY_WOW64_64KEY, &clave) != ERROR_SUCCESS) {
    return false;
  }
  if (carpeta != nullptr) LeerValorRegistro(clave, L"InstallLocation", carpeta);
  if (version != nullptr) LeerValorRegistro(clave, L"DisplayVersion", version);
  ::RegCloseKey(clave);
  return true;
}

bool ExisteArchivo(const std::wstring& ruta) {
  const DWORD atributos = ::GetFileAttributesW(ruta.c_str());
  return atributos != INVALID_FILE_ATTRIBUTES &&
         (atributos & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

bool ExisteDirectorio(const std::wstring& ruta) {
  const DWORD atributos = ::GetFileAttributesW(ruta.c_str());
  return atributos != INVALID_FILE_ATTRIBUTES &&
         (atributos & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

std::wstring SinBarraFinal(std::wstring ruta) {
  while (ruta.size() > 3 && (ruta.back() == L'\\' || ruta.back() == L'/')) {
    ruta.pop_back();
  }
  return ruta;
}

std::wstring Unir(const std::wstring& carpeta, const std::wstring& nombre) {
  if (carpeta.empty()) return nombre;
  return SinBarraFinal(carpeta) + L"\\" + nombre;
}

std::wstring RutaExe() {
  std::vector<wchar_t> buffer(MAX_PATH);
  for (;;) {
    const DWORD n = ::GetModuleFileNameW(nullptr, buffer.data(),
                                         static_cast<DWORD>(buffer.size()));
    if (n == 0) return L"";
    if (n < buffer.size()) return std::wstring(buffer.data(), n);
    buffer.resize(buffer.size() * 2);
  }
}

std::wstring Carpeta(const std::wstring& ruta) {
  const size_t barra = ruta.find_last_of(L"\\/");
  return barra == std::wstring::npos ? L"" : ruta.substr(0, barra);
}

// Carpeta de programas de 64 bits (FOLDERID_ProgramFiles), sin depender de
// variables de entorno.
std::wstring ProgramFiles() {
  PWSTR programas = nullptr;
  std::wstring resultado;
  if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_ProgramFiles, 0, nullptr,
                                       &programas))) {
    resultado = programas;
  }
  ::CoTaskMemFree(programas);
  return resultado;
}

// %ProgramFiles%\MonitorDelSistema (nunca %LOCALAPPDATA%: una tarea elevada
// que corre un exe que el usuario puede reemplazar sería una escalada).
std::wstring CarpetaBase() {
  const std::wstring programas = ProgramFiles();
  return programas.empty() ? L"" : Unir(programas, L"MonitorDelSistema");
}

std::wstring CarpetaInstalacion() {
  const std::wstring base = CarpetaBase();
  return base.empty() ? L"" : Unir(base, L"Sensores");
}

// Registro del servicio (no tiene consola): siempre OutputDebugStringW (se ve
// con DebugView) y, si la variable MONITOR_LOG_SENSORES tiene algún valor,
// también una línea en <carpeta de instalación>\servicio.log. El valor de la
// variable no se usa como ruta: el servicio corre elevado y no debe escribir
// donde diga el entorno del usuario. La carpeta de instalación sólo la
// escriben los administradores.
void Registrar(const std::wstring& texto) {
  ::OutputDebugStringW((L"[monitor_sensores] " + texto + L"\n").c_str());
  wchar_t valor[8];
  if (::GetEnvironmentVariableW(L"MONITOR_LOG_SENSORES", valor, 8) == 0) {
    return;
  }
  const std::wstring carpeta = CarpetaInstalacion();
  if (carpeta.empty()) return;
  const std::wstring ruta = Unir(carpeta, L"servicio.log");
  // Tope de 1 MB: si lo supera, se empieza de nuevo.
  WIN32_FILE_ATTRIBUTE_DATA datos{};
  const bool grande =
      ::GetFileAttributesExW(ruta.c_str(), GetFileExInfoStandard, &datos) &&
      (datos.nFileSizeHigh != 0 || datos.nFileSizeLow > 1024 * 1024);
  HANDLE h = ::CreateFileW(ruta.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ,
                           nullptr, grande ? CREATE_ALWAYS : OPEN_ALWAYS,
                           FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return;
  SYSTEMTIME hora{};
  ::GetLocalTime(&hora);
  wchar_t prefijo[32];
  swprintf_s(prefijo, L"%04u-%02u-%02u %02u:%02u:%02u ", hora.wYear,
             hora.wMonth, hora.wDay, hora.wHour, hora.wMinute, hora.wSecond);
  const std::wstring linea = prefijo + texto + L"\r\n";
  const int n = ::WideCharToMultiByte(CP_UTF8, 0, linea.c_str(),
                                      static_cast<int>(linea.size()), nullptr,
                                      0, nullptr, nullptr);
  if (n > 0) {
    std::string utf8(static_cast<size_t>(n), '\0');
    ::WideCharToMultiByte(CP_UTF8, 0, linea.c_str(),
                          static_cast<int>(linea.size()), utf8.data(), n,
                          nullptr, nullptr);
    DWORD escritos = 0;
    ::WriteFile(h, utf8.data(), static_cast<DWORD>(utf8.size()), &escritos,
                nullptr);
  }
  ::CloseHandle(h);
}

std::wstring ConError(const std::wstring& texto, DWORD error) {
  return texto + L" (error " + std::to_wstring(error) + L")";
}

bool AppAbierta() {
  // Se abre y se cierra en el acto: si el helper retuviera el handle, el
  // mutex seguiría existiendo cuando la app se cierra.
  HANDLE h = ::OpenMutexW(SYNCHRONIZE, FALSE, kMutexApp);
  if (h == nullptr) return false;
  ::CloseHandle(h);
  return true;
}

enum class EstadoServicio { kNo, kSi, kAjeno };

// Con READ_CONTROL (la DACL lo da a los usuarios interactivos) se puede mirar
// el dueño también sin elevar.
// Sin el espacio privado (no existe: el servicio no corre) no se busca el
// nombre.
EstadoServicio ConsultarServicio() {
  EspacioPrivado espacio;
  if (!espacio.Abrir()) return EstadoServicio::kNo;
  HANDLE h = ::OpenMutexW(READ_CONTROL, FALSE, kNombreMutexServicio);
  if (h == nullptr) {
    return ::GetLastError() == ERROR_FILE_NOT_FOUND ? EstadoServicio::kNo
                                                    : EstadoServicio::kAjeno;
  }
  const bool propio = DuenoConfiable(h);
  ::CloseHandle(h);
  return propio ? EstadoServicio::kSi : EstadoServicio::kAjeno;
}

bool ServicioCorriendo() {
  return ConsultarServicio() == EstadoServicio::kSi;
}

// Pide al servicio que salga y espera (hasta 10 s) a que termine.
void DetenerServicio() {
  {
    EspacioPrivado espacio;
    if (!espacio.Abrir()) return;  // no hay servicio corriendo
    HANDLE evento =
        ::OpenEventW(EVENT_MODIFY_STATE | READ_CONTROL, FALSE,
                     kNombreEventoSalir);
    if (evento != nullptr) {
      if (DuenoConfiable(evento)) ::SetEvent(evento);
      ::CloseHandle(evento);
    }
  }
  const ULONGLONG limite = ::GetTickCount64() + kEsperaServicioMs;
  while (ServicioCorriendo() && ::GetTickCount64() < limite) ::Sleep(100);
}

class Com {
 public:
  Com() {
    iniciado_ = SUCCEEDED(::CoInitializeEx(nullptr, COINIT_MULTITHREADED));
    if (iniciado_) {
      ::CoInitializeSecurity(nullptr, -1, nullptr, nullptr,
                             RPC_C_AUTHN_LEVEL_PKT_PRIVACY,
                             RPC_C_IMP_LEVEL_IMPERSONATE, nullptr, 0, nullptr);
    }
  }
  ~Com() {
    if (iniciado_) ::CoUninitialize();
  }
  Com(const Com&) = delete;
  Com& operator=(const Com&) = delete;

 private:
  bool iniciado_ = false;
};

// --- Procesador ------------------------------------------------------------

struct Cpu {
  Fabricante fabricante = kFabricanteDesconocido;
  uint32_t familia = 0;
  uint32_t modelo = 0;
  const wchar_t* modulo = nullptr;  // nullptr: no soportada
  bool dts = false;  // Intel: CPUID.06H:EAX bit 0 (MSR 0x19C)
  bool ptm = false;  // Intel: CPUID.06H:EAX bit 6 (MSR 0x1B1)
  int16_t offsetTctl = 0;  // AMD: décimas a restar al Tctl (Tdie)
};

Cpu DetectarCpu() {
  Cpu cpu;
  int r[4] = {};
  __cpuid(r, 0);
  const uint32_t hojaMaxima = static_cast<uint32_t>(r[0]);
  char vendedor[13] = {};
  memcpy(vendedor + 0, &r[1], 4);
  memcpy(vendedor + 4, &r[3], 4);
  memcpy(vendedor + 8, &r[2], 4);
  __cpuid(r, 1);
  const uint32_t eax = static_cast<uint32_t>(r[0]);
  const uint32_t familiaBase = (eax >> 8) & 0xF;
  const uint32_t modeloBase = (eax >> 4) & 0xF;
  cpu.familia = familiaBase == 0xF ? familiaBase + ((eax >> 20) & 0xFF)
                                   : familiaBase;
  cpu.modelo = (familiaBase == 0x6 || familiaBase == 0xF)
                   ? modeloBase | (((eax >> 16) & 0xF) << 4)
                   : modeloBase;
  if (strcmp(vendedor, "GenuineIntel") == 0) {
    cpu.fabricante = kFabricanteIntel;
    if (hojaMaxima >= 6) {
      __cpuid(r, 6);
      cpu.dts = TieneDts(static_cast<uint32_t>(r[0]));
      cpu.ptm = TienePtm(static_cast<uint32_t>(r[0]));
    }
    // Sin sensor digital por núcleo ni de paquete no hay nada que leer.
    if (cpu.dts || cpu.ptm) cpu.modulo = kModuloIntel;
  } else if (strcmp(vendedor, "AuthenticAMD") == 0) {
    cpu.fabricante = kFabricanteAmd;
    // AMDFamily17 acepta las familias 17h a 1Ah (main() del módulo).
    if (cpu.familia >= 0x17 && cpu.familia <= 0x1A) cpu.modulo = kModuloAmd;
    // Marca (CPUID 0x80000002–4) para el offset de Tctl a Tdie de k10temp.
    __cpuid(r, static_cast<int>(0x80000000u));
    if (static_cast<uint32_t>(r[0]) >= 0x80000004u) {
      char marca[49] = {};
      for (uint32_t i = 0; i < 3; ++i) {
        __cpuid(r, static_cast<int>(0x80000002u + i));
        memcpy(marca + 16 * i, r, 16);
      }
      cpu.offsetTctl = OffsetTctl(cpu.familia, marca);
    }
  }
  return cpu;
}

std::wstring DescribirCpu(const Cpu& cpu) {
  const wchar_t* nombre = cpu.fabricante == kFabricanteIntel ? L"Intel"
                          : cpu.fabricante == kFabricanteAmd ? L"AMD"
                                                             : L"desconocido";
  return std::wstring(L"Procesador: ") + nombre + L", familia " +
         Hex(cpu.familia) + L", modelo " + Hex(cpu.modelo);
}

// Afinidad de un procesador lógico por núcleo físico (el primero de cada
// núcleo), como mucho kMaxNucleos.
std::vector<GROUP_AFFINITY> NucleosFisicos() {
  std::vector<GROUP_AFFINITY> nucleos;
  DWORD tam = 0;
  ::GetLogicalProcessorInformationEx(RelationProcessorCore, nullptr, &tam);
  std::vector<uint8_t> buffer(tam);
  if (tam == 0 || !::GetLogicalProcessorInformationEx(
                      RelationProcessorCore,
                      reinterpret_cast<PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX>(
                          buffer.data()),
                      &tam)) {
    return nucleos;
  }
  for (DWORD desplazamiento = 0; desplazamiento < tam;) {
    auto* info = reinterpret_cast<PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX>(
        buffer.data() + desplazamiento);
    if (info->Size == 0) break;
    if (info->Relationship == RelationProcessorCore &&
        info->Processor.GroupCount > 0 &&
        nucleos.size() < static_cast<size_t>(kMaxNucleos)) {
      const GROUP_AFFINITY& grupo = info->Processor.GroupMask[0];
      const KAFFINITY mascara = grupo.Mask;
      if (mascara != 0) {
        unsigned long bit = 0;
        _BitScanForward64(&bit, static_cast<unsigned long long>(mascara));
        GROUP_AFFINITY uno{};
        uno.Group = grupo.Group;
        uno.Mask = static_cast<KAFFINITY>(1) << bit;
        nucleos.push_back(uno);
      }
    }
    desplazamiento += info->Size;
  }
  return nucleos;
}

// Busca el módulo en las carpetas dadas, en orden.
std::wstring BuscarModulo(const wchar_t* modulo,
                          const std::vector<std::wstring>& carpetas) {
  for (const std::wstring& carpeta : carpetas) {
    if (carpeta.empty()) continue;
    const std::wstring ruta = Unir(carpeta, modulo);
    if (ExisteArchivo(ruta)) return ruta;
  }
  return L"";
}

class Lector {
 public:
  ~Lector() { Cerrar(); }

  // Abre PawnIO y carga el módulo que está en `carpetaModulos`, después de
  // comprobar su SHA-256. Devuelve el estado (kEstadoBien si se puede leer);
  // si falla, UltimoError() tiene el GetLastError del paso que falló.
  uint16_t Iniciar(const Cpu& cpu, const std::wstring& carpetaModulos) {
    Cerrar();
    cpu_ = cpu;
    ultimoError_ = ERROR_SUCCESS;
    ultimaBuena_ = Lectura();
    if (cpu.modulo == nullptr) return kEstadoCpuNoSoportada;
    const std::wstring ruta = Unir(carpetaModulos, cpu.modulo);
    std::vector<uint8_t> modulo;
    if (LeerModuloVerificado(ruta, cpu.modulo, &modulo) != 0) {
      ultimoError_ = ::GetLastError();
      return ExisteArchivo(ruta) ? kEstadoModuloAlterado : kEstadoSinModulo;
    }
    if (!io_.Abrir()) {
      ultimoError_ = ::GetLastError();
      return kEstadoSinPawnIo;
    }
    if (!io_.Cargar(modulo)) {
      ultimoError_ = ::GetLastError();
      io_.Cerrar();
      return kEstadoErrorIoctl;
    }
    if (cpu.fabricante == kFabricanteIntel) {
      if (cpu.dts) nucleos_ = NucleosFisicos();
      uint64_t valor = 0;
      uint64_t msr = kMsrTjMax;
      tjMax_ = 100;  // valor por defecto de coretemp.c si el MSR no lo da
      if (io_.Ejecutar("ioctl_read_msr", &msr, 1, &valor, 1) &&
          TjMax(valor) != 0) {
        tjMax_ = TjMax(valor);
      }
    } else {
      AbrirMutexPci();
      baseCcd_ = BaseCcd(cpu.familia, cpu.modelo);
      maxCcd_ = MaxCcd(cpu.familia, cpu.modelo);
      offsetTctl_ = cpu.offsetTctl;
    }
    return kEstadoBien;
  }

  void Leer(Lectura* lectura) {
    lectura->fabricante = cpu_.fabricante;
    lectura->estado = cpu_.fabricante == kFabricanteIntel ? LeerIntel(lectura)
                                                          : LeerAmd(lectura);
    if (lectura->estado == kEstadoBien) ultimaBuena_ = *lectura;
  }

  DWORD UltimoError() const { return ultimoError_; }

  void Cerrar() {
    io_.Cerrar();
    if (mutexPci_ != nullptr) {
      ::CloseHandle(mutexPci_);
      mutexPci_ = nullptr;
    }
    nucleos_.clear();
  }

 private:
  void AbrirMutexPci() {
    if (mutexPci_ == nullptr) {
      mutexPci_ = ::CreateMutexW(nullptr, FALSE, kMutexPci);
    }
  }

  bool LeerMsr(uint32_t msr, uint64_t* valor) {
    const uint64_t entrada = msr;
    return io_.Ejecutar("ioctl_read_msr", &entrada, 1, valor, 1);
  }

  bool LeerSmn(uint32_t direccion, uint32_t* valor) {
    const uint64_t entrada = direccion;
    uint64_t salida = 0;
    if (!io_.Ejecutar("ioctl_read_smn", &entrada, 1, &salida, 1)) return false;
    *valor = static_cast<uint32_t>(salida);
    return true;
  }

  uint16_t LeerIntel(Lectura* lectura) {
    lectura->tjMaxDc = static_cast<int16_t>(tjMax_ * 10);
    bool alguno = false;
    uint64_t valor = 0;
    // MSR 0x19C es por núcleo: el IOCTL corre en el hilo que llama, así que
    // se fija la afinidad en un procesador lógico de cada núcleo. Si la
    // afinidad falla, ese núcleo queda sin dato (no se corren los índices).
    GROUP_AFFINITY anterior{};
    bool cambiada = false;
    uint16_t n = 0;
    for (const GROUP_AFFINITY& nucleo : nucleos_) {
      int16_t grados = kSinDato;
      if (::SetThreadGroupAffinity(::GetCurrentThread(), &nucleo,
                                   cambiada ? nullptr : &anterior)) {
        cambiada = true;
        if (LeerMsr(kMsrTermicoNucleo, &valor)) {
          grados = DecodificarIntel(valor, tjMax_);
          alguno = true;
        }
      }
      lectura->nucleosDc[n++] = grados;
    }
    if (cambiada) {
      ::SetThreadGroupAffinity(::GetCurrentThread(), &anterior, nullptr);
    }
    lectura->n = n;
    if (cpu_.ptm && LeerMsr(kMsrTermicoPaquete, &valor)) {
      lectura->paqueteDc = DecodificarIntel(valor, tjMax_);
      alguno = true;
    }
    if (!alguno) ultimoError_ = ::GetLastError();
    return alguno ? kEstadoBien : kEstadoErrorIoctl;
  }

  // PCI ocupado: se publican los valores de la última lectura buena con el
  // estado kEstadoPciOcupado (la app los muestra como viejos).
  uint16_t Viejos(Lectura* lectura) {
    lectura->paqueteDc = ultimaBuena_.paqueteDc;
    lectura->tjMaxDc = ultimaBuena_.tjMaxDc;
    lectura->n = ultimaBuena_.n;
    for (int i = 0; i < kMaxNucleos; ++i) {
      lectura->nucleosDc[i] = ultimaBuena_.nucleosDc[i];
    }
    return kEstadoPciOcupado;
  }

  uint16_t LeerAmd(Lectura* lectura) {
    // El par índice/dato de SMN es global: se serializa con el mutex del
    // ecosistema. Sin el mutex (no se pudo abrir o lo retiene otro programa
    // más de 50 ms) no se lee.
    AbrirMutexPci();
    if (mutexPci_ == nullptr) {
      ultimoError_ = ::GetLastError();
      return Viejos(lectura);
    }
    const DWORD espera = ::WaitForSingleObject(mutexPci_, kEsperaPciMs);
    if (espera != WAIT_OBJECT_0 && espera != WAIT_ABANDONED) {
      return Viejos(lectura);
    }
    uint32_t reg = 0;
    bool ok = LeerSmn(kSmnTctl, &reg);
    if (ok) {
      lectura->paqueteDc = RestarOffsetTctl(DecodificarAmdTctl(reg), offsetTctl_);
    } else {
      ultimoError_ = ::GetLastError();
    }
    uint16_t n = 0;
    for (uint32_t i = 0; ok && baseCcd_ != 0 && i < maxCcd_ &&
                         n < static_cast<uint16_t>(kMaxNucleos);
         ++i) {
      if (!LeerSmn(kSmnTctl + baseCcd_ + 4 * i, &reg)) continue;
      const int16_t grados = DecodificarAmdCcd(reg);
      if (grados != kSinDato) lectura->nucleosDc[n++] = grados;
    }
    lectura->n = n;
    ::ReleaseMutex(mutexPci_);
    return ok ? kEstadoBien : kEstadoErrorIoctl;
  }

  Cpu cpu_;
  PawnIo io_;
  uint8_t tjMax_ = 100;
  std::vector<GROUP_AFFINITY> nucleos_;
  HANDLE mutexPci_ = nullptr;
  uint32_t baseCcd_ = 0;
  uint32_t maxCcd_ = 0;
  int16_t offsetTctl_ = 0;
  DWORD ultimoError_ = ERROR_SUCCESS;
  Lectura ultimaBuena_;
};

// --- Modos -----------------------------------------------------------------

// Borra la carpeta de instalación; lo que esté en uso se borra al reiniciar.
bool BorrarCarpeta(const std::wstring& carpeta) {
  if (carpeta.empty() || !ExisteDirectorio(carpeta)) return true;
  bool ok = true;
  WIN32_FIND_DATAW datos;
  HANDLE busqueda = ::FindFirstFileW(Unir(carpeta, L"*").c_str(), &datos);
  if (busqueda != INVALID_HANDLE_VALUE) {
    do {
      if ((datos.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) continue;
      const std::wstring ruta = Unir(carpeta, datos.cFileName);
      if (!::DeleteFileW(ruta.c_str()) &&
          !::MoveFileExW(ruta.c_str(), nullptr, MOVEFILE_DELAY_UNTIL_REBOOT)) {
        ok = false;
      }
    } while (::FindNextFileW(busqueda, &datos));
    ::FindClose(busqueda);
  }
  if (!::RemoveDirectoryW(carpeta.c_str()) &&
      !::MoveFileExW(carpeta.c_str(), nullptr, MOVEFILE_DELAY_UNTIL_REBOOT)) {
    ok = false;
  }
  // La carpeta padre sólo si quedó vacía (si no, RemoveDirectory falla).
  ::RemoveDirectoryW(CarpetaBase().c_str());
  return ok;
}

int Quitar(bool desdeServicio) {
  if (!Elevado()) {
    Imprimir(L"Hace falta ejecutar como administrador.");
    return kSinElevacion;
  }
  if (!desdeServicio) DetenerServicio();
  int codigo = kBien;
  {
    Com com;
    const long hr = BorrarTarea(!desdeServicio);
    if (FAILED(hr)) {
      Imprimir(L"No se pudo borrar la tarea programada (" +
               Hex(static_cast<uint32_t>(hr)) + L").");
      codigo = kErrorTarea;
    }
  }
  if (!BorrarCarpeta(CarpetaInstalacion())) {
    Imprimir(L"No se pudo borrar la carpeta de instalación.");
    if (codigo == kBien) codigo = kErrorCopia;
  }
  if (codigo == kBien) Imprimir(L"Helper de sensores quitado.");
  return codigo;
}

// Busca `modulo` en las carpetas dadas (en orden), lee el primero que
// encuentra y comprueba su SHA-256. 0 y los bytes en `datos` si coincide;
// kFaltanModulos si no está o si el primero que aparece no coincide (no se
// sigue buscando: un módulo alterado es motivo para no instalar).
int ModuloVerificado(const wchar_t* modulo,
                     const std::vector<std::wstring>& carpetas,
                     std::vector<uint8_t>* datos, std::wstring* ruta) {
  *ruta = BuscarModulo(modulo, carpetas);
  if (ruta->empty()) return kFaltanModulos;
  return LeerModuloVerificado(*ruta, modulo, datos) == 0 ? kBien
                                                         : kFaltanModulos;
}

int Instalar(const std::wstring& dirAppCrudo) {
  if (!Elevado()) {
    Imprimir(L"Hace falta ejecutar como administrador.");
    return kSinElevacion;
  }
  // Lo primero: los bytes del exe propio, leídos del archivo que respalda la
  // imagen en ejecución (por su nombre del administrador de objetos, que
  // sigue al archivo aunque lo renombren) y abierto sólo con FILE_SHARE_READ.
  // Si en la ruta del exe ya hay otro archivo (alguien renombró el exe en
  // ejecución y puso otro en su lugar), no se instala.
  std::vector<uint8_t> bytesExe;
  const int leido =
      LeerArchivoDeVista(::GetModuleHandleW(nullptr), RutaExe(), &bytesExe);
  if (leido == kFaltanModulos) {
    Imprimir(L"El helper en disco no es el que está en ejecución.");
    return kFaltanModulos;
  }
  if (leido != kBien) {
    Imprimir(L"No se pudo leer el helper.");
    return kErrorCopia;
  }
  std::wstring carpetaPawnIo;
  if (!PawnIoInstalado(&carpetaPawnIo, nullptr)) {
    Imprimir(L"PawnIO no instalado");
    return kSinPawnIo;
  }
  const Cpu cpu = DetectarCpu();
  if (cpu.modulo == nullptr) {
    Imprimir(L"CPU no soportada. " + DescribirCpu(cpu));
    return kCpuNoSoportada;
  }
  const std::wstring dirApp = SinBarraFinal(dirAppCrudo);
  if (dirApp.empty() || !ExisteDirectorio(dirApp)) {
    Imprimir(L"No existe la carpeta de la app: " + dirApp);
    return kErrorCopia;
  }
  // Los módulos los deja la app en <dir>\pawnio-modulos. El instalador de
  // PawnIO no los trae (la wiki de PawnIO.Modules dice que cada programa
  // embebe el suyo); igual se mira su carpeta por si una versión futura los
  // incluye.
  const std::wstring programas = ProgramFiles();
  const std::vector<std::wstring> carpetas = {
      Unir(dirApp, kCarpetaModulos), carpetaPawnIo,
      programas.empty() ? L"" : Unir(programas, L"PawnIO")};
  // Se leen a memoria y se comprueba el SHA-256; lo que se copia son estos
  // mismos bytes (nunca se vuelve a abrir el origen por ruta).
  std::vector<uint8_t> bytesModulo;
  std::wstring rutaModulo;
  if (ModuloVerificado(cpu.modulo, carpetas, &bytesModulo, &rutaModulo) !=
      kBien) {
    Imprimir(rutaModulo.empty()
                 ? std::wstring(L"Falta el módulo ") + cpu.modulo + L"."
                 : L"El módulo " + rutaModulo +
                       L" no es el esperado (SHA-256 distinto).");
    return kFaltanModulos;
  }
  DetenerServicio();

  const std::wstring destino = CarpetaInstalacion();
  if (destino.empty()) return kErrorCopia;
  ::CreateDirectoryW(CarpetaBase().c_str(), nullptr);
  ::CreateDirectoryW(destino.c_str(), nullptr);
  const std::wstring exeDestino = Unir(destino, kNombreExe);
  const bool copiado =
      ExisteDirectorio(destino) && EscribirArchivo(exeDestino, bytesExe) &&
      EscribirArchivo(Unir(destino, cpu.modulo), bytesModulo);
  if (!copiado) {
    Imprimir(L"No se pudo copiar el helper a " + destino + L".");
    return kErrorCopia;
  }
  // El otro módulo también, si está y su hash coincide: así el mismo helper
  // sirve si se cambia el procesador (no es obligatorio).
  const wchar_t* otro = cpu.modulo == kModuloIntel ? kModuloAmd : kModuloIntel;
  std::vector<uint8_t> bytesOtro;
  std::wstring rutaOtro;
  if (ModuloVerificado(otro, carpetas, &bytesOtro, &rutaOtro) == kBien) {
    EscribirArchivo(Unir(destino, otro), bytesOtro);
  } else {
    ::DeleteFileW(Unir(destino, otro).c_str());
  }

  Com com;
  const std::wstring argumentos = L"--servicio \"" + dirApp + L"\"";
  long hr = RegistrarTarea(exeDestino, argumentos);
  if (SUCCEEDED(hr)) hr = EjecutarTarea();
  if (FAILED(hr)) {
    Imprimir(L"No se pudo registrar la tarea programada (" +
             Hex(static_cast<uint32_t>(hr)) + L").");
    return kErrorTarea;
  }
  Imprimir(L"Helper de sensores instalado.");
  return kBien;
}

// La app ya no está: <dir> no existe, tampoco el exe de la app (con el nombre
// de la compilación o el del paquete, kExesApp) y la app no está abierta.
bool AppDesinstalada(const std::wstring& dirApp) {
  return !ExisteDirectorio(dirApp) && !HayExeApp(dirApp) && !AppAbierta();
}

ULONGLONG SiguienteEspera(ULONGLONG espera) {
  return espera * 2 > kReintentoMaxMs ? kReintentoMaxMs : espera * 2;
}

// Resultado de preparar el espacio y los dos objetos del servicio.
enum class Preparacion { kListo, kOtraInstancia, kAjeno, kError };

// Crea el espacio privado, el mutex de instancia única y el evento de
// salida. Si devuelve kListo, *unico y *salir quedan abiertos.
Preparacion PrepararObjetos(EspacioPrivado* espacio, void** unico,
                            void** salir) {
  *unico = nullptr;
  *salir = nullptr;
  if (!espacio->Crear()) {
    Registrar(ConError(L"No se pudo crear el espacio de nombres privado",
                       ::GetLastError()));
    return Preparacion::kError;
  }
  // Una sola instancia. Los objetos se crean con dueño Administradores; si
  // otro ocupó el nombre antes, no se arranca.
  const Creacion cUnico =
      CrearObjetoProtegido(TipoObjeto::kMutex, kNombreMutexServicio, unico);
  if (cUnico == Creacion::kExistente) {
    ::CloseHandle(*unico);
    *unico = nullptr;
    return Preparacion::kOtraInstancia;
  }
  if (cUnico != Creacion::kNuevo) {
    Registrar(ConError(cUnico == Creacion::kAjeno
                           ? L"El mutex del servicio es de otro dueño"
                           : L"No se pudo crear el mutex del servicio",
                       ::GetLastError()));
    espacio->Cerrar();
    return cUnico == Creacion::kAjeno ? Preparacion::kAjeno
                                      : Preparacion::kError;
  }
  const Creacion cSalir =
      CrearObjetoProtegido(TipoObjeto::kEvento, kNombreEventoSalir, salir);
  if (*salir == nullptr) {
    Registrar(ConError(cSalir == Creacion::kAjeno
                           ? L"El evento de salida es de otro dueño"
                           : L"No se pudo crear el evento de salida",
                       ::GetLastError()));
    ::CloseHandle(*unico);
    *unico = nullptr;
    espacio->Cerrar();
    return cSalir == Creacion::kAjeno ? Preparacion::kAjeno
                                      : Preparacion::kError;
  }
  return Preparacion::kListo;
}

int Servicio(const std::wstring& dirAppCrudo) {
  if (!Elevado()) {
    Registrar(L"Servicio sin elevación.");
    return kSinElevacion;
  }
  // Los objetos con nombre van en el espacio privado; el handle queda
  // abierto mientras corre el servicio.
  //
  // Reintentos: el reinicio de la tarea programada (RestartOnFailure) sólo
  // cubre que la tarea no arranque, no una salida con código distinto de 0.
  // Por eso un fallo al preparar los objetos (17) o un nombre ocupado (16,
  // que puede ser pasajero: el proceso que lo tenía se cierra) se reintenta
  // acá con espera creciente 1, 2, 4... 60 s, hasta kReintentoObjetosMs
  // (5 min). Si sigue fallando, sale con ese código; lo que queda es el
  // disparador de inicio de sesión de la tarea (la próxima vez que el
  // usuario entre).
  EspacioPrivado espacio;
  void* unico = nullptr;
  void* salir = nullptr;
  {
    const ULONGLONG inicio = ::GetTickCount64();
    DWORD espera = kReintentoObjetosMinMs;
    for (;;) {
      const Preparacion p = PrepararObjetos(&espacio, &unico, &salir);
      if (p == Preparacion::kListo) break;
      if (p == Preparacion::kOtraInstancia) {
        Registrar(L"Ya hay otra instancia del servicio.");
        return kBien;
      }
      if (::GetTickCount64() - inicio + espera > kReintentoObjetosMs) {
        return p == Preparacion::kAjeno ? kObjetoAjeno : kErrorObjetos;
      }
      Registrar(L"Se reintenta en " + std::to_wstring(espera / 1000) +
                L" s.");
      ::Sleep(espera);
      espera = espera * 2 > kReintentoObjetosMaxMs ? kReintentoObjetosMaxMs
                                                   : espera * 2;
    }
  }
  Registrar(L"Servicio iniciado.");
  const std::wstring dirApp = SinBarraFinal(dirAppCrudo);
  const std::wstring carpetaModulos = Carpeta(RutaExe());
  const Cpu cpu = DetectarCpu();
  int codigo = kBien;
  bool terminar = false;
  int faltas = 0;
  ULONGLONG primerFalloSeccion = 0;
  DWORD esperaSeccion = kReintentoObjetosMinMs;

  while (!terminar) {
    // Una ausencia pasajera de <dir> (unidad desmontada, actualización) no
    // basta: hacen falta kFaltasParaQuitar sondeos seguidos.
    faltas = AppDesinstalada(dirApp) ? faltas + 1 : 0;
    if (faltas >= kFaltasParaQuitar) {
      Registrar(L"La app ya no está instalada: el helper se quita solo.");
      ::CloseHandle(salir);
      ::CloseHandle(unico);
      espacio.Cerrar();
      return Quitar(true);
    }
    if (!AppAbierta()) {
      terminar = ::WaitForSingleObject(salir, kSondeoAppMs) == WAIT_OBJECT_0;
      continue;
    }

    Publicador publicador;
    const Creacion cSeccion = publicador.Crear();
    if (cSeccion == Creacion::kAjeno || cSeccion == Creacion::kError) {
      // Sin sección no hay dónde publicar. Se reintenta con espera creciente
      // (1, 2, 4... 60 s) hasta 5 min desde el primer fallo seguido; después
      // se sale con error en vez de sondear sin avisar.
      Registrar(ConError(cSeccion == Creacion::kAjeno
                             ? L"La sección es de otro dueño o tiene otra "
                               L"cabecera"
                             : L"No se pudo crear la sección",
                         ::GetLastError()));
      const ULONGLONG ahora = ::GetTickCount64();
      if (primerFalloSeccion == 0) primerFalloSeccion = ahora;
      if (ahora - primerFalloSeccion + esperaSeccion > kReintentoObjetosMs) {
        codigo = cSeccion == Creacion::kAjeno ? kObjetoAjeno : kErrorObjetos;
        break;
      }
      terminar = ::WaitForSingleObject(salir, esperaSeccion) == WAIT_OBJECT_0;
      esperaSeccion = esperaSeccion * 2 > kReintentoObjetosMaxMs
                          ? kReintentoObjetosMaxMs
                          : esperaSeccion * 2;
      continue;
    }
    primerFalloSeccion = 0;
    esperaSeccion = kReintentoObjetosMinMs;
    Lector lector;
    uint16_t estado = lector.Iniciar(cpu, carpetaModulos);
    if (estado != kEstadoBien) {
      Registrar(ConError(L"Lector sin iniciar: estado " +
                             std::to_wstring(estado),
                         lector.UltimoError()));
    }
    ULONGLONG ultimoInicio = ::GetTickCount64();
    ULONGLONG espera = kReintentoMinMs;
    while (!terminar && AppAbierta()) {
      if (estado != kEstadoBien && estado != kEstadoPciOcupado &&
          ::GetTickCount64() - ultimoInicio >= espera) {
        // Reintento con espera creciente (p. ej., tras recargar el driver).
        estado = lector.Iniciar(cpu, carpetaModulos);
        ultimoInicio = ::GetTickCount64();
        espera = SiguienteEspera(espera);
      }
      Lectura lectura;
      lectura.fabricante = cpu.fabricante;
      if (estado == kEstadoBien || estado == kEstadoPciOcupado) {
        lector.Leer(&lectura);
        // Un error de lectura pasa al estado local, así se reintenta Iniciar.
        if (lectura.estado == kEstadoErrorIoctl) {
          estado = kEstadoErrorIoctl;
          ultimoInicio = ::GetTickCount64();
        } else {
          estado = lectura.estado;
          if (estado == kEstadoBien) espera = kReintentoMinMs;
        }
      } else {
        lectura.estado = estado;
      }
      publicador.Publicar(lectura);
      terminar = ::WaitForSingleObject(salir, kLecturaMs) == WAIT_OBJECT_0;
    }
  }
  ::CloseHandle(salir);
  ::CloseHandle(unico);
  Registrar(L"Servicio terminado (código " + std::to_wstring(codigo) + L").");
  return codigo;
}

int Diagnostico() {
  const Cpu cpu = DetectarCpu();
  Imprimir(DescribirCpu(cpu));
  std::wstring carpetaPawnIo;
  std::wstring version;
  if (!PawnIoInstalado(&carpetaPawnIo, &version)) {
    Imprimir(L"PawnIO no instalado");
    return kSinPawnIo;
  }
  Imprimir(L"PawnIO instalado" +
           (version.empty() ? std::wstring() : L" (versión " + version + L")") +
           (carpetaPawnIo.empty() ? std::wstring() : L" en " + carpetaPawnIo));
  Imprimir(std::wstring(L"Ejecución elevada: ") + (Elevado() ? L"sí" : L"no"));
  int codigo = kBien;
  if (cpu.modulo == nullptr) {
    Imprimir(L"CPU no soportada");
    codigo = kCpuNoSoportada;
  }
  const std::wstring instalacion = CarpetaInstalacion();
  const std::wstring dirExe = Carpeta(RutaExe());
  std::wstring modulo;
  if (cpu.modulo != nullptr) {
    modulo = BuscarModulo(cpu.modulo, {instalacion, dirExe,
                                       Unir(dirExe, kCarpetaModulos)});
    if (modulo.empty()) {
      Imprimir(std::wstring(L"Falta el módulo ") + cpu.modulo);
      if (codigo == kBien) codigo = kFaltanModulos;
    } else {
      Imprimir(L"Módulo: " + modulo);
    }
  }
  {
    Com com;
    Imprimir(std::wstring(L"Tarea programada: ") +
             (ExisteTarea() ? L"registrada" : L"no registrada"));
  }
  const EstadoServicio servicio = ConsultarServicio();
  Imprimir(std::wstring(L"Servicio en ejecución: ") +
           (servicio == EstadoServicio::kSi   ? L"sí"
            : servicio == EstadoServicio::kNo ? L"no"
                                              : L"nombre ocupado por otro dueño"));
  Imprimir(std::wstring(L"App abierta: ") + (AppAbierta() ? L"sí" : L"no"));

  // Lectura directa (sirve para saber si \Device\PawnIO se abre sin
  // elevación en este equipo).
  if (!modulo.empty()) {
    Lector lector;
    const uint16_t estado = lector.Iniciar(cpu, Carpeta(modulo));
    if (estado == kEstadoBien) {
      Lectura lectura;
      lector.Leer(&lectura);
      Imprimir(L"Lectura directa: paquete " + Grados(lectura.paqueteDc) +
               L", " + std::to_wstring(lectura.n) + L" valor(es) por núcleo");
      for (uint16_t i = 0; i < lectura.n; ++i) {
        Imprimir(L"  " + std::to_wstring(i) + L": " +
                 Grados(lectura.nucleosDc[i]));
      }
    } else {
      Imprimir(L"Lectura directa: no disponible (estado " +
               std::to_wstring(estado) + L", error " +
               std::to_wstring(lector.UltimoError()) + L")");
    }
  }

  SensoresCompartidos copia{};
  if (LeerCompartida(&copia)) {
    Imprimir(L"Memoria compartida: estado " + std::to_wstring(copia.estado) +
             L", paquete " + Grados(copia.paqueteDc) + L", hace " +
             std::to_wstring((::GetTickCount64() - copia.marcaMs) / 1000) +
             L" s");
  } else {
    Imprimir(L"Memoria compartida: no publicada");
  }
  return codigo;
}

void Uso() {
  Imprimir(
      L"Uso: monitor_sensores.exe --instalar \"<carpeta de la app>\" | "
      L"--quitar | --servicio \"<carpeta de la app>\" | --diagnostico");
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t* command_line, _In_ int show_command) {
  // Lo primero: las DLL que se carguen de acá en adelante (LoadLibrary de
  // Windows, COM de la tarea programada) sólo se buscan en System32, nunca en
  // la carpeta de la app, que el usuario puede escribir. Las importaciones
  // estáticas ya las cubre /DEPENDENTLOADFLAG:0x800 (ver CMakeLists.txt).
  ::SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) return kUso;
  const std::wstring modo = argc > 1 ? argv[1] : L"";
  const std::wstring dirApp = argc > 2 ? argv[2] : L"";
  ::LocalFree(argv);

  if (modo == L"--diagnostico") return Diagnostico();
  if (modo == L"--quitar") return Quitar(false);
  if (modo == L"--instalar" && !dirApp.empty()) return Instalar(dirApp);
  if (modo == L"--servicio" && !dirApp.empty()) return Servicio(dirApp);
  Uso();
  return kUso;
}
