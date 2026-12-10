#include "pawnio.h"

#include <windows.h>
#include <winioctl.h>

#include <cstring>

namespace sensores {

namespace {

constexpr wchar_t kRutaDispositivo[] = L"\\\\?\\GLOBALROOT\\Device\\PawnIO";
constexpr DWORD kTipoDispositivo = 41394;
constexpr DWORD kIoctlCargar =
    CTL_CODE(kTipoDispositivo, 0x821, METHOD_BUFFERED, FILE_ANY_ACCESS);
constexpr DWORD kIoctlEjecutar =
    CTL_CODE(kTipoDispositivo, 0x841, METHOD_BUFFERED, FILE_ANY_ACCESS);
constexpr size_t kLargoNombre = 32;  // FN_NAME_LENGTH de PawnIOLib

// Máximo de argumentos que acepta Ejecutar (los módulos que se usan piden 1).
constexpr size_t kMaxArgumentos = 16;

}  // namespace

PawnIo::~PawnIo() { Cerrar(); }

bool PawnIo::Abrir() {
  Cerrar();
  HANDLE h = ::CreateFileW(kRutaDispositivo, GENERIC_READ | GENERIC_WRITE,
                           FILE_SHARE_READ | FILE_SHARE_WRITE |
                               FILE_SHARE_DELETE,
                           nullptr, OPEN_EXISTING, 0, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  handle_ = h;
  return true;
}

bool PawnIo::Cargar(const std::vector<uint8_t>& modulo) {
  if (handle_ == nullptr || modulo.empty() || modulo.size() > MAXDWORD) {
    ::SetLastError(ERROR_INVALID_PARAMETER);
    return false;
  }
  DWORD devueltos = 0;
  return ::DeviceIoControl(static_cast<HANDLE>(handle_), kIoctlCargar,
                           const_cast<uint8_t*>(modulo.data()),
                           static_cast<DWORD>(modulo.size()), nullptr, 0,
                           &devueltos, nullptr) != FALSE;
}

bool PawnIo::Ejecutar(const char* funcion, const uint64_t* in, size_t nIn,
                      uint64_t* out, size_t nOut) {
  if (handle_ == nullptr || funcion == nullptr || nIn > kMaxArgumentos ||
      (nIn > 0 && in == nullptr) || (nOut > 0 && out == nullptr) ||
      nOut > MAXDWORD / sizeof(uint64_t)) {
    ::SetLastError(ERROR_INVALID_PARAMETER);
    return false;
  }
  const size_t largo = std::strlen(funcion);
  if (largo >= kLargoNombre) {
    ::SetLastError(ERROR_INVALID_PARAMETER);
    return false;
  }
  uint8_t entrada[kLargoNombre + kMaxArgumentos * sizeof(uint64_t)] = {};
  std::memcpy(entrada, funcion, largo);  // el resto queda en cero
  if (nIn > 0) std::memcpy(entrada + kLargoNombre, in, nIn * sizeof(uint64_t));
  const DWORD tamEntrada =
      static_cast<DWORD>(kLargoNombre + nIn * sizeof(uint64_t));
  const DWORD tamSalida = static_cast<DWORD>(nOut * sizeof(uint64_t));
  DWORD devueltos = 0;
  if (!::DeviceIoControl(static_cast<HANDLE>(handle_), kIoctlEjecutar,
                         entrada, tamEntrada, out, tamSalida, &devueltos,
                         nullptr)) {
    return false;
  }
  if (devueltos != tamSalida) {
    ::SetLastError(ERROR_INVALID_DATA);
    return false;
  }
  return true;
}

void PawnIo::Cerrar() {
  if (handle_ != nullptr) {
    ::CloseHandle(static_cast<HANDLE>(handle_));
    handle_ = nullptr;
  }
}

}  // namespace sensores
