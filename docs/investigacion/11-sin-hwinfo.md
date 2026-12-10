# 11 · Dejar de depender de HWiNFO

Objetivo: leer los sensores con APIs de Windows, sin administrador y sin bibliotecas nativas de terceros. Saber qué se
pierde y qué haría falta para recuperar la temperatura del procesador. Las pruebas se hicieron sin administrador, en
modo de solo lectura, en un equipo Intel de 12.ª gen. con Windows 11, iGPU Intel y un disco NVMe.

## 1. Qué se reemplaza con APIs nativas (sin admin)

| Dato | Fuente nativa | Estado |
|---|---|---|
| Potencia de paquete del procesador | PDH `\Energy Meter(RAPL_Package0_PKG)\Power` (mW [NV]) o EMI (`IOCTL_EMI_GET_MEASUREMENT`, ΔpWh/Δt) | Verificado en Intel; AMD [NV] |
| Clock efectivo | `Processor Frequency × % Processor Performance / 100` (PDH) | Verificado. `CallNtPowerInformation` no sirve: queda fijo en la frecuencia base |
| «Freno» | `% Performance Limit` < 100 o `Performance Limit Flags` ≠ 0 | Verificado; significado de los bits [NV] |
| GPU: nombre, carga, memoria | DXGI `GetDesc1` + PDH `GPU Engine` (máximo por engine) + `GPU Adapter Memory` | Verificado. En iGPU Intel la memoria dedicada es 0: mostrar la compartida |
| GPU: clock | `D3DKMTQueryAdapterInfo(KMTQAITYPE_NODEPERFDATA)` | Verificado en iGPU Intel; acotar a `MaxFrequency` (hubo lecturas espurias) |
| GPU: temperatura, fan | `D3DKMT_ADAPTER_PERFDATA.Temperature` (0,1 °C) / `FanRPM` | iGPU Intel devuelve 0; dGPU [NV] |
| GPU: «potencia» | `D3DKMT_ADAPTER_PERFDATA.Power` = **décimas de %, no watts** | Parcial |
| Batería: desgaste, Wh, tasa, ciclos | `IOCTL_BATTERY_QUERY_INFORMATION` / `QUERY_STATUS`, abierto con `GENERIC_READ` | Verificado. Ciclos = 0 → «no informado» |
| NVMe: temperatura, umbrales, % usado, spare, TB, alertas | `IOCTL_STORAGE_QUERY_PROPERTY` (propiedades 50 y 52) con **handle de acceso 0** | Verificado. Con `GENERIC_READ` da acceso denegado |
| % actividad de disco | PDH `% Idle Time` o `IOCTL_DISK_PERFORMANCE` | Verificado |
| SATA: SMART | Pass-through: requiere admin. Sin admin, solo `MSFT_PhysicalDisk.HealthStatus` | Parcial; temperatura SATA [NV] |

**Sin reemplazo nativo:** temperatura del procesador por core y de paquete, PL1 (MSR 0x610 / MCHBAR 0x59A0), temperatura
del PCH, hotspot y watts de GPU dedicada, motivo real de throttling de GPU.

Detalles:

- Batería: el GUID de interfaz es `{72631e54-78a4-11d0-bcf7-00aa00b7b32a}`. Con un GUID mal copiado, la enumeración vuelve
  vacía sin error. WMI `BatteryStaticData` falla sin admin y es la única clase WMI que trae la capacidad de diseño: usar los IOCTL.
- NVMe: el health log no cambia rápido. Leerlo cada 10-60 s y la temperatura cada 2-5 s [propuesta]. Puede fallar detrás
  de Intel RST/VMD o con drivers de fabricante [NV].
- PDH en Windows en español: usar `PdhAddEnglishCounterW`.
- PL1: los usuarios de HWiNFO cuentan que el valor queda estático. Se puede quitar o mostrar el TDP nominal rotulado como tal.

## 2. La temperatura del procesador no tiene API de usuario

- Las zonas térmicas ACPI (`Thermal Zone Information`, `MSAcpi_ThermalZoneTemperature`) miden zonas, no cores. Dependen
  del firmware y la clase WMI pide admin. En el equipo de prueba no existen.
- EMI solo define energía (pWh). No hay temperatura en ETW, SRUM ni `Windows.Devices.Sensors` [NV].
- Hace falta código en ring 0: un driver propio o uno de terceros.

## 3. Driver propio: qué implica

### Registros

| CPU | Qué leer | Fórmula |
|---|---|---|
| Intel | MSR `0x19C` (por core), `0x1B1` (paquete), `0x1A2` (TjMax, bits 23:16); opcional `0x690` (motivos de límite) | `T = TjMax − bits[22:16]`; descartar si bit 31 = 0 |
| AMD Zen | SMN `0x59800` vía PCI config 0x60/0x64 (bus 0, dev 0, fn 0) | Tctl = `(reg >> 21) × 0,125`, −49 °C si bit 19 o `TJ_SEL = 11` |
| AMD Zen (CCD) | `0x59800 + base + 4·i`, base según familia y modelo (0x154 / 0x300 / 0x308 / 0x1F0) | `(reg & 0x7FF) × 0,125 − 49`, válido si bit 11 |

- Intel: fijar la afinidad del hilo en cada procesador lógico (`KeSetSystemGroupAffinityThread`) para leer 0x19C.
- AMD: el par índice/dato es global y compartido con otras herramientas. Serializar con el mutex del ecosistema
  (`Global\Access_PCI` [NV]).

### Lenguaje y contrato

- **C con WDK** (WDM legacy), compilado con la EWDK en CI. `windows-drivers-rs` todavía dice «not yet recommended for
  production». C# no puede compilar a `.sys`.
- Device object con `IoCreateDeviceSecure`, class GUID propio y `FILE_DEVICE_SECURE_OPEN`. SDDL: todo para SYSTEM y
  Administradores, lectura para Users [propuesta].
- Un IOCTL `METHOD_BUFFERED` + `FILE_READ_ACCESS` que devuelve una **estructura fija**. **Nunca** acepta direcciones MSR,
  SMN ni físicas del usuario: tabla `static const`, `__try/__except` en `__readmsr`, zero-fill y caché de 250 ms a 1 s.
- La app lo abre con `CreateFileW(GENERIC_READ)` + `DeviceIoControl` desde `dart:ffi`, sin elevarse.

### Firma, HVCI y lista de bloqueo

| Tema | Situación a diciembre de 2026 |
|---|---|
| Firma | Obligatoria por Microsoft (Partner Center). Attestation figura como «for testing purposes only»; WHCP exige HLK |
| Windows Driver Policy | En evaluación desde abril de 2026 (Windows 11 24H2/25H2/26H1). Solo nombra WHCP; **no menciona attestation** |
| Costos | EV obligatorio, incluso para registrarse; desde USD 359/año (EV «sole proprietor») + token o HSM. Estimado: USD 250-700/año [propuesta] |
| Registro | Entra ID, datos de empresa o D-U-N-S, contacto legal. No hay confirmación de que acepte personas físicas |
| No sirven | Azure Artifact Signing (no firma kernel), test-signing (apaga Secure Boot) |
| HVCI | Obligatorio desde 1607, activo por defecto en Windows 11: NX, sin W+X, alineación 0x1000. `verifier /flags 0x02000000` |
| Lista de bloqueo | Activa por defecto desde 22H2. WinRing0 cayó en 2025 (CVE-2020-14979) por exponer lectura y escritura arbitrarias |
| Reputación | Un driver nuevo arranca sin historial. A PawnIO lo bloqueó un anticheat por compartir certificado con software de trampas |

### Instalación con Velopack

Los hooks de Velopack no muestran UI, no elevan y tienen timeouts de 15 a 30 s, así que no sirven para instalar un driver.

- La app ofrece «Habilitar temperatura del procesador» y lanza un helper con `runas`, manifiesto `requireAdministrator`
  y firma Authenticode.
- El helper copia el `.sys` a `%ProgramFiles%` (nunca a `%LocalAppData%`) y crea un servicio `SERVICE_KERNEL_DRIVER`.
- Actualización: la app compara la versión del protocolo IOCTL y, si el driver quedó viejo, pide volver a correr el helper.
- Desinstalación: un botón «Quitar driver» o un desinstalador propio.
- Si el usuario rechaza el UAC o el driver no carga, la temperatura aparece como «no disponible».

## 4. Alternativas

| Opción | °C por core/paquete | Admin | Veredicto |
|---|---|---|---|
| **PawnIO** + módulos IntelMSR / AMDFamily17 | Sí | Instalación sí; lectura probable [NV] | La mejor sin driver propio. LibreHardwareMonitor y FanControl lo usan sin empaquetarlo |
| WMI de fabricante (HP `HP_BIOSNumericSensor`, Dell `DCIM_NumericSensor`) | A veces | [NV] | Oportunista. Dell exige Dell Command \| Monitor |
| Zonas térmicas ACPI | No (zona) | WMI sí | Respaldo débil |
| EMI / Energy Meter | No | No | Ya se usa para potencia |
| Intel Power Gadget / PCM | Sí | Sí | Power Gadget discontinuado, con CVE sin parche |
| AMD Ryzen Master SDK | Sí | Sí | Driver con CVE, bloqueado por Memory Integrity |
| LHM como helper | Sí (vía PawnIO) | Sí | Suma .NET + PawnIO sin ventaja |

PawnIO sin cargar código nativo de terceros en el proceso:

- Detectarlo por su clave Uninstall o abriendo `\Device\PawnIO`, y hablarle por `DeviceIoControl` sin `PawnIOLib.dll`.
- Si falta, enlazar a pawnio.eu, como recomienda su autor.
- Igual hay que embeber el módulo (bytecode firmado, LGPL-2.1).
- La excepción GPL del driver cubre a los programas que solo usan IOCTL.

## 5. Recomendación por etapas [propuesta]

| Etapa | Qué | Se gana | Se pierde o cuesta |
|---|---|---|---|
| 1. Nativo puro | Todo lo de la sección 1. Temperatura del procesador, PL1 y PCH como «no disponible» | Sin dependencias, sin admin, sin blocklist. Salud NVMe más completa | °C del procesador, PL1 en vivo, PCH, hotspot y watts de dGPU, SMART de SATA |
| 2. Señales indirectas | «Presión térmica» = `% Performance Limit` + potencia de paquete + zona ACPI / WMI HP si existen | Recupera la alerta «se está frenando» | Sigue sin °C; hay que calibrar |
| 3. PawnIO opcional | Si está instalado, leer MSR/SMN por IOCTL (helper elevado o tarea programada); si no, enlace | °C reales en Intel y AMD sin firmar nada | Admin, módulo LGPL, riesgo de anticheats y de la Driver Policy [NV]. Reinterpreta «sin nativos de terceros» como «sin nativos *empaquetados*» |
| 4. Driver propio | WDM en C, un IOCTL de solo lectura, firmado vía Partner Center | °C sin terceros; la app lee sin elevarse | USD 250-700/año, EV, HVCI/HLK, riesgo de que attestation deje de valer, responsabilidad personal |

1 y 2 ya. 3 si se acepta la dependencia opcional. 4 solo si Microsoft aclara que attestation sigue siendo confiable bajo
la Driver Policy en enforcement.

**Pendiente de probar:** Energy Meter en Ryzen, `D3DKMT_ADAPTER_PERFDATA` en dGPU NVIDIA/AMD, NVMe detrás de VMD,
temperatura SATA con handle de acceso 0, ACL de `\Device\PawnIO` sin admin.

## 6. Verificación en otros equipos (1.S4)

Cada fila sale de `dart run tool/probar_sensores.dart` sin HWiNFO abierto. Sólo se anota el tipo de equipo, nunca el modelo ni datos que lo identifiquen (la herramienta sólo detecta HWiNFO y PawnIO;
nunca lanza nada). «Lector» es la mediana de `Lector.leer()` con la ventana visible (GPU Engine cada 2 ticks) y oculta
(GPU Engine cada 5 ticks); batería y cola del procesador se leen cada 5 ticks en los dos casos.

| Equipo | CPU | Energy Meter | % Performance Limit | Temp. GPU | NVMe (bus) | Temp. SATA | Resultado |
|---|---|---|---|---|---|---|---|
| Portátil Intel 12.ª gen. serie U, iGPU Intel, NVMe, Windows 11 | Intel 12.ª gen. (híbrida) | Sí | Sí | No (la iGPU Intel devuelve 0 en D3DKMT; el reloj tampoco) | Sí (`nvme`: temperatura y salud) | No aplica (sin disco SATA) | Bien. Sin zona térmica ACPI. Batería: capacidad de diseño y desgaste sí, ciclos «no informado». PawnIO no detectado. Lector (mediana de 10 lecturas, 4 corridas): oculta 12-15 ms, visible 13-18 ms |
| Ryzen (pendiente) | | | | | | | |
| dGPU NVIDIA / AMD (pendiente) | | | | | | | |
| SATA (pendiente) | | | | | | | |

## Fuentes

- Windows (APIs nativas): [Energy Meter Interface](https://learn.microsoft.com/en-us/windows-hardware/drivers/powermeter/energy-meter-interface),
  [D3DKMT_ADAPTER_PERFDATA](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/d3dkmthk/ns-d3dkmthk-_d3dkmt_adapter_perfdata),
  [KMTQUERYADAPTERINFOTYPE](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/d3dkmthk/ne-d3dkmthk-_kmtqueryadapterinfotype),
  [GPUs in the Task Manager](https://devblogs.microsoft.com/directx/gpus-in-the-task-manager/),
  [Windows Insider build 18963](https://blogs.windows.com/windows-insider/2019/08/16/announcing-windows-10-insider-preview-build-18963/),
  [BATTERY_INFORMATION](https://learn.microsoft.com/en-us/windows/win32/power/battery-information-str),
  [Working with NVMe drives](https://learn.microsoft.com/en-us/windows/win32/fileio/working-with-nvme-devices),
  [IOCTL_STORAGE_QUERY_PROPERTY](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ni-winioctl-ioctl_storage_query_property),
  [Get-StorageReliabilityCounter](https://learn.microsoft.com/en-us/powershell/module/storage/get-storagereliabilitycounter),
  [IOCTL_THERMAL_READ_TEMPERATURE](https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/ioctl-thermal-read-temperature)
- Registros: [Linux msr-index.h](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/include/asm/msr-index.h),
  [coretemp.c](https://raw.githubusercontent.com/torvalds/linux/master/drivers/hwmon/coretemp.c),
  [k10temp.c](https://raw.githubusercontent.com/torvalds/linux/master/drivers/hwmon/k10temp.c),
  [amd_node.c](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/kernel/amd_node.c),
  [LHM Amd17Cpu.cs](https://raw.githubusercontent.com/LibreHardwareMonitor/LibreHardwareMonitor/master/LibreHardwareMonitorLib/Hardware/Cpu/Amd17Cpu.cs),
  [Intel 12th Gen Datasheet Vol. 2 (PL1)](https://edc.intel.com/content/www/it/it/design/publications/12th-generation-core-processor-datasheet-volume-2-of-2/package-power-limit-package-rapl-limit-0-0-0-mchbar-pcu-offset-59a0),
  [HWiNFO forum: PL1/PL2](https://www.hwinfo.com/forum/threads/live-reading-pl1-2.8593)
- Driver: [windows-drivers-rs](https://github.com/microsoft/windows-drivers-rs),
  [KeSetSystemGroupAffinityThread](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/wdm/nf-wdm-kesetsystemgroupaffinitythread),
  [WdmlibIoCreateDeviceSecure](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/wdmsec/nf-wdmsec-wdmlibiocreatedevicesecure),
  [Driver Compatibility with HVCI](https://learn.microsoft.com/en-us/windows-hardware/test/hlk/testref/driver-compatibility-with-device-guard)
- Firma y políticas: [Driver Signing Options](https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/driver-signing-offerings),
  [Attestation sign](https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/code-signing-attestation),
  [Register for the Hardware Developer Program](https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/hardware-program-register),
  [Driver Code Signing Requirements](https://learn.microsoft.com/en-us/windows-hardware/drivers/dashboard/code-signing-reqs),
  [Removing trust for the cross-signed driver program](https://techcommunity.microsoft.com/blog/windows-itpro-blog/advancing-windows-driver-security-removing-trust-for-the-cross-signed-driver-pro/4504818),
  [The Windows Driver Policy](https://support.microsoft.com/en-US/Windows/Hardware/Drivers/the-windows-driver-policy),
  [Q&A: attestation en instalador propio](https://learn.microsoft.com/en-us/answers/questions/6086134/can-an-attestation-signed-driver-be-shipped-to-cus),
  [Artifact Signing FAQ](https://learn.microsoft.com/en-us/azure/artifact-signing/faq),
  [SSL.com EV Sole Proprietor](https://www.ssl.com/products/software-integrity/code-signing/ev-sole-proprietor/),
  [Driver block rules](https://learn.microsoft.com/en-us/windows/security/application-security/application-control/app-control-for-business/design/microsoft-recommended-driver-block-rules),
  [Defender: VulnerableDriver WinRing0](https://support.microsoft.com/en-us/windows/security/threat-malware-protection/microsoft-defender-antivirus-alert-vulnerabledriver-winnt-winring0)
- Instalación: [Velopack Hooks](https://docs.velopack.io/integrating/hooks)
- Alternativas: [pawnio.eu](https://pawnio.eu/), [namazso/PawnIO](https://github.com/namazso/PawnIO),
  [PawnIO.Modules](https://github.com/namazso/PawnIO.Modules),
  [Using PawnIO Modules](https://github.com/namazso/PawnIO.Modules/wiki/Using-PawnIO-Modules),
  [PawnIO.Setup issue #1](https://github.com/namazso/PawnIO.Setup/issues/1),
  [LHM PR #1857](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor/pull/1857),
  [hp-wmi-sensors](https://kernel.org/doc/html/v6.19/hwmon/hp-wmi-sensors.html),
  [Dell Community: DCIM_NumericSensor](https://www.dell.com/community/Systems-Management-General/CPU-Temperature-of-Dell-PC/td-p/4200279),
  [Intel Power Gadget discontinuado](https://www.intel.com/content/www/us/en/support/articles/000094462.html),
  [INTEL-SA-01037](https://intel.com/content/www/us/en/security-center/advisory/intel-sa-01037.html),
  [AMD Ryzen Master Monitoring SDK](https://www.amd.com/en/developer/ryzen-master-monitoring-sdk.html),
  [AMD-SB-9020](https://www.amd.com/en/resources/product-security/bulletin/amd-sb-9020.html)
