#include "cpu_temp.h"

#include <cstring>

namespace sensores {

namespace {

constexpr uint32_t kBitRangeSel = 1u << 19;
constexpr uint32_t kMascaraTjSel = 3u << 16;
constexpr uint32_t kBitCcdValido = 1u << 11;
constexpr uint32_t kMascaraCcd = 0x7FF;

// Décimas de °C a partir de octavos de °C (× 0,125), redondeando a la más
// cercana. Los argumentos siempre caben en int16_t (máx. 2047 × 1,25).
int16_t OctavosADecimas(int32_t octavos) {
  // octavos × 1,25 = décimas; redondeo simétrico.
  const int32_t por100 = octavos * 125;  // centésimas
  const int32_t decimas = por100 >= 0 ? (por100 + 50) / 100
                                      : -((-por100 + 50) / 100);
  return static_cast<int16_t>(decimas);
}

struct Entrada {
  uint32_t familia;
  uint32_t modeloDesde;
  uint32_t modeloHasta;
  uint32_t base;
  uint32_t maximo;
};

// k10temp.c (Linux), k10temp_probe: ccd_offset y límite de
// k10temp_get_ccd_support por familia y rango de modelos.
constexpr Entrada kTablaCcd[] = {
    {0x17, 0x01, 0x01, 0x154, 4},   // Zen
    {0x17, 0x08, 0x08, 0x154, 4},   // Zen+
    {0x17, 0x11, 0x11, 0x154, 4},   // Zen APU
    {0x17, 0x18, 0x18, 0x154, 4},   // Zen+ APU
    {0x17, 0x31, 0x31, 0x154, 8},   // Zen2 Threadripper
    {0x17, 0x47, 0x47, 0x154, 8},   // Cyan Skillfish
    {0x17, 0x60, 0x60, 0x154, 8},   // Renoir
    {0x17, 0x68, 0x68, 0x154, 8},   // Lucienne
    {0x17, 0x71, 0x71, 0x154, 8},   // Zen2
    {0x17, 0xA0, 0xAF, 0x300, 8},
    {0x19, 0x00, 0x01, 0x154, 8},   // Zen3 SP3/TR
    {0x19, 0x08, 0x08, 0x154, 8},   // Zen3 TR Chagall
    {0x19, 0x21, 0x21, 0x154, 8},   // Zen3 Ryzen Desktop
    {0x19, 0x50, 0x5F, 0x154, 8},   // Green Sardine
    {0x19, 0x40, 0x4F, 0x300, 8},   // Yellow Carp
    {0x19, 0x60, 0x7F, 0x308, 8},
    {0x19, 0x10, 0x1F, 0x300, 12},
    {0x19, 0xA0, 0xAF, 0x300, 12},
    {0x1A, 0x00, 0x1F, 0x1F0, 16},  // Zen5 Turin
    {0x1A, 0x40, 0x4F, 0x308, 8},   // Zen5 Ryzen Desktop
};

const Entrada* BuscarCcd(uint32_t familia, uint32_t modelo) {
  for (const Entrada& e : kTablaCcd) {
    if (e.familia == familia && modelo >= e.modeloDesde &&
        modelo <= e.modeloHasta) {
      return &e;
    }
  }
  return nullptr;
}

}  // namespace

uint8_t TjMax(uint64_t msr1A2) {
  return static_cast<uint8_t>((msr1A2 >> 16) & 0xFF);
}

int16_t DecodificarIntel(uint64_t msr19C_o_1B1, uint8_t tjmax) {
  if ((msr19C_o_1B1 & 0x80000000ull) == 0) return kSinDato;
  const int32_t distancia = static_cast<int32_t>((msr19C_o_1B1 >> 16) & 0x7F);
  return static_cast<int16_t>((static_cast<int32_t>(tjmax) - distancia) * 10);
}

int16_t DecodificarAmdTctl(uint32_t reg) {
  int32_t octavos = static_cast<int32_t>(reg >> 21);  // 11 bits
  if ((reg & kBitRangeSel) != 0 || (reg & kMascaraTjSel) == kMascaraTjSel) {
    octavos -= 49 * 8;
  }
  return OctavosADecimas(octavos);
}

int16_t OffsetTctl(uint32_t familia, const char* marca) {
  struct Offset {
    const char* id;
    int16_t decimas;
  };
  // k10temp.c: se busca el id como subcadena de la marca, sólo en 17h.
  static constexpr Offset kTabla[] = {
      {"AMD Ryzen 5 1600X", 200},          {"AMD Ryzen 7 1700X", 200},
      {"AMD Ryzen 7 1800X", 200},          {"AMD Ryzen 7 2700X", 100},
      {"AMD Ryzen Threadripper 19", 270},  {"AMD Ryzen Threadripper 29", 270},
  };
  if (familia != 0x17 || marca == nullptr) return 0;
  for (const Offset& o : kTabla) {
    if (std::strstr(marca, o.id) != nullptr) return o.decimas;
  }
  return 0;
}

int16_t RestarOffsetTctl(int16_t tctlDc, int16_t offsetDc) {
  if (tctlDc == kSinDato) return kSinDato;
  return static_cast<int16_t>(tctlDc - offsetDc);
}

int16_t DecodificarAmdCcd(uint32_t reg) {
  // 0xFFFFFFFF es la respuesta de error de PCI (CCD inaccesible): pasaría el
  // control del bit 11, así que se descarta aparte (k10temp.c lo comenta).
  if (reg == 0xFFFFFFFFu || (reg & kBitCcdValido) == 0) return kSinDato;
  const int32_t octavos = static_cast<int32_t>(reg & kMascaraCcd) - 49 * 8;
  return OctavosADecimas(octavos);
}

uint32_t BaseCcd(uint32_t familia, uint32_t modelo) {
  const Entrada* e = BuscarCcd(familia, modelo);
  return e != nullptr ? e->base : 0;
}

uint32_t MaxCcd(uint32_t familia, uint32_t modelo) {
  const Entrada* e = BuscarCcd(familia, modelo);
  return e != nullptr ? e->maximo : 0;
}

bool TieneDts(uint32_t cpuid06Eax) { return (cpuid06Eax & 0x1u) != 0; }

bool TienePtm(uint32_t cpuid06Eax) { return (cpuid06Eax & 0x40u) != 0; }

}  // namespace sensores
