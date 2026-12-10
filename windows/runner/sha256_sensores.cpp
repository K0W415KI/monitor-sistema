// Exportaciones para el helper de sensores (PawnIO) que usa la parte Dart.
//
// MonitorSha256Sensores: SHA-256 de monitor_sensores.exe, calculado al
// compilar (hash_helper.cmake). lib/nativo.dart (sha256EsperadoHelper) lo lee
// con DynamicLibrary.executable() y no lanza el helper con UAC si el archivo
// que está junto a la app no coincide.
//
// MonitorAbrirElevado: lanza el helper con UAC y espera a que termine. Va en
// C++ y no en Dart porque ShellExecuteExW bloquea mientras el UAC está en
// pantalla: llamada desde Dart como función hoja (isLeaf) frenaba el
// recolector de todos los isolates; como función común, GetLastError lo podía
// pisar la VM. Acá se lee GetLastError apenas falla.
#include <windows.h>
#include <shellapi.h>

#include "sha256_sensores.h"

extern "C" __declspec(dllexport) const char* MonitorSha256Sensores() {
  return MONITOR_SHA256_SENSORES;
}

// Ejecuta exe con params pidiendo elevación (verbo runas) y devuelve el
// código de salida del proceso. -1 si el usuario canceló el UAC
// (ERROR_CANCELLED); -4 si no se pudo lanzar, esperar o leer el código.
// Bloquea hasta que el proceso termina.
extern "C" __declspec(dllexport) int MonitorAbrirElevado(const wchar_t* exe,
                                                         const wchar_t* params,
                                                         HWND hwnd) {
  if (exe == nullptr) return -4;
  const HRESULT com = ::CoInitializeEx(
      nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  SHELLEXECUTEINFOW sei{};
  sei.cbSize = sizeof(sei);
  sei.fMask = SEE_MASK_NOCLOSEPROCESS | SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
  sei.hwnd = hwnd;
  sei.lpVerb = L"runas";
  sei.lpFile = exe;
  sei.lpParameters = params;
  sei.nShow = SW_HIDE;
  int resultado = -4;
  if (!::ShellExecuteExW(&sei)) {
    resultado = ::GetLastError() == ERROR_CANCELLED ? -1 : -4;
  } else if (sei.hProcess != nullptr) {
    DWORD codigo = 0;
    if (::WaitForSingleObject(sei.hProcess, INFINITE) == WAIT_OBJECT_0 &&
        ::GetExitCodeProcess(sei.hProcess, &codigo)) {
      resultado = static_cast<int>(codigo);
    }
    ::CloseHandle(sei.hProcess);
  }
  if (SUCCEEDED(com)) ::CoUninitialize();
  return resultado;
}
