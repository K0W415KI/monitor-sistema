# Sensores sin HWiNFO e inteligencia (resto de la tanda 1) · Plan de implementación

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Terminar la tanda 1 para publicar la 2.0.0: leer los sensores con APIs de Windows sin administrador (HWiNFO
opcional y nunca abierto por la app, PawnIO opcional para los grados del procesador) y sumar las capas de inteligencia
1 a 6 (historial persistente, señales, líneas base, detección, culpables, proyecciones) detrás de la misma interfaz
`ProveedorIncidentes` que ya usa la ventana.

**Architecture:** El lector (isolate propio) suma fuentes nativas por `dart:ffi` (PDH en inglés, DXGI/D3DKMT, IOCTL de
batería y discos, procesos ampliados agrupados por app), calcula la presión térmica, escribe el historial en segmentos
diarios y manda una `Muestra` ampliada. En el isolate de la interfaz, `MotorInteligente implements ProveedorIncidentes`
compone `ReglasDePiso` (piso y respaldo mientras aprende) con señales derivadas, líneas base, CUSUM, culpables y
proyecciones; el trabajo pesado y la lectura de archivos van con `Isolate.run`. Los grados del procesador con PawnIO los
lee un helper propio (`monitor_sensores.exe`, C++ en el proyecto CMake del runner) que el usuario habilita desde Ajustes
y que publica los valores en memoria compartida de sólo lectura.

**Tech Stack:** Flutter para Windows (`C:\src\flutter\bin\flutter.bat`), Dart 3.14, `package:material_ui`, `dart:ffi`
+ `package:ffi` (ya están), `dart:io` (`ZLibCodec`, `HttpClient`), runner Win32 en C++17 con el Windows SDK. Sin
paquetes nuevos.

**Spec:** [docs/superpowers/specs/2026-12-08-interfaz-v2-design.md](../specs/2026-12-08-interfaz-v2-design.md) (§8:
modelo de incidentes y proyecciones), [backlog](../../backlog.md) tareas 1.S1–1.S5 y 1.8–1.19,
[decisiones](../../decisiones.md) («Sensores» y «Rumbo de la versión 2») e investigaciones
[01](../../investigacion/01-cpu.md), [02](../../investigacion/02-memoria.md), [03](../../investigacion/03-disco.md),
[06](../../investigacion/06-estadistica-streaming.md), [07](../../investigacion/07-proyeccion.md),
[08](../../investigacion/08-paginacion-y-planificacion.md), [09](../../investigacion/09-ranking-atribucion-aprendizaje.md),
[10](../../investigacion/10-almacenamiento-y-visualizacion.md), [11](../../investigacion/11-sin-hwinfo.md).

## Global Constraints

Se mantienen todas las del [plan de la tanda 1.A](2026-12-08-interfaz-y-bandeja.md) (textos, paleta, tipografía,
medidas, sin scroll, salida por el runner). Además:

- Sin paquetes Dart nuevos ni bibliotecas nativas de terceros empaquetadas. **Nada de PawnIO se empaqueta** (ni el
  driver, ni `PawnIOLib.dll`, ni los módulos `.bin`): se usa sólo si el usuario ya lo instaló (decisión «Sensores» 2).
- **La app nunca abre HWiNFO** ni pide UAC por su cuenta. Si HWiNFO está abierto con memoria compartida, se usan sólo
  sus grados del procesador (y por núcleo).
- Sin administrador por defecto. Lo único elevado es `monitor_sensores.exe --instalar/--quitar`, lanzado con `runas`
  cuando el usuario lo pide desde Ajustes; después corre por una tarea programada sin volver a pedir UAC.
- `PdhAddEnglishCounterW` para todo contador PDH (Windows en español). Discos y NVMe abiertos con **acceso 0**; batería
  con `GENERIC_READ`; nunca `GENERIC_READ` sobre `\\.\PhysicalDriveN`.
- Todo `dart:ffi` corre en el isolate del lector (o en `Isolate.run`), nunca en el de la interfaz. En el isolate de la
  interfaz no se leen ni escriben archivos salvo con `Isolate.run`.
- **Presupuesto:** `MotorInteligente.actualizar` < 1 ms por tick (p50, release) y la app completa < 0,5 % de CPU del
  total con la ventana oculta (`tool/medir_oculta.ps1`).
- **Privacidad:** nunca se leen ni guardan líneas de comando, títulos de ventana, usuario ni SID. De cada proceso se
  guarda nombre de imagen + hash FNV-1a de la ruta. Datos en `%LOCALAPPDATA%\MonitorDelSistema\historial` (se puede
  cambiar con la variable `MONITOR_DATOS`, sólo para pruebas).
- Todos los umbrales de detección y atribución viven en `lib/inteligencia/umbrales.dart` (`abstract final class U`), con el comentario
  `[propuesta]` donde la investigación lo marca; la calibración (tarea 17) sólo edita ese archivo.
- El motor sólo usa campos de la `Muestra` que el historial crudo guarda (así el replay es determinista).
- Los scripts de `tool/` nunca lanzan HWiNFO ni la app instalada: `USERPROFILE` y `MONITOR_DATOS` en una carpeta
  temporal, no arrancan si hay una ventana de la app y restauran el registro que tocan.
- Estructuras nativas: offsets copiados de los headers del Windows SDK instalado con `tool/offsets.ps1` (tarea 1), nunca
  de memoria. Los marcados [verificar] en este plan se confirman con esa herramienta o con la fuente citada.
- Números de la investigación marcados [NV] o [propuesta] se usan tal cual como valor inicial; no se inventan otros.
- No se corre `tool/publicar.ps1`: publicar necesita el OK explícito del dueño en ese momento (pedido por la PM, según la
  regla de aprobaciones).

## Review Focus

1. **Equipo sin ningún sensor extra** (escritorio AMD sin Energy Meter, máquina virtual sin `% Performance Limit`, sin
   batería, sin PawnIO ni HWiNFO): nada lanza excepciones, las tarjetas dicen qué falta y la presión térmica cae a
   «normal» → test con `FuentePdh` vacía en la tarea 1 y con todos los sensores `null` en las tareas 5 y 6.
2. **Suspensión, hibernación o cambio de hora** (un tick con Δt de horas): se marca un hueco en el historial, no se
   dispara CUSUM ni aparece una tendencia plana → tests en las tareas 10 y 13.
3. **Corte de luz con el historial a medio escribir o archivo de otra versión de esquema:** la app arranca, corta en el
   último registro con CRC válido y sigue → test en la tarea 9.
4. **Compilación con miles de procesos cortos y PID reutilizados:** identidad `pid + CreateTime`, sin deltas negativos,
   memoria del agrupador acotada → test en la tarea 4.
5. **Disco detrás de Intel VMD/RST, unidades sin disco físico o varias letras en un disco:** la lista de discos sale
   igual, la salud queda «sin datos» sin romper → test en la tarea 3 y verificación en la tarea 5.

---

## Estructura de archivos

| Archivo | Responsabilidad |
|---|---|
| `lib/sensores/pdh.dart` (nuevo) | Consulta PDH con nombres en inglés: procesador, cola, paginación, Energy Meter, zonas térmicas. |
| `lib/sensores/gpu.dart` (nuevo) | Adaptadores DXGI, carga y memoria por PDH, reloj/temperatura/ventilador por D3DKMT. |
| `lib/sensores/dispositivos.dart` (nuevo) | `CreateFileW`/`DeviceIoControl`/SetupDi compartidos. |
| `lib/sensores/bateria.dart` (nuevo) | `IOCTL_BATTERY_*`. |
| `lib/sensores/discos.dart` (nuevo) | Disco físico por letra, modelo y bus, salud NVMe, `IOCTL_DISK_PERFORMANCE`. |
| `lib/sensores/apps.dart` (nuevo) | `Agrupador`: identidad de procesos, árbol, apps, top-K y eventos de procesos cortos. |
| `lib/sensores/presion.dart` (nuevo) | `EvaluadorPresion` (presión térmica sin grados). |
| `lib/sensores/pawnio.dart` (nuevo) | Estado de PawnIO, lectura de la memoria compartida del helper, activar/quitar. |
| `lib/nativo.dart` | Procesos con campos ampliados, ruta de imagen, primer plano, inactividad, pantalla completa, SHA-256. |
| `lib/lector.dart` | Integra las fuentes; HWiNFO sólo para grados; escribe el historial. |
| `lib/modelo.dart` | `Muestra` ampliada, `App`, `EventoProc`, `Contexto`, `FuenteTemp`. |
| `lib/historial/codec.dart` (nuevo) | Varint, zigzag, delta, CRC32, bloque columnar + zlib. |
| `lib/historial/segmentos.dart` (nuevo) | Registros `[len][tipo][payload][crc]`, escritura en lote, recorte al último válido. |
| `lib/historial/rollups.dart` (nuevo) | `Cubeta` y `Rollup` (1 min, 1 h) con huecos. |
| `lib/historial/almacen.dart` (nuevo) | Carpeta, niveles, retención, lectura de series para la interfaz y el motor. |
| `lib/historial/exportar.dart` (nuevo) | Exportar a CSV y borrar todo. |
| `lib/inteligencia/umbrales.dart` (nuevo) | Clase `U` con todas las constantes. |
| `lib/inteligencia/estadistica.dart` (nuevo) | `EwmaRobusta`, `DDSketch`, `hampel`, `theilSen`, `mannKendall`. |
| `lib/inteligencia/senales.dart` (nuevo) | Señales derivadas por tick. |
| `lib/inteligencia/lineas_base.dart` (nuevo) | Líneas base por contexto y franja, «aprendiendo», persistencia. |
| `lib/inteligencia/deteccion.dart` (nuevo) | `Cusum`, `Histeresis`, `Detector` por serie, presión de memoria. |
| `lib/inteligencia/culpables.dart`, `cargas_conocidas.dart` (nuevos) | Ranking, culpable/víctima, explicación, confianza. |
| `lib/inteligencia/pronostico.dart` (nuevo) | `EtsAmortiguado`, `Aci`, `Rls`. |
| `lib/inteligencia/proyecciones.dart` (nuevo) | Disco, commit, fugas, térmica, SSD, batería → `Proyeccion`. |
| `lib/inteligencia/autoevaluacion.dart` (nuevo) | Backtest nocturno: MASE, pinball, cobertura. |
| `lib/inteligencia/motor.dart` (nuevo) | `MotorInteligente implements ProveedorIncidentes, TendenciasApps`. |
| `lib/inteligencia/replay.dart` (nuevo) | Muestras desde el historial crudo, inyecciones y métricas por evento. |
| `lib/incidentes.dart`, `lib/reglas.dart`, `lib/simulacion.dart`, `lib/estado.dart` | `TendenciasApps`; freno sin grados; proveedor por defecto = motor. |
| `lib/ui/resumen.dart`, `equipo.dart`, `disco.dart`, `historial.dart`, `ajustes.dart`, `rendimiento.dart`, `lib/textos.dart` | Datos nativos, presión térmica, períodos largos, Sensores y Privacidad en Ajustes. |
| `windows/runner/sensores/*` (nuevo) | Helper `monitor_sensores.exe` y `monitor_sensores_pruebas.exe`. |
| `windows/runner/CMakeLists.txt`, `windows/CMakeLists.txt` | Dos targets nuevos; sólo el helper se instala junto al exe. |
| `tool/offsets.ps1`, `tool/offsets/offsets.cpp` (nuevos) | Imprime `sizeof`/`offsetof` de las estructuras del SDK. |
| `tool/probar_sensores.dart`, `tool/replay.dart`, `tool/medir_motor.dart` (nuevos) | Sondeo de sensores, replay/calibración, costo por tick. |
| `tool/publicar.ps1`, `empaquetado/HWiNFO64.INI` | Deja de empaquetar HWiNFO (se borra el INI). |
| `test/sensores/`, `test/historial/`, `test/inteligencia/` (nuevos) | Un archivo de test por archivo de `lib/` con lógica. |

Comandos: `C:\src\flutter\bin\flutter.bat test <ruta>`, `flutter.bat analyze --no-fatal-infos`,
`flutter.bat build windows --release`. Los tests que llaman a Windows de verdad llevan `@Tags(['nativo'])` y deben
pasar en esta máquina (Intel 12.ª gen., iGPU Intel, NVMe, sin PawnIO).

Orden y dependencias: 1 primero (trae `tool/offsets.ps1`); 2, 3 y 4 dependen sólo de 1 y se pueden hacer en paralelo; 5 depende de 1–4; 6 de 5; 7 es
independiente; 8 depende de 5 y 7; 9 es independiente; 10 de 5 y 9; 11–16 en orden, después de 10; 17 de 13–16;
18 de 10; 19 al final. **Tocan código nativo:** 1, 2, 3, 4, 7 y 8 (FFI o C++).

---

### Task 1: PDH en inglés y herramienta de offsets [nativo]

**Files:**
- Create: `lib/sensores/pdh.dart`, `tool/offsets.ps1`, `tool/offsets/offsets.cpp`
- Test: `test/sensores/pdh_test.dart`

**Interfaces:**
- Produces:
  - `tool/offsets.ps1`: busca `vcvars64.bat` con `vswhere`, compila `tool/offsets/offsets.cpp` con `cl /nologo /EHsc` contra el SDK instalado y lo corre. Imprime `ESTRUCTURA.campo=offset` y `ESTRUCTURA.sizeof=n`. En esta tarea trae `PDH_FMT_COUNTERVALUE` y `PDH_FMT_COUNTERVALUE_ITEM_W`; las tareas 2, 3, 4 y 8 agregan las suyas. Salida esperada hoy: `PDH_FMT_COUNTERVALUE.sizeof=16`.
  - `abstract interface class FuentePdh { void recolectar(); double? valor(String ruta); Map<String, double> instancias(String rutaComodin); void cerrar(); }`
  - `class Pdh implements FuentePdh { Pdh(List<String> rutas); }`: `PdhOpenQueryW` → `PdhAddEnglishCounterW` por ruta (si falla, la ruta queda ausente sin excepción) → `PdhCollectQueryData` → `PdhGetFormattedCounterValue(PDH_FMT_DOUBLE 0x200 | PDH_FMT_NOCAP100 0x8000)` o `PdhGetFormattedCounterArrayW` para `(*)`. Un valor con `CStatus` distinto de 0 es `null`.
  - `abstract final class RutasPdh` con: `perf = r'\Processor Information(_Total)\% Processor Performance'`, `frecuencia = r'\Processor Information(_Total)\Processor Frequency'`, `limite = r'\Processor Information(_Total)\% Performance Limit'`, `flags = r'\Processor Information(_Total)\Performance Limit Flags'`, `cola = r'\System\Processor Queue Length'`, `paginasLeidas = r'\Memory\Page Reads/sec'`, `transicion = r'\Memory\Transition Faults/sec'`, `energia = r'\Energy Meter(*)\Power'`, `zonas = r'\Thermal Zone Information(*)\Temperature'`; `todas` = la lista.
  - `class LecturaPdh { final double? perfPct, mhzBase, limiteRendPct, cola, paginasLeidasSeg, fallosTransicionSeg, potenciaCpuW, zonaTermicaC; final int? limiteFlags; double? get mhzEfectivo; }` (`mhzBase × perfPct / 100`).
  - `LecturaPdh leerPdh(FuentePdh f)`: potencia = instancia que contiene `PKG` (`RAPL_Package0_PKG`) / 1000 (mW → W, [NV]: el paso 5 lo confirma); zona = máximo de las instancias en Kelvin − 273,15, ignorando ≤ 0.

- [ ] **Step 1: Tests que fallan**

```dart
test('mapea rutas y calcula el clock efectivo', () {
  final f = _FalsaPdh({RutasPdh.perf: 120, RutasPdh.frecuencia: 2500, RutasPdh.limite: 64, RutasPdh.flags: 2},
      {RutasPdh.energia: {'RAPL_Package0_PKG': 9400, 'RAPL_Package0_PP0': 7000}, RutasPdh.zonas: {r'\_TZ.TZ00': 320.15}});
  final l = leerPdh(f);
  expect(l.mhzEfectivo, 3000); expect(l.limiteRendPct, 64); expect(l.limiteFlags, 2);
  expect(l.potenciaCpuW, closeTo(9.4, 1e-9)); expect(l.zonaTermicaC, closeTo(47, 1e-9));
});
test('contadores ausentes dan null, no excepción', () {
  final l = leerPdh(_FalsaPdh({}, {}));
  expect([l.perfPct, l.mhzEfectivo, l.potenciaCpuW, l.zonaTermicaC, l.cola], everyElement(isNull));
});
test('Pdh real con Windows en español', () { // @Tags(['nativo'])
  final p = Pdh(RutasPdh.todas)..recolectar();
  sleep(const Duration(seconds: 1)); p.recolectar();
  expect(p.valor(RutasPdh.perf), greaterThan(0)); expect(p.valor(r'\No\Existe'), isNull); p.cerrar();
});
```

- [ ] **Step 2:** `flutter.bat test test/sensores/pdh_test.dart` → FAIL (no existe `pdh.dart`).
- [ ] **Step 3:** Implementar. Buffers reservados una vez por consulta (sin basura por tick). `PdhGetFormattedCounterArrayW` se llama dos veces (tamaño y datos).
- [ ] **Step 4:** Mismo comando → PASS.
- [ ] **Step 5: Unidad de Energy Meter:** `dart run` un script de una línea que imprima `potenciaCpuW` con el equipo en reposo y con carga (`Start-Job { while($true){} }` × núcleos durante 20 s). Esperado: 1–15 W en reposo, más de 15 W con carga en esta notebook. Si da miles, el contador está en mW y la división es correcta; si da < 0,1, quitar la división y anotarlo en la investigación 11.
- [ ] **Step 6:** `git commit -m "feat: lectura PDH con nombres en inglés (procesador, memoria, energía)"`

### Task 2: GPU nativa (DXGI, PDH y D3DKMT) [nativo]

**Files:**
- Create: `lib/sensores/gpu.dart`
- Modify: `tool/offsets/offsets.cpp` (estructuras de esta tarea)
- Test: `test/sensores/gpu_test.dart`

**Interfaces:**
- Consumes: `FuentePdh` y `tool/offsets.ps1` (tarea 1).
- Produces:
  - `d3dkmthk.h` para `offsets.cpp`: ubicarlo con `Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\Include' -Recurse -Filter d3dkmthk.h`.
  - `class GpuLeida { final String nombre; final bool integrada; final double? cargaPct, memUsadaMB, memTotalMB, mhz, tempC, ventiladorRpm; }`
  - `class LectorGpu { LectorGpu(FuentePdh pdh); List<GpuLeida> leer({bool completo = true}); }` con `completo: false` reutiliza la última carga (la ventana oculta recolecta `GPU Engine` uno de cada 5 ticks).
  - Funciones puras: `({int luidAlto, int luidBajo, String tipo})? parsearInstanciaMotor(String instancia)` (formato `pid_1234_luid_0x00000000_0x0000D1F2_phys_0_eng_3_engtype_3D`); `double cargaPorAdaptador(Map<String, double> motores, int luidBajo)` = máximo, entre motores, de la suma de los procesos de ese motor; `double? acotarMhz(double mhz, double maxMhz)` (descarta si `mhz > maxMhz` o `maxMhz == 0`); `({String nombre, int dedicadaMB, int luidBajo, bool software}) parsearDxgiDesc1(Uint8List b)` sobre `DXGI_ADAPTER_DESC1` (312 bytes: `Description` 0, `DedicatedVideoMemory` 272, `AdapterLuid` 296, `Flags` 304 [verificar]).
  - DXGI por vtable: `CreateDXGIFactory1`, `IDXGIFactory1::EnumAdapters1` (índice 12), `IDXGIAdapter1::GetDesc1` (índice 10), `Release` (2). Se omiten los adaptadores con `DXGI_ADAPTER_FLAG_SOFTWARE` (2). `integrada` si la memoria dedicada < 256 MB; entonces `memUsadaMB` y `memTotalMB` son los de la memoria compartida (`\GPU Adapter Memory(*)\Shared Usage`).
  - D3DKMT (gdi32): `D3DKMTOpenAdapterFromLuid`, `D3DKMTQueryAdapterInfo` con `KMTQAITYPE_NODEPERFDATA` (61) para el nodo 0 y `KMTQAITYPE_ADAPTERPERFDATA` (62) [verificar ambos en `d3dkmthk.h`]; `Temperature` en décimas de °C y `FanRPM`: 0 → `null`. `Power` no se usa (décimas de %, no watts).

- [ ] **Step 1: Tests que fallan:** `parsearInstanciaMotor` con una instancia real copiada de `typeperf -qx "GPU Engine"` devuelve luid y `3D`, y con texto basura `null`; `cargaPorAdaptador` con dos procesos en `3D` (20 + 30) y uno en `Copy` (70) da 70; `acotarMhz(9e9, 1450)` es `null` y `acotarMhz(1300, 1450)` es 1300; `parsearDxgiDesc1` sobre un buffer armado a mano da nombre y memoria; test `nativo`: `LectorGpu(Pdh(...)).leer()` devuelve al menos un adaptador con nombre no vacío y `cargaPct` entre 0 y 100.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; correr `pwsh -File tool/offsets.ps1` y confirmar los offsets de `DXGI_ADAPTER_DESC1`, `D3DKMT_ADAPTER_PERFDATA`, `D3DKMT_NODE_PERFDATA` y `D3DKMT_QUERYADAPTERINFO` antes de fijarlos como constantes. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: placa de video sin HWiNFO (DXGI, PDH y D3DKMT)"`

### Task 3: Batería, NVMe y rendimiento de disco por IOCTL [nativo]

**Files:**
- Create: `lib/sensores/dispositivos.dart`, `lib/sensores/bateria.dart`, `lib/sensores/discos.dart`
- Modify: `tool/offsets/offsets.cpp` (estructuras de esta tarea)
- Test: `test/sensores/bateria_test.dart`, `test/sensores/discos_test.dart`

**Interfaces:**
- Produces:
  - `dispositivos.dart`: `abstract interface class Dispositivos { int abrir(String ruta, {int acceso = 0}); Uint8List? ioctl(int h, int codigo, Uint8List entrada, int largoSalida); void cerrar(int h); }` y `class DispositivosWin implements Dispositivos` (`CreateFileW`, compartir lectura+escritura, `OPEN_EXISTING`; `abrir` devuelve -1 si falla, `ioctl` devuelve `null`); `List<String> interfacesDe(String guid)` (SetupDi `DIGCF_PRESENT | DIGCF_DEVICEINTERFACE`).
  - `bateria.dart`: `class BateriaLeida { final double? disenoWh, llenaWh, restanteWh, tasaW; final int? ciclos; final bool relativa; double? get desgastePct; }` (`tasaW` positiva cargando, negativa descargando; `ciclos == 0` → `null`, «no informado»; `relativa` si `Capabilities & 0x40000000`, y entonces no hay Wh). `BateriaLeida parsearBateria(Uint8List info36, Uint8List estado16)` (`DesignedCapacity` 12, `FullChargedCapacity` 16, `CycleCount` 32; `Capacity` 4, `Rate` 12; `Rate == 0x80000000` → `null`). `BateriaLeida? leerBateria()` con la interfaz `{72631e54-78a4-11d0-bcf7-00aa00b7b32a}` abierta con `GENERIC_READ`, `IOCTL_BATTERY_QUERY_TAG` 0x294040, `IOCTL_BATTERY_QUERY_INFORMATION` 0x294044 (nivel `BatteryInformation` = 0), `IOCTL_BATTERY_QUERY_STATUS` 0x29404C.
  - `discos.dart`:
    - `class SaludNvme { final double tempC; final int avisoCritico, reservaPct, reservaUmbral, usadoPct, horas, erroresMedio; final double leidoGB, escritoGB; bool get fallo; bool get adv; }` con `fallo = avisoCritico & 0x0D != 0` (reserva bajo umbral, fiabilidad degradada, sólo lectura) y `adv = avisoCritico & 0x12 != 0` (temperatura, respaldo volátil).
    - `SaludNvme parsearSaludNvme(Uint8List log512)`: temperatura u16 en bytes 1–2 en Kelvin − 273,15; reserva 3; umbral 4; usado 5; unidades leídas 32 y escritas 48 (u64 bajo × 512 000 bytes); horas 128; errores de medio 160.
    - `class ContadoresDisco { final int bytesLeidos, bytesEscritos, tLectura, tEscritura, tOcioso, lecturas, escrituras, cola, tConsulta; }` y `ContadoresDisco parsearDiskPerformance(Uint8List b88)` (layout de la investigación 03).
    - `class RendimientoDisco { final double activoPct, latenciaMs, leidoBps, escritoBps, iops; final int cola; }` y `RendimientoDisco? derivarRendimiento(ContadoresDisco a, ContadoresDisco b)` (fórmulas de la investigación 03; `null` si `ΔtConsulta <= 0`; latencia 0 si no hubo operaciones).
    - `class DiscoFisico { final int numero; final String modelo, bus; final List<String> letras; final SaludNvme? salud; final RendimientoDisco? rend; final double? tempC; }` (`bus`: `nvme` 17, `sata` 11, `raid` 8, `usb` 7, otro → `otro`).
    - `class LectorDiscos { LectorDiscos({Dispositivos io = const DispositivosWin(), List<String> Function() letras = unidadesFijas}); List<DiscoFisico> leer(DateTime ahora); }`: letra → disco con `IOCTL_STORAGE_GET_DEVICE_NUMBER` (0x2D1080) sobre `\\.\C:` con acceso 0; modelo y bus con `IOCTL_STORAGE_QUERY_PROPERTY` (0x2D1400) `StorageDeviceProperty`; salud NVMe con propiedad 50 (`ProtocolTypeNvme`, `NVMeDataTypeLogPage`, página 2, 512 bytes) cada 30 s (`const saludCada`); temperatura con propiedad 52 (`StorageDeviceTemperatureProperty`) cada 4 s (`const tempCada`; períodos de lectura de la investigación 11, no umbrales), también en SATA (si falla, `null`); `IOCTL_DISK_PERFORMANCE` (0x70020) por `\\.\PhysicalDriveN` con acceso 0 en cada tick. Un error en un disco deja `null` en ese dato y sigue con el resto.

- [ ] **Step 1: Tests que fallan**

```dart
test('batería con ciclos 0 y tasa desconocida', () {
  final b = parsearBateria(_info(diseno: 57000, llena: 51300, ciclos: 0), _estado(capacidad: 40000, tasa: 0x80000000));
  expect(b.disenoWh, 57); expect(b.desgastePct, closeTo(10, 1e-9)); expect(b.ciclos, isNull); expect(b.tasaW, isNull);
});
test('NVMe: 318 K, 3 % usado, aviso de temperatura', () {
  final s = parsearSaludNvme(_log(tempK: 318, reserva: 100, umbral: 10, usado: 3, escritas: 2000000, aviso: 0x02));
  expect(s.tempC, closeTo(44.85, 1e-9)); expect(s.usadoPct, 3); expect(s.escritoGB, closeTo(1024, 1e-9));
  expect(s.adv, isTrue); expect(s.fallo, isFalse);
});
test('rendimiento entre dos lecturas', () {
  final r = derivarRendimiento(_cont(ocioso: 0, consulta: 0), _cont(ocioso: 4e6, consulta: 1e7, lectura: 2e5, lecturas: 100, bytesLeidos: 50 << 20))!;
  expect(r.activoPct, closeTo(60, 1e-9)); expect(r.latenciaMs, closeTo(0.2, 1e-9));
});
test('disco detrás de VMD: la consulta NVMe falla y sólo ese dato queda null', () {
  final l = LectorDiscos(io: _FalsoIo(discos: 2, fallaNvmeEn: {1}, bus: {0: 17, 1: 8}), letras: () => ['C', 'D']);
  final d = l.leer(DateTime(2026, 12, 8));
  expect(d, hasLength(2)); expect(d[0].salud, isNotNull); expect(d[1].salud, isNull); expect(d[1].bus, 'raid'); expect(d[1].letras, ['D']);
});
test('lector real: C: está en algún disco', () { /* @Tags(['nativo']) */ });
```

- [ ] **Step 2:** FAIL. **Step 3:** Implementar; confirmar con `tool/offsets.ps1` `BATTERY_INFORMATION`, `BATTERY_STATUS`, `STORAGE_DEVICE_DESCRIPTOR`, `STORAGE_PROPERTY_QUERY`, `STORAGE_PROTOCOL_SPECIFIC_DATA`, `STORAGE_TEMPERATURE_DATA_DESCRIPTOR`, `DISK_PERFORMANCE`, `STORAGE_DEVICE_NUMBER`, `SP_DEVICE_INTERFACE_DETAIL_DATA_W` (cbSize 8 en x64). **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: batería, salud NVMe y rendimiento de disco sin HWiNFO"`

### Task 4: Procesos ampliados e identidad de apps (1.9, 1.10) [nativo]

**Files:**
- Modify: `lib/nativo.dart` (`Proc` y `procesos()`; funciones nuevas), `lib/modelo.dart` (`App`, `EventoProc`)
- Create: `lib/sensores/apps.dart`, `lib/inteligencia/umbrales.dart`
- Test: `test/sensores/apps_test.dart`

**Interfaces:**
- Produces:
  - `Proc` suma `ppid` (0x58), `creado` (0x20, 100 ns), `wsPrivado` (0x08), `fallosDuros` (0x10, u32), `fallos` (0x80), `privados` (`PrivatePageCount` 0xC8), `ioLeido` (0xE8), `ioEscrito` (0xF0), `ioOtro` (0xF8), `sesion` (0x64); se mantienen `pid`, `nombre`, `cpu100ns`, `workingSet`. Constructor con nombres.
  - `nativo.dart`: `String? rutaImagen(int pid)` (`OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION 0x1000)` + `QueryFullProcessImageNameW`; cerrar siempre el handle), `int? pidPrimerPlano()`, `int segundosSinEntrada()` (`GetLastInputInfo` vs `GetTickCount`), `bool pantallaCompletaActiva()` (`SHQueryUserNotificationState` ∈ {2, 3, 4}).
  - `modelo.dart`: `class App { final String clave, nombre; final String? padre; final int procesos, privBytes, wsPrivBytes; final double cpuPct, fallosDurosSeg, fallosBlandosSeg, ioBytesSeg, cpuSeg; final bool primerPlano; }` y `class EventoProc { final String app; final DateTime inicio, fin; final double cpuSeg; final int picoPrivBytes; }`, cada una con `toList()`/`fromList()` para el mapa de la muestra.
  - `apps.dart`: `int fnv1a64(String s)`; `String claveApp(String imagen, String? ruta)` = `'${imagen.toLowerCase()}|${hex8(fnv1a64((ruta ?? '').toLowerCase()))}'`; `class Agrupador { Agrupador({String? Function(int pid) rutaDe = rutaImagen, required int nucleos, DateTime Function() reloj = DateTime.now}); (List<App>, List<EventoProc>) agrupar(List<Proc> procs, Duration dt, {int? pidPrimerPlano}); int get tamCache; }`.
    - Identidad `(pid, creado)`: delta sólo si la misma identidad estaba en el tick anterior.
    - Padre válido sólo si `padre.creado < hijo.creado`; `App.padre` = nombre de la app del padre válido del proceso más viejo del grupo.
    - `cpuPct = Δcpu / (dt × nucleos) × 100`; `fallosBlandosSeg = Δ(fallos − fallosDuros)/dt`; `ioBytesSeg = Δ(ioLeido + ioEscrito + ioOtro)/dt`; `privBytes` = suma de `privados` (nunca working set).
    - Se excluye `pid 0`. Top-K: unión de los `U.topKCpu` = 20 por CPU, `U.topKPriv` = 20 por privados, `U.topKDuros` = 10 por fallos duros y `U.topKIo` = 10 por I/O, tope `U.maxApps` = 40.
    - Procesos que terminan con vida < `U.vidaCorta` = 30 s → `EventoProc`. La caché de rutas se purga con las identidades que desaparecen.
  - `umbrales.dart`: `abstract final class U` con las constantes de esta tarea (las demás tareas agregan las suyas).

- [ ] **Step 1: Tests que fallan:** dos procesos `chrome` con la misma ruta → una app con `procesos: 2` y `cpuPct` sumado; mismo nombre con rutas distintas → dos claves; PID reutilizado con otro `creado` → sin delta negativo (`cpuPct >= 0`); padre creado después del hijo → `padre == null`; un proceso que vive 10 s → un `EventoProc` con su CPU; 5000 procesos cortos en 100 ticks → `tamCache` ≤ procesos vivos; con 300 procesos salen como mucho 40 apps; la clave nunca contiene `\` ni `:`; test `nativo`: `procesos()` devuelve el propio PID con `creado > 0` y `privados > 0`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; confirmar los offsets de `SYSTEM_PROCESS_INFORMATION` con `tool/offsets.ps1` (o, si el SDK no la trae completa, con la tabla de la investigación 02 contra los valores del propio proceso: `privados` ≈ `ProcessInfo.currentRss` en orden de magnitud). **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: procesos con identidad pid+CreateTime agrupados por app"`

### Task 5: Lector con sensores nativos y HWiNFO opcional (1.S1, 1.S3, 1.S4) [nativo]

**Files:**
- Modify: `lib/modelo.dart`, `lib/lector.dart`, `lib/main.dart`, `lib/textos.dart`, `lib/ui/resumen.dart`, `lib/ui/equipo.dart`, `lib/ui/disco.dart`, `lib/ui/ajustes.dart` (crédito de HWiNFO), `test/ayudas.dart`, `tool/publicar.ps1`, `docs/investigacion/11-sin-hwinfo.md`
- Delete: `empaquetado/HWiNFO64.INI`
- Create: `tool/probar_sensores.dart`
- Test: `test/modelo_test.dart`, `test/ui/resumen_test.dart`, `test/ui/equipo_test.dart`, `test/ui/disco_test.dart`, `test/sin_hwinfo_test.dart`

**Interfaces:**
- Consumes: tareas 1–4.
- Produces:
  - `Muestra` suma: `FuenteTemp? fuenteTemp` (`enum FuenteTemp { pawnio, hwinfo }`), `double? limiteRend, mhzEfectivo, hardRate, softRate, cola, zonaTermica`, `int comprimidaBytes` (working set de «Memory Compression»), `double cpuMaxNucleo`, `int nucleosSaturados` (lógicos ≥ 95 %), `List<App> apps`, `List<EventoProc> eventos`, `Contexto ctx` (`class Contexto { final bool activo, pantallaCompleta; final String? appPrimerPlano; }`, `activo` = sin entrada < 300 s), `List<Gpu> gpus` (`gpu` pasa a ser getter: la primera dedicada o, si no hay, la primera), `int? batCiclos`, `double? batDisenoWh`, `Presion presion` con `enum Presion { normal, elevada, frenando }` definido en `modelo.dart` (la llena la tarea 6; por ahora `Presion.normal`). `Gpu` suma `bool integrada`; `Disco` suma `String bus`, `double? latenciaMs`, `int? cola`. Claves del mapa: `sen`, `apps`, `eventos`, `ctx`, `memx`, `gpus`; **todas opcionales**: un mapa sin ellas (como el de `test/ayudas.dart` actual) sigue funcionando.
  - `Lector({FuentePdh? pdh, LectorGpu? gpu, LectorDiscos? discos, Agrupador? agrupador})`: potencia de Energy Meter, batería por IOCTL (los campos `batDesgaste`, `batWh`, `batTasaCarga`, `batTasaDescarga` se llenan desde `BateriaLeida`), discos físicos con sus letras (una unidad sin disco físico sale sola, como hoy), GPU nativa. HWiNFO: `_hw()` sólo indexa y devuelve `cpuTemp` y las temperaturas por núcleo; se borran los roles de GPU, discos, batería, PL1 y PCH. `hwOk` pasa a significar «hay grados de HWiNFO». `pl1` queda siempre `null`.
  - Se borran `Lector.lanzarHwinfo`, el mensaje `'hwinfo'`, el parámetro `hwinfoExe` de `iniciarLector` y la búsqueda de `HWiNFO64.exe` en `main.dart`; `Resumen.onAbrirHwinfo`, `Tx.abrirHwinfo`, `Tx.hwinfoAdmin`, `Tx.sinDatosHwinfo`. El lector acepta los mensajes `'visible'` y `'oculta'` (GPU Engine cada 5 ticks si está oculta).
  - Textos nuevos: `Tx.sinTemperaturaCpu = 'Sin temperatura del procesador'`, `Tx.comoVerTemperatura = 'Se puede ver con PawnIO o con HWiNFO abierto'`, `Tx.verComo = 'Ver cómo'` (lleva a Ajustes), `Tx.sinPotencia = 'Sin datos · Este equipo no informa la potencia del procesador'`, `Tx.memoriaCompartida = 'Memoria compartida'`, `Tx.ciclos = 'Ciclos'`, `Tx.noInformado = 'no informado'`, `Tx.creditoHwinfo = 'Si HWiNFO está abierto con memoria compartida, se usan sus temperaturas del procesador.'`.
  - Pantallas: Resumen muestra Potencia siempre que haya Energy Meter y, si no, `Tx.sinPotencia`; Temperatura sin dato → `sinTemperaturaCpu` + `comoVerTemperatura` + botón `verComo`. Equipo: tarjeta de la placa (también integrada, con «Memoria compartida»), batería con ciclos. Disco: modelo, bus, salud NVMe; **Actividad y Latencia** aparecen cuando hay `rend` (spec §7.4).
  - `tool/publicar.ps1`: se quita la descarga, la verificación y la copia de HWiNFO (`$hwinfoZip` y el bloque de `.cache\hwinfo`); el resto igual. **No se corre.**
  - `tool/probar_sensores.dart`: imprime cada fuente (PDH por contador, GPU, batería, cada disco con bus/salud/temperatura/rendimiento, HWiNFO abierto o no, PawnIO detectado o no) con su costo en µs; nunca lanza nada.
  - Investigación 11: sección nueva «Verificación en otros equipos (1.S4)» con la tabla `Equipo | CPU | Energy Meter | % Performance Limit | Temp. GPU | NVMe (bus) | Temp. SATA | Resultado` y la fila de esta máquina llena con la salida de `probar_sensores`.

- [ ] **Step 1: Tests que fallan:** `Muestra.desde` sin las claves nuevas da `apps` vacía, `ctx.activo == true`, `presion == Presion.normal`; con todas las claves arma `App`, `Contexto` y dos `gpus` (la dedicada es `gpu`); Resumen sin temperatura y sin potencia muestra `Tx.sinTemperaturaCpu` y `Tx.verComo`, sin excepciones a 800 × 520; Equipo con una iGPU muestra `Tx.memoriaCompartida`; Disco con `rend` muestra Actividad y Latencia y sin `rend` no; `sin_hwinfo_test`: ningún archivo de `lib/` contiene `HWiNFO64.exe` ni `lanzarHwinfo`, y `tool/publicar.ps1` no contiene `hwi_`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** `flutter.bat test` (todo) → PASS.
- [ ] **Step 5: Verificación en esta máquina:** `dart run tool/probar_sensores.dart` sin HWiNFO abierto → potencia, `% Performance Limit`, GPU con nombre, NVMe con temperatura y salud, C: con su disco; el costo total de una lectura < 15 ms. Copiar la fila a la investigación 11.
- [ ] **Step 6:** `git commit -m "feat: sensores nativos en el lector; HWiNFO opcional y nunca abierto por la app"`

### Task 6: Presión térmica sin grados (1.S2)

**Files:**
- Create: `lib/sensores/presion.dart`
- Modify: `lib/lector.dart`, `lib/reglas.dart`, `lib/inteligencia/umbrales.dart`, `lib/textos.dart`, `lib/ui/resumen.dart`, `lib/ui/equipo.dart`
- Test: `test/sensores/presion_test.dart`, `test/reglas_test.dart`, `test/ui/resumen_test.dart`

**Interfaces:**
- Consumes: `Muestra.limiteRend`, `zonaTermica`, `cpuTemp`; `enum Presion` (tarea 5).
- Produces:
  - `class EvaluadorPresion { Presion agregar({required double cpu, double? limiteRend, int? flags, double? cpuTemp, double? tjMax, double? zonaC}); }`. Una muestra está «limitada» si (`limiteRend < U.limiteFreno` = 95 o `flags != 0`) y `cpu >= U.cargaFreno` = 50. Ventana de `U.ventanaPresion` = 15 muestras (30 s):
    - `frenando` si ≥ 50 % de la ventana está limitada, o con grados si `cpuTemp >= tjMax − 10` en las últimas 10 muestras (20 s; `tjMax` = 100 si no se conoce) — investigación 01.
    - `elevada` si ≥ 20 % está limitada, o `cpuTemp >= U.tempElevada` = 85, o `zonaC >= U.tempElevada`.
    - Histéresis: se vuelve a `normal` sólo con < 10 % limitada durante la ventana entera.
    - Sin `limiteRend`, sin grados y sin zona → siempre `normal`.
  - El lector llena `presion` y `freno = presion == Presion.frenando`.
  - `ReglasDePiso`: freno con grados → crítico `Tx.frenoCpu` (como hoy); freno sin grados → **advertencia** `Tx.frenoRendimiento = 'El procesador está limitando su rendimiento'` con dato `Tx.rindeAl(pct(limiteRend))` (`'rinde al 62 %'`). Se borra la rama de `potenciaRecortada`/`pl1` y `Tx.potenciaRecortada`.
  - Resumen: sin grados, la tarjeta Temperatura muestra `Tx.presionTermica = 'Presión térmica'` con `Tx.presionNormal = 'Normal'` / `Tx.presionElevada = 'Elevada'` / `Tx.presionFrenando = 'Frenando'` (`warn` en elevada y frenando) y debajo `sinTemperaturaCpu`. Equipo: la píldora de núcleos usa `presion`.

- [ ] **Step 1: Tests que fallan:** 15 muestras con CPU 80 % y límite 60 → `frenando`; las mismas con CPU 20 % → `normal` (ahorro de energía, no freno); 4 de 15 limitadas → `elevada`; tras `frenando`, una sola muestra normal no vuelve a `normal`; todo `null` → `normal`; `ReglasDePiso` con freno sin grados abre advertencia con `'rinde al 62 %'` y con grados abre crítico `Tx.frenoCpu`; Resumen sin grados con `presion: frenando` muestra «Frenando» en `warn`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: presión térmica a partir del límite de rendimiento y la potencia"`

### Task 7: Helper elevado para PawnIO (1.S5, parte C++) [nativo]

**Files:**
- Create: `windows/runner/sensores/main.cpp`, `pawnio.cpp/.h`, `cpu_temp.cpp/.h`, `compartida.cpp/.h`, `tarea.cpp/.h`, `pruebas.cpp`, `monitor_sensores.exe.manifest`
- Modify: `windows/runner/CMakeLists.txt` (targets `monitor_sensores` y `monitor_sensores_pruebas`, C++17, `NOMINMAX`, link `taskschd`, `ole32`, `oleaut32`, `advapi32`), `windows/CMakeLists.txt` (`install(TARGETS monitor_sensores RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)`; las pruebas no se instalan)

**Interfaces:**
- Produces:
  - Manifiesto `asInvoker` (no `requireAdministrator`: así `--diagnostico` corre sin UAC). La app lo eleva con `runas` sólo para `--instalar` y `--quitar`; `--servicio` sale con código 14 si el token no está elevado.
  - Modos y códigos de salida: `--instalar "<dir de la app>"` · `--quitar` · `--servicio` · `--diagnostico`. 0 bien, 10 PawnIO no instalado, 11 faltan módulos, 12 error de la tarea, 13 error al copiar, 14 sin elevación, 15 CPU no soportada.
  - `--instalar`: comprueba `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO`; busca `IntelMSR.bin` y `AMDFamily17.bin` en `<dir de la app>\pawnio-modulos\` (los deja ahí la tarea 8) o en la carpeta de instalación de PawnIO [verificar si el instalador los trae]; copia el helper y los módulos a `%ProgramFiles%\MonitorDelSistema\Sensores\` (nunca a `%LOCALAPPDATA%`: una tarea elevada que corre un exe que el usuario puede reemplazar sería una escalada de privilegios); registra la tarea `\MonitorDelSistema\Sensores` (ITaskService: disparador al iniciar sesión del usuario actual, `TASK_RUNLEVEL_HIGHEST`, sin límite de tiempo, `IgnoreNew`, sin condiciones de batería, argumento `--servicio "<dir de la app>"`) y la ejecuta.
  - `--quitar`: señala `Local\MonitorDelSistema.Sensores.Salir`, borra la tarea y la carpeta (`MoveFileExW(MOVEFILE_DELAY_UNTIL_REBOOT)` si algo está en uso).
  - `--servicio`: si `<dir de la app>` ya no existe (la app se desinstaló), se quita solo como en `--quitar`. Si no, espera el mutex `Local\MonitorDelSistema` (sondeo cada 5 s); mientras existe, lee cada 2 s y publica; sale con el evento de salida.
  - `pawnio.h`: `class PawnIo { bool Abrir(); bool Cargar(const std::vector<uint8_t>& modulo); bool Ejecutar(const char* funcion, const uint64_t* in, size_t nIn, uint64_t* out, size_t nOut); }` con `CreateFileW(L"\\\\?\\GLOBALROOT\\Device\\PawnIO", GENERIC_READ | GENERIC_WRITE, …)` e `IOCTL_PIO_LOAD_BINARY` / `IOCTL_PIO_EXECUTE_FN` (nombre de función en un bloque de 32 bytes seguido de los argumentos u64). Ruta, códigos IOCTL, formato y nombres de función (`ioctl_read_msr` en IntelMSR, `ioctl_read_smn` en AMDFamily17) **[verificar contra `PawnIOLib` de namazso/PawnIO y PawnIO.Modules]**; no se carga `PawnIOLib.dll`.
  - `cpu_temp.h` (funciones puras): `constexpr int16_t kSinDato = INT16_MIN;` `uint8_t TjMax(uint64_t msr1A2)` (bits 23:16); `int16_t DecodificarIntel(uint64_t msr19C_o_1B1, uint8_t tjmax)` en décimas de °C (`tjmax − bits 22:16`; `kSinDato` si el bit 31 es 0); `int16_t DecodificarAmdTctl(uint32_t reg)` (`(reg >> 21) × 0,125`, −49 °C si el bit 19 o `bits 17:16 == 3`); `int16_t DecodificarAmdCcd(uint32_t reg)` (`(reg & 0x7FF) × 0,125 − 49`, sólo si el bit 11); `uint32_t BaseCcd(uint32_t familia, uint32_t modelo)` con la tabla de `k10temp.c` (0x154 / 0x300 / 0x308 / 0x1F0; 0 si no está). Intel: MSR 0x19C por procesador lógico con `SetThreadGroupAffinity`, 0x1B1 paquete, 0x1A2 TjMax. AMD: SMN 0x59800 y CCD en `0x59800 + base + 4·i`.
  - `compartida.h`: sección `Local\MonitorDelSistema.Sensores`, 4096 bytes, SDDL `D:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GR;;;IU)S:(ML;;NW;;;ME)` (la app, de integridad media, sólo lee).

```cpp
#pragma pack(push, 1)
struct SensoresCompartidos {         // static_assert(sizeof == 152)
  uint32_t magia;                    // 'MDSS' = 0x5353444D
  uint16_t version;                  // 1
  uint16_t estado;                   // 0 bien, 1 sin PawnIO, 2 sin módulo, 3 CPU no soportada, 4 error IOCTL
  uint32_t secuencia;                // seqlock: impar mientras escribe
  uint32_t fabricante;               // 1 Intel, 2 AMD
  uint64_t marcaMs;                  // GetTickCount64 de la última escritura
  int16_t  paqueteDc, tjMaxDc;       // décimas de °C; kSinDato si falta
  uint16_t n;                        // núcleos válidos en nucleosDc
  int16_t  nucleosDc[64];
  uint16_t reservado;
};
#pragma pack(pop)
```

- [ ] **Step 1: Pruebas que fallan** (`pruebas.cpp`, sin framework: `assert` y código de salida): `TjMax(0x00640000) == 100`; `DecodificarIntel(0x88450000, 100) == 310`; con el bit 31 en 0 → `kSinDato`; `DecodificarAmdTctl(600u << 21) == 750`; con el bit 19 → 260; `DecodificarAmdCcd(0x800 | 600) == 260`; `DecodificarAmdCcd(600) == kSinDato`; `BaseCcd(0x17, 0x71) == 0x154`; `sizeof(SensoresCompartidos) == 152`.
- [ ] **Step 2:** `flutter.bat build windows --release` y correr `build\windows\x64\runner\Release\monitor_sensores_pruebas.exe` → falla (no existen las funciones).
- [ ] **Step 3:** Implementar el helper completo.
- [ ] **Step 4:** Compilar de nuevo; `monitor_sensores_pruebas.exe` → código 0; `monitor_sensores.exe --diagnostico` sin elevar en esta máquina → imprime «PawnIO no instalado» y sale con 10, sin pedir UAC; `monitor_sensores.exe` aparece en `build\windows\x64\runner\Release\` junto a `monitor_sistema.exe` y `monitor_sensores_pruebas.exe` no.
- [ ] **Step 5:** `git commit -m "feat: helper propio para leer los grados con PawnIO"`

### Task 8: PawnIO en la app: detección, activación y lectura (1.S5, parte Dart) [nativo]

**Files:**
- Create: `lib/sensores/pawnio.dart`
- Modify: `lib/nativo.dart` (`abrirElevado`, `sha256`), `lib/lector.dart`, `lib/preferencias.dart`, `lib/ui/ajustes.dart`, `lib/textos.dart`, `lib/main.dart` (respuesta del lector)
- Test: `test/sensores/pawnio_test.dart`, `test/preferencias_test.dart`, `test/ui/ajustes_test.dart`

**Interfaces:**
- Consumes: estructura y códigos de la tarea 7; `registro()`.
- Produces:
  - `enum EstadoPawnio { noInstalado, sinHabilitar, sinModulos, esperando, activo, desactualizado, error }`.
  - `class LecturaPawnio { final double? paqueteC, tjMaxC; final List<double> nucleosC; final int estado, version; }`; `LecturaPawnio? parsearCompartida(Uint8List b, int ahoraMs)`: `null` si la magia no coincide, si `secuencia` es impar (reintentar una vez) o si `ahoraMs − marcaMs > 10000`; `version != 1` → lectura con `version` para marcar `desactualizado`.
  - `EstadoPawnio estadoPawnio({required bool instalado, required bool habilitado, required bool hayModulos, LecturaPawnio? lectura, int? ultimoCodigo})`.
  - `class LectorPawnio { LecturaPawnio? leer(); }` (`OpenFileMappingW(FILE_MAP_READ)` + `MapViewOfFile`; reintento de apertura cada 30 s).
  - `nativo.dart`: `int abrirElevado(String exe, String parametros)` (`ShellExecuteExW` con verbo `runas`, `SEE_MASK_NOCLOSEPROCESS`, espera y devuelve el código de salida; −1 si el usuario cancela el UAC, error 1223) y `Uint8List sha256(Uint8List datos)` (`BCryptHash` con `BCRYPT_SHA256_ALGORITHM`, Windows 10+).
  - `preferencias.dart`: `bool leerPawnioHabilitado([AlmacenPref?])` / `bool guardarPawnioHabilitado(bool, [AlmacenPref?])` (valor `Sensores`).
  - Módulos: `const urlModulosPawnio = ''` y `const sha256ModulosPawnio = ''` en `pawnio.dart`. **Quedan vacías hasta que el dueño apruebe la fuente** (release oficial de PawnIO.Modules, licencia LGPL-2.1). Con las constantes vacías, Ajustes no ofrece descargar y explica `Tx.faltanModulos`. Con las constantes llenas: `Future<bool> descargarModulos(Directory destino)` (`HttpClient`, verificación SHA-256, extracción de `IntelMSR.bin` y `AMDFamily17.bin` a `<dir de la app>\pawnio-modulos\`) sólo tras confirmar en un diálogo. El driver verifica además la firma de los módulos al cargarlos.
  - Lector: mensajes `'pawnio:instalar'` y `'pawnio:quitar'` (corre `abrirElevado` con el helper de la carpeta del exe) → responde por el stream de datos `{'evento': 'pawnio', 'codigo': n}`; `main.dart` separa los eventos de las muestras. Temperaturas: `cpuTemp = pawnio.paqueteC ?? hwinfo`, `fuenteTemp` según de dónde vino; por núcleo, igual.
  - Ajustes: tarjeta «Sensores», fila «Temperatura del procesador», según el estado:
    - `noInstalado`: `Tx.pawnioFalta = 'Hace falta PawnIO, un controlador gratuito de código abierto.'` + `Boton(Tx.irAPawnio = 'Ir a pawnio.eu')` (abre `https://pawnio.eu`).
    - `sinHabilitar`: `Tx.habilitarComoAdmin = 'Habilitar como administrador'` con `shield_person`; descripción `Tx.pawnioUnaVez = 'Pide permiso de administrador una sola vez; después se lee al iniciar sesión.'` y `Tx.pawnioAntitrampas = 'Algunos juegos con antitrampas pueden rechazar PawnIO.'`.
    - `sinModulos`: `Tx.faltanModulos = 'Faltan los módulos de lectura de PawnIO.'`.
    - `esperando` / `activo`: `Tx.esperandoLectura = 'Esperando la primera lectura'` o `Tx.activa = 'Activa'` + valor (`'61 °C'`) + `Boton(Tx.quitar = 'Quitar')`.
    - `desactualizado`: `Tx.pawnioActualizar = 'El lector quedó de una versión anterior'` + `habilitarComoAdmin`.
    - `error`: `Tx.pawnioError(codigo)`. Cancelar el UAC deja el estado como estaba, sin mensaje de error.
    - Debajo, la nota `Tx.creditoHwinfo` (tarea 5).

- [ ] **Step 1: Tests que fallan:** `parsearCompartida` con un buffer válido da 61,0 °C de paquete y 8 núcleos; con secuencia impar o marca de hace 11 s → `null`; versión 2 → `desactualizado` en `estadoPawnio`; matriz de `estadoPawnio` (no instalado, instalado sin habilitar, habilitado sin lectura → `esperando`, con lectura → `activo`, código 11 → `sinModulos`); ida y vuelta de `Sensores` en `AlmacenMemoria`; Ajustes muestra el botón correcto en cada estado y no ofrece descarga con `urlModulosPawnio` vacía; el lector prefiere PawnIO sobre HWiNFO cuando hay los dos.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** `flutter.bat test` → PASS; `flutter.bat build windows --release` compila.
- [ ] **Step 5: Lista para el dueño** (esta máquina no tiene PawnIO; anotar el resultado en la investigación 11):
  1. Instalar PawnIO desde pawnio.eu en un equipo de prueba. 2. Ajustes → «Habilitar como administrador» → un solo UAC.
  3. `Get-ScheduledTask -TaskPath '\MonitorDelSistema\'` muestra `Sensores`; `%ProgramFiles%\MonitorDelSistema\Sensores\` tiene el helper y los módulos.
  4. La temperatura aparece en Resumen y en la barra y coincide con HWiNFO ± 2 °C.
  5. Cerrar sesión y volver a entrar: la temperatura vuelve sin UAC. 6. «Quitar»: desaparecen la tarea y la carpeta.
  7. `monitor_sensores.exe --diagnostico` sin elevar informa si `\Device\PawnIO` se abre sin administrador (ACL pendiente de la investigación 11).
  8. Opcional: un juego con antitrampas abierto con el helper activo. 9. Desinstalar la app: en el siguiente inicio de sesión el helper se quita solo.
- [ ] **Step 6:** `git commit -m "feat: grados del procesador con PawnIO opcional desde Ajustes"`

### Task 9: Codificador y segmentos del historial (1.8, parte 1)

**Files:**
- Create: `lib/historial/codec.dart`, `lib/historial/segmentos.dart`
- Test: `test/historial/codec_test.dart`, `test/historial/segmentos_test.dart`

**Interfaces:**
- Produces:
  - `codec.dart`: `void escribirVarint(BytesBuilder b, int v)`, `(int, int) leerVarint(Uint8List b, int pos)` (valor, nueva posición), `int zigzag(int n)`, `int deszigzag(int n)`, `int crc32(List<int> bytes)` (IEEE, polinomio 0xEDB88320, tabla de 256).
  - `class Columna { final String nombre; final double escala; }` (valor guardado = `(v / escala).round()`).
  - `class BloqueCrudo { final List<int> tiemposMs; final List<Columna> columnas; final List<List<double?>> valores; final List<List<List<num>>> apps; }` (`apps[tick]` = filas `[appId, cpuPct, privMB, durosSeg, ioKBs]`).
  - `Uint8List codificarBloque(BloqueCrudo b)` / `BloqueCrudo decodificarBloque(Uint8List z)`: tiempos con delta-of-delta; cada columna con un mapa de presencia (1 bit por tick) y delta + zigzag + varint de los presentes; apps cuantizadas igual; todo dentro de `ZLibCodec(level: 6)`. Cada bloque lleva su lista de columnas (nombre + escala).
  - `segmentos.dart`: registro `[u32 len LE][u8 tipo][payload][u32 crc32(tipo + payload)]`. `abstract final class TipoRegistro { static const encabezado = 0, crudo = 1, rollup = 2, hueco = 3, diccionario = 4; }`. Encabezado: magia `MDSH`, `u16 esquema = 1`, `u8 nivel`, fecha. `class EscritorSegmento { EscritorSegmento(File f, {required int nivel}); void agregar(int tipo, List<int> payload); void volcar(); void cerrar(); }` (append sin `fsync`). `Iterable<(int, Uint8List)> leerSegmento(File f)` y `int recortarSegmento(File f)` (trunca después del último registro con CRC válido; devuelve los bytes descartados). Un archivo con otro `esquema` se renombra a `.esquemaN` y se empieza uno nuevo.

- [ ] **Step 1: Tests que fallan**

```dart
test('varint y zigzag ida y vuelta', () { for (final v in [0, 1, -1, 63, -64, 1 << 40, -(1 << 40)]) { /* … */ expect(deszigzag(zigzag(v)), v); } });
test('crc32 de "123456789"', () => expect(crc32('123456789'.codeUnits), 0xCBF43926));
test('bloque de 30 ticks con huecos y apps ida y vuelta', () {
  final b = _bloque(ticks: 30, conNulos: true);
  final d = decodificarBloque(codificarBloque(b));
  expect(d.tiemposMs, b.tiemposMs); expect(d.valores, _cuantizado(b)); expect(d.apps, b.apps);
});
test('una hora de CPU realista ocupa menos de 2 B por punto', () { /* 1800 ticks × 20 columnas */ });
test('archivo cortado a la mitad de un registro: se recorta y se sigue escribiendo', () { /* recortarSegmento > 0, leerSegmento ve los N-1 registros, y uno nuevo queda legible */ });
test('esquema distinto se aparta y se crea uno nuevo', () { /* … */ });
```

- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: formato del historial (columnar, zlib y CRC)"`

### Task 10: Rollups, escritura desde el lector y períodos largos en Historial (1.8, parte 2)

**Files:**
- Create: `lib/historial/rollups.dart`, `lib/historial/almacen.dart`
- Modify: `lib/lector.dart` (escribe), `lib/main.dart` (carpeta y `MONITOR_DATOS`), `lib/estado.dart` (`leerHistorico`), `lib/ui/historial.dart`, `tool/probar_ventana.ps1`, `tool/probar_bandeja.ps1`, `tool/probar_avisos.ps1`, `tool/medir_oculta.ps1` (fijan `MONITOR_DATOS` en la carpeta temporal)
- Test: `test/historial/rollups_test.dart`, `test/historial/almacen_test.dart`, `test/ui/historial_test.dart`

**Interfaces:**
- Consumes: tarea 9; mapa de la muestra (tarea 5).
- Produces:
  - `class Cubeta { int n; double suma, sumaCuad, min, max, ultimo; bool incompleta; void agregar(double v); void fusionar(Cubeta o); double get media; double get varianza; List<num> toList(); }`.
  - `class Rollup { Rollup(Duration paso, {int esperadas}); void agregar(DateTime t, Map<String, double?> v); List<(DateTime, Map<String, Cubeta>)> cerrarHasta(DateTime t); }`: una cubeta con `n < 0,5 × esperadas` (xff 0,5) queda `incompleta`; un hueco no se rellena con ceros.
  - `abstract final class Niveles { static const crudo = 0, minuto = 1, hora = 2; }`; retención `U.retencionCrudo` = 48 h, `U.retencionMinuto` = 30 días, `U.retencionHora` = 365 días.
  - `class Almacen { Almacen(Directory raiz, {DateTime Function() reloj = DateTime.now}); void agregar(Map<String, Object?> muestra); void volcar(); void retener(); void cerrar(); }`: carpetas `crudo/AAAA-MM-DD.seg`, `minuto/AAAA-MM-DD.seg`, `hora/AAAA-MM.seg`; un bloque crudo cada `U.bloqueTicks` = 30 (60 s, lo que se pierde en un corte); rollups de 1 min y 1 h de todas las columnas; diccionario de apps (`appId`, clave, nombre) al aparecer una app; registro `hueco` si entre dos muestras pasan más de 10 s (suspensión) o al arrancar desde el último tiempo del archivo. `retener()` borra archivos enteros, una vez por hora.
  - Columnas crudas (`List<Columna> columnasDe(Map muestra)`): `cpu` 0,1 · `ram` 0,1 · `commit` 0,1 (% del límite) · `avail` 0,1 (% de la RAM) · `hard` 1 · `soft` 1 · `comprimidaMB` 1 · `cola` 1 · `cpuMaxNucleo` 1 · `nucleosSat` 1 · `temp` 0,1 · `potencia` 0,1 · `limite` 1 · `mhz` 10 · `presion` 1 · `zona` 0,1 · `gpu` 0,1 · `gpuTemp` 0,1 · `bat` 1 · `batW` 0,1 · `batLlenaWh` 0,1 · `enchufada` 1 · `activo` 1 · `pantallaCompleta` 1 · por unidad `usado:C` (GB, 0,01) · por disco `actividad:N` 0,1 · `latencia:N` 0,01 · `discoTemp:N` 0,1 · `usadoPct:N` 1 · `escritoTB:N` 0,001.
  - `Future<List<PuntoHistorico>> leerSerie(Directory raiz, String columna, Periodo p, {DateTime? ahora})` con `enum Periodo { hora1, horas24, dias7, dias30 }` (crudo, minuto, minuto, hora) y `class PuntoHistorico { final DateTime t; final double? min, max, media; }`; se llama con `Isolate.run`.
  - `almacen.dart`: `Directory carpetaDatos(Map<String, String> env)` = `env['MONITOR_DATOS']` o `%LOCALAPPDATA%\MonitorDelSistema\historial`; `main.dart` la pasa al lector al crearlo. El lector crea el `Almacen`, llama `agregar` por tick y `volcar` cada 30 ticks y al recibir `'salir'` (lo manda `main.dart` antes de `ventana.salir()`).
  - `EstadoApp({…, Future<List<PuntoHistorico>> Function(String columna, Periodo p)? leerHistorico})`; Historial habilita 24 h · 7 días · 30 días cuando `leerHistorico != null` (con `ReglasDePiso` sola sigue sólo «1 h», como hoy) y dibuja la banda min–max con la media.

- [ ] **Step 1: Tests que fallan:** `Cubeta.fusionar` da la misma media y varianza que agregar todo junto; 1 min con 10 de 30 muestras queda `incompleta`; un salto de 2 h entre muestras escribe un registro `hueco` y ninguna cubeta de esas 2 h; con `reloj` inyectado, `retener()` a los 49 h borra el crudo del primer día y deja el minuto; `leerSerie(dias7)` devuelve puntos de minuto con min/max/media; Historial con `leerHistorico` falso muestra los cuatro períodos y al elegir «7 días» pide `Periodo.dias7`; los cuatro `tool/*.ps1` contienen `MONITOR_DATOS`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** Correr la app en debug 3 minutos con `MONITOR_DATOS` en una carpeta temporal: aparecen `crudo/` y `minuto/` con archivos que `leerSegmento` lee completos; el tamaño crece < 3 KB por minuto.
- [ ] **Step 6:** `git commit -m "feat: historial persistente con rollups y períodos de 24 h, 7 y 30 días"`

### Task 11: Señales derivadas (1.11)

**Files:**
- Create: `lib/inteligencia/senales.dart`, `lib/inteligencia/estadistica.dart` (sólo `mediana`, `percentil`, `theilSen` en esta tarea)
- Modify: `lib/inteligencia/umbrales.dart`
- Test: `test/inteligencia/senales_test.dart`

**Interfaces:**
- Consumes: `Muestra` ampliada.
- Produces:
  - `double mediana(List<double>)`, `double percentil(List<double>, double p)`, `({double pendiente, double ordenada}) theilSen(List<double> x, List<double> y)`.
  - `class Senales { final double commitRatio, availRatio, hardRate, softRate, compGrowth, memStall, colaPorCpu, cpuP90; final bool saturacionCpu; final int nucleosSaturados; final Map<String, double> rPorApp; final Set<String> churn; final Presion presion; }`.
  - `class CalculadorSenales { CalculadorSenales({required int nucleos}); Senales calcular(Muestra m); }` con ventana de `U.ventanaSenales` = 15 muestras:
    - `commitRatio = comUsada / comTotal`; `availRatio = (ramTotal − ramUsada) / ramTotal`; `hardRate = m.hardRate`; `softRate = m.softRate`.
    - `compGrowth` = pendiente Theil–Sen (bytes/s) de `comprimidaBytes` en la ventana.
    - `S` = latencia media del disco de C: en segundos (`Disco.latenciaMs / 1000`); si falta, `U.latenciaPorBus` (`nvme` 0,0001, `sata` 0,0005, otro 0,008). `memStall = min(1, hardRate × S)`.
    - `colaPorCpu = mediana(cola) / nucleos`; `cpuP90 = percentil(cpu, 0,9)`; `saturacionCpu = colaPorCpu > 2 && cpuP90 > 90`; `nucleosSaturados` = mediana de `Muestra.nucleosSaturados` en la ventana (un hilo que llena un núcleo con el total bajo).
    - Por app: `L_i = ΔcpuSeg_i / Δduros_i`, `R_i = S / L_i` (sólo si hubo fallos duros); `churn` = apps con `wsPrivBytes` en baja en la ventana y `fallosBlandosSeg` sobre su mediana.

- [ ] **Step 1: Tests que fallan:** `theilSen` de `y = 2x + 1` con 20 % de valores atípicos da pendiente 2 ± 0,01; `memStall` con 800 lecturas/s y latencia 2 ms = 1 (tope) y con 100 y 0,1 ms = 0,01; cola 30 con 12 núcleos y CPU 95 % sostenida → `saturacionCpu`; cola 30 con CPU 40 % → no; una app con 50 ms de CPU y 500 fallos duros en 2 s y S = 2 ms tiene `R > 1`; sin latencia en una muestra NVMe usa 0,1 ms.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: señales derivadas de memoria, CPU y thrashing"`

### Task 12: Líneas base y «aprendiendo» (1.12)

**Files:**
- Modify: `lib/inteligencia/estadistica.dart`, `lib/inteligencia/umbrales.dart`
- Create: `lib/inteligencia/lineas_base.dart`
- Test: `test/inteligencia/estadistica_test.dart`, `test/inteligencia/lineas_base_test.dart`

**Interfaces:**
- Produces:
  - `class EwmaRobusta { EwmaRobusta({required Duration tau, required double pisoSigma}); void agregar(double x, Duration dt); double get media; double get sigma; double z(double x); bool congelada; Map<String, num> toJson(); }`. Antes de actualizar recorta `x` a `media ± 3·sigma` (Huber); `α = 1 − e^(−dt/τ)`; Welford/West exponencial (`d = x − μ; μ += α·d; var = (1 − α)(var + α·d²)`); `sigma = max(√var, pisoSigma)`; congelada no actualiza. Primera muestra: `μ = x`, `var = 0`.
  - `List<double> hampel(List<double> v, {int ventana = 7, double k = 3})` (reemplaza por la mediana si `|x − mediana| > k·1,4826·MAD`).
  - `class DDSketch { DDSketch({double alfa = 0.02, double minimo = 0.1}); void agregar(double x); void fusionar(DDSketch o); double cuantil(double q); int get n; Uint8List aBytes(); factory DDSketch.deBytes(Uint8List b); }` (`γ = (1 + α)/(1 − α)`, índice `⌈log(x)/log γ⌉`, contador aparte para `x < minimo`).
  - `class ContextoBase { final bool activo, bateria, pantallaCompleta; }` y `int franja(DateTime t)` = `hora × 2 + (sábado o domingo ? 1 : 0)` (48 franjas).
  - `class LineasBase { LineasBase({DateTime Function() reloj = DateTime.now}); void agregar(Muestra m, Senales s); double? esperado(String serie, ContextoBase c, int franja); double z(String serie, double x); void congelar(String serie, bool si); (int, int)? get aprendiendo; Uint8List guardar(); void cargar(Uint8List b); }`.
    - Series del sistema: `cpu`, `commit`, `memStall`, `potencia`, `temp`, `hardRate`; por app, para las `U.appsConBase` = 30 de más consumo: `app:<clave>:cpu` y `app:<clave>:priv`. Pisos de σ: CPU 0,5 pts, temperatura 1 °C, memoria 0,5 pts, potencia 0,5 W, `hardRate` 50/s, privados 16 MB. `tau` = `U.tauBase` = 30 min [propuesta].
    - Fracción activa por app: EWMA del indicador `cpu > 0,5 %`; la `EwmaRobusta` de CPU de la app sólo recibe valores con la app activa.
    - Esperado por contexto y franja con shrinkage `media_bin·n/(n + n₀) + media_global·n₀/(n + n₀)`, `n₀ = U.shrinkN0` = 30 (n en minutos observados).
    - Un `DDSketch` por hora para las series del sistema y las 30 apps; se guardan las últimas 168 horas.
    - `aprendiendo`: `null` cuando hay ≥ `U.aprendizajeMaxHoras` = 72 h observadas, o ≥ `U.aprendizajeMinHoras` = 24 h y ≥ 24 de las 48 franjas con al menos 30 min; si no, `(min(3, ⌈horas/24⌉ o 1), 3)`. Las horas se cuentan por muestras recibidas, no por reloj.
    - `guardar()`/`cargar()`: JSON + `ZLibCodec`; versión en el primer byte; una versión desconocida se ignora (vuelve a aprender).

- [ ] **Step 1: Tests que fallan:** `EwmaRobusta` sobre 10 000 normales (semilla fija, μ = 20, σ = 3) converge a 20 ± 0,5 y σ 3 ± 0,5; un pico de 1000 mueve la media menos de 1 (Huber); con varianza 0 `z` usa el piso; congelada no cambia; `hampel` reemplaza un pico aislado y deja una rampa; `DDSketch` con 1..1000 da el cuantil 0,5 con error relativo ≤ 2 %, fusionar dos mitades da lo mismo que uno solo y `deBytes(aBytes())` es igual; shrinkage con n = 0 devuelve la media global y con n = 300 se acerca a la del bin; `aprendiendo` es `(1, 3)` a las 2 h, `(2, 3)` a las 30 h con pocas franjas y `null` a las 72 h; `guardar` → `cargar` conserva `esperado`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: líneas base robustas por contexto y franja, con estado aprendiendo"`

### Task 13: Detección y `MotorInteligente` (1.13)

**Files:**
- Create: `lib/inteligencia/deteccion.dart`, `lib/inteligencia/motor.dart`
- Modify: `lib/incidentes.dart` (`TendenciasApps`), `lib/simulacion.dart` (`proveedorPorEntorno`), `lib/estado.dart`, `lib/main.dart` (crear, cargar y guardar el motor), `lib/inteligencia/umbrales.dart`, `lib/textos.dart`
- Test: `test/inteligencia/deteccion_test.dart`, `test/inteligencia/motor_test.dart`

**Interfaces:**
- Consumes: `ReglasDePiso`, `CalculadorSenales`, `LineasBase`.
- Produces:
  - `class Cusum { Cusum({double k = 0.5, double h = 5}); bool agregar(double z); double get s; void reiniciar(); }` (`s = max(0, s + z − k)`; alarma si `s > h`).
  - `enum EstadoAlarma { inactiva, abierta }`; `class Histeresis { Histeresis({double entrar = 4, double salir = 2, Duration minAbrir = const Duration(seconds: 30), Duration minCerrar = const Duration(seconds: 30)}); EstadoAlarma agregar(double zSuave, bool cusum, DateTime t); DateTime? get desde; }` (abre con CUSUM en alarma y `zSuave > entrar` sostenidos `minAbrir`; cierra con `zSuave < salir` sostenido `minCerrar`). `zSuave` = EWMA de z con τ = 20 s (investigación 01).
  - `class PresionMemoria { Nivel? agregar(Senales s, int ramTotal); }`: advertencia si (`commitRatio ≥ 0,85` o `avail < max(5 % RAM, 500 MB)`) y `hardRate > 500` en 3 muestras; crítico si `commitRatio ≥ 0,95`; sale con `commitRatio < 0,80` y `hardRate` bajo en 5 muestras (investigación 02). No depende de líneas base: vale durante «aprendiendo».
  - `class SobrecargaCpu { Nivel? agregar(double cpu, bool enchufada, bool saturacion); }`: EWMA τ 20 s ≥ 85 % (75 % con batería) durante 30 s, o `saturacion`; sale con < 70 % (60 % con batería) durante 30 s (investigación 01).
  - Detector estadístico por serie del sistema (`cpu`, `commit`, `memStall`, `potencia`, `temp`) con `Cusum` + `Histeresis` sobre `LineasBase.z`, sólo con `aprendiendo == null` y con piso absoluto (`U.pisoCpuEstadistico` = 50 %, `U.pisoCommitEstadistico` = 0,70, `U.pisoTempEstadistico` = 70 °C, potencia sin piso) para no avisar de un 2 → 15 % de CPU. Mientras la alarma está abierta, la serie queda congelada en la línea base.
  - Un tick con `Δt > 10 s` (suspensión, cambio de hora) reinicia CUSUM e histéresis y no alimenta las líneas base con ese delta.
  - `abstract interface class TendenciasApps { Set<String> get enAumento; }` en `incidentes.dart` (interfaz aparte: `ReglasDePiso`, `ProveedorSimulado` y los proveedores de prueba no cambian).
  - `class MotorInteligente implements ProveedorIncidentes, TendenciasApps { MotorInteligente({ReglasDePiso? piso, Directory? datos, DateTime Function() reloj = DateTime.now}); List<Incidente> actualizar(Muestra m); List<Proyeccion> get proyecciones; (int, int)? get aprendiendo; Set<String> get enAumento; Duration get ultimoTick; Future<void> cargar(); Future<void> guardar(); }`
    - Mezcla con el piso: por `id`, gana el incidente del motor (trae causa y confianza) con `nivel = max(motor, piso)`; un incidente del piso sin equivalente sale tal cual. Nunca se pierde un incidente del piso.
    - Agrupación: un incidente nuevo del mismo tipo antes de 2 min del cierre del anterior reabre el anterior (mismo `id` y `desde`). Enfriamiento de `U.enfriamiento` = 10 min por `id` tras cerrarse para los de nivel advertencia; tope de `U.topeAvisosHora` = 3 incidentes nuevos de advertencia por hora (los críticos siempre pasan).
    - Títulos: `Tx.cpuAlta`, `Tx.memoriaAlta`, `Tx.potenciaAlta = 'Consumo del procesador alto'`, `Tx.temperaturaAlta`, `Tx.presionMemoria = 'Memoria al límite'`; dato con `Tx.sostenido`, `Tx.enUso` o `Tx.habitual(String) = 'lo habitual a esta hora: …'`. Confianza `baja` hasta la tarea 14.
    - `ultimoTick` se mide con `Stopwatch` alrededor de `actualizar`. `cargar()` lee `lineas-base.bin` con `Isolate.run`; `guardar()` serializa en el isolate de la interfaz y escribe con `Isolate.run`, cada hora y al salir.
  - `proveedorPorEntorno`: `MONITOR_SIMULAR=1` → simulado; `MONITOR_SOLO_PISO=1` → `ReglasDePiso`; si no → `MotorInteligente(datos: carpetaDatos(env))`.
  - `EstadoApp.enAumento` = `proveedor is TendenciasApps ? (proveedor as TendenciasApps).enAumento : const {}`.

- [ ] **Step 1: Tests que fallan** (secuencias sintéticas con semilla fija y `reloj` inyectado):

```dart
test('CUSUM: escalón de 3σ dispara antes de 10 muestras; ruido no', () { /* … */ });
test('escalón sostenido de CPU 20 → 70 % con base aprendida abre un incidente cpu entre 30 y 60 s', () {});
test('pico de 10 s al 95 % no abre nada', () {});
test('aprendiendo: CPU 90 % sostenida abre el crítico del piso; un 20 → 60 % no abre nada', () {});
test('commit 90 % con 800 lecturas/s durante 3 muestras abre memoria advertencia; commit 96 % abre crítico', () {});
test('la línea base no se mueve mientras la alarma está abierta', () {});
test('un tick con 3 h de hueco no abre ni cierra incidentes', () {});
test('cerrado y reabierto a los 60 s conserva id y desde; a los 5 min no reaparece por el enfriamiento', () {});
test('cuarta advertencia nueva en la misma hora no sale; un crítico sí', () {});
test('el incidente del piso nunca desaparece en la mezcla', () {});
test('proveedorPorEntorno elige motor, piso o simulado', () {});
```

- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** `flutter.bat test` (todo) → PASS.
- [ ] **Step 5:** `git commit -m "feat: detección con CUSUM e histéresis sobre las líneas base, con las reglas de piso como mínimo"`

### Task 14: Culpables y explicación (1.14)

**Files:**
- Create: `lib/inteligencia/culpables.dart`, `lib/inteligencia/cargas_conocidas.dart`
- Modify: `lib/inteligencia/motor.dart`, `lib/inteligencia/umbrales.dart`, `lib/textos.dart`, `lib/ui/resumen.dart` («Mayor consumo» por app con «en aumento»), `lib/ui/rendimiento.dart` (vista Procesos desde `m.apps`)
- Test: `test/inteligencia/culpables_test.dart`, `test/ui/resumen_test.dart`, `test/ui/rendimiento_test.dart`

**Interfaces:**
- Consumes: `Muestra.apps`, `Senales`, `LineasBase`.
- Produces:
  - `cargas_conocidas.dart`: `String? cargaConocida(App a)` → `Tx.cargaDefender = 'Análisis de Windows Defender'` (`msmpeng`), `Tx.cargaUpdate = 'Windows Update'` (`tiworker`, `trustedinstaller`, `wuauserv`, `mousocoreworker`), `Tx.cargaIndexacion = 'Indexación de Windows'` (`searchindexer`, `searchprotocolhost`), `Tx.cargaCompilacion = 'Compilación'` (`cl`, `link`, `msbuild`, `dart`, `dartaotruntime`, `gradle`, o `java`/`node` con `padre` en esa lista); `bool nuncaCulpable(App a)` (`system`, `registry`, `memory compression`, `secure system`, `monitor_sistema`); `String nombreVisible(String imagen)` desde `Tx.nombresApps` (mapa de nombres de producto, por ejemplo `chrome` → `Chrome`, `msedge` → `Microsoft Edge`, `code` → `Visual Studio Code`; si no está, la imagen tal cual).
  - `class Atribucion { final String? app; final int procesos; final double cuota, aumento; final double? contrafactual; final Duration? adelanto; final Confianza confianza; final bool repartida; final String? esperado; final List<Involucrado> involucrados; Causa? causa(TipoIncidente t); }`.
  - `class DetectorCulpables { void agregar(Muestra m, Senales s, LineasBase b); Atribucion atribuir(TipoIncidente tipo, DateTime desde); }`:
    - Cuota por recurso: CPU `cpuPct_i / Σ cpuPct`; memoria: parte del aumento `Δpriv_i / Σ Δpriv⁺` desde `desde − 5 min`, multiplicada por la cuota de privados y penalizada (× 0,5) si el proceso es víctima; temperatura/potencia: cuota de CPU.
    - Puntaje suavizado con EWMA α = `U.alfaPuntaje` 0,3; top-k = 3 con histéresis: entra si supera al k-ésimo por `δ` = 0,05 durante 2 ticks y sale tras 3; frente de Pareto sobre (cuota, crecimiento): nunca se muestra delante uno dominado en ambas.
    - Víctimas (`Papel.afectado`): `R_i > 1` o en `churn`, con working set estable o en baja.
    - Adelanto: primer tick en que la serie de la app pasa su base + 2σ comparado con el de la serie del sistema; vale entre 2 y 6 ticks → `Tx.antesQueElResto('${ticks × 2} s')`.
    - Contrafactual: CPU `total − cpuPct_i`; memoria `(ramUsada − priv_i) / ramTotal`. Textos `Tx.sinApp` (memoria) y `Tx.sinAppCpu(app) = 'Sin $app, la CPU estaría en'`.
    - Confianza: alta si cuota ≥ 0,5, margen ≥ 2× la segunda y (hay adelanto o cuota ≥ 0,7); media si cuota ≥ 0,3; baja en otro caso. Cuota < `U.repartida` 0,30 o confianza baja → `repartida: true` (spec: «carga repartida», sin culpable).
    - La app en primer plano sólo es causa con cuota ≥ 0,5 y z ≥ 4 en su propia base. `nuncaCulpable` nunca es causa. Una carga conocida pasa a `Papel.esperado` y, si es la primera, el dato dice `Tx.esperado(nombre) = 'esperado: $nombre'`.
  - El motor completa cada incidente propio y del piso con `atribuir` (también durante «aprendiendo»: la cuota no depende de la base). `enAumento` = apps con z ≥ 2 en `cpu` o `priv` sobre su propia base (vacío mientras aprende).
  - Resumen «Mayor consumo» y Rendimiento › Procesos usan `m.apps` (nombre visible, procesos, CPU, memoria, disco) con «en aumento» en `warn` cuando la app está en `enAumento`.

- [ ] **Step 1: Tests que fallan:** Chrome con el 70 % de la CPU y 30 s de adelanto → causa Chrome, confianza alta, contrafactual ≈ total − 70; cinco apps con el 20 % cada una → `repartida` sin causa; MsMpEng arriba → `esperado: Análisis de Windows Defender` y papel `esperado`; Memory Compression con la mayor memoria nunca es causa; una app con muchos fallos duros y privados estables es `afectado`, no causa; el top-k no cambia por una oscilación de un tick; la app en primer plano con cuota 0,4 no es causa; Resumen muestra «Chrome» (no `chrome`) con «en aumento» si está en `enAumento`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: culpables con explicación, contrafactual y confianza"`

### Task 15: Proyecciones (1.15)

**Files:**
- Create: `lib/inteligencia/pronostico.dart`, `lib/inteligencia/proyecciones.dart`
- Modify: `lib/inteligencia/estadistica.dart` (`mannKendall`), `lib/inteligencia/motor.dart`, `lib/inteligencia/umbrales.dart`, `lib/textos.dart`
- Test: `test/inteligencia/pronostico_test.dart`, `test/inteligencia/proyecciones_test.dart`

**Interfaces:**
- Consumes: `leerSerie` (tarea 10) para las series horarias, muestras recientes en memoria para minutos.
- Produces:
  - `({double s, double z, double p}) mannKendall(List<double> y, {bool corregirAutocorrelacion = true})` (Hamed–Rao: varianza corregida con las autocorrelaciones significativas de los rangos sin tendencia).
  - `class EtsAmortiguado { EtsAmortiguado({double alfa = 0.3, double beta = 0.05, double phi = 0.98}); void agregar(double y); double pronostico(int h); }` (A,Ad,N).
  - `class Aci { Aci({double objetivo = 0.8, double gamma = 0.005, int tamBuffer = 200}); void registrar(double real, double p10, double p90); double get escala; }` (`α_{t+1} = α_t + γ(α − err_t)`; la escala ensancha o achica la banda).
  - `class Rls { Rls(int n, {double lambda = 0.995}); void agregar(List<double> x, double y); List<double> get theta; double predecir(List<double> x); }`.
  - `class FuenteProyecciones { Future<void> recargar(Directory datos); }` (lee con `Isolate.run` las series horarias de 30 días al arrancar y cada hora).
  - `List<Proyeccion> proyectar(DatosProyeccion d, Map<String, ResultadoEvaluacion> eval)` con `class DatosProyeccion { Map<String, List<PuntoHistorico>> horarias; List<Muestra> recientes; }`. Cada proyección cumple el modelo del spec §8 (`id`, `titulo`, `valor`, `p10Dias`/`medianaDias`/`p90Dias`, 20 `cuantilesDias` si es destacada, `confianza`, `mostrar`):
    - **Disco** (`espacio:<letra>`): uso horario de 7–30 días; se corta el segmento en saltos > `U.saltoMad` = 5·MAD (un juego de 80 GB es un escalón, no una tendencia); Theil–Sen + Mann–Kendall (p < 0,05); días = libre / pendiente con los cuantiles de las pendientes de a pares (q10 → p90 días, q90 → p10 días), banda escalada por `Aci.escala`. Con < `U.diasMinimos` = 3 días o sin tendencia significativa: `valor: Tx.sinTendencia`, sin días. La de menor mediana es la destacada.
    - **Commit** (`commit`): ETS sobre el commit por minuto de los últimos 30 min; si el límite queda a < 30 min y el p10 lo confirma, la proyección pide incidente.
    - **Fugas** (`fuga:<app>`): prefiltro barato (pendiente EWMA de privados > 0 y R² ≥ `U.fugaR2` = 0,8 en 30 min) y sólo en candidatas Mann–Kendall corregido sobre 30–120 puntos de 1 min (p < 0,01) + pendiente de Sen → `valor: '+40 MB/h'`.
    - **Térmica** (`freno`): con grados, RC de primer orden `T[k+1] = a·T[k] + b·P[k] + c` con `Rls` (3 parámetros) y predicción a 60 s con la potencia actual: si cruza `tjMax − 10`, la proyección pide incidente de temperatura (advertencia). Sin grados: frecuencia de `frenando` en las últimas 24 h (`Tx.sinRiesgo`, `Tx.vecesHoy(n)`).
    - **SSD** (`ssd:<disco>`): regresión diaria de `usadoPct` y TB escritos → `Tx.anios((100 − usado) / ritmoAnual)`; nunca una fecha de falla.
    - **Batería** (`bateria`): tasa con EWMA doble (τ 2 min para la interfaz, 30 min para estimar); desgaste: Theil–Sen semanal de `batLlenaWh` → `Tx.bateriaTasa(salud, perdidaPorMes)`.
    - `mostrar = false` si `eval[id]` existe y su MASE ≥ 1 (tarea 16).
  - El motor convierte en incidente una proyección cuyo p10 cae dentro de `U.p10Incidente` = 3 días (espacio, fuga) o que la pide (commit → memoria, térmica → temperatura), con nivel advertencia (spec §8).

- [ ] **Step 1: Tests que fallan:** `mannKendall` de una rampa con ruido da p < 0,01 y de ruido blanco p > 0,05; sobre un AR(1) con φ = 0,8 sin tendencia (semilla fija) la versión corregida da p > 0,05 y la sin corregir p < 0,05; ETS de una constante pronostica la constante; ETS de una recta con φ = 0,98 pronostica por debajo de la extrapolación lineal; `Aci` con errores siempre afuera agranda la escala; `Rls` recupera `a = 0,9, b = 0,5, c = 3` ± 1 %; disco con 10 días a +2 GB/día y 30 GB libres → mediana ≈ 15 días, p10 < 15 < p90, 20 cuantiles ordenados; el mismo con un escalón de 80 GB el día 5 mantiene la pendiente ≈ 2 GB/día; con 2 días de datos → `Tx.sinTendencia`; una app con privados en rampa de 40 MB/h durante 60 min → `fuga:<app>` con `'+40 MB/h'`; p10 de disco a 2 días → incidente `espacio` advertencia.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: proyecciones de disco, memoria, fugas, temperatura, SSD y batería con rango"`

### Task 16: Autoevaluación nocturna (1.16)

**Files:**
- Create: `lib/inteligencia/autoevaluacion.dart`
- Modify: `lib/inteligencia/motor.dart`
- Test: `test/inteligencia/autoevaluacion_test.dart`

**Interfaces:**
- Consumes: pronosticadores de la tarea 15.
- Produces:
  - `class ResultadoEvaluacion { final double mase, pinball10, pinball90, cobertura; final DateTime fecha; Map<String, Object> toJson(); }`.
  - `double mase(List<double> real, List<double> pron, List<double> entrenamiento)` (denominador: error medio del ingenuo «todo sigue igual» a un paso en el entrenamiento), `double pinball(List<double> real, List<double> q, double tau)`, `double cobertura(List<double> real, List<double> p10, List<double> p90)`.
  - `ResultadoEvaluacion evaluar(List<double> serie, Pronosticador p, {required int horizonte, int origenes = 7})`: backtest de origen móvil; `typedef Pronosticador = ({double p10, double mediana, double p90}) Function(List<double> pasado, int horizonte);`.
  - `bool debeEvaluar(DateTime? ultima, DateTime ahora)`: después de las 03:00 y más de 20 h desde la última (o nunca).
  - El motor corre la evaluación con `Isolate.run` sobre las series horarias, guarda `evaluacion.json` en la carpeta de datos, ajusta `Aci` si la cobertura sale de 0,75–0,85 y oculta (`mostrar: false`) las proyecciones con MASE ≥ 1.

- [ ] **Step 1: Tests que fallan:** `mase` del pronóstico perfecto = 0 y del ingenuo = 1; `pinball` con q = real es 0; `cobertura` de bandas que siempre contienen = 1; `evaluar` con un pronosticador que copia el ingenuo da MASE ≈ 1 → la proyección queda oculta; con una rampa limpia y Theil–Sen da MASE < 1 → visible; `debeEvaluar` a las 02:59 es falso y a las 03:01 con la última hace 21 h es verdadero.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: autoevaluación nocturna de las proyecciones"`

### Task 17: Replay, calibración y presupuesto (1.17, 1.18)

**Files:**
- Create: `lib/inteligencia/replay.dart`, `tool/replay.dart`, `tool/medir_motor.dart`
- Modify: `lib/main.dart` (`MONITOR_PERF=1` anota también `ultimoTick` p50/p99 del motor), `lib/inteligencia/umbrales.dart` (sólo si la calibración lo pide), `docs/backlog.md` (números medidos de 1.17 y 1.18)
- Test: `test/inteligencia/replay_test.dart`

**Interfaces:**
- Consumes: `Almacen`/`leerSegmento` (tareas 9–10), `MotorInteligente`.
- Produces:
  - `Iterable<Muestra> muestrasDesde(Directory datos, {DateTime? desde, DateTime? hasta})`: reconstruye el mapa de cada tick del crudo (columnas + apps) y lo pasa por `Muestra.desde`.
  - `sealed class Inyeccion { Muestra aplicar(Muestra m, Duration desdeInicio); }` con `Escalon(String columna, double delta, Duration inicio, Duration duracion)`, `Rampa(String columna, double porMinuto, Duration inicio, Duration duracion)`, `Pico(String columna, double valor, Duration inicio, Duration duracion)`.
  - `class MetricasEvento { final int verdaderos, falsos, perdidos; final double precision, recall, falsasPorDia; final Duration demoraMediana; }`; `MetricasEvento evaluarDeteccion(List<Incidente> abiertosPorTick, List<(Duration, Duration, TipoIncidente)> eventosVerdaderos, Duration total)` (un incidente que se solapa con un evento inyectado de su tipo es verdadero; demora = apertura − inicio del evento).
  - `tool/replay.dart --datos <carpeta> [--inyectar escalon:cpu:+50:120s@3600s] …`: corre el mismo `MotorInteligente` con `reloj` = tiempo de la muestra y escribe la tabla de métricas. Es determinista: dos corridas dan la misma salida.
  - `tool/medir_motor.dart`: 1800 ticks sintéticos con 40 apps por el motor (release: `dart compile exe`), imprime p50 y p99 de `ultimoTick`.

- [ ] **Step 1: Tests que fallan:** con un día sintético (semilla fija) grabado en una carpeta temporal con `Almacen`, `muestrasDesde` devuelve la misma cantidad de ticks y los mismos valores cuantizados; inyectar 5 escalones de CPU de +50 puntos y 2 min (con la base ya aprendida) da recall ≥ 0,8 y ≤ 2 falsas alarmas por día; dos corridas del replay dan incidentes idénticos.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Calibración con lo grabado:** correr `dart run tool/replay.dart --datos <carpeta de esta máquina>` sobre lo que haya juntado el historial durante el desarrollo, con y sin inyecciones (5 escalones de CPU, 3 rampas de memoria, 5 picos de 10 s). Si las falsas alarmas superan 2 por día o el recall queda < 0,8, ajustar sólo `umbrales.dart` y repetir. Anotar en `docs/backlog.md` (1.17) horas usadas, precisión, recall, demora y falsas alarmas por día, aclarando que la calibración con días reales sigue después de la release.
- [ ] **Step 6: Presupuesto:** `dart compile exe tool/medir_motor.dart` y correrlo → p50 < 1 ms (si no, perfilar con `MONITOR_PERF=1` y bajar costo antes de seguir); `flutter.bat build windows --release` y `pwsh -File tool/medir_oculta.ps1` → CPU medio < 0,5 % del total. Anotar los dos números en 1.18.
- [ ] **Step 7:** `git commit -m "feat: replay determinista para calibrar y medición del costo por tick"`

### Task 18: Privacidad: carpeta, exportar y borrar (1.19)

**Files:**
- Create: `lib/historial/exportar.dart`
- Modify: `lib/lector.dart` (mensaje `'borrarHistorial'`), `lib/inteligencia/motor.dart` (`reiniciar()`), `lib/ui/ajustes.dart`, `lib/nativo.dart` (`carpetaDescargas()`), `lib/textos.dart`
- Test: `test/historial/exportar_test.dart`, `test/privacidad_test.dart`, `test/ui/ajustes_test.dart`

**Interfaces:**
- Consumes: `Almacen`, `MotorInteligente`.
- Produces:
  - `Future<File> exportarCsv(Directory datos, Directory destino, {DateTime? ahora})`: `monitor-historial-AAAAMMDD-HHMM.csv` con las cubetas de 1 min y 1 h (`nivel;inicio;columna;n;media;min;max;ultimo`) y las apps por nombre visible; sólo lo que ya está guardado.
  - `Future<void> borrarHistorial(Directory datos)`: borra `crudo/`, `minuto/`, `hora/`, `lineas-base.bin` y `evaluacion.json`. El lector cierra sus escritores al recibir `'borrarHistorial'`, borra, reabre y responde `{'evento': 'historialBorrado'}`; entonces el motor llama `reiniciar()` (vuelve a «aprendiendo»).
  - `String carpetaDescargas()` (`SHGetKnownFolderPath` con `FOLDERID_Downloads` `{374DE290-123F-4565-9164-39C4925E467B}`).
  - Ajustes, tarjeta `Tx.privacidad = 'Privacidad'`: carpeta del historial (ruta y `Tx.abrirCarpeta = 'Abrir carpeta'`); `Tx.exportar = 'Exportar historial'` (a Descargas; al terminar, `Tx.exportadoEn(ruta)` y abre el Explorador con el archivo seleccionado); `Tx.borrarHistorial = 'Borrar historial'` en `crit` con diálogo `Tx.borrarConfirmar = 'Se borra todo el historial y la app vuelve a aprender lo normal de este equipo. No se puede deshacer.'` y botones `Tx.borrar` / `Tx.cancelar`; la nota `Tx.privacidadNota = 'Sólo se guardan nombres de programas y métricas; nunca líneas de comando ni títulos de ventana. Nada sale del equipo.'`.

- [ ] **Step 1: Tests que fallan:** `exportarCsv` sobre una carpeta con 2 h grabadas produce el encabezado exacto y al menos 120 filas de minuto; `borrarHistorial` deja la carpeta sin `.seg` ni `.bin`; tras `reiniciar()`, `aprendiendo == (1, 3)`; `privacidad_test`: ningún archivo de `lib/` contiene `GetWindowText`, `CommandLine`, `PEB` ni `LookupAccountSid`, y el diccionario de apps grabado sólo tiene `appId`, clave y nombre (la clave no contiene `\`); Ajustes: «Borrar historial» pide confirmación y «Cancelar» no borra; la sección no desborda a 800 × 520.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: privacidad del historial: carpeta, exportar y borrar"`

### Task 19: Preparar la release 2.0.0

**Files:**
- Modify: `pubspec.yaml` (`version: 2.0.0+4`), `README.md`, `docs/backlog.md`, `docs/decisiones.md`

**Interfaces:**
- Consumes: todo lo anterior.
- Produces:
  - `README.md`: «Qué muestra» con las fuentes nativas; HWiNFO deja de venir incluido y es opcional; temperatura del procesador con PawnIO opcional (enlace a pawnio.eu); historial y privacidad (carpeta, exportar, borrar); sección **«Novedades de la 2.0.0»** (ventana nueva y bandeja, notificaciones, detección con culpables y confianza, proyecciones, sensores sin HWiNFO, PawnIO opcional, historial local); tabla «Cómo está hecha» con `lib/sensores/`, `lib/historial/`, `lib/inteligencia/` y el helper.
  - `docs/backlog.md`: 1.S1–1.S3, 1.S5 y 1.8–1.19 en ✅ con lo medido; **1.S4 en 🟨** mientras no se pruebe en Ryzen, dGPU NVIDIA/AMD, VMD y SATA (la herramienta y la tabla ya están).
  - `docs/decisiones.md`, entrada nueva del día: HWiNFO deja de empaquetarse; el helper es `asInvoker` y se eleva con `runas` sólo al habilitar o quitar, y después corre por una tarea programada desde `%ProgramFiles%`; la fuente de los módulos de PawnIO (la que el dueño apruebe o «sólo si ya están en el equipo»).

- [ ] **Step 1:** Cambiar la versión y escribir README, backlog y decisiones.
- [ ] **Step 2: Verificación completa** (todo debe pasar antes del commit):
  1. `flutter.bat analyze --no-fatal-infos` → sin errores ni advertencias nuevas.
  2. `flutter.bat test` → todo en verde, incluidos los `nativo`.
  3. `flutter.bat build windows --release` y `build\windows\x64\runner\Release\monitor_sensores_pruebas.exe` → código 0.
  4. `flutter.bat build windows --debug` y `pwsh -File tool/probar_ventana.ps1`, `tool/probar_bandeja.ps1`, `tool/probar_avisos.ps1` → todas las líneas `[OK]`.
  5. `pwsh -File tool/medir_oculta.ps1` (release) → CPU medio < 0,5 %; `dart run tool/probar_sensores.dart` y `tool/medir_motor.dart` → valores como en las tareas 5 y 17.
  6. Capturas con `MONITOR_CAPTURA` de Resumen, Rendimiento, Historial y Ajustes en los dos temas (sin `MONITOR_SIMULAR`, con datos reales) y revisión a ojo contra `docs/diseno/v2/`.
- [ ] **Step 3:** `git commit -m "chore: versión 2.0.0"`
- [ ] **Step 4: No publicar.** No correr `tool/publicar.ps1`. Pedir el OK al dueño por la PM con: versión, resultado de cada verificación del paso 2 y la lista de pendientes manuales:
  - Actualización real 1.2.0 → 2.0.0 con Velopack **con HWiNFO de la v1 abierto** desde `current\hwinfo` (elevado: puede trabar el reemplazo de la carpeta).
  - Lista de PawnIO de la tarea 8 en un equipo que lo tenga.
  - Pendientes manuales de la tanda 1.A (notebook 1366 × 768 al 150 %, Explorer, toast real, No molestar, pantalla completa, `NIM_ADD` al iniciar sesión).
  - 1.S4 en otros equipos.

---

## Notas para quien ejecute

- Después de la 1, las tareas 2, 3, 4, 7 y 9 no dependen entre sí: con subagentes se pueden hacer en paralelo y ahorrar buena parte del día.
- Si una API nativa marcada [verificar] no responde como dice el plan, no se inventa otra: se deja el dato en `null`, se
  anota en la investigación 11 y se sigue (la interfaz ya sabe mostrar «sin datos»).
- La calibración con días reales (1.17) no se puede terminar hoy: la release sale con los valores iniciales de la
  investigación y el replay listo para ajustarlos después.
