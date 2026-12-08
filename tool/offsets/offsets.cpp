// Imprime tamaños y desplazamientos de estructuras de Windows contra el SDK instalado.
// Cada tarea nativa agrega sus estructuras al final. Salida: ESTRUCTURA.campo=offset y ESTRUCTURA.sizeof=n.
#include <windows.h>
#include <pdh.h>
#include <cstddef>
#include <cstdio>

#define CAMPO(T, C) printf(#T "." #C "=%zu\n", offsetof(T, C))
#define TAM(T) printf(#T ".sizeof=%zu\n", sizeof(T))

int main() {
  // Tarea 1: PDH
  TAM(PDH_FMT_COUNTERVALUE);
  CAMPO(PDH_FMT_COUNTERVALUE, CStatus);
  CAMPO(PDH_FMT_COUNTERVALUE, doubleValue);
  TAM(PDH_FMT_COUNTERVALUE_ITEM_W);
  CAMPO(PDH_FMT_COUNTERVALUE_ITEM_W, szName);
  CAMPO(PDH_FMT_COUNTERVALUE_ITEM_W, FmtValue);
  printf("PDH_FMT_COUNTERVALUE_ITEM_W.FmtValue.doubleValue=%zu\n", offsetof(PDH_FMT_COUNTERVALUE_ITEM_W, FmtValue) + offsetof(PDH_FMT_COUNTERVALUE, doubleValue));
  return 0;
}
