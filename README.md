# Monitor del sistema

App de escritorio para Windows que muestra, en un solo tablero, cómo viene la máquina: CPU, memoria,
temperaturas, potencia del procesador, batería y salud de los discos.

![Tablero](docs/diseno/captura-normal.png)

## Qué muestra

- **CPU**: uso total, frecuencia del núcleo más rápido y la base, uso y temperatura de cada núcleo.
- **Memoria**: usada, comprometida y lo que ocupa WSL.
- **Temperaturas**: procesador (máximo de la sesión), GPU integrada, chipset y SSD.
- **Potencia**: consumo del procesador y el límite sostenido. Avisa cuando el fabricante lo recorta.
- **Batería**: carga, tiempo restante, salud y desgaste.
- **Discos**: espacio libre, vida restante, reserva y temperatura (S.M.A.R.T.).
- **Procesos**: los cinco que más CPU y más memoria usan.
- **Avisos**: disco casi lleno, freno térmico, potencia recortada, batería baja, fallas S.M.A.R.T.
- Historial de 2 minutos, 15 minutos y 1 hora.

## Instalar

Bajar `MonitorDelSistema-win-Setup.exe` del último [release](../../releases) y ejecutarlo. Crea accesos directos
en el escritorio y en el menú Inicio. Se desinstala desde *Configuración → Aplicaciones*.

Desde **Ajustes** se elige si se abre al iniciar sesión y si arranca minimizada.

Las temperaturas, la potencia, la batería y el S.M.A.R.T. salen de [HWiNFO](https://www.hwinfo.com/) portable, que va
incluido. Al abrirse pide permiso de administrador: lo necesita para leer los sensores. Sin HWiNFO, el tablero
muestra igual CPU, memoria, procesos y espacio en disco.

## Cómo está hecha

Flutter para la interfaz y `dart:ffi` directo contra la API de Windows, sin paquetes nativos de terceros.

| Archivo | Qué hace |
|---|---|
| `lib/nativo.dart` | Llamadas a Windows: tiempos de CPU, memoria, procesos (`NtQuerySystemInformation`), energía, disco, registro y la memoria compartida de HWiNFO. |
| `lib/lector.dart` | Lee todo cada 2 s en un *isolate* aparte y manda una muestra a la interfaz. |
| `lib/modelo.dart` | La muestra y el historial (1 h). |
| `lib/graficos.dart` | Curvas suaves con degradado, dibujadas a mano y cacheadas. |
| `lib/inicio.dart` | Inicio con Windows (`HKCU\...\Run`). |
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

La versión sale de `pubspec.yaml`. HWiNFO no se guarda en el repo: el script lo baja la primera vez a `.cache\`
y verifica su firma.
