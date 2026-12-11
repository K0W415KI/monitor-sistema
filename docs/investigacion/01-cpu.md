# 01 · CPU: detección de sobrecarga y acciones

**Problema del usuario:** cuando la carga sube, el procesador calienta, la batería dura menos y al llegar al tope el
equipo deja de responder. La app tiene que detectarlo (también minimizada) y ofrecer acciones; el usuario elige.

## Hallazgo principal

Bajar la prioridad **no enfría**: la CPU sigue al 100 % y sólo cambia a quién atiende primero. Lo que baja temperatura
y consumo es **EcoQoS** (modo eficiencia), un **tope de CPU** con Job objects, **menos núcleos** o **pausar** el proceso.

> **Sin confirmar (2026-12-10).** Que EcoQoS baje la temperatura y el consumo sale de lo que publica Microsoft. La medición propia
> no lo comprobó: ninguna repetición fue válida y, a título orientativo, la potencia y los grados casi no cambiaron
> ([decisiones](../decisiones.md), versión 2.1.0). El tope de CPU y la reducción de núcleos no se midieron. De la pausa se
> comprobó que el programa deja de usar CPU, no cuánto baja la temperatura. Por eso la interfaz dice qué hace cada acción y no
> promete un resultado.

## Detección (cada 2 s, también en segundo plano) [propuesta]

1. Por proceso: `ΔCPU = Δ(KernelTime + UserTime)` sobre el intervalo real (`QueryPerformanceCounter`).
   - `cores = ΔCPU / Δt` (núcleos equivalentes; detecta un hilo que llena un núcleo).
   - `share = cores / núcleos_lógicos`.
   - Identidad del proceso: `pid + CreateTime` (los PID se reutilizan).
2. Suavizado EWMA `α = 1 − e^(−Δt/τ)`: τ ≈ 20 s para el total, ≈ 30 s por proceso.
3. **Entrar en sobrecarga** si: EWMA total ≥ 85 % durante 30 s, o temperatura ≥ TjMax − 10 °C durante 20 s, o freno
   térmico / PL1 en ≥ 50 % de las muestras de 30 s. Con batería, umbrales ~10 puntos más bajos.
4. **Salir** con EWMA < 70 % y sin freno durante 30 s (histéresis).
5. Culpables: apps (procesos agrupados) con EWMA de `cores` ≥ 0,8 o `share` ≥ 15 %. Máximo 3.
6. Un aviso por episodio; si se descarta, no repetir para esa app en ~10 min.

**Referencia:** ProBalance de Process Lasso baja temporalmente a Below Normal cuando total y proceso superan umbrales
durante un tiempo, y nunca toca la app en primer plano ([Bitsum](https://bitsum.com/apps/process-lasso/docs/algorithms/probalance/)).
Sus valores por defecto no están publicados [NV].

## Primer plano y agrupación

- Primer plano: `GetForegroundWindow` → `GetWindowThreadProcessId`. Las apps UWP viven en `ApplicationFrameHost.exe`;
  hay que buscar la ventana hija de otro PID [NV en Windows 11].
- Árbol: `InheritedFromUniqueProcessId` (padre). Aceptar el vínculo sólo si el padre se creó antes que el hijo.
- Mostrar el navegador como una sola app, sumando todos sus procesos.

## Acciones, de menor a mayor riesgo

| Acción | API / permiso | Reversible | Efecto |
|---|---|---|---|
| EcoQoS | `SetProcessInformation(ProcessPowerThrottling, EXECUTION_SPEED)` · `PROCESS_SET_INFORMATION` | Sí (`ControlMask = 0`) | Baja frecuencia / núcleos eficientes. Según Microsoft, menos energía; sin confirmar acá. Eco en Win 11; LowQoS en Win 10 |
| Modo eficiencia (como el Administrador de tareas) | EcoQoS + `SetPriorityClass(IDLE)` | Sí, guardando la clase previa | Windows lo bloquea en procesos del núcleo |
| Prioridad baja | `SetPriorityClass(BELOW_NORMAL / IDLE)` | Sí | Mejora respuesta, **no calor** |
| Tope de CPU | Job object con `JOBOBJECT_CPU_RATE_CONTROL_INFORMATION` (HARD_CAP) · `PROCESS_SET_QUOTA \| PROCESS_TERMINATE` | No se puede sacar del job; se «deshace» quitando el tope | Reduce calor de verdad. Jobs anidados desde Win 8; puede fallar con sandboxes [NV] |
| Afinidad / CPU sets | `SetProcessAffinityMask` / `SetProcessDefaultCpuSets` | Sí | Tosco; apps que calcularon hilos al arrancar pueden andar mal |
| Pausar | `NtSuspendProcess` / `NtResumeProcess` (no documentadas) · `PROCESS_SUSPEND_RESUME` | Sí, si la app reanuda todo al salir | Riesgo de deadlocks; la ventana se ve «No responde». Nunca primer plano, explorer, dwm, audio |
| Cerrar | `WM_CLOSE` a sus ventanas, esperar ~5 s, luego `TerminateProcess` | No | Pierde datos sin guardar. Confirmación explícita |

## Nunca ofrecer acciones sobre

- Procesos críticos (`IsProcessCritical`): csrss, wininit, smss…
- Procesos protegidos/PPL (`ProcessProtectionLevelInfo` ≠ none), por ejemplo MsMpEng.
- PID 0 y 4, Registry, Memory Compression, lsass, services, svchost, dwm, explorer, audiodg, fontdrvhost, winlogon,
  sihost, ctfmon, la propia app, HWiNFO, procesos de otra sesión.
- Sin elevación sólo se tocan procesos del mismo usuario sin elevar: mostrar «requiere admin» en vez de un botón que falla.

## Efecto en temperatura y batería

Microsoft reporta con EcoQoS hasta 90 % menos de consumo de CPU y menos de la mitad de energía para el mismo trabajo
(prueba propia, «up to»), y mejoras de respuesta de 14–76 % con el modo eficiencia bajo carga sintética. En la
medición propia no se pudo confirmar (ver la nota del principio).

## Trampas

- Minimizada, Windows baja la QoS de la propia app: subirla a `ABOVE_NORMAL` para que siga muestreando [propuesta].
- Guardar y restaurar el estado original (prioridad, QoS, afinidad).
- Revalidar `pid + CreateTime` justo antes de actuar.

## Fuentes

- [SetProcessInformation](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-setprocessinformation)
- [Quality of Service](https://learn.microsoft.com/en-us/windows/win32/procthread/quality-of-service)
- [Reduce process interference with Task Manager Efficiency Mode](https://devblogs.microsoft.com/performance-diagnostics/reduce-process-interference-with-task-manager-efficiency-mode/)
- [Introducing EcoQoS](https://devblogs.microsoft.com/performance-diagnostics/introducing-ecoqos/)
- [JOBOBJECT_CPU_RATE_CONTROL_INFORMATION](https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-jobobject_cpu_rate_control_information)
- [AssignProcessToJobObject](https://learn.microsoft.com/en-us/windows/win32/api/jobapi2/nf-jobapi2-assignprocesstojobobject)
- [Process security and access rights](https://learn.microsoft.com/en-us/windows/win32/procthread/process-security-and-access-rights)
- [IsProcessCritical](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-isprocesscritical)
- [PROCESS_PROTECTION_LEVEL_INFORMATION](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/ns-processthreadsapi-process_protection_level_information)
- [SuspendThread](https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-suspendthread)
- [Priority boosts](https://learn.microsoft.com/en-us/windows/win32/procthread/priority-boosts)
- [ProBalance](https://bitsum.com/apps/process-lasso/docs/algorithms/probalance/) · [foro Bitsum](https://community.bitsum.com/forum/index.php?msg=29795)
