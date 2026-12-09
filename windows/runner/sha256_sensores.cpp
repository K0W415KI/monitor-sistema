// SHA-256 de monitor_sensores.exe, calculado al compilar (hash_helper.cmake).
// La parte Dart (lib/nativo.dart, sha256EsperadoHelper) lo lee con
// DynamicLibrary.executable() y no lanza el helper con UAC si el archivo que
// está junto a la app no coincide.
#include "sha256_sensores.h"

extern "C" __declspec(dllexport) const char* MonitorSha256Sensores() {
  return MONITOR_SHA256_SENSORES;
}
