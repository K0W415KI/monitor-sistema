# 03 · Disco: métricas de rendimiento, análisis de espacio y limpieza

Objetivos: (a) métricas reales de rendimiento, no sólo S.M.A.R.T.; (b) decirle al usuario dónde está el espacio,
cuánto ocupa cada cosa y ofrecer limpiarlo (el usuario decide; lo borrado va a la Papelera cuando se puede).

## 1. Métricas de rendimiento

**Fuente principal: `IOCTL_DISK_PERFORMANCE`** sobre `\\.\PhysicalDriveN` abierto con acceso 0 (el IOCTL es
`FILE_ANY_ACCESS`, debería andar sin admin [NV en Win 10/11]). Layout x64 de `DISK_PERFORMANCE` (0x58 bytes):
`BytesRead` 0x00, `BytesWritten` 0x08, `ReadTime` 0x10, `WriteTime` 0x18, `IdleTime` 0x20, `ReadCount` 0x28,
`WriteCount` 0x2C, `QueueDepth` 0x30, `SplitCount` 0x34, `QueryTime` 0x38. Tiempos en 100 ns.

- `%Activo = 1 − ΔIdleTime/ΔQueryTime`
- `Latencia media = (ΔReadTime + ΔWriteTime) / (ΔReadCount + ΔWriteCount)`
- `MB/s = ΔBytes/Δt`, `IOPS = ΔCount/Δt`, `QueueDepth` instantáneo.

**Alternativa PDH** (sin admin): `\PhysicalDisk(*)\% Idle Time`, `Avg. Disk sec/Transfer`, `Current Disk Queue Length`…
con `PdhAddEnglishCounterW` (los nombres están localizados).

**Por proceso:** `ReadTransferCount` 0xE8, `WriteTransferCount` 0xF0, `OtherTransferCount` 0xF8 en
`SYSTEM_PROCESS_INFORMATION` [NV, confirmar con phnt] o `GetProcessIoCounters`. Ojo: incluyen red, pipes y dispositivos;
sirven para el ranking, no como cifra exacta de disco.

**Cuello de botella** si se sostiene 10–30 s: %Activo ≥ 90 %, latencia sobre el umbral y cola ≥ 2.

| Tipo | Bien | Advertencia | Crítico |
|---|---|---|---|
| HDD (guía Microsoft) | < 10 ms | 10–15 ms | > 25 ms |
| SATA SSD [propuesta] | < 1–2 ms | > 5 ms | > 10–20 ms |
| NVMe [propuesta] | < 0,5 ms | > 2 ms | > 10 ms |

Con transferencias grandes la latencia sube sin ser problema: cruzar con MB/s.

## 2. Análisis de espacio

- **Sin admin** (como TreeSize/WinDirStat): `GetFileInformationByHandleEx(FileIdExtdDirectoryInfo)` sobre cada
  directorio (tamaño lógico, asignado, FileId, atributos y tag de reparse en una pasada), un hilo por subárbol.
  Orden de 1–5 min para ~1 M de archivos [NV].
- **Con admin** (como WizTree): leer la MFT (`FSCTL_GET_NTFS_VOLUME_DATA` + registros `FILE`) o `FSCTL_ENUM_USN_DATA`.
  Segundos para millones de archivos. Sólo NTFS; si no hay admin, caer al modo lento.

**Para no contar mal:**
- No seguir reparse points/junctions (ciclos y doble conteo en los perfiles).
- Deduplicar hard links por `FileId` (WinSxS parece gigante si no).
- Mostrar tamaño lógico **y** tamaño en disco (comprimidos, sparse, CompactOS); lo que se recupera es el de disco.
- Archivos de OneDrive no descargados (`RECALL_ON_DATA_ACCESS`, `RECALL_ON_OPEN`, `OFFLINE`) ocupan ~0: nunca leerles el
  contenido (los descarga). Los descargados se liberan de forma reversible con «Liberar espacio»
  (`CfDehydratePlaceholder`).

## 3. Categorías recuperables (de mayor a menor tamaño típico)

| Categoría | Limpiar | Admin | Seguridad |
|---|---|---|---|
| Archivos grandes/viejos, Descargas, instaladores | Papelera, decide el usuario | No | Depende |
| Discos virtuales que no se achican (WSL `ext4.vhdx`, imágenes de contenedores) | Compactar, nunca borrar | Sí | Media |
| `Windows.old` | Storage Sense / cleanmgr | Sí | Irreversible |
| `hiberfil.sys` | `powercfg /h off` o `/type reduced` | Sí | Reversible |
| `pagefile.sys` | Sólo informar | — | — |
| WinSxS | `DISM /StartComponentCleanup` (no `/ResetBase` por defecto) | Sí | Segura |
| Cachés de desarrollo | Comando de cada herramienta | No | Alta |
| Papelera | `SHQueryRecycleBinW` / `SHEmptyRecycleBinW` | No | Irreversible: confirmar |
| `SoftwareDistribution\Download` | Parar `wuauserv` y borrar | Sí | Alta |
| Delivery Optimization | `Delete-DeliveryOptimizationCache` | Sí | Alta |
| `%TEMP%`, `C:\Windows\Temp` | Omitir en uso y < 24 h | No / Sí | Alta |
| Cachés de navegador | Con el navegador cerrado | No | Alta |
| Volcados y reportes (Minidump, CrashDumps, WER) | Borrar | Mixto | Alta |
| Caché de miniaturas | Handler de cleanmgr | No | Alta |
| Duplicados | Tamaño → hash parcial → hash completo; decide el usuario | No | Media |

Cachés de desarrollo: npm (`npm cache clean --force`), NuGet (`dotnet nuget locals all --clear`), Gradle (`~\.gradle\caches`),
Maven (`~\.m2\repository`), pip (`pip cache purge`), Flutter (`flutter pub cache clean`).

## 4. Storage Sense y cleanmgr

- Handlers de cleanmgr en `HKLM\...\Explorer\VolumeCaches\*` (COM `IEmptyVolumeCache`: `GetSpaceUsed`, `Purge`).
  Instanciarlos desde FFI es frágil [NV en la práctica].
- `cleanmgr /sageset:n` + `/sagerun:n` (la app puede escribir los `StateFlags`). cleanmgr va hacia la deprecación [NV].
- Storage Sense no tiene API pública: sólo `ms-settings:storagesense`.

## 5. Borrado seguro

- `IFileOperation` con `FOFX_RECYCLEONDELETE | FOF_ALLOWUNDO | FOF_WANTNUKEWARNING`.
- Con `SHFileOperationW`: rutas completas (si no, `FOF_ALLOWUNDO` se ignora), `pFrom` con doble nulo, sin `\\?\`.
- Lo que no entra en la Papelera se borra para siempre: mostrar la advertencia.
- Archivos en uso: omitir y reportar. Nunca matar procesos para borrar.
- Tareas de usuario sin elevar; las de sistema en un proceso auxiliar elevado. Siempre vista previa con lista y total.

## Fuentes

- [IOCTL_DISK_PERFORMANCE](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ni-winioctl-ioctl_disk_performance) · [DISK_PERFORMANCE](https://learn.microsoft.com/windows/win32/api/winioctl/ns-winioctl-disk_performance) · [ntdoc](https://ntdoc.m417z.com/ioctl_disk_performance)
- [Measuring disk latency with Perfmon](https://learn.microsoft.com/en-us/archive/blogs/askcore/measuring-disk-latency-with-windows-performance-monitor-perfmon)
- [How to talk to SAN administrators about disk performance](https://learn.microsoft.com/en-us/archive/blogs/technet/mspfe/how-to-talk-to-san-administrators-about-disk-performance-issues)
- [Troubleshoot SQL I/O performance](https://learn.microsoft.com/en-us/troubleshoot/sql/database-engine/performance/troubleshoot-sql-io-performance)
- [WizTree](https://diskanalyzer.com/download) · [ghacks sobre WizTree 4](https://www.ghacks.net/2021/06/18/disk-space-analyzer-wiztree-4-00-has-been-released/)
- [SHFILEOPSTRUCTW](https://learn.microsoft.com/en-us/windows/win32/api/shellapi/ns-shellapi-shfileopstructw)
- [Disk Cleanup](https://learn.microsoft.com/en-us/windows/win32/lwef/disk-cleanup) · [emptyvc.h](https://learn.microsoft.com/en-us/windows/win32/api/emptyvc) · [cleanmgr](https://learn.microsoft.com/windows-server/administration/windows-commands/cleanmgr) · [Automating Disk Cleanup](https://learn.microsoft.com/en-us/troubleshoot/windows-server/backup-and-storage/automating-disk-cleanup-tool)
