#ifndef RUNNER_SENSORES_PAWNIO_H_
#define RUNNER_SENSORES_PAWNIO_H_

#include <cstddef>
#include <cstdint>
#include <vector>

// Cliente mínimo de PawnIO por DeviceIoControl, sin cargar PawnIOLib.dll
// (la excepción de la GPL del driver cubre a los programas que sólo usan
// IOCTL).
//
// Verificado contra namazso/PawnIO (PawnIO/include/pawnio_um.h y
// PawnIOLib/PawnIOLib.cpp, diciembre de 2026, v2.2.0):
// - dispositivo `\Device\PawnIO`, que PawnIOLib abre con NtOpenFile,
//   GENERIC_READ | GENERIC_WRITE y FILE_SHARE_READ | WRITE | DELETE;
// - tipo de dispositivo 41394 (0xA1B2); IOCTL_PIO_LOAD_BINARY = función
//   0x821 y IOCTL_PIO_EXECUTE_FN = 0x841, METHOD_BUFFERED, FILE_ANY_ACCESS;
// - EXECUTE_FN: entrada = nombre de la función en 32 bytes (terminado en
//   cero) seguido de los argumentos u64; salida = arreglo de u64.
// El módulo cargado queda asociado al handle: un handle, un módulo.

namespace sensores {

class PawnIo {
 public:
  PawnIo() = default;
  ~PawnIo();
  PawnIo(const PawnIo&) = delete;
  PawnIo& operator=(const PawnIo&) = delete;

  // Abre \Device\PawnIO. false si el driver no está o no hay permiso
  // (GetLastError tiene el motivo).
  bool Abrir();
  // Carga un módulo (.bin firmado de PawnIO.Modules) en este handle.
  bool Cargar(const std::vector<uint8_t>& modulo);
  // Ejecuta una función pública del módulo (p. ej. "ioctl_read_msr").
  bool Ejecutar(const char* funcion, const uint64_t* in, size_t nIn,
                uint64_t* out, size_t nOut);
  void Cerrar();
  bool Abierto() const { return handle_ != nullptr; }

 private:
  void* handle_ = nullptr;  // HANDLE; nullptr si está cerrado
};

// Lee un archivo completo. false si no existe o falla la lectura.
bool LeerArchivo(const wchar_t* ruta, std::vector<uint8_t>* datos);

}  // namespace sensores

#endif  // RUNNER_SENSORES_PAWNIO_H_
