#include "verificacion.h"

#include <windows.h>
#include <bcrypt.h>
#include <psapi.h>

#include <cstring>
#include <cwchar>

namespace sensores {

namespace {

constexpr LONGLONG kMaxArchivo = 16 * 1024 * 1024;  // módulos ~10 KB, exe < 1 MB

}  // namespace

const Sha256* HashEsperado(const wchar_t* modulo) {
  if (modulo == nullptr) return nullptr;
  if (_wcsicmp(modulo, L"IntelMSR.bin") == 0) return &kSha256IntelMsr;
  if (_wcsicmp(modulo, L"AMDFamily17.bin") == 0) return &kSha256AmdFamily17;
  return nullptr;
}

bool CalcularSha256(const uint8_t* datos, size_t n, Sha256* salida) {
  if (salida == nullptr || (datos == nullptr && n != 0) || n > 0xFFFFFFFFu) {
    return false;
  }
  BCRYPT_ALG_HANDLE algoritmo = nullptr;
  if (!BCRYPT_SUCCESS(::BCryptOpenAlgorithmProvider(
          &algoritmo, BCRYPT_SHA256_ALGORITHM, nullptr, 0))) {
    return false;
  }
  BCRYPT_HASH_HANDLE hash = nullptr;
  bool ok = BCRYPT_SUCCESS(
      ::BCryptCreateHash(algoritmo, &hash, nullptr, 0, nullptr, 0, 0));
  if (ok && n > 0) {
    ok = BCRYPT_SUCCESS(::BCryptHashData(hash, const_cast<PUCHAR>(datos),
                                         static_cast<ULONG>(n), 0));
  }
  if (ok) {
    ok = BCRYPT_SUCCESS(::BCryptFinishHash(
        hash, salida->data(), static_cast<ULONG>(salida->size()), 0));
  }
  if (hash != nullptr) ::BCryptDestroyHash(hash);
  ::BCryptCloseAlgorithmProvider(algoritmo, 0);
  return ok;
}

bool HashCoincide(const std::vector<uint8_t>& datos, const Sha256& esperado) {
  Sha256 real{};
  if (!CalcularSha256(datos.data(), datos.size(), &real)) return false;
  uint8_t diferencia = 0;
  for (size_t i = 0; i < real.size(); ++i) {
    diferencia |= static_cast<uint8_t>(real[i] ^ esperado[i]);
  }
  return diferencia == 0;
}

int LeerVerificado(const std::wstring& ruta, const Sha256& esperado,
                   std::vector<uint8_t>* datos) {
  if (!LeerArchivo(ruta.c_str(), datos) || !HashCoincide(*datos, esperado)) {
    datos->clear();
    return kCodigoModuloInvalido;
  }
  return 0;
}

int LeerModuloVerificado(const std::wstring& ruta, const wchar_t* modulo,
                         std::vector<uint8_t>* datos) {
  const Sha256* esperado = HashEsperado(modulo);
  if (esperado == nullptr) {
    datos->clear();
    return kCodigoModuloInvalido;
  }
  return LeerVerificado(ruta, *esperado, datos);
}

namespace {

// Lee todo el archivo abierto en `h` desde el principio.
bool LeerHandle(HANDLE h, std::vector<uint8_t>* datos) {
  datos->clear();
  LARGE_INTEGER tam{};
  bool ok = ::GetFileSizeEx(h, &tam) != FALSE && tam.QuadPart > 0 &&
            tam.QuadPart < kMaxArchivo;
  if (ok) {
    datos->resize(static_cast<size_t>(tam.QuadPart));
    OVERLAPPED desde{};  // desplazamiento 0
    DWORD leidos = 0;
    ok = ::ReadFile(h, datos->data(), static_cast<DWORD>(datos->size()),
                    &leidos, &desde) != FALSE &&
         leidos == datos->size();
  }
  if (!ok) datos->clear();
  return ok;
}

constexpr DWORD kAtributosQueTraban =
    FILE_ATTRIBUTE_READONLY | FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_SYSTEM;
// Reintentos si el destino está en uso (p. ej., el servicio anterior todavía
// no soltó el exe): 4 × 250 ms.
constexpr int kReintentosEnUso = 4;
constexpr DWORD kEsperaEnUsoMs = 250;

// Escribe `datos` en un archivo nuevo (CREATE_NEW, sin compartir) y lo
// vuelca a disco. Si falla, lo borra.
bool EscribirNuevo(const std::wstring& ruta,
                   const std::vector<uint8_t>& datos) {
  HANDLE h = ::CreateFileW(ruta.c_str(), GENERIC_WRITE | DELETE, 0, nullptr,
                           CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  DWORD escritos = 0;
  const bool ok =
      (datos.empty() ||
       ::WriteFile(h, datos.data(), static_cast<DWORD>(datos.size()),
                   &escritos, nullptr) != FALSE) &&
      escritos == datos.size() && ::FlushFileBuffers(h) != FALSE;
  ::CloseHandle(h);
  if (!ok) ::DeleteFileW(ruta.c_str());
  return ok;
}

}  // namespace

bool LeerArchivo(const wchar_t* ruta, std::vector<uint8_t>* datos) {
  datos->clear();
  // Sólo FILE_SHARE_READ: falla si alguien lo tiene abierto para escribir o
  // borrar, y nadie puede hacerlo mientras está abierto acá.
  HANDLE h = ::CreateFileW(ruta, GENERIC_READ, FILE_SHARE_READ, nullptr,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  const bool ok = LeerHandle(h, datos);
  ::CloseHandle(h);
  return ok;
}

bool EscribirArchivo(const std::wstring& ruta,
                     const std::vector<uint8_t>& datos) {
  if (datos.size() > MAXDWORD) return false;
  // Temporal en la misma carpeta (mismo volumen: el cambio de nombre es
  // atómico). Si algo falla, el destino queda como estaba.
  const std::wstring temporal =
      ruta + L"." + std::to_wstring(::GetCurrentProcessId()) + L"." +
      std::to_wstring(::GetTickCount64()) + L".tmp";
  if (!EscribirNuevo(temporal, datos)) return false;
  bool atributosQuitados = false;
  bool ok = false;
  for (int intento = 0; intento <= kReintentosEnUso && !ok; ++intento) {
    ok = ::MoveFileExW(temporal.c_str(), ruta.c_str(),
                       MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH) !=
         FALSE;
    if (ok) break;
    const DWORD error = ::GetLastError();
    if (error == ERROR_ACCESS_DENIED && !atributosQuitados) {
      // Un destino de sólo lectura, oculto o de sistema no se reemplaza: se
      // le quitan los atributos una vez y se reintenta en el acto.
      const DWORD atributos = ::GetFileAttributesW(ruta.c_str());
      if (atributos != INVALID_FILE_ATTRIBUTES &&
          (atributos & FILE_ATTRIBUTE_DIRECTORY) == 0 &&
          (atributos & kAtributosQueTraban) != 0) {
        atributosQuitados = true;
        if (::SetFileAttributesW(ruta.c_str(), FILE_ATTRIBUTE_NORMAL)) {
          --intento;  // no cuenta como reintento por uso
          continue;
        }
      }
    }
    if (error != ERROR_SHARING_VIOLATION && error != ERROR_ACCESS_DENIED &&
        error != ERROR_USER_MAPPED_FILE) {
      break;
    }
    if (intento < kReintentosEnUso) ::Sleep(kEsperaEnUsoMs);
  }
  if (!ok) {
    const DWORD error = ::GetLastError();
    ::DeleteFileW(temporal.c_str());
    ::SetLastError(error);
  }
  return ok;
}

bool IdentidadArchivo::operator==(const IdentidadArchivo& otra) const {
  if (volumen != otra.volumen) return false;
  for (size_t i = 0; i < sizeof(id); ++i) {
    if (id[i] != otra.id[i]) return false;
  }
  return true;
}

bool Identidad(void* handle, IdentidadArchivo* salida) {
  *salida = IdentidadArchivo();
  if (handle == nullptr || handle == INVALID_HANDLE_VALUE) return false;
  FILE_ID_INFO info{};
  if (::GetFileInformationByHandleEx(static_cast<HANDLE>(handle), FileIdInfo,
                                     &info, sizeof(info))) {
    salida->volumen = info.VolumeSerialNumber;
    static_assert(sizeof(info.FileId.Identifier) == sizeof(salida->id),
                  "FILE_ID_128");
    std::memcpy(salida->id, info.FileId.Identifier, sizeof(salida->id));
    return true;
  }
  // Sistemas de archivos sin FileIdInfo (FAT): índice de 64 bits.
  BY_HANDLE_FILE_INFORMATION basica{};
  if (!::GetFileInformationByHandle(static_cast<HANDLE>(handle), &basica)) {
    return false;
  }
  salida->volumen = basica.dwVolumeSerialNumber;
  const uint64_t indice =
      (static_cast<uint64_t>(basica.nFileIndexHigh) << 32) |
      basica.nFileIndexLow;
  std::memcpy(salida->id, &indice, sizeof(indice));
  return true;
}

namespace {

// Nombre del administrador de objetos del archivo de la sección
// (\Device\HarddiskVolumeN\...). Lo da el objeto archivo, no la ruta con la
// que se lanzó el proceso, así que sigue al archivo si lo renombran. Vacío
// si falla.
std::wstring NombreDeVista(const void* direccion) {
  if (direccion == nullptr) return std::wstring();
  std::vector<wchar_t> nombre(1024);
  for (;;) {
    const DWORD n = ::GetMappedFileNameW(
        ::GetCurrentProcess(), const_cast<void*>(direccion), nombre.data(),
        static_cast<DWORD>(nombre.size()));
    if (n == 0) return std::wstring();
    if (n < nombre.size() - 1) return std::wstring(nombre.data(), n);
    if (nombre.size() >= 32768) return std::wstring();
    nombre.resize(nombre.size() * 2);
  }
}

}  // namespace

void* AbrirArchivoDeVista(const void* direccion) {
  const std::wstring nombre = NombreDeVista(direccion);
  if (nombre.empty()) return INVALID_HANDLE_VALUE;
  const std::wstring ruta = L"\\\\?\\GLOBALROOT" + nombre;
  return ::CreateFileW(ruta.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                       OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
}

int MismoArchivoMapeado(const void* vista, void* archivo) {
  using NtAreMappedFilesTheSameFn = LONG(NTAPI*)(PVOID, PVOID);
  // ntdll siempre está cargada (no hay búsqueda de DLL).
  HMODULE ntdll = ::GetModuleHandleW(L"ntdll.dll");
  auto comparar =
      ntdll == nullptr
          ? nullptr
          : reinterpret_cast<NtAreMappedFilesTheSameFn>(
                ::GetProcAddress(ntdll, "NtAreMappedFilesTheSame"));
  if (vista == nullptr || comparar == nullptr || archivo == nullptr ||
      archivo == INVALID_HANDLE_VALUE) {
    return -1;
  }
  HANDLE seccion = ::CreateFileMappingW(static_cast<HANDLE>(archivo), nullptr,
                                        PAGE_READONLY, 0, 0, nullptr);
  if (seccion == nullptr) return -1;
  void* otra = ::MapViewOfFile(seccion, FILE_MAP_READ, 0, 0, 0);
  ::CloseHandle(seccion);
  if (otra == nullptr) return -1;
  MEMORY_BASIC_INFORMATION memoria{};
  const bool esImagen =
      ::VirtualQuery(vista, &memoria, sizeof(memoria)) != 0 &&
      memoria.Type == MEM_IMAGE;
  if (esImagen) {
    // El primer argumento tiene que ser una vista de imagen (SEC_IMAGE), como
    // la del exe propio: STATUS_SUCCESS (0) si es el mismo archivo y
    // STATUS_NOT_SAME_DEVICE si no (comprobado: con una vista de datos como
    // primer argumento siempre da STATUS_NOT_SAME_DEVICE).
    const LONG estado = comparar(const_cast<void*>(vista), otra);
    ::UnmapViewOfFile(otra);
    return estado == 0 ? 1 : 0;
  }
  ::UnmapViewOfFile(otra);
  // Vista de datos: se comparan los nombres del administrador de objetos
  // (\Device\HarddiskVolumeN\...) de la vista y del handle.
  const std::wstring deVista = NombreDeVista(vista);
  std::vector<wchar_t> final_(32768);
  const DWORD n = ::GetFinalPathNameByHandleW(
      static_cast<HANDLE>(archivo), final_.data(),
      static_cast<DWORD>(final_.size()), FILE_NAME_OPENED | VOLUME_NAME_NT);
  if (deVista.empty() || n == 0 || n >= final_.size()) return -1;
  return ::CompareStringOrdinal(deVista.c_str(), -1, final_.data(),
                                static_cast<int>(n), TRUE) == CSTR_EQUAL
             ? 1
             : 0;
}

int LeerArchivoAbiertoDeVista(const void* direccion, void* imagenAbierta,
                              const std::wstring& ruta,
                              std::vector<uint8_t>* datos) {
  datos->clear();
  HANDLE imagen = static_cast<HANDLE>(imagenAbierta);
  if (imagen == nullptr || imagen == INVALID_HANDLE_VALUE) {
    return kCodigoErrorCopia;
  }
  // El handle se abrió por nombre, y un cambio de nombre en el medio (entre
  // GetMappedFileNameW y CreateFileW) podría haber dejado otro archivo con
  // ese nombre. Como el handle no comparte el borrado, ese archivo ya no se
  // puede mover; se comprueba que sea el que respalda la vista.
  const int mismo = MismoArchivoMapeado(direccion, imagen);
  if (mismo == 0) return kCodigoModuloInvalido;
  if (mismo < 0) return kCodigoErrorCopia;
  // La ruta se abre sólo para saber qué archivo es (sin leerla).
  HANDLE porRuta = ::CreateFileW(
      ruta.c_str(), FILE_READ_ATTRIBUTES,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  int codigo = kCodigoErrorCopia;
  if (porRuta != INVALID_HANDLE_VALUE) {
    IdentidadArchivo deImagen;
    IdentidadArchivo deRuta;
    if (Identidad(imagen, &deImagen) && Identidad(porRuta, &deRuta)) {
      if (deImagen != deRuta) {
        codigo = kCodigoModuloInvalido;
      } else if (LeerHandle(imagen, datos)) {
        codigo = 0;
      }
    }
    ::CloseHandle(porRuta);
  } else if (::GetLastError() == ERROR_FILE_NOT_FOUND) {
    // La ruta ya no existe (la movieron): tampoco es la imagen.
    codigo = kCodigoModuloInvalido;
  }
  if (codigo != 0) datos->clear();
  return codigo;
}

bool HayExeApp(const std::wstring& dirApp) {
  std::wstring base = dirApp;
  while (base.size() > 3 && (base.back() == L'\\' || base.back() == L'/')) {
    base.pop_back();
  }
  for (const wchar_t* exe : kExesApp) {
    const DWORD atributos =
        ::GetFileAttributesW((base + L"\\" + exe).c_str());
    if (atributos != INVALID_FILE_ATTRIBUTES &&
        (atributos & FILE_ATTRIBUTE_DIRECTORY) == 0) {
      return true;
    }
  }
  return false;
}

int LeerArchivoDeVista(const void* direccion, const std::wstring& ruta,
                       std::vector<uint8_t>* datos) {
  datos->clear();
  HANDLE imagen = static_cast<HANDLE>(AbrirArchivoDeVista(direccion));
  if (imagen == INVALID_HANDLE_VALUE) return kCodigoErrorCopia;
  const int codigo = LeerArchivoAbiertoDeVista(direccion, imagen, ruta, datos);
  ::CloseHandle(imagen);
  return codigo;
}

}  // namespace sensores
