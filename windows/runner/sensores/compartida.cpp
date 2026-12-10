#include "compartida.h"

#include <windows.h>
#include <aclapi.h>
#include <sddl.h>

#include <cstring>
#include <string>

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

std::wstring NombreLimite(unsigned long sesion) {
  return std::wstring(kPrefijoLimite) + L"-" + std::to_wstring(sesion);
}

std::wstring NombreLimite() {
  DWORD sesion = 0;
  if (!::ProcessIdToSessionId(::GetCurrentProcessId(), &sesion)) {
    // No debería fallar con el propio pid; si falla, se usa un nombre que no
    // coincide con ninguna sesión real (nadie lo abre por error).
    return std::wstring(kPrefijoLimite) + L"-sin-sesion";
  }
  return NombreLimite(sesion);
}

bool DaclEspacioAceptable(const void* dacl) {
  if (dacl == nullptr) return false;  // DACL nula: acceso total para todos
  PACL acl = const_cast<PACL>(static_cast<const ACL*>(dacl));
  if (!::IsValidAcl(acl)) return false;
  for (DWORD i = 0; i < acl->AceCount; ++i) {
    void* ace = nullptr;
    if (!::GetAce(acl, i, &ace)) return false;
    const auto* cabecera = static_cast<const ACE_HEADER*>(ace);
    switch (cabecera->AceType) {
      case ACCESS_DENIED_ACE_TYPE:
      case ACCESS_DENIED_OBJECT_ACE_TYPE:
      case ACCESS_DENIED_CALLBACK_ACE_TYPE:
      case ACCESS_DENIED_CALLBACK_OBJECT_ACE_TYPE:
      case SYSTEM_AUDIT_ACE_TYPE:
      case SYSTEM_ALARM_ACE_TYPE:
        continue;  // no dan acceso
      case ACCESS_ALLOWED_ACE_TYPE: {
        const auto* permiso = static_cast<const ACCESS_ALLOWED_ACE*>(ace);
        const void* sid = &permiso->SidStart;
        if (SidConfiable(sid)) continue;
        if ((permiso->Mask & ~static_cast<ACCESS_MASK>(kAccesoMaximoOtros)) !=
            0) {
          return false;
        }
        continue;
      }
      default:
        // Otros tipos de permiso (objeto, callback, compuesto): no se
        // analizan, se rechazan.
        return false;
    }
  }
  return true;
}

bool EspacioAceptable(void* handle) {
  if (handle == nullptr) return false;
  PSID dueno = nullptr;
  PACL dacl = nullptr;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (::GetSecurityInfo(static_cast<HANDLE>(handle), SE_KERNEL_OBJECT,
                        OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
                        &dueno, nullptr, &dacl, nullptr,
                        &descriptor) != ERROR_SUCCESS) {
    return false;
  }
  const bool ok = SidConfiable(dueno) && DaclEspacioAceptable(dacl);
  ::LocalFree(descriptor);
  return ok;
}

EspacioPrivado::~EspacioPrivado() { Cerrar(); }

bool EspacioPrivado::PrepararLimite() {
  if (limite_ != nullptr) return true;
  HANDLE limite = ::CreateBoundaryDescriptorW(NombreLimite().c_str(), 0);
  if (limite == nullptr) return false;
  BYTE sid[SECURITY_MAX_SID_SIZE];
  DWORD tam = sizeof(sid);
  if (!::CreateWellKnownSid(WinBuiltinAdministratorsSid, nullptr, sid, &tam) ||
      !::AddSIDToBoundaryDescriptor(&limite, sid)) {
    const DWORD error = ::GetLastError();
    ::DeleteBoundaryDescriptor(limite);
    ::SetLastError(error);
    return false;
  }
  limite_ = limite;
  return true;
}

bool EspacioPrivado::Crear() {
  if (espacio_ != nullptr) return true;
  if (!PrepararLimite()) return false;
  PSECURITY_DESCRIPTOR descriptor = nullptr;
  if (!::ConvertStringSecurityDescriptorToSecurityDescriptorW(
          kSddlEspacio, SDDL_REVISION_1, &descriptor, nullptr)) {
    return false;
  }
  SECURITY_ATTRIBUTES atributos{sizeof(atributos), descriptor, FALSE};
  HANDLE espacio = ::CreatePrivateNamespaceW(&atributos, limite_,
                                             kAliasEspacio);
  DWORD error = ::GetLastError();
  ::LocalFree(descriptor);
  if (espacio == nullptr && error == ERROR_ALREADY_EXISTS) {
    // Ya existe con este mismo límite: lo creó alguien con el SID de
    // Administradores habilitado (la app lo mantiene abierto, o es otra
    // instancia del helper).
    espacio = ::OpenPrivateNamespaceW(limite_, kAliasEspacio);
    error = ::GetLastError();
    if (espacio != nullptr && !EspacioAceptable(espacio)) {
      // Lo creó otro proceso elevado con otro dueño o con una DACL que deja
      // a los usuarios crear objetos adentro: no se usa.
      ::ClosePrivateNamespace(espacio, 0);
      espacio = nullptr;
      error = ERROR_INVALID_SECURITY_DESCR;
    }
  }
  if (espacio == nullptr) {
    ::SetLastError(error);
    return false;
  }
  espacio_ = espacio;
  return true;
}

bool EspacioPrivado::Abrir() {
  if (espacio_ != nullptr) return true;
  if (!PrepararLimite()) return false;
  HANDLE espacio = ::OpenPrivateNamespaceW(limite_, kAliasEspacio);
  if (espacio == nullptr) return false;
  espacio_ = espacio;
  return true;
}

void EspacioPrivado::Cerrar() {
  if (espacio_ != nullptr) {
    ::ClosePrivateNamespace(static_cast<HANDLE>(espacio_), 0);
    espacio_ = nullptr;
  }
  if (limite_ != nullptr) {
    ::DeleteBoundaryDescriptor(static_cast<HANDLE>(limite_));
    limite_ = nullptr;
  }
}

bool CabeceraAceptable(const SensoresCompartidos& cabecera) {
  const bool enCeros = cabecera.magia == 0 && cabecera.version == 0;
  const bool nuestra =
      cabecera.magia == kMagia && cabecera.version == kVersion;
  return enCeros || nuestra;
}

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
  if (r == Creacion::kExistente &&
      !CabeceraAceptable(*static_cast<const SensoresCompartidos*>(vista))) {
    // Existe, es de un dueño confiable, pero no tiene nuestra cabecera: no
    // se escribe encima.
    ::UnmapViewOfFile(vista);
    ::CloseHandle(seccion);
    ::SetLastError(ERROR_ALREADY_EXISTS);
    return Creacion::kAjeno;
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
  // Sin el espacio privado abierto no se usa el nombre (se resolvería en
  // BaseNamedObjects).
  EspacioPrivado espacio;
  if (!espacio.Abrir()) return false;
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
      ok = *Secuencia(vista) == antes && salida->magia == kMagia &&
           salida->version == kVersion;
    }
    ::UnmapViewOfFile(vista);
  }
  ::CloseHandle(seccion);
  return ok;
}

}  // namespace sensores
