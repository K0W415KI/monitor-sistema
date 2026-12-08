// Imprime tamaños y desplazamientos de estructuras de Windows contra el SDK instalado.
// Cada tarea nativa agrega sus estructuras al final. Salida: ESTRUCTURA.campo=offset y ESTRUCTURA.sizeof=n.
#include <windows.h>
#include <pdh.h>
#include <dxgi.h>
#include <d3dkmthk.h>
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

  // Tarea 2: GPU (DXGI y D3DKMT)
  TAM(DXGI_ADAPTER_DESC1);
  CAMPO(DXGI_ADAPTER_DESC1, Description);
  CAMPO(DXGI_ADAPTER_DESC1, DedicatedVideoMemory);
  CAMPO(DXGI_ADAPTER_DESC1, AdapterLuid);
  CAMPO(DXGI_ADAPTER_DESC1, Flags);
  TAM(D3DKMT_ADAPTER_PERFDATA);
  CAMPO(D3DKMT_ADAPTER_PERFDATA, FanRPM);
  CAMPO(D3DKMT_ADAPTER_PERFDATA, Power);
  CAMPO(D3DKMT_ADAPTER_PERFDATA, Temperature);
  TAM(D3DKMT_NODE_PERFDATA);
  CAMPO(D3DKMT_NODE_PERFDATA, NodeOrdinal);
  CAMPO(D3DKMT_NODE_PERFDATA, Frequency);
  CAMPO(D3DKMT_NODE_PERFDATA, MaxFrequency);
  TAM(D3DKMT_QUERYADAPTERINFO);
  CAMPO(D3DKMT_QUERYADAPTERINFO, hAdapter);
  CAMPO(D3DKMT_QUERYADAPTERINFO, Type);
  CAMPO(D3DKMT_QUERYADAPTERINFO, pPrivateDriverData);
  CAMPO(D3DKMT_QUERYADAPTERINFO, PrivateDriverDataSize);
  TAM(D3DKMT_OPENADAPTERFROMLUID);
  CAMPO(D3DKMT_OPENADAPTERFROMLUID, hAdapter);
  printf("KMTQAITYPE_NODEPERFDATA=%d\nKMTQAITYPE_ADAPTERPERFDATA=%d\n", (int)KMTQAITYPE_NODEPERFDATA, (int)KMTQAITYPE_ADAPTERPERFDATA);
  return 0;
}

