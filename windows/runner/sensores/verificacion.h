#ifndef RUNNER_SENSORES_VERIFICACION_H_
#define RUNNER_SENSORES_VERIFICACION_H_

#include <array>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

// Verificación de los módulos de PawnIO (SHA-256 fijo) y lectura/escritura de
// archivos en memoria. El helper corre elevado: los bytes que se comprueban
// son los mismos que se copian o se cargan (nunca se vuelve a abrir el
// archivo por ruta después de comprobarlo).

namespace sensores {

using Sha256 = std::array<uint8_t, 32>;

// Código de salida de --instalar cuando falta un módulo o no coincide su
// hash (el mismo valor que kFaltanModulos de main.cpp).
constexpr int kCodigoModuloInvalido = 11;

// PawnIO.Modules, release 0.2.12 (17/11/2026), release_0_2_12.zip con sha256
// 09698897ce19b92f1043a2e322cfcf0b1fe823e0b576971b178a65244fb0af9d.
// IntelMSR.bin (5452 B):
// 30a5a302283de1e080dfee99e686eca91d7e53e911095cb91a320fb961f1ce12
inline constexpr Sha256 kSha256IntelMsr = {
    0x30, 0xA5, 0xA3, 0x02, 0x28, 0x3D, 0xE1, 0xE0, 0x80, 0xDF, 0xEE,
    0x99, 0xE6, 0x86, 0xEC, 0xA9, 0x1D, 0x7E, 0x53, 0xE9, 0x11, 0x09,
    0x5C, 0xB9, 0x1A, 0x32, 0x0F, 0xB9, 0x61, 0xF1, 0xCE, 0x12};
// AMDFamily17.bin (10652 B):
// dae74615761b78bdf064dfb3e136252ddcc6fc727d88f14738d0e5800d427a91
inline constexpr Sha256 kSha256AmdFamily17 = {
    0xDA, 0xE7, 0x46, 0x15, 0x76, 0x1B, 0x78, 0xBD, 0xF0, 0x64, 0xDF,
    0xB3, 0xE1, 0x36, 0x25, 0x2D, 0xDC, 0xC6, 0xFC, 0x72, 0x7D, 0x88,
    0xF1, 0x47, 0x38, 0xD0, 0xE5, 0x80, 0x0D, 0x42, 0x7A, 0x91};

// Hash esperado del módulo por nombre de archivo («IntelMSR.bin» o
// «AMDFamily17.bin», sin distinguir mayúsculas); nullptr si no se conoce.
const Sha256* HashEsperado(const wchar_t* modulo);

// SHA-256 con BCrypt. false si BCrypt falla.
bool CalcularSha256(const uint8_t* datos, size_t n, Sha256* salida);

// true si el SHA-256 de `datos` es `esperado` (comparación sin cortocircuito).
bool HashCoincide(const std::vector<uint8_t>& datos, const Sha256& esperado);

// Lee `ruta` (abierto sólo con FILE_SHARE_READ) y comprueba el hash. 0 si
// coincide; kCodigoModuloInvalido si no existe, no se puede leer o no
// coincide (y `datos` queda vacío).
int LeerVerificado(const std::wstring& ruta, const Sha256& esperado,
                   std::vector<uint8_t>* datos);

// LeerVerificado con el hash de HashEsperado(modulo).
int LeerModuloVerificado(const std::wstring& ruta, const wchar_t* modulo,
                         std::vector<uint8_t>* datos);

// Lee un archivo completo (hasta 16 MB) con FILE_SHARE_READ como único modo
// compartido: nadie puede escribirlo ni borrarlo mientras se lee. false si
// no existe o falla la lectura.
bool LeerArchivo(const wchar_t* ruta, std::vector<uint8_t>* datos);

// Escribe `datos` en `ruta` (lo crea o lo reemplaza) sin compartir el
// archivo mientras escribe. Reintenta un poco si está en uso. false si falla.
bool EscribirArchivo(const std::wstring& ruta,
                     const std::vector<uint8_t>& datos);

}  // namespace sensores

#endif  // RUNNER_SENSORES_VERIFICACION_H_
