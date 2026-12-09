// Pruebas del helper de sensores, sin framework: cada VERIFICAR que falla
// imprime la línea y el proceso sale con 1. (No se usa assert porque en
// Release NDEBUG lo apaga.)

#include <windows.h>
#include <aclapi.h>
#include <sddl.h>

#include <cstdio>
#include <string>
#include <vector>

#include "compartida.h"
#include "cpu_temp.h"
#include "verificacion.h"

namespace {

int fallas = 0;

#define VERIFICAR(expr)                                              \
  do {                                                               \
    if (!(expr)) {                                                   \
      std::printf("FALLA %s:%d: %s\n", __FILE__, __LINE__, #expr);   \
      ++fallas;                                                      \
    }                                                                \
  } while (0)

// SHA-256("abc"), vector de FIPS 180-2.
constexpr sensores::Sha256 kSha256Abc = {
    0xBA, 0x78, 0x16, 0xBF, 0x8F, 0x01, 0xCF, 0xEA, 0x41, 0x41, 0x40,
    0xDE, 0x5D, 0xAE, 0x22, 0x23, 0xB0, 0x03, 0x61, 0xA3, 0x96, 0x17,
    0x7A, 0x9C, 0xB4, 0x10, 0xFF, 0x61, 0xF2, 0x00, 0x15, 0xAD};

std::wstring ArchivoTemporal(const std::vector<uint8_t>& datos) {
  wchar_t carpeta[MAX_PATH];
  wchar_t larga[MAX_PATH];
  wchar_t ruta[MAX_PATH];
  ::GetTempPathW(MAX_PATH, carpeta);
  // La carpeta temporal puede venir en nombre corto 8.3: se pasa a nombre largo.
  const DWORD n = ::GetLongPathNameW(carpeta, larga, MAX_PATH);
  const wchar_t* base = (n > 0 && n < MAX_PATH) ? larga : carpeta;
  if (::GetTempFileNameW(base, L"mds", 0, ruta) == 0) return std::wstring();
  HANDLE h = ::CreateFileW(ruta, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                           FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return std::wstring();
  DWORD escritos = 0;
  if (!datos.empty()) {
    ::WriteFile(h, datos.data(), static_cast<DWORD>(datos.size()), &escritos,
                nullptr);
  }
  ::CloseHandle(h);
  return ruta;
}

bool SidBien(WELL_KNOWN_SID_TYPE tipo) {
  BYTE sid[SECURITY_MAX_SID_SIZE];
  DWORD tam = sizeof(sid);
  if (!::CreateWellKnownSid(tipo, nullptr, sid, &tam)) return false;
  return sensores::SidConfiable(sid);
}

bool EsAdministradorElevado() {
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

}  // namespace

int main() {
  using namespace sensores;

  // Intel.
  VERIFICAR(TjMax(0x00640000) == 100);
  VERIFICAR(DecodificarIntel(0x88450000, 100) == 310);
  VERIFICAR(DecodificarIntel(0x08450000, 100) == kSinDato);  // bit 31 en 0
  VERIFICAR(DecodificarIntel(0x80000000, 100) == 1000);      // sin distancia

  // AMD Tctl.
  VERIFICAR(DecodificarAmdTctl(600u << 21) == 750);
  VERIFICAR(DecodificarAmdTctl((600u << 21) | (1u << 19)) == 260);  // bit 19
  VERIFICAR(DecodificarAmdTctl((600u << 21) | (3u << 16)) == 260);  // TJ_SEL=3
  VERIFICAR(DecodificarAmdTctl((600u << 21) | (1u << 16)) == 750);  // TJ_SEL=1

  // Offset de Tctl a Tdie (tctl_offset_table de k10temp.c), en décimas.
  VERIFICAR(OffsetTctl(0x17, "AMD Ryzen 5 1600X Six-Core Processor") == 200);
  VERIFICAR(OffsetTctl(0x17, "AMD Ryzen 7 1700X Eight-Core Processor") == 200);
  VERIFICAR(OffsetTctl(0x17, "AMD Ryzen 7 1800X Eight-Core Processor") == 200);
  VERIFICAR(OffsetTctl(0x17, "AMD Ryzen 7 2700X Eight-Core Processor") == 100);
  VERIFICAR(OffsetTctl(0x17, "AMD Ryzen Threadripper 1950X 16-Core Processor") == 270);
  VERIFICAR(OffsetTctl(0x17, "AMD Ryzen Threadripper 2990WX 32-Core Processor") == 270);
  VERIFICAR(OffsetTctl(0x17, "AMD Ryzen 7 1700 Eight-Core Processor") == 0);
  VERIFICAR(OffsetTctl(0x17, "AMD Ryzen 7 3700X 8-Core Processor") == 0);
  VERIFICAR(OffsetTctl(0x19, "AMD Ryzen 7 1800X Eight-Core Processor") == 0);  // sólo 17h
  VERIFICAR(OffsetTctl(0x17, nullptr) == 0);
  VERIFICAR(RestarOffsetTctl(750, 200) == 550);
  VERIFICAR(RestarOffsetTctl(kSinDato, 200) == kSinDato);

  // AMD CCD.
  VERIFICAR(DecodificarAmdCcd(0x800 | 600) == 260);
  VERIFICAR(DecodificarAmdCcd(600) == kSinDato);
  VERIFICAR(DecodificarAmdCcd(0xFFFFFFFFu) == kSinDato);  // CCD inaccesible

  // Tabla de k10temp.c.
  VERIFICAR(BaseCcd(0x17, 0x71) == 0x154);
  VERIFICAR(BaseCcd(0x17, 0x01) == 0x154);
  VERIFICAR(BaseCcd(0x17, 0xA5) == 0x300);
  VERIFICAR(BaseCcd(0x19, 0x21) == 0x154);
  VERIFICAR(BaseCcd(0x19, 0x44) == 0x300);
  VERIFICAR(BaseCcd(0x19, 0x61) == 0x308);
  VERIFICAR(BaseCcd(0x19, 0x11) == 0x300);
  VERIFICAR(BaseCcd(0x1A, 0x02) == 0x1F0);
  VERIFICAR(BaseCcd(0x1A, 0x44) == 0x308);
  VERIFICAR(BaseCcd(0x17, 0x20) == 0);
  VERIFICAR(BaseCcd(0x15, 0x60) == 0);
  VERIFICAR(MaxCcd(0x17, 0x01) == 4);
  VERIFICAR(MaxCcd(0x19, 0x11) == 12);
  VERIFICAR(MaxCcd(0x1A, 0x02) == 16);
  VERIFICAR(MaxCcd(0x17, 0x20) == 0);

  // CPUID.06H:EAX: bit 0 DTS, bit 6 PTM.
  VERIFICAR(TieneDts(0x1));
  VERIFICAR(!TieneDts(0x40));
  VERIFICAR(TienePtm(0x40));
  VERIFICAR(!TienePtm(0x1));

  // SHA-256 con BCrypt (vector conocido) y comparación.
  {
    const uint8_t abc[] = {'a', 'b', 'c'};
    Sha256 h{};
    VERIFICAR(CalcularSha256(abc, 3, &h));
    VERIFICAR(h == kSha256Abc);
    VERIFICAR(HashCoincide({'a', 'b', 'c'}, kSha256Abc));
    VERIFICAR(!HashCoincide({'a', 'b', 'd'}, kSha256Abc));
    VERIFICAR(!HashCoincide({}, kSha256Abc));
  }
  VERIFICAR(HashEsperado(L"IntelMSR.bin") == &kSha256IntelMsr);
  VERIFICAR(HashEsperado(L"amdfamily17.BIN") == &kSha256AmdFamily17);
  VERIFICAR(HashEsperado(L"otro.bin") == nullptr);

  // Lectura verificada con un archivo temporal: coincide → 0 y los bytes;
  // no coincide, módulo desconocido o archivo inexistente → 11.
  {
    const std::wstring ruta = ArchivoTemporal({'a', 'b', 'c'});
    std::vector<uint8_t> datos;
    VERIFICAR(LeerVerificado(ruta, kSha256Abc, &datos) == 0);
    VERIFICAR(datos.size() == 3 && datos[0] == 'a');
    VERIFICAR(LeerModuloVerificado(ruta, L"IntelMSR.bin", &datos) == 11);
    VERIFICAR(datos.empty());
    VERIFICAR(LeerModuloVerificado(ruta, L"AMDFamily17.bin", &datos) == 11);
    VERIFICAR(LeerModuloVerificado(ruta, L"otro.bin", &datos) == 11);
    // Abierto sólo con FILE_SHARE_READ: con otro escritor abierto, no se lee.
    HANDLE escritor = ::CreateFileW(ruta.c_str(), GENERIC_WRITE,
                                    FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                                    OPEN_EXISTING, 0, nullptr);
    VERIFICAR(escritor != INVALID_HANDLE_VALUE);
    VERIFICAR(LeerVerificado(ruta, kSha256Abc, &datos) == 11);
    ::CloseHandle(escritor);
    // EscribirArchivo reemplaza el contenido con los bytes dados.
    VERIFICAR(EscribirArchivo(ruta, {'x', 'y'}));
    VERIFICAR(LeerArchivo(ruta.c_str(), &datos) && datos.size() == 2 &&
              datos[1] == 'y');
    ::DeleteFileW(ruta.c_str());
    VERIFICAR(LeerVerificado(ruta, kSha256Abc, &datos) == 11);
  }
  // El exe en ejecución se puede leer con FILE_SHARE_READ como único modo
  // (así copia --instalar su propia imagen).
  {
    wchar_t propio[MAX_PATH];
    ::GetModuleFileNameW(nullptr, propio, MAX_PATH);
    std::vector<uint8_t> datos;
    VERIFICAR(LeerArchivo(propio, &datos) && datos.size() > 2 &&
              datos[0] == 'M' && datos[1] == 'Z');
  }

  // Dueño de los objetos con nombre.
  VERIFICAR(SidBien(WinBuiltinAdministratorsSid));
  VERIFICAR(SidBien(WinLocalSystemSid));
  VERIFICAR(!SidBien(WinBuiltinUsersSid));
  VERIFICAR(!SidBien(WinWorldSid));
  VERIFICAR(!SidConfiable(nullptr));
  {
    // La SDDL pone de dueño a Administradores.
    PSECURITY_DESCRIPTOR sd = nullptr;
    VERIFICAR(::ConvertStringSecurityDescriptorToSecurityDescriptorW(
        kSddlObjetos, SDDL_REVISION_1, &sd, nullptr));
    PSID dueno = nullptr;
    BOOL porDefecto = FALSE;
    VERIFICAR(sd != nullptr &&
              ::GetSecurityDescriptorOwner(sd, &dueno, &porDefecto));
    VERIFICAR(dueno != nullptr &&
              ::IsWellKnownSid(dueno, WinBuiltinAdministratorsSid));
    ::LocalFree(sd);
  }
  if (!EsAdministradorElevado()) {
    // Un objeto creado por este proceso sin elevar (dueño: el usuario) se
    // rechaza, como el de un proceso que ocupara el nombre antes.
    const std::wstring nombre =
        L"Local\\MonitorDelSistema.Pruebas." +
        std::to_wstring(::GetCurrentProcessId());
    HANDLE ocupante = ::CreateMutexW(nullptr, FALSE, nombre.c_str());
    VERIFICAR(ocupante != nullptr);
    VERIFICAR(!DuenoConfiable(ocupante));
    void* h = reinterpret_cast<void*>(1);
    VERIFICAR(CrearObjetoProtegido(TipoObjeto::kMutex, nombre.c_str(), &h) ==
              Creacion::kAjeno);
    VERIFICAR(h == nullptr);
    // Con el nombre ocupado por un objeto de otro tipo, también es ajeno.
    VERIFICAR(CrearObjetoProtegido(TipoObjeto::kEvento, nombre.c_str(), &h) ==
              Creacion::kAjeno);
    ::CloseHandle(ocupante);
  }

  // HayExeApp: el exe de la app con el nombre de la compilación o el del
  // paquete (MonitorDelSistema.exe).
  {
    wchar_t base[MAX_PATH];
    ::GetTempPathW(MAX_PATH, base);
    const std::wstring carpeta =
        std::wstring(base) + L"mds-exeapp-" +
        std::to_wstring(::GetCurrentProcessId());
    ::CreateDirectoryW(carpeta.c_str(), nullptr);
    VERIFICAR(!HayExeApp(carpeta));
    const std::wstring empaquetado = carpeta + L"\\MonitorDelSistema.exe";
    VERIFICAR(EscribirArchivo(empaquetado, {'M', 'Z'}));
    VERIFICAR(HayExeApp(carpeta));
    VERIFICAR(HayExeApp(carpeta + L"\\"));
    ::DeleteFileW(empaquetado.c_str());
    VERIFICAR(!HayExeApp(carpeta));
    const std::wstring compilado = carpeta + L"\\monitor_sistema.exe";
    VERIFICAR(EscribirArchivo(compilado, {'M', 'Z'}));
    VERIFICAR(HayExeApp(carpeta));
    ::DeleteFileW(compilado.c_str());
    // Una carpeta con el nombre del exe no cuenta.
    ::CreateDirectoryW(empaquetado.c_str(), nullptr);
    VERIFICAR(!HayExeApp(carpeta));
    ::RemoveDirectoryW(empaquetado.c_str());
    ::RemoveDirectoryW(carpeta.c_str());
  }

  // EscribirArchivo: temporal + MoveFileExW, sin dejar restos; un destino
  // oculto, de sistema y de sólo lectura se reemplaza sin esperar 5 s.
  {
    wchar_t base[MAX_PATH];
    ::GetTempPathW(MAX_PATH, base);
    const std::wstring carpeta =
        std::wstring(base) + L"mds-escribir-" +
        std::to_wstring(::GetCurrentProcessId());
    ::CreateDirectoryW(carpeta.c_str(), nullptr);
    const std::wstring destino = carpeta + L"\\destino.bin";
    VERIFICAR(EscribirArchivo(destino, {'a', 'b', 'c'}));
    VERIFICAR(::SetFileAttributesW(destino.c_str(),
                                   FILE_ATTRIBUTE_HIDDEN |
                                       FILE_ATTRIBUTE_SYSTEM |
                                       FILE_ATTRIBUTE_READONLY));
    const ULONGLONG inicio = ::GetTickCount64();
    VERIFICAR(EscribirArchivo(destino, {'n', 'u', 'e', 'v', 'o'}));
    VERIFICAR(::GetTickCount64() - inicio < 1500);
    std::vector<uint8_t> datos;
    VERIFICAR(LeerArchivo(destino.c_str(), &datos) && datos.size() == 5 &&
              datos[0] == 'n');
    // En la carpeta sólo queda el destino (ningún temporal).
    int archivos = 0;
    WIN32_FIND_DATAW encontrado;
    HANDLE busqueda =
        ::FindFirstFileW((carpeta + L"\\*").c_str(), &encontrado);
    if (busqueda != INVALID_HANDLE_VALUE) {
      do {
        if ((encontrado.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
          ++archivos;
        }
      } while (::FindNextFileW(busqueda, &encontrado));
      ::FindClose(busqueda);
    }
    VERIFICAR(archivos == 1);
    // Carpeta inexistente: falla sin esperar.
    const ULONGLONG inicio2 = ::GetTickCount64();
    VERIFICAR(!EscribirArchivo(carpeta + L"\\no\\existe.bin", {'x'}));
    VERIFICAR(::GetTickCount64() - inicio2 < 1500);
    ::SetFileAttributesW(destino.c_str(), FILE_ATTRIBUTE_NORMAL);
    ::DeleteFileW(destino.c_str());
    ::RemoveDirectoryW(carpeta.c_str());
  }

  // Identidad de archivos: el mismo archivo abierto dos veces es el mismo;
  // dos archivos distintos, no.
  {
    const std::wstring a = ArchivoTemporal({'a'});
    const std::wstring b = ArchivoTemporal({'b'});
    HANDLE ha1 = ::CreateFileW(a.c_str(), FILE_READ_ATTRIBUTES,
                               FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                               OPEN_EXISTING, 0, nullptr);
    HANDLE ha2 = ::CreateFileW(a.c_str(), FILE_READ_ATTRIBUTES,
                               FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                               OPEN_EXISTING, 0, nullptr);
    HANDLE hb = ::CreateFileW(b.c_str(), FILE_READ_ATTRIBUTES,
                              FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                              OPEN_EXISTING, 0, nullptr);
    IdentidadArchivo ia1, ia2, ib;
    VERIFICAR(Identidad(ha1, &ia1) && Identidad(ha2, &ia2) &&
              Identidad(hb, &ib));
    VERIFICAR(ia1 == ia2);
    VERIFICAR(ia1 != ib);
    ::CloseHandle(ha1);
    ::CloseHandle(ha2);
    ::CloseHandle(hb);
    ::DeleteFileW(a.c_str());
    ::DeleteFileW(b.c_str());
  }

  // LeerArchivoDeVista: se leen los bytes del archivo que respalda la vista;
  // si en la ruta pusieron otro archivo (renombrar el original y crear uno
  // nuevo con el mismo nombre, como se puede hacer con un exe en ejecución),
  // se rechaza con 11.
  {
    const std::wstring original = ArchivoTemporal({'u', 'n', 'o'});
    HANDLE archivo = ::CreateFileW(original.c_str(), GENERIC_READ,
                                   FILE_SHARE_READ | FILE_SHARE_DELETE,
                                   nullptr, OPEN_EXISTING, 0, nullptr);
    HANDLE seccion = ::CreateFileMappingW(archivo, nullptr, PAGE_READONLY, 0,
                                          0, nullptr);
    const void* vista = seccion != nullptr
                            ? ::MapViewOfFile(seccion, FILE_MAP_READ, 0, 0, 0)
                            : nullptr;
    ::CloseHandle(seccion);
    ::CloseHandle(archivo);
    VERIFICAR(vista != nullptr);
    std::vector<uint8_t> datos;
    VERIFICAR(LeerArchivoDeVista(vista, original, &datos) == 0);
    VERIFICAR(datos.size() == 3 && datos[0] == 'u');
    const std::wstring movido = original + L".movido";
    VERIFICAR(::MoveFileExW(original.c_str(), movido.c_str(), 0));
    HANDLE nuevo = ::CreateFileW(original.c_str(), GENERIC_WRITE, 0, nullptr,
                                 CREATE_NEW, 0, nullptr);
    DWORD escritos = 0;
    ::WriteFile(nuevo, "dos", 3, &escritos, nullptr);
    ::CloseHandle(nuevo);
    VERIFICAR(LeerArchivoDeVista(vista, original, &datos) == 11);
    VERIFICAR(datos.empty());
    VERIFICAR(LeerArchivoDeVista(vista, movido, &datos) == 0);
    VERIFICAR(datos.size() == 3 && datos[0] == 'u');
    VERIFICAR(LeerArchivoDeVista(nullptr, movido, &datos) == 13);
    ::UnmapViewOfFile(vista);
    ::DeleteFileW(original.c_str());
    ::DeleteFileW(movido.c_str());
  }
  // La imagen propia en ejecución: es el archivo de GetModuleFileNameW.
  {
    wchar_t propio[MAX_PATH];
    ::GetModuleFileNameW(nullptr, propio, MAX_PATH);
    std::vector<uint8_t> datos;
    VERIFICAR(LeerArchivoDeVista(::GetModuleHandleW(nullptr), propio,
                                 &datos) == 0);
    VERIFICAR(datos.size() > 2 && datos[0] == 'M' && datos[1] == 'Z');
  }

  // Cabecera de una sección que ya existía: en ceros o con magia/versión.
  {
    SensoresCompartidos c{};
    VERIFICAR(CabeceraAceptable(c));
    c.magia = kMagia;
    c.version = kVersion;
    VERIFICAR(CabeceraAceptable(c));
    c.version = kVersion + 1;
    VERIFICAR(!CabeceraAceptable(c));
    c.magia = 0x41414141;
    c.version = kVersion;
    VERIFICAR(!CabeceraAceptable(c));
    SensoresCompartidos solo{};
    solo.version = kVersion;  // sin magia
    VERIFICAR(!CabeceraAceptable(solo));
  }

  // Espacio de nombres privado: sin elevar (Administradores «sólo para
  // denegar») no se puede crear, así que nadie del usuario lo ocupa antes.
  if (!EsAdministradorElevado()) {
    EspacioPrivado espacio;
    VERIFICAR(!espacio.Crear());
    VERIFICAR(::GetLastError() == ERROR_ACCESS_DENIED);
    VERIFICAR(!espacio.Abierto());
    // Sin el helper corriendo, tampoco existe para abrir, y el lector no
    // encuentra nada.
    VERIFICAR(!espacio.Abrir());
    SensoresCompartidos copia{};
    VERIFICAR(!LeerCompartida(&copia));
  }

  // Carrera de identidad: la vista es de A, pero el handle «de la imagen»
  // quedó abierto sobre B (otro archivo puesto con el nombre en el medio) y
  // la ruta también es B. Sin MismoArchivoMapeado, las identidades de handle
  // y ruta coinciden y se copiaría B.
  {
    const std::wstring a = ArchivoTemporal({'a', 'a', 'a'});
    const std::wstring b = ArchivoTemporal({'b', 'b', 'b'});
    HANDLE archivoA = ::CreateFileW(a.c_str(), GENERIC_READ, FILE_SHARE_READ,
                                    nullptr, OPEN_EXISTING, 0, nullptr);
    HANDLE seccion = ::CreateFileMappingW(archivoA, nullptr, PAGE_READONLY, 0,
                                          0, nullptr);
    const void* vista = seccion != nullptr
                            ? ::MapViewOfFile(seccion, FILE_MAP_READ, 0, 0, 0)
                            : nullptr;
    ::CloseHandle(seccion);
    VERIFICAR(archivoA != INVALID_HANDLE_VALUE && vista != nullptr);
    HANDLE handleB = ::CreateFileW(b.c_str(), GENERIC_READ, FILE_SHARE_READ,
                                   nullptr, OPEN_EXISTING, 0, nullptr);
    VERIFICAR(handleB != INVALID_HANDLE_VALUE);
    VERIFICAR(MismoArchivoMapeado(vista, archivoA) == 1);
    VERIFICAR(MismoArchivoMapeado(vista, handleB) == 0);
    VERIFICAR(MismoArchivoMapeado(nullptr, handleB) == -1);
    std::vector<uint8_t> datos;
    VERIFICAR(LeerArchivoAbiertoDeVista(vista, handleB, b, &datos) == 11);
    VERIFICAR(datos.empty());
    VERIFICAR(LeerArchivoAbiertoDeVista(vista, archivoA, a, &datos) == 0);
    VERIFICAR(datos.size() == 3 && datos[0] == 'a');
    ::CloseHandle(handleB);
    ::CloseHandle(archivoA);
    ::UnmapViewOfFile(vista);
    ::DeleteFileW(a.c_str());
    ::DeleteFileW(b.c_str());
    // La imagen propia (vista SEC_IMAGE) contra su archivo y contra otro.
    wchar_t propio[MAX_PATH];
    ::GetModuleFileNameW(nullptr, propio, MAX_PATH);
    HANDLE exe = ::CreateFileW(propio, GENERIC_READ, FILE_SHARE_READ, nullptr,
                               OPEN_EXISTING, 0, nullptr);
    VERIFICAR(MismoArchivoMapeado(::GetModuleHandleW(nullptr), exe) == 1);
    const std::wstring otro = ArchivoTemporal({'M', 'Z', 0});
    HANDLE ajeno = ::CreateFileW(otro.c_str(), GENERIC_READ, FILE_SHARE_READ,
                                 nullptr, OPEN_EXISTING, 0, nullptr);
    VERIFICAR(MismoArchivoMapeado(::GetModuleHandleW(nullptr), ajeno) == 0);
    VERIFICAR(LeerArchivoAbiertoDeVista(::GetModuleHandleW(nullptr), ajeno,
                                        otro, &datos) == 11);
    ::CloseHandle(ajeno);
    ::DeleteFileW(otro.c_str());
    ::CloseHandle(exe);
  }

  // Espacio privado: nombre del límite con la sesión.
  {
    VERIFICAR(NombreLimite(0) == L"MonitorDelSistema-0");
    VERIFICAR(NombreLimite(12) == L"MonitorDelSistema-12");
    DWORD sesion = 0;
    ::ProcessIdToSessionId(::GetCurrentProcessId(), &sesion);
    VERIFICAR(NombreLimite() == NombreLimite(sesion));
  }

  // DACL de un espacio que ya existía: a otros SID sólo 0x3.
  {
    auto aceptable = [](const wchar_t* sddl) {
      PSECURITY_DESCRIPTOR sd = nullptr;
      if (!::ConvertStringSecurityDescriptorToSecurityDescriptorW(
              sddl, SDDL_REVISION_1, &sd, nullptr)) {
        return -1;
      }
      BOOL presente = FALSE;
      BOOL defecto = FALSE;
      PACL dacl = nullptr;
      ::GetSecurityDescriptorDacl(sd, &presente, &dacl, &defecto);
      const int r = DaclEspacioAceptable(presente ? dacl : nullptr) ? 1 : 0;
      ::LocalFree(sd);
      return r;
    };
    VERIFICAR(aceptable(kSddlEspacio) == 1);
    VERIFICAR(aceptable(L"D:P(A;;GA;;;SY)(A;;GA;;;BA)") == 1);
    VERIFICAR(aceptable(L"D:P(A;;GA;;;BA)(A;;GA;;;IU)") == 0);
    VERIFICAR(aceptable(L"D:P(A;;GA;;;BA)(A;;0x7;;;IU)") == 0);  // +CREATE_OBJECT
    VERIFICAR(aceptable(L"D:P(A;;GA;;;BA)(A;;0x3;;;IU)(A;;0x4;;;WD)") == 0);
    VERIFICAR(aceptable(L"D:P(A;;GA;;;BA)(A;;0x20000;;;AU)") == 0);  // RC
    VERIFICAR(aceptable(L"D:P(D;;GA;;;WD)(A;;GA;;;BA)") == 1);  // denegar
    VERIFICAR(aceptable(L"D:NO_ACCESS_CONTROL") == 0);  // DACL nula
    VERIFICAR(!DaclEspacioAceptable(nullptr));
    // Sobre un espacio real (límite con el SID del usuario, que sí está
    // habilitado, y DACL con todo para IU): el handle de OpenPrivateNamespace
    // deja leer la DACL y se rechaza; el dueño (el usuario) tampoco es
    // confiable.
    HANDLE token = nullptr;
    ::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token);
    BYTE bufUsuario[SECURITY_MAX_SID_SIZE + sizeof(TOKEN_USER)];
    DWORD tam = 0;
    ::GetTokenInformation(token, TokenUser, bufUsuario, sizeof(bufUsuario),
                          &tam);
    ::CloseHandle(token);
    PSID usuario = reinterpret_cast<TOKEN_USER*>(bufUsuario)->User.Sid;
    const std::wstring nombre =
        L"MonitorDelSistema.Prueba." + std::to_wstring(::GetCurrentProcessId());
    HANDLE limite = ::CreateBoundaryDescriptorW(nombre.c_str(), 0);
    ::AddSIDToBoundaryDescriptor(&limite, usuario);
    PSECURITY_DESCRIPTOR sd = nullptr;
    ::ConvertStringSecurityDescriptorToSecurityDescriptorW(
        L"D:P(A;;GA;;;OW)(A;;GA;;;IU)", SDDL_REVISION_1, &sd, nullptr);
    SECURITY_ATTRIBUTES atributos{sizeof(atributos), sd, FALSE};
    HANDLE creado = ::CreatePrivateNamespaceW(&atributos, limite, L"PruebaA");
    ::LocalFree(sd);
    VERIFICAR(creado != nullptr);
    // Mismo límite, otro alias: es el mismo espacio (el alias es local).
    HANDLE abierto = ::OpenPrivateNamespaceW(limite, L"PruebaB");
    VERIFICAR(abierto != nullptr);
    HANDLE m = ::CreateMutexW(nullptr, FALSE, L"PruebaA\\m");
    HANDLE m2 = ::OpenMutexW(SYNCHRONIZE, FALSE, L"PruebaB\\m");
    VERIFICAR(m != nullptr && m2 != nullptr);
    PACL dacl = nullptr;
    PSECURITY_DESCRIPTOR leido = nullptr;
    VERIFICAR(::GetSecurityInfo(abierto, SE_KERNEL_OBJECT,
                                DACL_SECURITY_INFORMATION, nullptr, nullptr,
                                &dacl, nullptr, &leido) == ERROR_SUCCESS);
    VERIFICAR(!DaclEspacioAceptable(dacl));
    ::LocalFree(leido);
    VERIFICAR(!EspacioAceptable(abierto));
    if (m2 != nullptr) ::CloseHandle(m2);
    if (m != nullptr) ::CloseHandle(m);
    if (abierto != nullptr) ::ClosePrivateNamespace(abierto, 0);
    if (creado != nullptr) {
      ::ClosePrivateNamespace(creado, PRIVATE_NAMESPACE_FLAG_DESTROY);
    }
    ::DeleteBoundaryDescriptor(limite);
  }

  // Contrato de la memoria compartida (160: ver compartida.h).
  volatile size_t tam = sizeof(SensoresCompartidos);  // evita C4127
  VERIFICAR(tam == 160);

  if (fallas != 0) {
    std::printf("%d prueba(s) fallaron\n", fallas);
    return 1;
  }
  std::printf("todas las pruebas pasaron\n");
  return 0;
}
