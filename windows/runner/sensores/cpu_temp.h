#ifndef RUNNER_SENSORES_CPU_TEMP_H_
#define RUNNER_SENSORES_CPU_TEMP_H_

#include <cstdint>

// Decodificación de los registros de temperatura del procesador. Funciones
// puras (sin Windows ni PawnIO) para poder probarlas sin hardware. Todas las
// temperaturas van en décimas de °C.
//
// Fuentes: Linux coretemp.c (Intel) y k10temp.c (AMD Zen), ver
// docs/investigacion/11-sin-hwinfo.md, sección 3.

namespace sensores {

// Valor que indica «sin dato» en todos los campos de temperatura.
constexpr int16_t kSinDato = INT16_MIN;

// Registros Intel (MSR).
constexpr uint32_t kMsrTermicoNucleo = 0x19C;   // IA32_THERM_STATUS
constexpr uint32_t kMsrTermicoPaquete = 0x1B1;  // IA32_PACKAGE_THERM_STATUS
constexpr uint32_t kMsrTjMax = 0x1A2;           // MSR_TEMPERATURE_TARGET

// Registros AMD Zen (SMN).
constexpr uint32_t kSmnTctl = 0x59800;  // ZEN_REPORTED_TEMP_CTRL_BASE

// CPUID.06H:EAX (gestión térmica y de energía de Intel). Bit 0: sensor
// digital por núcleo (DTS, MSR 0x19C). Bit 6: gestión térmica del paquete
// (PTM, MSR 0x1B1). Si el bit está en 0, el MSR no existe y no se lee.
bool TieneDts(uint32_t cpuid06Eax);
bool TienePtm(uint32_t cpuid06Eax);

// TjMax: bits 23:16 de MSR 0x1A2, en °C.
uint8_t TjMax(uint64_t msr1A2);

// Intel: tjmax − bits 22:16 de MSR 0x19C (núcleo) o 0x1B1 (paquete), en
// décimas de °C. kSinDato si el bit 31 (lectura válida) es 0.
int16_t DecodificarIntel(uint64_t msr19C_o_1B1, uint8_t tjmax);

// AMD Tctl: (reg >> 21) × 0,125 °C; −49 °C si el bit 19 (RANGE_SEL) está
// encendido o si bits 17:16 (TJ_SEL) == 3.
int16_t DecodificarAmdTctl(uint32_t reg);

// AMD Tctl → Tdie: décimas de °C que hay que restar al Tctl según la marca
// (CPUID 0x80000002–4) en la familia 17h (tctl_offset_table de k10temp.c:
// 1600X/1700X/1800X 20 °C, 2700X 10 °C, Threadripper 19xx/29xx 27 °C).
// 0 si no está en la tabla, en otra familia o sin marca.
int16_t OffsetTctl(uint32_t familia, const char* marca);

// Tctl − offset, conservando kSinDato.
int16_t RestarOffsetTctl(int16_t tctlDc, int16_t offsetDc);

// AMD CCD: (reg & 0x7FF) × 0,125 − 49 °C; kSinDato si el bit 11 (válido) es 0.
int16_t DecodificarAmdCcd(uint32_t reg);

// Desplazamiento de los registros CCD respecto de kSmnTctl según familia y
// modelo (tabla de k10temp.c); 0 si la combinación no tiene CCD conocidos.
// El CCD i está en kSmnTctl + BaseCcd + 4·i.
uint32_t BaseCcd(uint32_t familia, uint32_t modelo);

// Cantidad de CCD que k10temp sondea para esa familia y modelo (4, 8, 12 o
// 16); 0 si BaseCcd es 0.
uint32_t MaxCcd(uint32_t familia, uint32_t modelo);

}  // namespace sensores

#endif  // RUNNER_SENSORES_CPU_TEMP_H_
