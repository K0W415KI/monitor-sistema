// Pruebas del helper de sensores, sin framework: cada VERIFICAR que falla
// imprime la línea y el proceso sale con 1. (No se usa assert porque en
// Release NDEBUG lo apaga.)

#include <cstdio>

#include "compartida.h"
#include "cpu_temp.h"

namespace {

int fallas = 0;

#define VERIFICAR(expr)                                              \
  do {                                                               \
    if (!(expr)) {                                                   \
      std::printf("FALLA %s:%d: %s\n", __FILE__, __LINE__, #expr);   \
      ++fallas;                                                      \
    }                                                                \
  } while (0)

}  // namespace

int main() {
  using namespace sensores;

  // Intel.
  VERIFICAR(TjMax(0x00640000) == 100);
  VERIFICAR(DecodificarIntel(0x88450000, 100) == 310);
  VERIFICAR(DecodificarIntel(0x08450000, 100) == kSinDato);  // bit 31 en 0
  VERIFICAR(DecodificarIntel(0x80000000, 100) == 1000);      // sin distancia

  // AMD Tctl.
  VERIFICAR(DecodificarAmdTctl(600u << 21) == 750);
  VERIFICAR(DecodificarAmdTctl((600u << 21) | (1u << 19)) == 260);  // bit 19
  VERIFICAR(DecodificarAmdTctl((600u << 21) | (3u << 16)) == 260);  // TJ_SEL=3
  VERIFICAR(DecodificarAmdTctl((600u << 21) | (1u << 16)) == 750);  // TJ_SEL=1

  // AMD CCD.
  VERIFICAR(DecodificarAmdCcd(0x800 | 600) == 260);
  VERIFICAR(DecodificarAmdCcd(600) == kSinDato);
  VERIFICAR(DecodificarAmdCcd(0xFFFFFFFFu) == kSinDato);  // CCD inaccesible

  // Tabla de k10temp.c.
  VERIFICAR(BaseCcd(0x17, 0x71) == 0x154);
  VERIFICAR(BaseCcd(0x17, 0x01) == 0x154);
  VERIFICAR(BaseCcd(0x17, 0xA5) == 0x300);
  VERIFICAR(BaseCcd(0x19, 0x21) == 0x154);
  VERIFICAR(BaseCcd(0x19, 0x44) == 0x300);
  VERIFICAR(BaseCcd(0x19, 0x61) == 0x308);
  VERIFICAR(BaseCcd(0x19, 0x11) == 0x300);
  VERIFICAR(BaseCcd(0x1A, 0x02) == 0x1F0);
  VERIFICAR(BaseCcd(0x1A, 0x44) == 0x308);
  VERIFICAR(BaseCcd(0x17, 0x20) == 0);
  VERIFICAR(BaseCcd(0x15, 0x60) == 0);
  VERIFICAR(MaxCcd(0x17, 0x01) == 4);
  VERIFICAR(MaxCcd(0x19, 0x11) == 12);
  VERIFICAR(MaxCcd(0x1A, 0x02) == 16);
  VERIFICAR(MaxCcd(0x17, 0x20) == 0);

  // Contrato de la memoria compartida (160: ver compartida.h).
  volatile size_t tam = sizeof(SensoresCompartidos);  // evita C4127
  VERIFICAR(tam == 160);

  if (fallas != 0) {
    std::printf("%d prueba(s) fallaron\n", fallas);
    return 1;
  }
  std::printf("todas las pruebas pasaron\n");
  return 0;
}
