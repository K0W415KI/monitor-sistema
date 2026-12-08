// monitor_sensores.exe: helper que lee los grados del procesador con PawnIO
// (si el usuario lo instaló) y los publica en memoria compartida para la app.
//
// Modos:
//   --instalar "<dir de la app>"  (elevado, lo lanza la app con runas)
//   --quitar                      (elevado, lo lanza la app con runas)
//   --servicio "<dir de la app>"  (lo arranca la tarea programada)
//   --diagnostico                 (sin elevar; imprime el estado)
//
// Códigos de salida: 0 bien, 10 PawnIO no instalado, 11 faltan módulos,
// 12 error de la tarea, 13 error al copiar, 14 sin elevación, 15 CPU no
// soportada.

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
  kUso = 2,
};

constexpr wchar_t kClavePawnIo[] =
    L"SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\PawnIO";
constexpr wchar_t kMutexApp[] = L"Local\\MonitorDelSistema";
constexpr wchar_t kMutexServicio[] =
    L"Local\\MonitorDelSistema.Sensores.Servicio";
// Mutex del ecosistema para el par índice/dato de PCI (lo usan
// LibreHardwareMonitor, FanControl y otros).
constexpr wchar_t kMutexPci[] = L"Global\\Access_PCI";
constexpr wchar_t kNombreExe[] = L"monitor_sensores.exe";
constexpr wchar_t kCarpetaModulos[] = L"pawnio-modulos";
constexpr wchar_t kModuloIntel[] = L"IntelMSR.bin";
constexpr wchar_t kModuloAmd[] = L"AMDFamily17.bin";

constexpr DWORD kSondeoAppMs = 5000;
constexpr DWORD kLecturaMs = 2000;
constexpr ULONGLONG kReintentoInicioMs = 30000;
constexpr DWORD kEsperaPciMs = 50;
constexpr DWORD kEsperaServicioMs = 10000;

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

// %ProgramFiles%\MonitorDelSistema (nunca %LOCALAPPDATA%: una tarea elevada
// que corre un exe que el usuario puede reemplazar sería una escalada).
std::wstring CarpetaBase() {
  PWSTR programas = nullptr;
  std::wstring resultado;
  if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_ProgramFiles, 0, nullptr,
                                       &programas))) {
    resultado = Unir(programas, L"MonitorDelSistema");
  }
  ::CoTaskMemFree(programas);
  return resultado;
}

std::wstring CarpetaInstalacion() {
  const std::wstring base = CarpetaBase();
  return base.empty() ? L"" : Unir(base, L"Sensores");
}

bool AppAbierta() {
  // Se abre y se cierra en el acto: si el helper retuviera el handle, el
  // mutex seguiría existiendo cuando la app se cierra.
  HANDLE h = ::OpenMutexW(SYNCHRONIZE, FALSE, kMutexApp);
  if (h == nullptr) return false;
  ::CloseHandle(h);
  return true;
}

bool ServicioCorriendo() {
  HANDLE h = ::OpenMutexW(SYNCHRONIZE, FALSE, kMutexServicio);
  if (h == nullptr) return false;
  ::CloseHandle(h);
  return true;
}

// Pide al servicio que salga y espera (hasta 10 s) a que termine.
void DetenerServicio() {
  HANDLE evento = ::OpenEventW(EVENT_MODIFY_STATE, FALSE, kNombreEventoSalir);
  if (evento != nullptr) {
    ::SetEvent(evento);
    ::CloseHandle(evento);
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
};

Cpu DetectarCpu() {
  Cpu cpu;
  int r[4] = {};
  __cpuid(r, 0);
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
    cpu.modulo = kModuloIntel;
  } else if (strcmp(vendedor, "AuthenticAMD") == 0) {
    cpu.fabricante = kFabricanteAmd;
    // AMDFamily17 acepta las familias 17h a 1Ah (main() del módulo).
    if (cpu.familia >= 0x17 && cpu.familia <= 0x1A) cpu.modulo = kModuloAmd;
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

  // Abre PawnIO y carga el módulo que está en `carpetaModulos`. Devuelve el
  // estado (kEstadoBien si se puede leer).
  uint16_t Iniciar(const Cpu& cpu, const std::wstring& carpetaModulos) {
    Cerrar();
    cpu_ = cpu;
    if (cpu.modulo == nullptr) return kEstadoCpuNoSoportada;
    std::vector<uint8_t> modulo;
    if (!LeerArchivo(Unir(carpetaModulos, cpu.modulo).c_str(), &modulo)) {
      return kEstadoSinModulo;
    }
    if (!io_.Abrir()) return kEstadoSinPawnIo;
    if (!io_.Cargar(modulo)) {
      io_.Cerrar();
      return kEstadoErrorIoctl;
    }
    if (cpu.fabricante == kFabricanteIntel) {
      nucleos_ = NucleosFisicos();
      uint64_t valor = 0;
      uint64_t msr = kMsrTjMax;
      tjMax_ = 100;  // valor por defecto de coretemp.c si el MSR no lo da
      if (io_.Ejecutar("ioctl_read_msr", &msr, 1, &valor, 1) &&
          TjMax(valor) != 0) {
        tjMax_ = TjMax(valor);
      }
    } else {
      mutexPci_ = ::CreateMutexW(nullptr, FALSE, kMutexPci);
      baseCcd_ = BaseCcd(cpu.familia, cpu.modelo);
      maxCcd_ = MaxCcd(cpu.familia, cpu.modelo);
    }
    return kEstadoBien;
  }

  void Leer(Lectura* lectura) {
    lectura->fabricante = cpu_.fabricante;
    lectura->estado = cpu_.fabricante == kFabricanteIntel ? LeerIntel(lectura)
                                                          : LeerAmd(lectura);
  }

  void Cerrar() {
    io_.Cerrar();
    if (mutexPci_ != nullptr) {
      ::CloseHandle(mutexPci_);
      mutexPci_ = nullptr;
    }
    nucleos_.clear();
  }

 private:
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
    // se fija la afinidad en un procesador lógico de cada núcleo.
    GROUP_AFFINITY anterior{};
    bool cambiada = false;
    uint16_t n = 0;
    for (const GROUP_AFFINITY& nucleo : nucleos_) {
      if (!::SetThreadGroupAffinity(::GetCurrentThread(), &nucleo,
                                    cambiada ? nullptr : &anterior)) {
        continue;
      }
      cambiada = true;
      int16_t grados = kSinDato;
      if (LeerMsr(kMsrTermicoNucleo, &valor)) {
        grados = DecodificarIntel(valor, tjMax_);
        alguno = true;
      }
      lectura->nucleosDc[n++] = grados;
    }
    if (cambiada) ::SetThreadGroupAffinity(::GetCurrentThread(), &anterior, nullptr);
    lectura->n = n;
    if (LeerMsr(kMsrTermicoPaquete, &valor)) {
      lectura->paqueteDc = DecodificarIntel(valor, tjMax_);
      alguno = true;
    }
    return alguno ? kEstadoBien : kEstadoErrorIoctl;
  }

  uint16_t LeerAmd(Lectura* lectura) {
    // El par índice/dato de SMN es global: se serializa con el mutex del
    // ecosistema. Si otra herramienta lo retiene, se publica sin dato.
    const DWORD espera = mutexPci_ != nullptr
                             ? ::WaitForSingleObject(mutexPci_, kEsperaPciMs)
                             : WAIT_OBJECT_0;
    if (espera != WAIT_OBJECT_0 && espera != WAIT_ABANDONED) {
      return kEstadoBien;
    }
    uint32_t reg = 0;
    bool ok = LeerSmn(kSmnTctl, &reg);
    if (ok) lectura->paqueteDc = DecodificarAmdTctl(reg);
    uint16_t n = 0;
    for (uint32_t i = 0; ok && baseCcd_ != 0 && i < maxCcd_ &&
                         n < static_cast<uint16_t>(kMaxNucleos);
         ++i) {
      if (!LeerSmn(kSmnTctl + baseCcd_ + 4 * i, &reg)) continue;
      const int16_t grados = DecodificarAmdCcd(reg);
      if (grados != kSinDato) lectura->nucleosDc[n++] = grados;
    }
    lectura->n = n;
    if (mutexPci_ != nullptr) ::ReleaseMutex(mutexPci_);
    return ok ? kEstadoBien : kEstadoErrorIoctl;
  }

  Cpu cpu_;
  PawnIo io_;
  uint8_t tjMax_ = 100;
  std::vector<GROUP_AFFINITY> nucleos_;
  HANDLE mutexPci_ = nullptr;
  uint32_t baseCcd_ = 0;
  uint32_t maxCcd_ = 0;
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

bool Copiar(const std::wstring& origen, const std::wstring& destino) {
  if (_wcsicmp(origen.c_str(), destino.c_str()) == 0) return true;
  // Si el servicio anterior tarda en soltar el exe, se reintenta un poco.
  for (int intento = 0; intento < 20; ++intento) {
    if (::CopyFileW(origen.c_str(), destino.c_str(), FALSE)) return true;
    const DWORD error = ::GetLastError();
    if (error != ERROR_SHARING_VIOLATION && error != ERROR_ACCESS_DENIED) break;
    ::Sleep(250);
  }
  return false;
}

int Instalar(const std::wstring& dirAppCrudo) {
  if (!Elevado()) {
    Imprimir(L"Hace falta ejecutar como administrador.");
    return kSinElevacion;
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
  wchar_t programas[MAX_PATH] = {};
  ::ExpandEnvironmentStringsW(L"%ProgramFiles%\\PawnIO", programas, MAX_PATH);
  const std::vector<std::wstring> carpetas = {
      Unir(dirApp, kCarpetaModulos), carpetaPawnIo, programas};
  const std::wstring modulo = BuscarModulo(cpu.modulo, carpetas);
  if (modulo.empty()) {
    Imprimir(std::wstring(L"Falta el módulo ") + cpu.modulo + L".");
    return kFaltanModulos;
  }

  DetenerServicio();

  const std::wstring destino = CarpetaInstalacion();
  if (destino.empty()) return kErrorCopia;
  ::CreateDirectoryW(CarpetaBase().c_str(), nullptr);
  ::CreateDirectoryW(destino.c_str(), nullptr);
  const std::wstring exeDestino = Unir(destino, kNombreExe);
  bool copiado = ExisteDirectorio(destino) && Copiar(RutaExe(), exeDestino) &&
                 Copiar(modulo, Unir(destino, cpu.modulo));
  // El otro módulo también, si está: así el mismo helper sirve si se cambia
  // el procesador (no es obligatorio).
  const wchar_t* otro = cpu.modulo == kModuloIntel ? kModuloAmd : kModuloIntel;
  const std::wstring otroOrigen = BuscarModulo(otro, carpetas);
  if (copiado && !otroOrigen.empty()) Copiar(otroOrigen, Unir(destino, otro));
  if (!copiado) {
    Imprimir(L"No se pudo copiar el helper a " + destino + L".");
    return kErrorCopia;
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

int Servicio(const std::wstring& dirAppCrudo) {
  if (!Elevado()) return kSinElevacion;
  HANDLE unico = ::CreateMutexW(nullptr, FALSE, kMutexServicio);
  if (unico == nullptr || ::GetLastError() == ERROR_ALREADY_EXISTS) {
    if (unico != nullptr) ::CloseHandle(unico);
    return kBien;
  }
  HANDLE salir = ::CreateEventW(nullptr, TRUE, FALSE, kNombreEventoSalir);
  if (salir == nullptr) {
    ::CloseHandle(unico);
    return kBien;
  }
  const std::wstring dirApp = SinBarraFinal(dirAppCrudo);
  const std::wstring carpetaModulos = Carpeta(RutaExe());
  const Cpu cpu = DetectarCpu();
  int codigo = kBien;
  bool terminar = false;

  while (!terminar) {
    if (!ExisteDirectorio(dirApp)) {
      // La app se desinstaló: el helper se quita solo.
      ::CloseHandle(salir);
      ::CloseHandle(unico);
      return Quitar(true);
    }
    if (!AppAbierta()) {
      terminar = ::WaitForSingleObject(salir, kSondeoAppMs) == WAIT_OBJECT_0;
      continue;
    }

    Publicador publicador;
    if (!publicador.Crear()) {
      terminar = ::WaitForSingleObject(salir, kSondeoAppMs) == WAIT_OBJECT_0;
      continue;
    }
    Lector lector;
    uint16_t estado = lector.Iniciar(cpu, carpetaModulos);
    ULONGLONG ultimoInicio = ::GetTickCount64();
    while (!terminar && AppAbierta()) {
      if (estado != kEstadoBien &&
          ::GetTickCount64() - ultimoInicio >= kReintentoInicioMs) {
        estado = lector.Iniciar(cpu, carpetaModulos);
        ultimoInicio = ::GetTickCount64();
      }
      Lectura lectura;
      lectura.fabricante = cpu.fabricante;
      if (estado == kEstadoBien) {
        lector.Leer(&lectura);
      } else {
        lectura.estado = estado;
      }
      publicador.Publicar(lectura);
      terminar = ::WaitForSingleObject(salir, kLecturaMs) == WAIT_OBJECT_0;
    }
  }
  ::CloseHandle(salir);
  ::CloseHandle(unico);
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
  Imprimir(std::wstring(L"Servicio en ejecución: ") +
           (ServicioCorriendo() ? L"sí" : L"no"));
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
               std::to_wstring(::GetLastError()) + L")");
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
