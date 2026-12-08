#include "verificacion.h"

#include <windows.h>
#include <bcrypt.h>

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

bool LeerArchivo(const wchar_t* ruta, std::vector<uint8_t>* datos) {
  datos->clear();
  // Sólo FILE_SHARE_READ: falla si alguien lo tiene abierto para escribir o
  // borrar, y nadie puede hacerlo mientras está abierto acá.
  HANDLE h = ::CreateFileW(ruta, GENERIC_READ, FILE_SHARE_READ, nullptr,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  LARGE_INTEGER tam{};
  bool ok = ::GetFileSizeEx(h, &tam) != FALSE && tam.QuadPart > 0 &&
            tam.QuadPart < kMaxArchivo;
  if (ok) {
    datos->resize(static_cast<size_t>(tam.QuadPart));
    DWORD leidos = 0;
    ok = ::ReadFile(h, datos->data(), static_cast<DWORD>(datos->size()),
                    &leidos, nullptr) != FALSE &&
         leidos == datos->size();
  }
  ::CloseHandle(h);
  if (!ok) datos->clear();
  return ok;
}

bool EscribirArchivo(const std::wstring& ruta,
                     const std::vector<uint8_t>& datos) {
  if (datos.size() > MAXDWORD) return false;
  // Si el servicio anterior tarda en soltar el exe, se reintenta un poco.
  for (int intento = 0; intento < 20; ++intento) {
    HANDLE h = ::CreateFileW(ruta.c_str(), GENERIC_WRITE, 0, nullptr,
                             CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h == INVALID_HANDLE_VALUE) {
      const DWORD error = ::GetLastError();
      if (error != ERROR_SHARING_VIOLATION && error != ERROR_ACCESS_DENIED &&
          error != ERROR_USER_MAPPED_FILE) {
        return false;
      }
      ::Sleep(250);
      continue;
    }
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
  return false;
}

}  // namespace sensores
