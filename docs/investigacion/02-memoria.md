# 02 · Memoria: presión real, culpables y por qué no «liberar RAM»

## Hallazgo principal

Los «limpiadores de RAM» (`EmptyWorkingSet`, `SetProcessWorkingSetSizeEx(-1,-1)`, purgar la lista standby) **no liberan
memoria comprometida**: pasan páginas a standby, que vuelven con fallos de página apenas el programa las usa. Baja el
número de «usada» y el equipo suele ponerse más lento. Lo único que libera memoria es que el programa la suelte
(cerrar pestañas o documentos) o terminarlo.

- Russinovich, [«The Memory-Optimization Hoax»](https://www.tweakhound.com/BadTweaks_pdfback/The%20Memory-Optimization%20Hoax%20_%20IT%20Pro.pdf)
- Microsoft, [WPA reference set](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/wpa-reference-set) y
  [AskPerf: working set trimming](https://techcommunity.microsoft.com/blog/askperf/prf-memory-management-working-set-trimming/373758)

## Señales de presión (sin PDH)

| Señal | Cómo leerla | Qué indica |
|---|---|---|
| Commit / límite | `GetPerformanceInfo` o `SystemPerformanceInformation` (clase 2) | Si llega al límite, las asignaciones fallan y las apps se cuelgan |
| Disponible | `GlobalMemoryStatusEx.ullAvailPhys` | Baja sola no es dañina (standby es caché) |
| Fallos duros/s | Δ `PageReadCount` del sistema [NV nombres] o suma de Δ `HardFaultCount` por proceso | **La señal de lentitud real** (thrashing) |
| Standby / modified | `SystemMemoryListInformation` (80) | Probablemente pide privilegio: opcional |
| Memoria comprimida | working set del proceso «Memory Compression» [NV] | Si crece rápido, hay presión |
| Notificación del sistema | `CreateMemoryResourceNotification(Low…)` | Llega tarde; sirve como «crítico» |

**Regla propuesta** (muestras de 2 s) [propuesta]:
- Presión: (commit ≥ 85 % del límite **o** disponible < max(5 % RAM, 500 MB)) **y** fallos duros sostenidos
  (> ~500 páginas/s, a calibrar) durante 3 muestras.
- Crítico: commit ≥ 95 % o notificación Low.
- Salida: commit < 80 % y fallos duros bajos durante 5 muestras.

## Campos por proceso (`SYSTEM_PROCESS_INFORMATION`, x64)

Confirmados en Geoff Chappell: `ImageName` 0x38, `UniqueProcessId` 0x50, `PageFaultCount` 0x80,
`PeakWorkingSetSize` 0x88, `WorkingSetSize` 0x90, `PagefileUsage` 0xB8, `PeakPagefileUsage` 0xC0,
`PrivatePageCount` 0xC8. Por alineación y phnt [NV]: `WorkingSetPrivateSize` 0x08, `HardFaultCount` 0x10,
`CycleTime` 0x18, `InheritedFromUniqueProcessId` 0x58.

- **Culpable:** mucho `PrivatePageCount` (commit privado) y creciendo; pendiente sostenida en 5–10 min → posible fuga.
- **Víctima:** `HardFaultCount` alto. Mostrar las dos columnas por separado.
- **Agrupar por app:** sumar el privado del árbol, nunca el working set (incluye páginas compartidas).

## Acciones, de menor a mayor riesgo

1. Prioridad de memoria a 2 (`SetProcessInformation(ProcessMemoryPriority)`, 1–5, normal 5). Reversible, la más segura.
2. Sugerir cerrar pestañas/documentos dentro del programa (lo que de verdad libera).
3. Recortar el working set, con aviso honesto de que no libera commit.
4. Pausar (sólo procesos sin ventana, con «Reanudar» visible). `NtSuspendProcess` no libera memoria de inmediato.
5. Cerrar, con confirmación, sólo procesos del propio usuario y fuera de la lista de exclusión.

## Permisos y exclusiones

- Sin elevar: procesos propios de integridad media con `TERMINATE`, `SUSPEND_RESUME`, `SET_QUOTA`, `SET_INFORMATION`.
  Elevados, servicios y otros usuarios: acceso denegado [NV detalle].
- PPL: se niegan `SET_INFORMATION`, `SET_QUOTA`, `VM_*`; PPL bloquea terminar incluso a un admin
  ([Elastic](https://www.elastic.co/cn/blog/protecting-windows-protected-processes)).
- Procesos críticos: si terminan, pantalla azul 0xEF
  ([MS Learn](https://learn.microsoft.com/en-sg/WINDOWS-HARDWARE/DRIVERS/debugger/bug-check-0xef--critical-process-died)).

## Cómo lo hacen otros

- **Resource Exhaustion Detector:** mira el commit, registra los 3 mayores consumidores (evento 2004) y no actúa
  ([TechNet](https://technet.microsoft.com/en-us/library/cc774731(v=ws.10))). A veces nombra víctimas, no causas.
- Task Manager, Process Explorer, Process Lasso (ProBalance, SmartTrim) [NV detalles].

## Trampas

- `PagefileUsage` y `PrivatePageCount` miden lo mismo: no sumarlos.
- El límite de commit sube si el pagefile es administrado por el sistema.
- No dejar handles `PROCESS_ALL_ACCESS` abiertos.
- Nunca culpar al proceso «Memory Compression»: crece por la presión de otros.

## Fuentes adicionales

- [Geoff Chappell, SYSTEM_PROCESS_INFORMATION](https://www.geoffchappell.com/studies/windows/km/ntoskrnl/api/ex/sysinfo/process.htm)
- [Process Hacker, memlists.c](https://processhacker.sourceforge.io/doc/memlists_8c_source.html)
- [CreateMemoryResourceNotification](https://learn.microsoft.com/en-us/windows/win32/api/memoryapi/nf-memoryapi-creatememoryresourcenotification)
- [MEMORY_PRIORITY_INFORMATION](https://learn.microsoft.com/windows/win32/api/processthreadsapi/ns-processthreadsapi-memory_priority_information)
- [Qlik, evento 2004](https://community.qlik.com/t5/Knowledge-Base/Windows-successfully-diagnosed-a-low-virtual-memory-condition/ta-p/1716938) (umbral 85 %, fuente no oficial)
