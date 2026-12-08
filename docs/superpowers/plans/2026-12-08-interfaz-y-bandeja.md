# Interfaz nueva y bandeja (tanda 1.A) · Plan de implementación

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Reemplazar el tablero con scroll de la v1 por la ventana de la v2 (menú lateral, barra inferior, cinco secciones,
dos temas) y hacer que la app viva en la bandeja con instancia única y notificaciones, usando los datos que ya lee la v1
más reglas de umbral y una fuente simulada de incidentes.

**Architecture:** La interfaz se parte en archivos chicos bajo `lib/ui/`, alimentados por un `EstadoApp`
(`ChangeNotifier`) que recibe las muestras del lector, mantiene el historial en memoria y la lista de incidentes. Los
incidentes salen de un `ProveedorIncidentes`: en esta tanda, reglas de umbral (`ReglasDePiso`) o una simulación
(`MONITOR_SIMULAR`). Las capas de inteligencia (1.8 a 1.16) después implementan el mismo proveedor. Lo nativo (bandeja,
cerrar = ocultar, instancia única, tamaño mínimo, toasts) vive en el runner C++ y habla con Dart por un único
`MethodChannel('monitor/ventana')`.

**Tech Stack:** Flutter para Windows (`C:\src\flutter\bin\flutter.bat`), Dart 3.14, `package:material_ui`, `dart:ffi`
(lo que ya existe), runner Win32 en C++17 con C++/WinRT del Windows SDK para los toasts. Sin paquetes nuevos.

**Spec:** [docs/superpowers/specs/2026-12-08-interfaz-v2-design.md](../specs/2026-12-08-interfaz-v2-design.md)

## Global Constraints

- Sin dependencias nativas de terceros ni paquetes Dart nuevos; la fuente de íconos es un asset (decisión 6 y spec §4).
- La ventana nunca hace scroll; sólo se pagina dentro de una tabla (spec §1 y §2).
- Español neutro, sin voseo; todos los textos visibles en `lib/textos.dart` (spec §5). Ningún literal de texto visible fuera de ese archivo.
- Botones en infinitivo; avisos con el formato «qué pasa · dato concreto»; confianza visible junto a cada explicación.
- Números con coma decimal y espacio antes de `%`, `GB`, `°C`, `W`, `ms`. Números tabulares en todo valor.
- Colores sólo desde los tokens de la paleta (spec §6); ningún `Color(0x…)` fuera de `lib/paleta.dart`.
- Tipografía: Segoe UI Variable; tamaños 10 / 11–12 / 13,5 / 17 / 18–22; pesos 400, 500, 600.
- Tarjetas: radio 10, borde 1 px `ln`, sin sombras. Botones: radio 7. Separación 10 entre tarjetas, margen 12.
- Encabezado 30 px, menú 150 px (56 px en modo íconos), barra inferior 18 px.
- Mínimo de ventana 800 × 520 lógicos, nunca más del 90 % del área de trabajo; inicial 1100 × 720 o 80 % del área.
- Menú sólo íconos si ancho < 1100; modo compacto si ancho < 960 o alto < 640.
- La app nunca cierra, pausa ni borra nada por su cuenta (decisión 1). En esta tanda no hay acciones sobre procesos.
- No se publica ninguna versión hasta terminar la tanda 1 (decisión 6 del diseño visual): no correr `tool/publicar.ps1`.
- Toda salida de la app pasa por el runner (`NIM_DELETE` antes de terminar); nunca `exit()` desde Dart.

## Review Focus

1. **Notebook chica con escala alta (1366 × 768 al 150 %):** la ventana entra, el mínimo se achica y nada desborda → test de desborde a 800 × 520 en la tarea 7 y verificación manual en la tarea 14.
2. **Equipo sin HWiNFO, sin batería o sin GPU (PC de escritorio):** la barra omite lo que falta, las tarjetas dicen por qué → tests en las tareas 7, 8 y 9.
3. **Explorer se reinicia o Windows se apaga con la app oculta:** el ícono reaparece y no queda ícono fantasma → verificación en la tarea 15.
4. **Segunda instancia (doble clic en el acceso directo con la app en la bandeja):** se trae la ventana existente, no se abre otra → verificación en la tarea 14.
5. **Muchos procesos o muchos discos:** las tablas paginan dentro de su tarjeta sin agrandar la ventana → test en la tarea 6 y en la tarea 11.

---

## Estructura de archivos

| Archivo | Responsabilidad |
|---|---|
| `lib/paleta.dart` (nuevo) | Tokens de color oscuro/claro, `ThemeExtension`, acceso `context.p`. |
| `lib/formato.dart` (nuevo) | `f1`, `gb`, `pct`, `grados`, `vatios`, `duracion`, `hora` (sale de `tema.dart`). |
| `lib/textos.dart` (nuevo) | Todos los textos visibles. |
| `lib/iconos.dart` (nuevo) | `IconData` de Material Symbols Rounded y el widget `Icono`. |
| `assets/fuentes/MaterialSymbolsRounded.ttf` (nuevo) | Fuente variable. |
| `lib/incidentes.dart` (nuevo) | Modelo de incidente y proyección, enums, `seccionDe`. |
| `lib/reglas.dart` (nuevo) | `nivelDe` (umbrales de la barra) y `ReglasDePiso` (abre/cierra incidentes). |
| `lib/simulacion.dart` (nuevo) | `ProveedorSimulado` para `MONITOR_SIMULAR`. |
| `lib/estado.dart` (nuevo) | `EstadoApp`: muestra actual, historial, incidentes, sección, pausa. |
| `lib/preferencias.dart` (nuevo; absorbe `inicio.dart`) | Registro HKCU: inicio, tema, notificaciones, actualizaciones. |
| `lib/ventana_nativa.dart` (nuevo) | Lado Dart del canal `monitor/ventana`. |
| `lib/avisos.dart` (nuevo) | Cuándo notificar y qué texto lleva la notificación. |
| `lib/ui/comunes.dart` (nuevo) | `Tarjeta`, `Etiqueta`, `Pildora`, `Boton`, `TablaPaginada`, `Valor`. |
| `lib/ui/marco.dart` (nuevo) | `Marco`: encabezado, menú lateral, contenido, barra inferior, modos. |
| `lib/ui/barra_inferior.dart` (nuevo) | Barra de 18 px. |
| `lib/ui/resumen.dart`, `rendimiento.dart`, `equipo.dart`, `historial.dart`, `disco.dart`, `ajustes.dart` (nuevos) | Una sección cada uno. |
| `lib/main.dart` | Queda sólo el arranque y `MonitorApp`; se borra `Tablero`. |
| `lib/tema.dart`, `lib/inicio.dart` | Se borran al final (tarea 13). |
| `lib/graficos.dart` | Se mantiene; `Grafico` recibe colores por parámetro en lugar de `T`. |
| `windows/runner/main.cpp`, `win32_window.*`, `flutter_window.*` | Instancia única, ocultar al cerrar, tamaño mínimo, canal. |
| `windows/runner/bandeja.cpp/.h` (nuevo) | Ícono, menú y globo de la bandeja. |
| `windows/runner/notificaciones.cpp/.h` (nuevo) | Toasts con botones (C++/WinRT). |
| `test/…` (nuevo) | Un archivo de test por archivo de `lib/` con lógica. `test/ayudas.dart` arma muestras. |

Comandos: `C:\src\flutter\bin\flutter.bat test`, `flutter.bat analyze --no-fatal-infos`,
`flutter.bat build windows --release`. Capturas de verificación: `MONITOR_CAPTURA=ruta.png` (ya existe) más
`MONITOR_SECCION` y `MONITOR_SIMULAR` (tarea 13).

---

### Task 1: Paleta y formatos

**Files:**
- Create: `lib/paleta.dart`, `lib/formato.dart`
- Test: `test/paleta_test.dart`, `test/formato_test.dart`

**Interfaces:**
- Produces:
  - `class Paleta extends ThemeExtension<Paleta>` con campos `Color bg, s1, s2, ln, tx, t2, t3, ac, acTx, warn, crit, ok, chart`; constantes `Paleta.oscura`, `Paleta.clara`; `Color tinte(Color c)` (= `c` al 18 %); `Color bordeAviso` (= `warn` al 45 % sobre `ln`).
  - `extension PaletaDe on BuildContext { Paleta get p; }`
  - `ThemeData temaDe(Paleta p, Brightness b)`: `fontFamily: 'Segoe UI Variable Text'`, fallback `Segoe UI`, `scaffoldBackgroundColor: p.bg`, `extensions: [p]`.
  - `String f1(num v)`, `String gb(num bytes, {int dec = 1})`, `String pct(num v)` (`'86 %'`), `String grados(num v)` (`'61 °C'`), `String vatios(num v)` (`'9,4 W'`), `String duracion(Duration d)` (`'20 min'`, `'1 h 05 min'`), `String hora(DateTime t)` (`'08:42:16'`), `String horaCorta(DateTime t)` (`'08:22'`).
  - `const tabulares = [FontFeature.tabularFigures()]`.

- [ ] **Step 1: Tests que fallan**

```dart
// test/paleta_test.dart
double contraste(Color a, Color b) { /* luminancia relativa WCAG */ }
test('valores oscuros del spec', () {
  expect(Paleta.oscura.bg, const Color(0xFF0E0F11));
  expect(Paleta.oscura.ac, const Color(0xFFF2C230));
  expect(Paleta.clara.ac, const Color(0xFFB88A00));
  expect(Paleta.clara.warn, const Color(0xFFC2570C));
});
test('contraste AA de tx, t2 y acTx en los dos temas', () {
  for (final p in [Paleta.oscura, Paleta.clara]) {
    expect(contraste(p.tx, p.bg), greaterThanOrEqualTo(4.5));
    expect(contraste(p.t2, p.bg), greaterThanOrEqualTo(4.5));
    expect(contraste(p.t2, p.s1), greaterThanOrEqualTo(4.5));
    expect(contraste(p.acTx, p.ac), greaterThanOrEqualTo(4.5));
  }
});
test('lerp devuelve el destino en t=1', () => expect(Paleta.oscura.lerp(Paleta.clara, 1).bg, Paleta.clara.bg));

// test/formato_test.dart
expect(f1(2.14), '2,1'); expect(gb(2.1 * (1 << 30)), '2,1 GB'); expect(pct(86.4), '86 %');
expect(grados(61.2), '61 °C'); expect(vatios(9.43), '9,4 W');
expect(duracion(const Duration(minutes: 20)), '20 min'); expect(duracion(const Duration(minutes: 65)), '1 h 05 min');
expect(hora(DateTime(2026, 12, 8, 8, 42, 16)), '08:42:16'); expect(horaCorta(DateTime(2026, 12, 8, 8, 22)), '08:22');
```

- [ ] **Step 2:** `flutter.bat test test/paleta_test.dart test/formato_test.dart` → FAIL (no existen los archivos).
- [ ] **Step 3:** Implementar con los 13 tokens de la tabla del spec §6, exactos, en los dos temas.
- [ ] **Step 4:** Mismo comando → PASS.
- [ ] **Step 5:** `git commit -m "feat: paleta Grafito y amarillo y formatos"`

### Task 2: Textos en un solo archivo

**Files:**
- Create: `lib/textos.dart`
- Test: `test/textos_test.dart`

**Interfaces:**
- Produces: `abstract final class Tx` con constantes `String` y funciones para textos con datos. Mínimo:
  - Secciones: `resumen = 'Resumen'`, `rendimiento = 'Rendimiento'`, `disco = 'Disco'`, `historial = 'Historial'`, `ajustes = 'Ajustes'`.
  - Encabezado: `miEquipo = 'Mi equipo'`, `enTiempoReal = 'En tiempo real'`, `enPausa = 'En pausa'`, `String sinLecturasDesde(String h) => 'Sin lecturas desde $h'`, `escritorioRemoto = 'Escritorio remoto · sin animaciones'`.
  - Niveles: `info = 'Información'`, `advertencia = 'Advertencia'`, `critico = 'Crítico'`; confianza: `String confianza(String n) => 'Confianza: $n'` con `alta`, `media`, `baja`.
  - Resumen: `ultimos15 = 'Últimos 15 minutos'`, `mayorConsumo = 'Mayor consumo'`, `enAumento = 'en aumento'`, `verDetalles = 'Ver detalles'`, `cpu = 'CPU'`, `memoria = 'Memoria'`, `temperatura = 'Temperatura'`, `potencia = 'Potencia'`, `sinDatosHwinfo = 'Sin datos · Abre HWiNFO con memoria compartida activada'`, `abrirHwinfo = 'Abrir HWiNFO'`.
  - Rendimiento: `incidentes = 'Incidentes'`, `procesos = 'Procesos'`, `equipo = 'Equipo'`, `causaProbable = 'Causa probable'`, `acciones = 'Acciones'`, `procesosInvolucrados = 'Procesos involucrados'`, `cargaRepartida = 'Carga repartida'`, papeles `causa`, `afectado`, `estable`, `esperado`, `String desde(String h, String d) => 'desde $h · $d'`, `String yMas(int n) => 'y $n más'`.
  - Historial: períodos `'1 h'`, `'24 h'`, `'7 días'`, `'30 días'`; `String aprendiendo(int d, int de) => 'Aprendiendo lo normal de este equipo · día $d de $de'`, `sinTendencia = 'Sin tendencia clara'`, `otrasProyecciones = 'Otras proyecciones'`, `String cadaPunto(int p) => 'cada punto: $p % de probabilidad'`.
  - Disco: `libre = 'Libre'`, `actividad = 'Actividad'`, `latencia = 'Latencia'`, `salud = 'Salud'`, `abrirAlmacenamiento = 'Abrir configuración de almacenamiento'`.
  - Barra: `bateria = 'Batería'`, `String libres(String gb) => '$gb libres'`.
  - Bandeja y avisos: `abrir = 'Abrir'`, `pausarAvisos = 'Pausar avisos 1 h'`, `salir = 'Salir'`, `sigueFuncionando = 'La app sigue funcionando junto al reloj'`, `leyendo = 'Leyendo el sistema…'`.
  - Incidentes por regla (ver tarea 4): `memoriaAlta = 'Uso de memoria alto'`, `cpuAlta = 'Uso de CPU alto'`, `temperaturaAlta = 'Temperatura alta'`, `frenoCpu = 'El procesador está frenando por temperatura'`, `frenoGpu = 'La placa de video está frenando por temperatura'`, `potenciaRecortada = 'Potencia recortada'`, `String discoCasiLleno(String u) => 'Disco $u casi lleno'`, `String saludDisco(String d) => 'El disco $d reporta un problema S.M.A.R.T.'`.
  - Ajustes: todos los títulos y descripciones de la v1 (`main.dart` 300–420) reescritos en neutro: «Abrir al iniciar sesión» / «Se abre sola cuando inicias sesión en Windows.»; «Empezar oculta» / «Arranca junto al reloj, sin abrir la ventana.»; «Buscar automáticamente» / «Al abrir la app y cada 6 horas. Descarga en segundo plano.»; más los de tema y notificaciones de la tarea 12.

- [ ] **Step 1: Test que falla** — un test que lee `lib/` y busca voseo y literales fuera de `textos.dart`:

```dart
test('sin voseo en textos.dart', () {
  final s = File('lib/textos.dart').readAsStringSync();
  final voseo = RegExp(r"\b(abrí|revisá|conectá|entrás|tenés|podés|querés|hacé|mirá|elegí|fijate)\b", caseSensitive: false);
  expect(voseo.allMatches(s).map((m) => m.group(0)), isEmpty);
});
test('sin textos visibles fuera de textos.dart en lib/ui', () {
  for (final f in Directory('lib/ui').listSync().whereType<File>()) {
    final s = f.readAsStringSync();
    expect(RegExp(r"Text\(\s*'").hasMatch(s), isFalse, reason: f.path);
  }
});
```

- [ ] **Step 2:** `flutter.bat test test/textos_test.dart` → FAIL.
- [ ] **Step 3:** Crear `lib/textos.dart` y `lib/ui/` (vacía salvo un `.gitkeep` si hace falta).
- [ ] **Step 4:** PASS. **Step 5:** `git commit -m "feat: textos en español neutro en un solo archivo"`

### Task 3: Íconos Material Symbols Rounded

**Files:**
- Create: `assets/fuentes/MaterialSymbolsRounded.ttf`, `assets/fuentes/LICENSE.txt`, `lib/iconos.dart`
- Modify: `pubspec.yaml` (sección `fonts`)
- Test: `test/iconos_test.dart`

**Interfaces:**
- Produces: `abstract final class Ic` con `static const IconData resumen, rendimiento, disco, historial, ajustes, eficiencia, pausar, ignorar, cerrar, administrador, vistaPrevia` (glifos `space_dashboard`, `speed`, `hard_drive`, `history`, `settings`, `eco`, `pause`, `notifications_paused`, `close`, `shield_person`, `visibility`), `fontFamily: 'MaterialSymbolsRounded'`.
  - `class Icono extends StatelessWidget { const Icono(IconData i, {bool activo = false, double tam = 19, Color? color}); }` → `Icon(i, size: tam, fill: activo ? 1 : 0, weight: activo ? 400 : 300, opticalSize: 20, color: color)`.

- [ ] **Step 1: Descargar la fuente** (pedir permiso al dueño antes: archivo `MaterialSymbolsRounded[FILL,GRAD,opsz,wght].ttf` y su `.codepoints`, de `github.com/google/material-design-icons`, carpeta `variablefont`, ≈ 10 MB, licencia Apache 2.0). Guardarla como `assets/fuentes/MaterialSymbolsRounded.ttf` con la licencia al lado. Los codepoints de `Ic` salen del archivo `.codepoints`.
- [ ] **Step 2: Test que falla**

```dart
testWidgets('Icono activo va relleno y con peso 400', (t) async {
  await t.pumpWidget(const Directionality(textDirection: TextDirection.ltr, child: Icono(Ic.resumen, activo: true)));
  final i = t.widget<Icon>(find.byType(Icon));
  expect(i.fill, 1); expect(i.weight, 400); expect(i.icon!.fontFamily, 'MaterialSymbolsRounded');
});
```

- [ ] **Step 3:** Implementar `lib/iconos.dart` y declarar la fuente en `pubspec.yaml`.
- [ ] **Step 4:** `flutter.bat test test/iconos_test.dart` → PASS.
- [ ] **Step 5: Verificar en release** que el recorte de íconos (tree shaking) no rompe los ejes variables: `flutter.bat build windows --release`, abrir la app y comparar el ícono activo (relleno) con uno inactivo (contorno). Si el activo sale igual que el inactivo, agregar `--no-tree-shake-icons` a `tool/publicar.ps1` y anotarlo en el commit.
- [ ] **Step 6:** `git commit -m "feat: íconos Material Symbols Rounded como asset"`

### Task 4: Modelo de incidentes, umbrales y reglas de piso

**Files:**
- Create: `lib/incidentes.dart`, `lib/reglas.dart`, `test/ayudas.dart`
- Test: `test/reglas_test.dart`

**Interfaces:**
- Consumes: `Muestra`, `Disco`, `Gpu` de `lib/modelo.dart`; `Tx` (tarea 2); `Paleta` (tarea 1).
- Produces (en `lib/incidentes.dart`):

```dart
enum Nivel { info, advertencia, critico }
enum TipoIncidente { cpu, memoria, temperatura, espacio, saludDisco, fuga }
enum Seccion { resumen, rendimiento, disco, historial, ajustes }
enum Papel { causa, afectado, estable, esperado }
enum Confianza { alta, media, baja }
Seccion seccionDe(TipoIncidente t); // cpu, memoria, temperatura, fuga → rendimiento; espacio, saludDisco → disco
Color colorDeNivel(Paleta p, Nivel? n); // null/info → p.t2, advertencia → p.warn, critico → p.crit

class Involucrado { final String app; final int procesos; final String consumo; final Papel papel; }
class Causa { final String app; final int procesos; final String consumo; final List<(String, String)> explicacion; } // filas etiqueta-valor ya formateadas
class Incidente {
  final String id; final TipoIncidente tipo; final Nivel nivel; final DateTime desde;
  final String titulo, dato; final Confianza confianza;
  final Causa? causa; final bool cargaRepartida; final List<Involucrado> involucrados;
  final String? unidad; // letra de disco para espacio/saludDisco
  final List<double> serie; final double? limite; // última hora, para el gráfico
}
class Proyeccion {
  final String id, titulo, valor; final Nivel? nivel; final bool destacada, mostrar; final Confianza confianza;
  final List<double>? cuantilesDias; // 20 valores para el gráfico de puntos, sólo si destacada
  final double? p10Dias, p90Dias, medianaDias;
}
abstract interface class ProveedorIncidentes {
  List<Incidente> actualizar(Muestra m); // incidentes abiertos tras procesar la muestra
  List<Proyeccion> get proyecciones;
  (int, int)? get aprendiendo; // (día, de) o null si ya aprendió
}
```

- Produces (en `lib/reglas.dart`):
  - `enum Metrica { cpu, memoria, temperatura, espacio }`
  - `Nivel? nivelDe(Metrica m, double v)` con umbrales: cpu 60 / 85; memoria 75 / 90; temperatura 75 / 90; espacio (% usado) 90 / 95. Devuelve `null` bajo advertencia.
  - `class ReglasDePiso implements ProveedorIncidentes` — abre un incidente **crítico** cuando la métrica está en crítico 15 muestras seguidas (30 s) y lo cierra tras 30 muestras seguidas bajo advertencia. Además abre sin espera: `saludDisco` crítico si `d.fallo || d.adv`; `temperatura` crítico si `m.freno`; `temperatura` advertencia si `m.gpu?.freno`; `cpu` info si `m.potenciaRecortada`. Confianza siempre `baja`, `causa` null e `involucrados` vacía: sin atribución, la pantalla muestra «Mayor consumo» en su lugar. `proyecciones` vacía, `aprendiendo` null. Id estable: `'${tipo.name}:${unidad ?? ''}'`.
  - `Nivel? nivelBarra(Metrica m, double v, List<Incidente> abiertos)`: `critico` sólo si hay un incidente crítico abierto de ese tipo; si no, `advertencia` cuando `nivelDe` da advertencia o crítico; si no, null. (Spec §8: un valor rojo en la barra siempre tiene un incidente crítico detrás.)
- `test/ayudas.dart`: `Muestra muestra({double cpu = 18, double ramPct = 40, double? temp = 61, double? potencia = 9.4, int batPct = 82, bool enchufada = true, List<Map> discos = const [...], bool hwOk = true, bool freno = false, ...})` que arma el `Map` que espera `Muestra.desde`. Con `batPct: 255` el equipo no tiene batería.

- [ ] **Step 1: Tests que fallan** (`test/reglas_test.dart`)

```dart
test('umbrales', () {
  expect(nivelDe(Metrica.memoria, 74.9), isNull);
  expect(nivelDe(Metrica.memoria, 86), Nivel.advertencia);
  expect(nivelDe(Metrica.memoria, 90), Nivel.critico);
  expect(nivelDe(Metrica.espacio, 97), Nivel.critico);
});
test('abre tras 15 muestras críticas y no antes', () {
  final r = ReglasDePiso();
  for (var i = 0; i < 14; i++) { expect(r.actualizar(muestra(ramPct: 95)), isEmpty); }
  final abiertos = r.actualizar(muestra(ramPct: 95));
  expect(abiertos.single.tipo, TipoIncidente.memoria);
  expect(abiertos.single.nivel, Nivel.critico);
  expect(abiertos.single.titulo, Tx.memoriaAlta);
});
test('cierra tras 30 muestras bajo advertencia', () { /* abrir, 29 muestras a 50 → sigue; la 30 → vacío */ });
test('una muestra suelta en advertencia no reinicia el cierre si no vuelve a crítico', () { /* … */ });
test('S.M.A.R.T. abre saludDisco al instante, en la sección Disco', () {
  final i = ReglasDePiso().actualizar(muestra(discos: [discoMap(fallo: true, letras: ['C'])])).single;
  expect(i.tipo, TipoIncidente.saludDisco); expect(seccionDe(i.tipo), Seccion.disco); expect(i.unidad, 'C');
});
test('la barra no pinta rojo sin incidente crítico', () {
  expect(nivelBarra(Metrica.memoria, 95, const []), Nivel.advertencia);
  expect(nivelBarra(Metrica.memoria, 95, [incidente(TipoIncidente.memoria, Nivel.critico)]), Nivel.critico);
});
```

- [ ] **Step 2:** `flutter.bat test test/reglas_test.dart` → FAIL.
- [ ] **Step 3:** Implementar. `dato` de cada regla, ya formateado: memoria «${pct(v)} en uso»; cpu «${pct(v)} sostenido»; espacio «Quedan ${gb(libre)} libres»; temperatura «${grados(t)}».
- [ ] **Step 4:** PASS. **Step 5:** `git commit -m "feat: modelo de incidentes y reglas de umbral"`

### Task 5: Simulación y estado de la app

**Files:**
- Create: `lib/simulacion.dart`, `lib/estado.dart`
- Test: `test/estado_test.dart`

**Interfaces:**
- Consumes: tarea 4; `Muestra`, `Historial` de `modelo.dart`.
- Produces:
  - `class ProveedorSimulado implements ProveedorIncidentes` — devuelve siempre el incidente de la maqueta de Rendimiento (memoria, advertencia, desde hace 20 min, «Uso de memoria alto» · «Chrome aumentó 2,1 GB en 20 min», confianza alta, causa Chrome 12 procesos 6,2 GB con las cuatro filas de explicación del spec §7.2, involucrados Chrome causa / Teams afectado / Visual Studio Code estable / Windows Update esperado) y las proyecciones de la maqueta de Historial (disco C: destacada 12–20 días, mediana 15, 20 cuantiles; fuga Teams «+40 MB/h» advertencia; SSD «≈ 6 años»; batería «60 % · −1 %/mes»; freno «sin riesgo»); `aprendiendo` = `(2, 3)`.
  - `ProveedorIncidentes proveedorPorEntorno(Map<String, String> env)` → `ProveedorSimulado` si `env['MONITOR_SIMULAR'] == '1'`, si no `ReglasDePiso()`.
  - `class EstadoApp extends ChangeNotifier`:
    - `EstadoApp({required ProveedorIncidentes proveedor, DateTime Function() reloj = DateTime.now})`
    - `void recibir(Muestra m)` — agrega al historial; si no está pausado, actualiza `muestra`, `incidentes` y notifica. Siempre pasa la muestra al proveedor (la detección corre aunque la ventana esté oculta o en pausa).
    - getters `Muestra? muestra`, `Historial historial`, `List<Incidente> incidentes`, `List<Proyeccion> proyecciones`, `(int, int)? aprendiendo`, `DateTime? ultimaLectura`.
    - `Seccion seccion` + `void ir(Seccion s)`; `String? incidenteSeleccionado` + `void verIncidente(String id)` (cambia a `seccionDe` del tipo).
    - `int insignia(Seccion s)` — incidentes abiertos de esa sección.
    - `bool pausado` + `void alternarPausa()`; `bool oculto` + `void set oculto(bool)`.
    - `bool get atrasada` — `reloj() - ultimaLectura > 10 s`.
    - `Stream<Incidente> get nuevos` — emite cada incidente cuyo id no estaba abierto en la muestra anterior (lo usa `avisos.dart`).

- [ ] **Step 1: Tests que fallan**

```dart
test('insignia cuenta los incidentes de la sección', () {
  final e = EstadoApp(proveedor: ProveedorSimulado())..recibir(muestra());
  expect(e.insignia(Seccion.rendimiento), 1); expect(e.insignia(Seccion.disco), 0);
});
test('verIncidente cambia a la sección del tipo', () { /* … */ expect(e.seccion, Seccion.rendimiento); });
test('en pausa no cambia la muestra visible pero el proveedor sigue', () { /* reglas abren igual tras 15 muestras con pausa */ });
test('atrasada tras 10 s sin lectura', () { /* reloj falso */ });
test('nuevos emite una sola vez por incidente', () async { /* dos recibir seguidos → una emisión */ });
test('MONITOR_SIMULAR=1 elige la simulación', () => expect(proveedorPorEntorno({'MONITOR_SIMULAR': '1'}), isA<ProveedorSimulado>()));
```

- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: estado de la app y fuente simulada de incidentes"`

### Task 6: Componentes comunes

**Files:**
- Create: `lib/ui/comunes.dart`
- Test: `test/ui/comunes_test.dart`

**Interfaces:**
- Consumes: `Paleta`, `Icono`, `Nivel`.
- Produces:
  - `Tarjeta({String? etiqueta, Widget? accesorio, required Widget child, Color? borde, EdgeInsets padding = const EdgeInsets.fromLTRB(12, 10, 12, 10)})` — fondo `s1`, borde `ln` (o `borde`), radio 10, etiqueta en mayúsculas 10 px peso 600 espaciado 1 color `t2`.
  - `Pildora(String texto, {Nivel? nivel})` — sin nivel: fondo `s2`, texto `t2`; con nivel: `tinte(color)` y texto del color. 10–10,5 px peso 600, radio 99.
  - `enum TipoBoton { principal, secundario, peligro }`; `Boton(String texto, {IconData? icono, TipoBoton tipo = TipoBoton.secundario, VoidCallback? onTap})` — principal: fondo `ac`, texto `acTx`; secundario: borde `ln`, texto `tx`; peligro: borde `crit` al 50 % sobre `ln`, texto `crit`. Radio 7, 11 px peso 500/600.
  - `FilaDato(String etiqueta, String valor, {Color? color})` — etiqueta `t2`, valor `tx` peso 500 tabular.
  - `TablaPaginada({required List<String> columnas, required List<List<Widget>> filas, Set<int> derecha = const {}})` — calcula con `LayoutBuilder` cuántas filas de 28 px entran; si no entran todas, muestra las que entran menos una y una última fila «y N más» (`Tx.yMas`) que al tocarla avanza de página; la última página vuelve al inicio. Nunca desborda.
  - `Valor(String numero, String unidad, {double tam = 22, Color? color})` — número peso 600 tabular, unidad al 50 % en `t2`.

- [ ] **Step 1: Tests que fallan**

```dart
testWidgets('TablaPaginada con 40 filas en 200 px no desborda y ofrece «y N más»', (t) async {
  await t.pumpWidget(envolver(SizedBox(height: 200, child: TablaPaginada(columnas: const ['Proceso'], filas: [for (var i = 0; i < 40; i++) [Text('p$i')]]))));
  expect(t.takeException(), isNull);
  expect(find.textContaining('más'), findsOneWidget);
  await t.tap(find.textContaining('más')); await t.pump();
  expect(find.text('p0'), findsNothing);
});
testWidgets('Boton peligro usa crit', (t) async { /* color del texto == Paleta.oscura.crit */ });
```

`envolver(Widget w, {Paleta p = Paleta.oscura, Size tam = const Size(1100, 720)})` va en `test/ayudas.dart`.

- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: componentes comunes de la interfaz"`

### Task 7: Marco de la ventana y barra inferior

**Files:**
- Create: `lib/ui/marco.dart`, `lib/ui/barra_inferior.dart`
- Test: `test/ui/marco_test.dart`, `test/ui/barra_inferior_test.dart`

**Interfaces:**
- Consumes: `EstadoApp`, `nivelBarra`, componentes comunes.
- Produces:
  - `Marco({required EstadoApp estado, required String equipo, required Map<Seccion, WidgetBuilder> secciones})` — encabezado 30 px (spec §2), menú lateral, contenido de `estado.seccion` con margen 12, barra inferior.
  - `enum ModoMarco { normal, iconos, compacto }`; `ModoMarco modoPara(Size s)` → compacto si `s.width < 960 || s.height < 640`; íconos si `s.width < 1100`; si no normal. Se expone a las secciones con `ModoMarco.de(context)` (InheritedWidget `AlcanceModo`).
  - Menú: ítems `Resumen, Rendimiento, Disco, Historial`, espacio flexible, `Ajustes`. Activo: fondo `s2`, filete izquierdo 2 px `ac`, `Icono(activo: true, color: ac)`. Insignia `Pildora('${n}', nivel: advertencia)` si `estado.insignia(s) > 0` (crítico si alguno de esos incidentes es crítico). En modo íconos/compacto: 56 px, sólo íconos, `Tooltip` con el nombre.
  - Encabezado: `Tx.miEquipo` peso 600 `tx`, `equipo` en `t2` 11 px; a la derecha punto 6 px (`ok`, o `t3` si `atrasada`) y `enTiempoReal` / `enPausa` / `sinLecturasDesde(hora)`; `escritorioRemoto` si `muestra.remoto`.
  - `BarraInferior({required EstadoApp estado})` — 18 px, 10 px, fondo `bg`, borde superior `ln`. Ítems en orden: `CPU pct`, `RAM pct`, `grados` (si `cpuTemp != null`), `C: libres(gb)` (disco de sistema = el que contiene la letra `C`; si no hay, el primero), `Batería pct` (si `tieneBateria`). Etiquetas `t3`, valores `t2`, el par en `colorDeNivel` si `nivelBarra` no es null. Separador: punto de 2 px `t3` al 60 %, margen 9 px. A la derecha: punto 5 px `ok` (o `t3` si atrasada) y `hora(ultimaLectura)`. Clic en CPU/RAM/temperatura/batería → `ir(rendimiento)`; en disco → `ir(disco)`.

- [ ] **Step 1: Tests que fallan**

```dart
testWidgets('barra omite temperatura y batería si no hay', (t) async {
  final e = estadoCon(muestra(temp: null, batPct: 255));
  await t.pumpWidget(envolver(BarraInferior(estado: e)));
  expect(find.textContaining('°C'), findsNothing); expect(find.textContaining(Tx.bateria), findsNothing);
});
testWidgets('RAM en advertencia va en warn y sin incidente nunca en crit', (t) async { /* ramPct: 95, ReglasDePiso con 1 muestra */ });
testWidgets('barra mide 18 px', (t) async { expect(t.getSize(find.byType(BarraInferior)).height, 18); });
for (final tam in const [Size(800, 520), Size(959, 639), Size(1100, 720), Size(1920, 1080)]) {
  testWidgets('marco sin desbordes a $tam en todas las secciones', (t) async {
    for (final s in Seccion.values) { /* pump Marco con secciones reales (tarea 13 las conecta; aquí, Placeholder) y ProveedorSimulado */ expect(t.takeException(), isNull); }
  });
}
test('modos', () {
  expect(modoPara(const Size(1200, 720)), ModoMarco.normal);
  expect(modoPara(const Size(1000, 720)), ModoMarco.iconos);
  expect(modoPara(const Size(1200, 600)), ModoMarco.compacto);
});
testWidgets('clic en la insignia lleva a la sección', (t) async { /* tap en Rendimiento → estado.seccion */ });
```

- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: marco de la ventana, menú lateral y barra inferior"`

### Task 8: Resumen

**Files:**
- Create: `lib/ui/resumen.dart`
- Modify: `lib/graficos.dart` — `Grafico` y `_CurvaPainter` reciben `Color linea, Color grilla, Color? advertencia, Color? critico` en lugar de leer `T`.
- Test: `test/ui/resumen_test.dart`

**Interfaces:**
- Consumes: `EstadoApp`, componentes, `Grafico`, `Cuadros` (de `graficos.dart`).
- Produces: `Resumen({required EstadoApp estado})`.
  - Franja (sólo si hay incidentes): el de mayor nivel; `Pildora(nivel)`, «titulo · dato» 13,5 px peso 600, `Boton(Tx.verDetalles, tipo: principal)` → `estado.verIncidente(id)`; borde `bordeAviso`.
  - 4 tarjetas: CPU, Memoria, Temperatura, Potencia — `Valor` + minigráfico 26 px de los últimos 2 min; en `warn` si `nivelDe` da nivel; sin dato: texto `Tx.sinDatosHwinfo` en `t2` y `Boton(Tx.abrirHwinfo)` que manda `'hwinfo'` al lector (el `SendPort` llega por `Resumen(onAbrirHwinfo: …)`). En modo compacto no hay minigráficos.
  - «Últimos 15 minutos»: serie del recurso del incidente principal en `warn`; sin incidente, CPU y memoria en `chart`.
  - «Mayor consumo»: `topMem` (memoria) o `topCpu` (resto), hasta 5 filas, nombre `tx` y valor `t2`; con causa, «en aumento» en `warn` al lado de la app causa.

- [ ] **Step 1: Tests que fallan:** sin incidentes no hay franja; con `ProveedorSimulado` la franja muestra «Uso de memoria alto · Chrome aumentó 2,1 GB en 20 min» y «Ver detalles» lleva a Rendimiento; sin HWiNFO la tarjeta de temperatura muestra `Tx.sinDatosHwinfo`; con `ramPct: 86` el valor de memoria es `warn`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: sección Resumen"`

### Task 9: Rendimiento (Incidentes, Procesos, Equipo)

**Files:**
- Create: `lib/ui/rendimiento.dart`, `lib/ui/equipo.dart` (núcleos, placa de video y batería, portados de `main.dart` 628–760 con la paleta nueva y `Tx`)
- Test: `test/ui/rendimiento_test.dart`

**Interfaces:**
- Consumes: `EstadoApp`, `Incidente`, componentes, `Grafico`.
- Produces: `Rendimiento({required EstadoApp estado})`; `enum VistaRendimiento { incidentes, procesos, equipo }`, guardada en el estado de la sección; inicial `incidentes` si hay alguno de la sección, si no `procesos`; si `estado.incidenteSeleccionado` es de esta sección, abre en ese.
  - Selector segmentado arriba: `Incidentes (n)` · `Procesos` · `Equipo` (estilo `.seg` de la maqueta: borde `ln`, activo `s2`).
  - **Incidentes:** si hay más de uno, lista compacta (una línea por incidente, `Pildora` + título + `desde`) y el seleccionado debajo. Detalle según spec §7.2: encabezado con `Pildora(nivel)`, título 17 px, `Tx.desde(horaCorta, duracion)`, `Tx.confianza` a la derecha; grilla 1,3 : 1 con «Causa probable» (o `Tx.cargaRepartida`, o —si `causa == null`— «Mayor consumo» con el top del recurso) y, en su lugar de «Acciones», nada en esta tanda (la columna izquierda ocupa todo el ancho); abajo, gráfico de `serie` con `limite` punteado en `crit` y la tabla «Procesos involucrados» con `Pildora` por papel (`causa` con nivel advertencia, el resto neutras). Incidentes de tipo `espacio`: botón secundario `Tx.abrirAlmacenamiento` que manda `'ms-settings:storagesense'` al lector.
  - **Procesos:** `TablaPaginada` con columnas Proceso · CPU · Memoria, ordenable tocando el encabezado (CPU por defecto). Filas: unión de `topCpu` (agrupado por nombre sumando %) y `topMem`. Sin columna de energía.
  - **Equipo:** tarjetas Núcleos, Placa de video (si `gpu != null`), Batería (si `tieneBateria`), en una fila; en compacto, Núcleos sin GHz.

- [ ] **Step 1: Tests que fallan:** con `ProveedorSimulado` abre en Incidentes y muestra «Causa probable», «Chrome», las cuatro filas de explicación y la píldora «causa»; sin incidentes abre en Procesos; en Equipo sin GPU ni batería sólo hay Núcleos; ninguna vista desborda a 800 × 520; no aparece ningún texto de acciones (`Modo eficiencia`, `Pausar`, `Cerrar`).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: sección Rendimiento con incidentes, procesos y equipo"`

### Task 10: Historial

**Files:**
- Create: `lib/ui/historial.dart`
- Test: `test/ui/historial_test.dart`

**Interfaces:**
- Consumes: `EstadoApp.historial`, `proyecciones`, `aprendiendo`.
- Produces: `HistorialPantalla({required EstadoApp estado})` (no `Historial`, que ya existe en `modelo.dart`).
  - Selector de período con **sólo los períodos que tienen datos**: en esta tanda, `1 h` (el historial en memoria cubre 1 h). Los demás aparecen cuando exista el historial persistente (tarea 1.8 del backlog); no se muestran deshabilitados.
  - Gráfico principal: CPU, memoria y temperatura de la última hora en `chart` (una a la vez, con un selector Métrica), reducido a ≤ 300 puntos tomando mínimo y máximo por cubo (M4 simplificado) para no perder picos.
  - Si hay una proyección `destacada && mostrar`: tarjeta con `titulo`, «entre {p10} y {p90} días» 18 px peso 600, gráfico de 20 puntos (`cuantilesDias` agrupados por día, cada punto un círculo de 7 px en `t3`) y `Tx.cadaPunto(5)` · «más probable: {mediana} días». El gráfico principal suma la proyección punteada en `ac` y la banda p10–p90 al 12 %.
  - «Otras proyecciones»: `FilaDato(titulo, valor, color: colorDeNivel)` de las que tienen `mostrar`.
  - `aprendiendo != null` → `Tx.aprendiendo(d, de)` arriba a la derecha y, si no hay proyecciones, `Tx.sinTendencia` en su lugar.

- [ ] **Step 1: Tests que fallan:** con `ReglasDePiso` sólo hay un período («1 h») y no hay tarjeta de proyección; con `ProveedorSimulado` aparece «entre 12 y 20 días», 20 puntos y «Aprendiendo lo normal de este equipo · día 2 de 3»; una proyección con `mostrar: false` no aparece; la reducción de puntos conserva el máximo de una serie con un pico aislado.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar `List<double> reducirConPicos(List<double> v, int max)` en `lib/graficos.dart` y la pantalla. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: sección Historial con proyecciones"`

### Task 11: Disco (tanda 1)

**Files:**
- Create: `lib/ui/disco.dart` (porta `_discos` y `_disco` de `main.dart` 761–830)
- Test: `test/ui/disco_test.dart`

**Interfaces:**
- Consumes: `Muestra.discos`, incidentes de tipo `espacio` y `saludDisco`.
- Produces: `DiscoPantalla({required EstadoApp estado})`.
  - Encabezado: `Tx.disco` 17 px y, si hay más de un disco, selector segmentado por unidad (letras o nombre).
  - Tarjetas del disco elegido: Libre (`Valor` en GB; en `crit`/`warn` según `nivelBarra(espacio)`; abajo «de {total} · {uso} % usado»), Salud (vida % + temperatura + TB escritos, si HWiNFO lo da). **Actividad** sólo si `actividad != null`; **Latencia** no se muestra en esta tanda. Sin botón «Analizar como administrador» ni las secciones de espacio y limpieza (spec §7.4).
  - Debajo: incidentes de la sección (si hay) con el mismo detalle compacto de Rendimiento; y la lista de discos de la v1 (nombre, unidades, barra de uso, S.M.A.R.T.) dentro de `TablaPaginada`.

- [ ] **Step 1: Tests que fallan:** un disco al 97 % muestra Libre en `crit` sólo con incidente abierto (con `ReglasDePiso` tras 15 muestras); con 12 discos la lista pagina y no desborda; no aparecen «Analizar como administrador» ni «Se puede liberar».
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: sección Disco de la tanda 1"`

### Task 12: Ajustes y preferencias

**Files:**
- Create: `lib/preferencias.dart` (mueve todo `lib/inicio.dart` y suma tema y notificaciones), `lib/ui/ajustes.dart` (porta el diálogo de `main.dart` 282–430 a sección)
- Test: `test/preferencias_test.dart`, `test/ui/ajustes_test.dart`

**Interfaces:**
- Consumes: `registro`, `escribirRegistro`, `borrarRegistro` de `nativo.dart`.
- Produces:
  - `enum TemaElegido { sistema, claro, oscuro }`; `TemaElegido leerTema()` / `bool guardarTema(TemaElegido)` en `HKCU\Software\MonitorDelSistema`, valor `Tema` (`sistema` por defecto).
  - `class PrefAvisos { final bool activos; final Nivel minimo; final bool noMolestarPantallaCompleta; }`; `PrefAvisos leerAvisos()` / `bool guardarAvisos(PrefAvisos)` (valores `Avisos`, `AvisosNivel`, `AvisosPantallaCompleta`; por defecto `true`, `advertencia`, `true`).
  - Lo de `inicio.dart` sin cambios de firma: `Inicio`, `leerInicio`, `guardarInicio`, `leerAutoActualizar`, `guardarAutoActualizar`, `corregirRuta`. La opción «Empezar minimizada» pasa a llamarse «Empezar oculta» (el argumento sigue siendo `--minimizada`).
  - Para los tests: las funciones reciben un `AlmacenPref` (interfaz con `String? leer(String nombre)`, `bool escribir(String nombre, String valor)`) con implementación por registro por defecto y una en memoria en los tests.
  - `AjustesPantalla({required EstadoApp estado, required ValueNotifier<TemaElegido> tema, required SendPort controlAct, required ValueListenable<EstadoAct> act})` — tarjetas: Apariencia (segmentado Sistema / Claro / Oscuro, aplica en vivo), Inicio, Avisos (activos, nivel mínimo Advertencia/Crítico, no molestar en pantalla completa), Actualizaciones (lo de la v1), Acerca de (versión y créditos de HWiNFO y de la fuente de íconos). Privacidad del historial queda para la tarea 1.19 del backlog.

- [ ] **Step 1: Tests que fallan:** valores por defecto; ida y vuelta de cada preferencia con el almacén en memoria; tocar «Claro» cambia el `ValueNotifier`; la sección no desborda a 800 × 520 (si no entra, las tarjetas pasan a dos columnas; si tampoco, Actualizaciones y Acerca de comparten tarjeta).
- [ ] **Step 2:** FAIL. **Step 3:** Implementar y borrar `lib/inicio.dart` actualizando sus imports. **Step 4:** PASS.
- [ ] **Step 5:** `git commit -m "feat: Ajustes como sección, tema y preferencias de avisos"`

### Task 13: Conectar todo en main.dart

**Files:**
- Modify: `lib/main.dart` (queda `main`, `_medirCuadros`, `MonitorApp`), `lib/graficos.dart` (deja de importar `tema.dart`)
- Delete: `lib/tema.dart` (mover `Diag` a `lib/diagnostico.dart`)
- Test: `test/app_test.dart`

**Interfaces:**
- Consumes: todo lo anterior.
- Produces: `MonitorApp({required Stream<Map<String, Object?>> datos, required SendPort control, required Stream<EstadoAct> actualizaciones, required SendPort controlAct, required String equipo, required EstadoApp estado, required VentanaNativa ventana})`.
  - `MaterialApp(themeMode:)` según `TemaElegido`; `theme: temaDe(Paleta.clara, light)`, `darkTheme: temaDe(Paleta.oscura, dark)`. Con `sistema`, Flutter sigue a Windows (`platformBrightness`) y cambia en vivo.
  - `home`: `Tx.leyendo` centrado hasta la primera muestra; después `Marco` con las cinco secciones.
  - `AppLifecycleListener` como en la v1: `onHide` → `estado.oculto = true` y `control.send(10000)`; `onShow` → `false` y `2000`.
  - Diagnóstico nuevo: `MONITOR_SECCION=resumen|rendimiento|disco|historial|ajustes` fija la sección inicial; `MONITOR_TEMA=claro|oscuro` fuerza el tema. Con `MONITOR_CAPTURA` (ya existe) sirven para generar capturas de verificación.

- [ ] **Step 1: Test que falla:** `testWidgets` que arma `MonitorApp` con un `Stream` de una muestra y `MONITOR_SIMULAR`, recorre las cinco secciones en tema claro y oscuro a 800 × 520 y 1100 × 720 sin excepciones, y comprueba que `lib/` ya no contiene `class T ` ni `Color(0x` fuera de `paleta.dart`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar y borrar `Tablero` y `tema.dart`. **Step 4:** `flutter.bat test` (todo) y `flutter.bat analyze --no-fatal-infos` → sin errores.
- [ ] **Step 5: Capturas:** con la app en debug, generar las diez capturas (5 secciones × 2 temas) con `MONITOR_SIMULAR=1`, `MONITOR_SECCION`, `MONITOR_TEMA` y `MONITOR_CAPTURA=docs/diseno/v2/app-<seccion>-<tema>.png`, y compararlas a ojo con las maquetas de `docs/diseno/v2/`. Diferencias de estructura o color se corrigen antes del commit.
- [ ] **Step 6:** `git commit -m "feat: la ventana nueva reemplaza al tablero de la v1"`

### Task 14: Runner: cerrar = ocultar, instancia única, tamaño y canal

**Files:**
- Modify: `windows/runner/main.cpp`, `win32_window.cpp/.h`, `flutter_window.cpp/.h`
- Create: `lib/ventana_nativa.dart`
- Test: `test/ventana_nativa_test.dart` (lado Dart, con `TestDefaultBinaryMessengerBinding`)

**Interfaces:**
- Produces (canal `MethodChannel('monitor/ventana')`, códec estándar):
  - Dart → C++: `mostrar()`, `ocultar()`, `salir()`, `bandeja({String tooltip, String nivel /* '', 'advertencia', 'critico' */})`, `textosBandeja({String abrir, String pausar, String salir})`, `notificar({String id, String titulo, String cuerpo, List<Map> botones /* {id, texto} */})`, `globo({String titulo, String cuerpo})`, `pantallaCompleta() → bool`.
  - C++ → Dart: `cerrada()` (la primera vez que se oculta por cerrar), `pausarAvisos()`, `notificacion({String id, String boton /* '' = clic en el cuerpo */})`, `mostrada()`.
  - `class VentanaNativa { VentanaNativa([MethodChannel canal]); Future<void> mostrar(); … ; Stream<EventoVentana> get eventos; }` con `sealed class EventoVentana` y subclases `Cerrada`, `PausarAvisos`, `ClicNotificacion(String id, String boton)`, `Mostrada`.
- Comportamiento C++:
  - Clase de ventana `MonitorDelSistemaVentana` (reemplaza `FLUTTER_RUNNER_WIN32_WINDOW`).
  - `main.cpp`, después del bloque `--veloapp-`: `CreateMutexW(nullptr, TRUE, L"Local\\MonitorDelSistema")`; si `GetLastError() == ERROR_ALREADY_EXISTS`: `FindWindowW(L"MonitorDelSistemaVentana", nullptr)` → `PostMessageW(hwnd, RegisterWindowMessageW(L"MonitorDelSistema.Mostrar"), 0, 0)` y salir con `EXIT_SUCCESS`.
  - Tamaño inicial: 1100 × 720 lógicos escalados por el DPI del monitor primario, o el 80 % del área de trabajo si no entra, centrado; si existe `HKCU\Software\MonitorDelSistema\Ventana` (REG_BINARY `WINDOWPLACEMENT`) y cae dentro de algún monitor, se usa ésa. Se guarda al ocultar y al salir.
  - `WM_GETMINMAXINFO`: `ptMinTrackSize = min(MulDiv(800|520, dpi, 96), 90 % del área de trabajo del monitor de la ventana)`.
  - `WM_CLOSE` se atiende **antes** de `HandleTopLevelWindowProc`: si no viene de `salir`, `ShowWindow(SW_HIDE)`, avisar `cerrada` la primera vez, `return 0`.
  - Mensaje `MonitorDelSistema.Mostrar` → `ShowWindow(SW_RESTORE)` + `SetForegroundWindow`.
  - Con `--minimizada` la ventana no se muestra (queda sólo en la bandeja); se reemplaza el `SW_SHOWMINNOACTIVE` actual.
  - `salir`: `NIM_DELETE` (tarea 15), guardar posición, `DestroyWindow`.
  - Dart: al recibir `cerrada`, `ventana.globo(titulo: Tx.sigueFuncionando, cuerpo: '')` una sola vez por instalación (preferencia `AvisoCerrar`). El actualizador (`EstadoAct.fase == 'salir'`) llama a `ventana.salir()` en lugar de `exit(0)`.

- [ ] **Step 1: Test Dart que falla:** `VentanaNativa` traduce las llamadas entrantes a `EventoVentana` y envía `notificar` con el mapa exacto.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar lado Dart y C++. **Step 4:** `flutter.bat test` → PASS; `flutter.bat build windows --debug` compila.
- [ ] **Step 5: Verificación manual** (anotar el resultado en el mensaje del commit):
  1. Cerrar con la X → la ventana desaparece, el proceso sigue (`Get-Process monitor_sistema`), el uso de CPU baja.
  2. Abrir el exe otra vez → vuelve la ventana existente; hay un solo proceso.
  3. Achicar la ventana: no baja de 800 × 520 al 100 %; con escala 150 % en una pantalla de 1366 × 768 (o simulada con `Configuración > Pantalla`) entra completa.
  4. Cerrar, salir y volver a abrir → misma posición y tamaño.
  5. Arrancar con `--minimizada` → no aparece ventana.
- [ ] **Step 6:** `git commit -m "feat: cerrar oculta la ventana, instancia única y tamaño mínimo"`

### Task 15: Runner: ícono de la bandeja

**Files:**
- Create: `windows/runner/bandeja.cpp`, `windows/runner/bandeja.h`
- Modify: `windows/runner/CMakeLists.txt` (agregar fuentes), `flutter_window.cpp`, `lib/main.dart` o `lib/estado.dart` (quién actualiza el tooltip)

**Interfaces:**
- Consumes: canal de la tarea 14 (`bandeja`, `textosBandeja`).
- Produces: `class Bandeja { bool Crear(HWND, HICON); void Actualizar(const std::wstring& tooltip, int nivel); void Globo(const std::wstring& titulo, const std::wstring& cuerpo); void Eliminar(); bool Manejar(UINT msg, WPARAM, LPARAM); }`.
  - `Shell_NotifyIconW(NIM_ADD)` con `uID = 1`, `NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP`, `uCallbackMessage = WM_APP + 1`, luego `NIM_SETVERSION` con `NOTIFYICON_VERSION_4`. Sin `NIF_GUID`.
  - Ícono `LoadIconMetric(..., LIM_SMALL)`; recargar en `WM_DPICHANGED`. Nivel 1/2: el mismo ícono con un punto de 40 % del lado, abajo a la derecha, en `#F28C28` / `#EF5350`, compuesto en tiempo de ejecución (DIB de 32 bits + `CreateIconIndirect`). Cachear los tres.
  - `WM_LBUTTONUP` / `NIN_SELECT` → mostrar ventana. `WM_CONTEXTMENU` → `SetForegroundWindow` → `TrackPopupMenu(TPM_RETURNCMD | TPM_RIGHTBUTTON)` con Abrir · Pausar avisos 1 h · separador · Salir (textos recibidos por `textosBandeja`) → `PostMessage(WM_NULL)`.
  - `RegisterWindowMessageW(L"TaskbarCreated")` → volver a `NIM_ADD` con el último estado.
  - `WM_ENDSESSION` con `wParam == TRUE` y salida por `salir` → `NIM_DELETE` antes de destruir.
  - Dart: cada muestra, `ventana.bandeja(tooltip: 'CPU 18 % · RAM 86 % · 61 °C', nivel: …)` sólo si cambió el texto o el nivel (el nivel es el del incidente más grave abierto).

- [ ] **Step 1:** Implementar y compilar (`flutter.bat build windows --debug`).
- [ ] **Step 2: Verificación manual:**
  1. El ícono aparece al arrancar; el tooltip muestra CPU, RAM y temperatura y se actualiza.
  2. Con `MONITOR_SIMULAR=1` el ícono tiene el punto naranja.
  3. Clic → abre; clic derecho → menú; «Salir» → el ícono desaparece al instante (sin ícono fantasma al pasar el mouse).
  4. `Stop-Process -Name explorer` (Explorer se relanza solo) → el ícono vuelve.
  5. Cerrar sesión de Windows con la app oculta → al volver no queda ícono fantasma.
  6. Actualización de Velopack simulada (`MONITOR_ACTUALIZAR_APLICAR=1` con una versión local, como en la v1) → sale limpia.
- [ ] **Step 3:** `git commit -m "feat: ícono en la bandeja con menú y nivel del incidente"`

### Task 16: Notificaciones y avisos

**Files:**
- Create: `windows/runner/notificaciones.cpp`, `windows/runner/notificaciones.h`, `lib/avisos.dart`
- Modify: `windows/runner/CMakeLists.txt` (`windowsapp.lib`), `main.cpp` (`SetCurrentProcessExplicitAppUserModelID(L"velopack.MonitorDelSistema")`)
- Test: `test/avisos_test.dart`

**Interfaces:**
- Consumes: `EstadoApp.nuevos`, `PrefAvisos`, `VentanaNativa`.
- Produces:
  - C++: `bool Notificar(HWND, const std::wstring& id, const std::wstring& titulo, const std::wstring& cuerpo, const std::vector<std::pair<std::wstring, std::wstring>>& botones)` con C++/WinRT (`ToastNotificationManager::CreateToastNotifier(L"velopack.MonitorDelSistema")`), XML `ToastGeneric` con `arguments="id=…"` y botones `activationType="foreground"` `arguments="id=…&boton=…"`. El evento `Activated` llega en otro hilo: copiar los argumentos y `PostMessageW` a la ventana; recién en el hilo de la ventana se invoca el canal. Si `CreateToastNotifier` o `Show` fallan (sin AUMID en `flutter run`), devolver `false` y usar el globo `NIF_INFO`. `pantallaCompleta` = `SHQueryUserNotificationState` en `QUNS_BUSY`, `QUNS_RUNNING_D3D_FULL_SCREEN` o `QUNS_PRESENTATION_MODE`.
  - Dart: `class Avisos { Avisos(EstadoApp e, VentanaNativa v, PrefAvisos Function() prefs, {DateTime Function() reloj}); void pausar(Duration d); }`.
  - Regla: notificar un incidente nuevo si los avisos están activos, `nivel >= prefs.minimo`, no hay pausa vigente, y (la ventana está oculta o no tiene el foco); si `noMolestarPantallaCompleta` y `pantallaCompleta()` → no. Máximo un aviso cada 5 min por tipo. Título = `titulo`, cuerpo = `dato`, botones = `[Ver detalles]`.
  - `ClicNotificacion` (cuerpo o «Ver detalles») → `ventana.mostrar()` + `estado.verIncidente(id)`. `PausarAvisos` (menú) → `pausar(1 h)`.

- [ ] **Step 1: Tests que fallan:** con ventana visible y con foco no notifica; oculta notifica una vez; con nivel mínimo crítico no notifica una advertencia; dentro de la pausa no notifica y después sí; dos incidentes del mismo tipo en 5 min → un solo aviso; el clic abre la sección del incidente.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar Dart y C++. **Step 4:** PASS y compila.
- [ ] **Step 5: Verificación manual** con el instalado por Velopack (AUMID real) y con `flutter run` (globo): `MONITOR_SIMULAR=1`, ocultar la ventana → llega el toast «Uso de memoria alto» / «Chrome aumentó 2,1 GB en 20 min» con «Ver detalles»; el botón abre Rendimiento en el incidente. Con No molestar activo de Windows, el punto del ícono sigue indicando el incidente.
- [ ] **Step 6:** `git commit -m "feat: notificaciones de Windows con botón y pausa de avisos"`

### Task 17: Consumo con la ventana oculta y cierre de la tanda 1.A

**Files:**
- Modify: `docs/backlog.md` (marcar 1.1 a 1.7 y 1.1b–1.1d), `README.md` (sección de uso: bandeja y tema)
- Create: `tool/medir_oculta.ps1`

**Interfaces:**
- Produces: `tool/medir_oculta.ps1` — arranca el exe de release con `--minimizada`, espera 60 s, mide durante 5 min `TotalProcessorTime` del proceso y escribe `% CPU medio` y memoria privada.

- [ ] **Step 1:** `flutter.bat build windows --release` y correr `tool/medir_oculta.ps1`. Esperado: CPU medio < 0,5 %. Si es mayor, con `MONITOR_PERF=1` confirmar que no se dibujan cuadros estando oculta y corregir antes de seguir.
- [ ] **Step 2:** Anotar los números medidos en `docs/backlog.md` (tarea 1.7) y marcar las tareas hechas.
- [ ] **Step 3:** `git commit -m "docs: tanda 1.A terminada, consumo medido con la ventana oculta"`

No publicar. La versión se publica al terminar toda la tanda 1, con el OK que corresponde.
