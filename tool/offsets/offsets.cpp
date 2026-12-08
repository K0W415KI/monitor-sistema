// Imprime tamaños y desplazamientos de estructuras de Windows contra el SDK instalado.
// Cada tarea nativa agrega sus estructuras al final. Salida: ESTRUCTURA.campo=offset y ESTRUCTURA.sizeof=n.
#include <windows.h>
#include <pdh.h>
#include <winioctl.h>
#include <ntddstor.h>
#include <batclass.h>
#include <setupapi.h>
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

  // Tarea 3: batería, almacenamiento y SetupDi
  TAM(BATTERY_INFORMATION);
  CAMPO(BATTERY_INFORMATION, Capabilities);
  CAMPO(BATTERY_INFORMATION, DesignedCapacity);
  CAMPO(BATTERY_INFORMATION, FullChargedCapacity);
  CAMPO(BATTERY_INFORMATION, CycleCount);
  TAM(BATTERY_STATUS);
  CAMPO(BATTERY_STATUS, Capacity);
  CAMPO(BATTERY_STATUS, Rate);
  TAM(BATTERY_QUERY_INFORMATION);
  CAMPO(BATTERY_QUERY_INFORMATION, InformationLevel);
  CAMPO(BATTERY_QUERY_INFORMATION, AtRate);
  TAM(BATTERY_WAIT_STATUS);
  TAM(STORAGE_DEVICE_DESCRIPTOR);
  CAMPO(STORAGE_DEVICE_DESCRIPTOR, VendorIdOffset);
  CAMPO(STORAGE_DEVICE_DESCRIPTOR, ProductIdOffset);
  CAMPO(STORAGE_DEVICE_DESCRIPTOR, BusType);
  TAM(STORAGE_PROPERTY_QUERY);
  CAMPO(STORAGE_PROPERTY_QUERY, QueryType);
  CAMPO(STORAGE_PROPERTY_QUERY, AdditionalParameters);
  TAM(STORAGE_PROTOCOL_SPECIFIC_DATA);
  CAMPO(STORAGE_PROTOCOL_SPECIFIC_DATA, DataType);
  CAMPO(STORAGE_PROTOCOL_SPECIFIC_DATA, ProtocolDataRequestValue);
  CAMPO(STORAGE_PROTOCOL_SPECIFIC_DATA, ProtocolDataRequestSubValue);
  CAMPO(STORAGE_PROTOCOL_SPECIFIC_DATA, ProtocolDataOffset);
  CAMPO(STORAGE_PROTOCOL_SPECIFIC_DATA, ProtocolDataLength);
  TAM(STORAGE_PROTOCOL_DATA_DESCRIPTOR);
  CAMPO(STORAGE_PROTOCOL_DATA_DESCRIPTOR, ProtocolSpecificData);
  TAM(STORAGE_TEMPERATURE_DATA_DESCRIPTOR);
  CAMPO(STORAGE_TEMPERATURE_DATA_DESCRIPTOR, InfoCount);
  CAMPO(STORAGE_TEMPERATURE_DATA_DESCRIPTOR, TemperatureInfo);
  TAM(STORAGE_TEMPERATURE_INFO);
  CAMPO(STORAGE_TEMPERATURE_INFO, Temperature);
  TAM(DISK_PERFORMANCE);
  CAMPO(DISK_PERFORMANCE, BytesWritten);
  CAMPO(DISK_PERFORMANCE, ReadTime);
  CAMPO(DISK_PERFORMANCE, WriteTime);
  CAMPO(DISK_PERFORMANCE, IdleTime);
  CAMPO(DISK_PERFORMANCE, ReadCount);
  CAMPO(DISK_PERFORMANCE, WriteCount);
  CAMPO(DISK_PERFORMANCE, QueueDepth);
  CAMPO(DISK_PERFORMANCE, QueryTime);
  TAM(STORAGE_DEVICE_NUMBER);
  CAMPO(STORAGE_DEVICE_NUMBER, DeviceNumber);
  TAM(SP_DEVICE_INTERFACE_DATA);
  CAMPO(SP_DEVICE_INTERFACE_DATA, InterfaceClassGuid);
  CAMPO(SP_DEVICE_INTERFACE_DATA, Flags);
  TAM(SP_DEVICE_INTERFACE_DETAIL_DATA_W);
  CAMPO(SP_DEVICE_INTERFACE_DETAIL_DATA_W, DevicePath);
  printf("IOCTL_BATTERY_QUERY_TAG=0x%lX\n", (unsigned long)IOCTL_BATTERY_QUERY_TAG);
  printf("IOCTL_BATTERY_QUERY_INFORMATION=0x%lX\n", (unsigned long)IOCTL_BATTERY_QUERY_INFORMATION);
  printf("IOCTL_BATTERY_QUERY_STATUS=0x%lX\n", (unsigned long)IOCTL_BATTERY_QUERY_STATUS);
  printf("IOCTL_STORAGE_GET_DEVICE_NUMBER=0x%lX\n", (unsigned long)IOCTL_STORAGE_GET_DEVICE_NUMBER);
  printf("IOCTL_STORAGE_QUERY_PROPERTY=0x%lX\n", (unsigned long)IOCTL_STORAGE_QUERY_PROPERTY);
  printf("IOCTL_DISK_PERFORMANCE=0x%lX\n", (unsigned long)IOCTL_DISK_PERFORMANCE);
  printf("StorageDeviceTemperatureProperty=%d\n", (int)StorageDeviceTemperatureProperty);
  printf("StorageDeviceProtocolSpecificProperty=%d\n", (int)StorageDeviceProtocolSpecificProperty);
  printf("BusTypeNvme=%d BusTypeSata=%d BusTypeRAID=%d BusTypeUsb=%d\n", (int)BusTypeNvme, (int)BusTypeSata, (int)BusTypeRAID, (int)BusTypeUsb);
  return 0;
}
