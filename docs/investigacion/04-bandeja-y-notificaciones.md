# 04 · Bandeja, cerrar = ocultar y notificaciones con botones

Objetivo: al cerrar la ventana, la app queda junto al reloj y sigue vigilando; desde el ícono se reabre o se sale; si
detecta una sobrecarga estando oculta, avisa con una notificación de Windows que permite actuar. Ventana redimensionable
con tamaño mínimo. Sin plugins nativos de terceros.

## 1. Ícono en la bandeja: en el runner C++, no en dart:ffi

- `Shell_NotifyIconW(NIM_ADD)` con `NIF_MESSAGE|NIF_ICON|NIF_TIP`, `uCallbackMessage = WM_APP+1`, y luego
  `NIM_SETVERSION` con `NOTIFYICON_VERSION_4` (sin esa llamada la versión 4 no se aplica).
- Usar `uID`, no `NIF_GUID`: el GUID queda atado a la ruta del exe y el build de desarrollo chocaría con el instalado.
- Menú: `SetForegroundWindow` → `TrackPopupMenu(TPM_RETURNCMD|TPM_RIGHTBUTTON)` → `PostMessage(WM_NULL)`.
- Re-agregar el ícono al recibir `RegisterWindowMessageW(L"TaskbarCreated")` (Explorer reiniciado).
- Ícono con `LoadIconMetric(..., LIM_SMALL)`, recargado en `WM_DPICHANGED`.
- Hacerlo en dart:ffi exigiría un window proc propio que devuelva `LRESULT`, frágil con `NativeCallable`. En el runner
  son ~80 líneas y Dart recibe los eventos por un `MethodChannel("monitor/ventana")`.

## 2. Cerrar = ocultar, una sola instancia

- `WM_CLOSE` se intercepta **antes** de `HandleTopLevelWindowProc` (el lifecycle del engine lo convierte en salida):
  si no viene de «Salir», `ShowWindow(SW_HIDE)` y `return 0`. `SW_HIDE` dispara el `onHide` que ya existe y baja la
  lectura a 10 s.
- Restaurar: `ShowWindow(SW_RESTORE)` + `SetForegroundWindow`. Salir: `NIM_DELETE` → `DestroyWindow`.
- Instancia única en `main.cpp` (después del bloque `--veloapp-`): `CreateMutexW(L"Local\\MonitorDelSistema")`; si ya
  existe, `FindWindowW` con una clase de ventana propia, `WM_COPYDATA` con los argumentos y salir.

## 3. Notificaciones con botones

Velopack 1.2.161 ya pone el AUMID `velopack.MonitorDelSistema` en los accesos directos
([shortcuts.rs](https://github.com/velopack/velopack/blob/1.2.161/src/bins/src/windows/shortcuts.rs)); no registra
`ToastActivatorCLSID`. El runner llama a `SetCurrentProcessExplicitAppUserModelID` y usa
`ToastNotificationManager::CreateToastNotifier(aumid)`.

| Opción | Botones | Esfuerzo | Notas |
|---|---|---|---|
| A. Globo `NIF_INFO` | No | Muy bajo | Clic llega como `NIN_BALLOONUSERCLICK`. Fallback en desarrollo |
| **B. Toast C++/WinRT + `Activated` en proceso** | Sí (máx. 5) | Medio | **Recomendada.** Alcanza porque la app vive en la bandeja |
| C. B + botones `activationType="protocol"` | Sí | Medio+ | Funciona con la app cerrada; registrar el protocolo en el hook de instalación |
| D. Activador COM | Sí | Alto | Velopack no pone el CLSID; no vale la pena |

## 4. Tamaño mínimo

`WM_GETMINMAXINFO`: `ptMinTrackSize = MulDiv(minLógico, GetDpiForWindow(hwnd), 96)` (el manifiesto ya es PerMonitorV2).
Ajustar el tamaño inicial al área de trabajo del monitor.

## 5. Consumo oculta

Con la ventana oculta el framework deja de pedir cuadros; queda el isolate de lectura. Medirlo (debería estar cerca de
0 %). La detección tiene que correr aunque la ventana esté oculta.

## Riesgos

- `Activated` llega en otro hilo: `PostMessage` a la ventana y recién ahí el `MethodChannel`.
- `exit(0)` desde Dart deja un ícono fantasma: salir siempre por el canal (`NIM_DELETE`), también en `WM_ENDSESSION`.
- No Molestar suprime los toasts: mantener también un indicador en el ícono.
- Sin AUMID (desarrollo con `flutter run`) el toast puede no aparecer: usar el globo.

## Fuentes

- Velopack: [shortcuts.rs](https://github.com/velopack/velopack/blob/1.2.161/src/bins/src/windows/shortcuts.rs), [WindowsPackCommandRunner.cs](https://github.com/velopack/velopack/blob/1.2.161/src/vpk/Velopack.Packaging.Windows/Commands/WindowsPackCommandRunner.cs)
- Flutter: [windows_lifecycle_manager.cc](https://github.com/flutter/flutter/blob/master/engine/src/flutter/shell/platform/windows/windows_lifecycle_manager.cc)
- Referencias de cómo lo resuelven otros: [system_tray tray.cpp](https://github.com/antler119/system_tray/blob/master/windows/tray.cpp), [local_notifier](https://github.com/leanflutter/local_notifier/tree/main/windows)
- Microsoft: [Shell_NotifyIconW](https://learn.microsoft.com/windows/win32/api/shellapi/nf-shellapi-shell_notifyiconw), [NOTIFYICONDATAW](https://learn.microsoft.com/windows/win32/api/shellapi/ns-shellapi-notifyicondataw), [TrackPopupMenu](https://learn.microsoft.com/windows/win32/api/winuser/nf-winuser-trackpopupmenu), [Toast en apps sin empaquetar](https://learn.microsoft.com/en-us/windows/apps/design/shell/tiles-and-notifications/send-local-toast-other-apps), [WM_GETMINMAXINFO](https://learn.microsoft.com/windows/win32/winmsg/wm-getminmaxinfo)
