// Pruebas del helper de sensores, sin framework: cada VERIFICAR que falla
// imprime la línea y el proceso sale con 1. (No se usa assert porque en
// Release NDEBUG lo apaga.)

#include <windows.h>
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
  wchar_t ruta[MAX_PATH];
  ::GetTempPathW(MAX_PATH, carpeta);
  ::GetTempFileNameW(carpeta, L"mds", 0, ruta);
  HANDLE h = ::CreateFileW(ruta, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                           FILE_ATTRIBUTE_NORMAL, nullptr);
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
