#include "compartida.h"

#include <windows.h>
#include <sddl.h>

#include <cstring>

namespace sensores {

namespace {

volatile LONG* Secuencia(SensoresCompartidos* p) {
  return reinterpret_cast<volatile LONG*>(&p->secuencia);
}

}  // namespace

Publicador::~Publicador() { Cerrar(); }

bool Publicador::Crear() {
  Cerrar();
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!::ConvertStringSecurityDescriptorToSecurityDescriptorW(
          kSddlSeccion, SDDL_REVISION_1, &descriptor, nullptr)) {
    return false;
  }
  SECURITY_ATTRIBUTES atributos{sizeof(atributos), descriptor, FALSE};
  HANDLE seccion =
      ::CreateFileMappingW(INVALID_HANDLE_VALUE, &atributos, PAGE_READWRITE, 0,
                           kTamSeccion, kNombreSeccion);
  const DWORD error = ::GetLastError();
  ::LocalFree(descriptor);
  if (seccion == nullptr) {
    ::SetLastError(error);
    return false;
  }
  void* vista = ::MapViewOfFile(seccion, FILE_MAP_WRITE | FILE_MAP_READ, 0, 0,
                                kTamSeccion);
  if (vista == nullptr) {
    const DWORD e = ::GetLastError();
    ::CloseHandle(seccion);
    ::SetLastError(e);
    return false;
  }
  seccion_ = seccion;
  vista_ = static_cast<SensoresCompartidos*>(vista);
  // Si la sección ya existía (otra instancia que se cayó a mitad de una
  // escritura), se deja la secuencia en par antes de seguir.
  const LONG s = *Secuencia(vista_);
  if ((s & 1) != 0) ::InterlockedExchange(Secuencia(vista_), s + 1);
  return true;
}

void Publicador::Publicar(const Lectura& lectura) {
  if (vista_ == nullptr) return;
  SensoresCompartidos* p = vista_;
  const LONG s = *Secuencia(p);
  ::InterlockedExchange(Secuencia(p), s + 1);  // impar: escribiendo (barrera)
  p->magia = kMagia;
  p->version = kVersion;
  p->estado = lectura.estado;
  p->fabricante = lectura.fabricante;
  p->marcaMs = ::GetTickCount64();
  p->paqueteDc = lectura.paqueteDc;
  p->tjMaxDc = lectura.tjMaxDc;
  p->n = lectura.n > kMaxNucleos ? static_cast<uint16_t>(kMaxNucleos)
                                 : lectura.n;
  for (int i = 0; i < kMaxNucleos; ++i) {
    p->nucleosDc[i] = i < p->n ? lectura.nucleosDc[i] : INT16_MIN;
  }
  p->reservado = 0;
  ::InterlockedExchange(Secuencia(p), s + 2);  // par: listo (barrera)
}

void Publicador::Cerrar() {
  if (vista_ != nullptr) {
    ::UnmapViewOfFile(vista_);
    vista_ = nullptr;
  }
  if (seccion_ != nullptr) {
    ::CloseHandle(static_cast<HANDLE>(seccion_));
    seccion_ = nullptr;
  }
}

bool LeerCompartida(SensoresCompartidos* salida) {
  HANDLE seccion = ::OpenFileMappingW(FILE_MAP_READ, FALSE, kNombreSeccion);
  if (seccion == nullptr) return false;
  auto* vista = static_cast<SensoresCompartidos*>(
      ::MapViewOfFile(seccion, FILE_MAP_READ, 0, 0, sizeof(SensoresCompartidos)));
  bool ok = false;
  if (vista != nullptr) {
    for (int intento = 0; intento < 100 && !ok; ++intento) {
      const LONG antes = *Secuencia(vista);
      if ((antes & 1) != 0) {
        ::YieldProcessor();
        continue;
      }
      ::MemoryBarrier();
      std::memcpy(salida, vista, sizeof(SensoresCompartidos));
      ::MemoryBarrier();
      ok = *Secuencia(vista) == antes && salida->magia == kMagia;
    }
    ::UnmapViewOfFile(vista);
  }
  ::CloseHandle(seccion);
  return ok;
}

}  // namespace sensores
