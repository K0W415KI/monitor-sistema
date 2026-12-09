# Monitor del sistema

App de escritorio para Windows que muestra, en un solo tablero, cómo viene la máquina: CPU, memoria,
temperaturas, potencia del procesador, batería y salud de los discos.

![Tablero](docs/diseno/captura-normal.png)

## Qué muestra

- **CPU**: uso total, frecuencia del núcleo más rápido y la base, uso y temperatura de cada núcleo.
- **Memoria**: usada, comprometida y lo que ocupa WSL.
- **Temperaturas**: procesador (máximo de la sesión) y de cada núcleo.
- **Potencia**: consumo del procesador y el límite sostenido. Avisa cuando el fabricante lo recorta.
- **Placa de video** dedicada (NVIDIA / AMD): carga, temperatura y punto caliente, potencia, memoria, reloj y ventilador.
- **Batería** (sólo si el equipo tiene): carga, tiempo restante, salud y desgaste.
- **Discos**: cada disco físico con sus unidades, espacio libre, vida restante, temperatura y actividad (S.M.A.R.T.).
- **Procesos**: los cinco que más CPU y más memoria usan.
- **Avisos**: disco casi lleno, freno térmico, potencia recortada, batería baja, fallas S.M.A.R.T.
- Historial de 2 minutos, 15 minutos y 1 hora.

## Hacia la versión 2

La próxima versión suma una capa de inteligencia (detecta sobrecargas, nombra culpables y proyecta), acciones sobre
procesos que decide el usuario, análisis y limpieza de disco, y una ventana nueva que vive en la bandeja. El plan, las
decisiones y la investigación que lo sostiene están en [`docs/`](docs/README.md).

### Uso

- Al cerrar la ventana, la app sigue funcionando junto al reloj. Con clic derecho en su ícono se elige **Abrir**,
  **Pausar avisos 1 h** o **Salir**.
- El tema (claro u oscuro) sigue al de Windows por defecto; se puede fijar en *Ajustes → Apariencia* de la app.
- Cada notificación incluye el botón **Ver detalles**, que abre la ventana en el incidente correspondiente.

## Instalar

Bajar `MonitorDelSistema-win-Setup.exe` del último [release](../../releases) y ejecutarlo. Crea accesos directos
en el escritorio y en el menú Inicio. Se desinstala desde *Configuración → Aplicaciones*.

Desde **Ajustes** se elige si se abre al iniciar sesión y si arranca minimizada.

### Actualizaciones

La app busca versiones nuevas en los releases de este repo a los 20 s de abrirse y después cada 6 horas.
Si hay una, la descarga en segundo plano y muestra **«Versión X lista · Reiniciar»** en el encabezado: un clic y se
reinicia actualizada. Si no se toca, se aplica la próxima vez que se abra. En **Ajustes** está la versión instalada,
el botón *Buscar ahora* y el interruptor para desactivar la búsqueda automática.

La potencia del procesador, la tarjeta gráfica, la batería y la salud de los discos NVMe se leen con APIs de Windows,
sin permiso de administrador. Windows no ofrece la temperatura del procesador: si [HWiNFO](https://www.hwinfo.com/)
está abierto con memoria compartida, se usan sus grados. La app nunca lo abre ni lo incluye.

## Cómo está hecha

Flutter para la interfaz y `dart:ffi` directo contra la API de Windows, sin paquetes nativos de terceros.

| Archivo | Qué hace |
|---|---|
| `lib/nativo.dart` | Llamadas a Windows: tiempos de CPU, memoria, procesos (`NtQuerySystemInformation`), energía, disco, registro y la memoria compartida de HWiNFO (sólo si ya está abierto). |
| `lib/lector.dart` | Lee todo cada 2 s en un *isolate* aparte y manda una muestra a la interfaz. |
| `lib/modelo.dart` | La muestra y el historial (1 h). |
| `lib/graficos.dart` | Curvas suaves con degradado, dibujadas a mano y cacheadas. |
| `lib/inicio.dart` | Inicio con Windows (`HKCU\...\Run`) y el ajuste de actualizaciones. |
| `lib/actualizador.dart` | Actualizaciones con la librería en C de Velopack (`velopack_libc`), en otro *isolate*. |
| `windows/runner/main.cpp` | Atiende los avisos `--veloapp-*` del instalador sin abrir la ventana. |
| `lib/main.dart` | El tablero. |

### Rendimiento

- Entre una lectura y otra no se dibuja nada: no hay animaciones en bucle.
- La curva se calcula una vez por dato; durante el deslizamiento se mueve una imagen, no el vector.
- Minimizada no dibuja y lee cada 10 s.
- Por **Escritorio remoto** Windows dibuja sin placa de video: la app lo detecta y apaga las animaciones.
  Medido así: 0,3-0,5 % de CPU y ~240 MB de RAM (Flutter vacío ya usa ~150 MB).

Para diagnosticar: `MONITOR_PERF=1` escribe el costo de cada cuadro en `%TEMP%\monitor-cuadros.txt`,
y `MONITOR_CAPTURA=ruta.png` guarda una imagen de la ventana a los 12 s.

## Compilar y publicar

Requisitos: Flutter (canal stable), Visual Studio Build Tools con C++, `vpk` 1.2.161
(`dotnet tool install -g vpk --version 1.2.161`) y `gh` con sesión en la cuenta del repo.

```powershell
flutter run -d windows            # desarrollo
.\tool\publicar.ps1               # arma el instalador en releases\
.\tool\publicar.ps1 -Upload       # además lo publica como release v<versión>
```

La versión sale de `pubspec.yaml`. `velopack_libc` no se guarda en el repo: el script la baja la primera vez a
`.cache\` y la verifica por su SHA-256 fijo.

Para probar una actualización sin publicar: `.\tool\publicar.ps1 -VersionPrueba 1.2.0-prueba.1`, instalar ese
Setup, armar otra versión de prueba en una carpeta y abrir la app con `MONITOR_ACTUALIZAR_DESDE=<carpeta>`
(con `MONITOR_ACTUALIZAR_APLICAR=1` la aplica sola apenas la baja).
