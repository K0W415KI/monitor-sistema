#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <filesystem>
#include <shobjidl.h>

#include "flutter_window.h"
#include "notificaciones.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Velopack ejecuta la app con --veloapp-<evento> al instalar, actualizar o
  // desinstalar y espera que salga enseguida, sin mostrar nada. Al desinstalar
  // se borra la entrada de inicio automático que pudo haber creado el usuario.
  if (wcsstr(command_line, L"--veloapp-") != nullptr) {
    if (wcsstr(command_line, L"--veloapp-uninstall") != nullptr) {
      ::RegDeleteKeyValueW(HKEY_CURRENT_USER,
                           L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                           L"Monitor del sistema");
      // El historial (métricas y nombres de programas) se borra con la app.
      wchar_t local[MAX_PATH];
      if (::GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH) > 0 &&
          ::GetEnvironmentVariableW(L"LOCALAPPDATA", local, MAX_PATH) < MAX_PATH) {
        std::error_code error;
        std::filesystem::remove_all(
            std::filesystem::path(local) / L"MonitorDelSistema" / L"historial", error);
      }
    }
    return EXIT_SUCCESS;
  }

  // Una sola instancia: si ya hay otra, se le pide que muestre su ventana y se
  // sale. El mutex queda abierto toda la vida del proceso y lo libera Windows al
  // terminar (el actualizador espera a que salga antes de relanzarla).
  HANDLE instancia = ::CreateMutexW(nullptr, TRUE, L"Local\\MonitorDelSistema");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    // La otra puede estar arrancando todavía (mutex creado, ventana no).
    HWND otra = ::FindWindowW(Win32Window::ClassName(), nullptr);
    for (int i = 0; otra == nullptr && i < 10; ++i) {
      ::Sleep(100);
      otra = ::FindWindowW(Win32Window::ClassName(), nullptr);
    }
    if (otra != nullptr) {
      DWORD proceso = 0;
      ::GetWindowThreadProcessId(otra, &proceso);
      ::AllowSetForegroundWindow(proceso);  // el foco lo tiene esta instancia
      ::PostMessageW(otra, FlutterWindow::MensajeMostrar(), 0, 0);
    }
    return EXIT_SUCCESS;
  }
  (void)instancia;

  // El mismo AUMID que Velopack pone en los accesos directos: los toasts y la
  // barra de tareas quedan a nombre de la app instalada. Antes de crear
  // cualquier ventana.
  ::SetCurrentProcessExplicitAppUserModelID(notificaciones::kAumid);

  // Initialize COM, so that it is available for use in the library and/or
  // plugins. Apartamento de un solo hilo: es el mismo que pide C++/WinRT
  // (RoInitialize(RO_INIT_SINGLETHREADED)) para los toasts, así que no hace
  // falta winrt::init_apartment.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // Con --minimizada (inicio con Windows) la ventana no se muestra: queda en
  // la bandeja.
  const bool minimizada = wcsstr(command_line, L"--minimizada") != nullptr;
  FlutterWindow window(project);
  if (!window.CrearEnPosicion(L"Monitor del sistema", minimizada)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
