#include "compartida.h"

#include <windows.h>
#include <aclapi.h>
#include <sddl.h>

#include <cstring>

namespace sensores {

namespace {

volatile LONG* Secuencia(SensoresCompartidos* p) {
  return reinterpret_cast<volatile LONG*>(&p->secuencia);
}

// Crea el objeto con kSddlObjetos y clasifica el resultado: si ya existía, o
// si el nombre lo ocupa un objeto de otro tipo o sin acceso, se mira el dueño.
template <typename CrearFn>
Creacion CrearConDueno(CrearFn crear, HANDLE* salida) {
  *salida = nullptr;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!::ConvertStringSecurityDescriptorToSecurityDescriptorW(
          kSddlObjetos, SDDL_REVISION_1, &descriptor, nullptr)) {
    return Creacion::kError;
  }
  SECURITY_ATTRIBUTES atributos{sizeof(atributos), descriptor, FALSE};
  HANDLE h = crear(&atributos);
  const DWORD error = ::GetLastError();
  ::LocalFree(descriptor);
  if (h == nullptr) {
    ::SetLastError(error);
    // ERROR_ACCESS_DENIED: existe y su DACL no deja entrar a un
    // administrador elevado. ERROR_INVALID_HANDLE: el nombre lo tiene un
    // objeto de otro tipo. En los dos casos, el nombre está ocupado.
    return (error == ERROR_ACCESS_DENIED || error == ERROR_INVALID_HANDLE)
               ? Creacion::kAjeno
               : Creacion::kError;
  }
  // Siempre se mira el dueño (también si es nuevo: con O:BA debe ser
  // Administradores).
  if (!DuenoConfiable(h)) {
    ::CloseHandle(h);
    ::SetLastError(ERROR_ALREADY_EXISTS);
    return Creacion::kAjeno;
  }
  *salida = h;
  return error == ERROR_ALREADY_EXISTS ? Creacion::kExistente
                                       : Creacion::kNuevo;
}

}  // namespace

bool SidConfiable(const void* sid) {
  if (sid == nullptr) return false;
  PSID p = const_cast<PSID>(sid);
  if (!::IsValidSid(p)) return false;
  return ::IsWellKnownSid(p, WinBuiltinAdministratorsSid) != FALSE ||
         ::IsWellKnownSid(p, WinLocalSystemSid) != FALSE;
}

bool DuenoConfiable(void* handle) {
  if (handle == nullptr) return false;
  PSID dueno = nullptr;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (::GetSecurityInfo(static_cast<HANDLE>(handle), SE_KERNEL_OBJECT,
                        OWNER_SECURITY_INFORMATION, &dueno, nullptr, nullptr,
                        nullptr, &descriptor) != ERROR_SUCCESS) {
    return false;
  }
  const bool ok = SidConfiable(dueno);
  ::LocalFree(descriptor);
  return ok;
}

Creacion CrearObjetoProtegido(TipoObjeto tipo, const wchar_t* nombre,
                              void** handle) {
  HANDLE h = nullptr;
  const Creacion r = CrearConDueno(
      [&](SECURITY_ATTRIBUTES* atributos) -> HANDLE {
        return tipo == TipoObjeto::kEvento
                   ? ::CreateEventW(atributos, TRUE, FALSE, nombre)
                   : ::CreateMutexW(atributos, FALSE, nombre);
      },
      &h);
  *handle = h;
  return r;
}

Publicador::~Publicador() { Cerrar(); }

Creacion Publicador::Crear() {
  Cerrar();
  HANDLE seccion = nullptr;
  const Creacion r = CrearConDueno(
      [](SECURITY_ATTRIBUTES* atributos) -> HANDLE {
        return ::CreateFileMappingW(INVALID_HANDLE_VALUE, atributos,
                                    PAGE_READWRITE, 0, kTamSeccion,
                                    kNombreSeccion);
      },
      &seccion);
  if (seccion == nullptr) return r;
  void* vista = ::MapViewOfFile(seccion, FILE_MAP_WRITE | FILE_MAP_READ, 0, 0,
                                kTamSeccion);
  if (vista == nullptr) {
    const DWORD e = ::GetLastError();
    ::CloseHandle(seccion);
    ::SetLastError(e);
    return Creacion::kError;
  }
  seccion_ = seccion;
  vista_ = static_cast<SensoresCompartidos*>(vista);
  // Si la sección ya existía (otra instancia que se cayó a mitad de una
  // escritura), se deja la secuencia en par antes de seguir.
  const LONG s = *Secuencia(vista_);
  if ((s & 1) != 0) ::InterlockedExchange(Secuencia(vista_), s + 1);
  return r;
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
  // READ_CONTROL para leer el dueño: una sección ajena no se lee.
  HANDLE seccion =
      ::OpenFileMappingW(FILE_MAP_READ | READ_CONTROL, FALSE, kNombreSeccion);
  if (seccion == nullptr) return false;
  if (!DuenoConfiable(seccion)) {
    ::CloseHandle(seccion);
    return false;
  }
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
