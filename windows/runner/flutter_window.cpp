#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <algorithm>
#include <memory>
#include <optional>
#include <utility>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "notificaciones.h"
#include "utils.h"

namespace {

// Dónde se guarda la posición de la ventana (REG_BINARY con un WINDOWPLACEMENT).
constexpr wchar_t kClave[] = L"Software\\MonitorDelSistema";
constexpr wchar_t kValorVentana[] = L"Ventana";

// Mensaje propio para salir fuera de la llamada del canal: destruir la ventana
// (y con ella el motor) dentro de un callback del motor no es seguro.
// WM_APP + 1 es el del ícono de la bandeja (Bandeja::kMensaje).
constexpr UINT kMsgSalir = WM_APP + 10;
// wParam de kMsgSalir cuando la salida no la pidió Dart (menú «Salir»): antes
// de destruir la ventana se le da tiempo a Dart para guardar el historial.
constexpr WPARAM kSalirAvisando = 1;
// Cuánto se espera la respuesta de Dart: menú «Salir» y fin de sesión.
constexpr DWORD kEsperaSalir = 800;
constexpr DWORD kEsperaFinSesion = 3000;
static_assert(kMsgSalir != Bandeja::kMensaje);
static_assert(kMsgSalir != notificaciones::kMsgToast &&
              kMsgSalir != notificaciones::kMsgToastFin &&
              Bandeja::kMensaje != notificaciones::kMsgToast &&
              Bandeja::kMensaje != notificaciones::kMsgToastFin);

// Tamaños lógicos (a 96 ppp).
constexpr int kAnchoInicial = 1100, kAltoInicial = 720;
constexpr int kAnchoMinimo = 800, kAltoMinimo = 520;

// UTF-8 (lo que manda Dart) a UTF-16.
std::wstring Utf16(const std::string& texto) {
  if (texto.empty()) return {};
  const int n = ::MultiByteToWideChar(CP_UTF8, 0, texto.data(),
                                      static_cast<int>(texto.size()), nullptr, 0);
  std::wstring r(static_cast<size_t>(n), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, texto.data(), static_cast<int>(texto.size()),
                        r.data(), n);
  return r;
}

// Argumento de texto de una llamada del canal ('' si falta).
std::wstring Texto(const flutter::EncodableValue* argumentos,
                   const char* nombre) {
  const auto* mapa = std::get_if<flutter::EncodableMap>(argumentos);
  if (mapa == nullptr) return {};
  const auto it = mapa->find(flutter::EncodableValue(nombre));
  if (it == mapa->end()) return {};
  const auto* texto = std::get_if<std::string>(&it->second);
  return texto != nullptr ? Utf16(*texto) : std::wstring();
}

// Argumento verdadero o falso de una llamada del canal (false si falta).
bool Booleano(const flutter::EncodableValue* argumentos, const char* nombre) {
  const auto* mapa = std::get_if<flutter::EncodableMap>(argumentos);
  if (mapa == nullptr) return false;
  const auto it = mapa->find(flutter::EncodableValue(nombre));
  if (it == mapa->end()) return false;
  const auto* valor = std::get_if<bool>(&it->second);
  return valor != nullptr && *valor;
}

// Botones de «notificar»: lista de mapas {id, texto}.
std::vector<std::pair<std::wstring, std::wstring>> Botones(
    const flutter::EncodableValue* argumentos) {
  std::vector<std::pair<std::wstring, std::wstring>> r;
  const auto* mapa = std::get_if<flutter::EncodableMap>(argumentos);
  if (mapa == nullptr) return r;
  const auto it = mapa->find(flutter::EncodableValue("botones"));
  if (it == mapa->end()) return r;
  const auto* lista = std::get_if<flutter::EncodableList>(&it->second);
  if (lista == nullptr) return r;
  for (const auto& boton : *lista) {
    const std::wstring id = Texto(&boton, "id");
    const std::wstring texto = Texto(&boton, "texto");
    if (!id.empty() && !texto.empty()) r.emplace_back(id, texto);
  }
  return r;
}

RECT AreaDeTrabajo(HMONITOR monitor) {
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  ::GetMonitorInfoW(monitor, &info);
  return info.rcWork;
}

// Mínimo del monitor: 800 × 520 lógicos, pero nunca más del 90 % del área de
// trabajo (pantallas chicas con escala alta).
SIZE TamMinimo(HMONITOR monitor, UINT dpi) {
  const RECT area = AreaDeTrabajo(monitor);
  return {std::min<LONG>(::MulDiv(kAnchoMinimo, dpi, 96),
                         (area.right - area.left) * 9 / 10),
          std::min<LONG>(::MulDiv(kAltoMinimo, dpi, 96),
                         (area.bottom - area.top) * 9 / 10)};
}

// 1100 × 720 lógicos en el monitor primario (o el 80 % del área de trabajo si
// no entra), nunca menos que el mínimo, centrada.
RECT RectInicial() {
  HMONITOR monitor = ::MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY);
  const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  const RECT area = AreaDeTrabajo(monitor);
  const LONG ancho_area = area.right - area.left;
  const LONG alto_area = area.bottom - area.top;
  LONG ancho = ::MulDiv(kAnchoInicial, dpi, 96);
  LONG alto = ::MulDiv(kAltoInicial, dpi, 96);
  if (ancho > ancho_area) ancho = ancho_area * 8 / 10;
  if (alto > alto_area) alto = alto_area * 8 / 10;
  const SIZE minimo = TamMinimo(monitor, dpi);
  ancho = std::max(ancho, minimo.cx);
  alto = std::max(alto, minimo.cy);
  const LONG x = area.left + (ancho_area - ancho) / 2;
  const LONG y = area.top + (alto_area - alto) / 2;
  return {x, y, x + ancho, y + alto};
}

// Lee la posición guardada. Devuelve false si no hay o si ya no cae en ningún
// monitor (se desconectó una pantalla). |rect| sale en coordenadas de pantalla.
bool LeerPosicion(WINDOWPLACEMENT* posicion, RECT* rect) {
  DWORD tam = sizeof(*posicion);
  if (::RegGetValueW(HKEY_CURRENT_USER, kClave, kValorVentana,
                     RRF_RT_REG_BINARY, nullptr, posicion,
                     &tam) != ERROR_SUCCESS ||
      tam != sizeof(*posicion) || posicion->length != sizeof(*posicion)) {
    return false;
  }
  RECT r = posicion->rcNormalPosition;
  if (r.right <= r.left || r.bottom <= r.top) return false;
  HMONITOR monitor = ::MonitorFromRect(&r, MONITOR_DEFAULTTONULL);
  if (monitor == nullptr) return false;
  // rcNormalPosition está en coordenadas del área de trabajo: se corre por la
  // barra de tareas si está arriba o a la izquierda.
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  ::GetMonitorInfoW(monitor, &info);
  ::OffsetRect(&r, info.rcWork.left - info.rcMonitor.left,
               info.rcWork.top - info.rcMonitor.top);
  if (::MonitorFromRect(&r, MONITOR_DEFAULTTONULL) == nullptr) return false;
  *rect = r;
  return true;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

// static
UINT FlutterWindow::MensajeMostrar() {
  static const UINT mensaje =
      ::RegisterWindowMessageW(L"MonitorDelSistema.Mostrar");
  return mensaje;
}

bool FlutterWindow::CrearEnPosicion(const std::wstring& title,
                                    bool minimizada) {
  minimizada_ = minimizada;
  WINDOWPLACEMENT posicion{};
  posicion.length = sizeof(posicion);
  RECT rect{};
  const bool guardada = LeerPosicion(&posicion, &rect);
  if (!Create(title, guardada ? rect : RectInicial())) {
    return false;
  }
  if (guardada) {
    // Si quedó minimizada se restaura normal; si estaba maximizada, maximizada.
    SetShowMaximized(posicion.showCmd == SW_SHOWMAXIMIZED ||
                     (posicion.showCmd == SW_SHOWMINIMIZED &&
                      (posicion.flags & WPF_RESTORETOMAXIMIZED) != 0));
    posicion.showCmd = SW_HIDE;
    posicion.flags = 0;
    ::SetWindowPlacement(GetHandle(), &posicion);
  }
  return true;
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  ventana_ = GetHandle();
  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  canal_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "monitor/ventana",
      &flutter::StandardMethodCodec::GetInstance());
  canal_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& llamada,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 resultado) {
        const std::string& metodo = llamada.method_name();
        if (metodo == "mostrar") {
          Mostrar();
          resultado->Success();
        } else if (metodo == "salir") {
          resultado->Success();
          ::PostMessageW(GetHandle(), kMsgSalir, 0, 0);
        } else if (metodo == "listoParaSalir") {
          listo_para_salir_ = true;
          resultado->Success();
        } else if (metodo == "bandeja") {
          const std::wstring nivel = Texto(llamada.arguments(), "nivel");
          bandeja_.Actualizar(Texto(llamada.arguments(), "tooltip"),
                              nivel == L"critico"       ? Bandeja::kCritico
                              : nivel == L"advertencia" ? Bandeja::kAdvertencia
                                                        : Bandeja::kSinPunto,
                              Booleano(llamada.arguments(), "deshacer"));
          resultado->Success();
        } else if (metodo == "textosBandeja") {
          bandeja_.Textos(Texto(llamada.arguments(), "abrir"),
                          Texto(llamada.arguments(), "pausar"),
                          Texto(llamada.arguments(), "deshacer"),
                          Texto(llamada.arguments(), "salir"));
          resultado->Success();
        } else if (metodo == "globo") {
          // Dart sólo recuerda el aviso si el globo salió (error = no salió).
          if (bandeja_.Globo(Texto(llamada.arguments(), "titulo"),
                             Texto(llamada.arguments(), "cuerpo"),
                             Texto(llamada.arguments(), "id"))) {
            resultado->Success(flutter::EncodableValue(true));
          } else {
            resultado->Error("globo", "Shell_NotifyIcon no mostró el globo");
          }
        } else if (metodo == "notificar") {
          // true: se mostró; false: Windows no lo va a mostrar y Dart usa el
          // globo; "deshabilitado": el usuario apagó los avisos de la app y Dart
          // no usa el globo.
          const notificaciones::Resultado r = notificaciones::Notificar(
              GetHandle(), Texto(llamada.arguments(), "id"),
              Texto(llamada.arguments(), "titulo"),
              Texto(llamada.arguments(), "cuerpo"),
              Botones(llamada.arguments()));
          if (r == notificaciones::Resultado::kDeshabilitado) {
            resultado->Success(flutter::EncodableValue(std::string("deshabilitado")));
          } else {
            resultado->Success(
                flutter::EncodableValue(r == notificaciones::Resultado::kMostrado));
          }
        } else if (metodo == "pantallaCompleta") {
          resultado->Success(
              flutter::EncodableValue(notificaciones::PantallaCompleta()));
        } else {
          resultado->NotImplemented();
        }
      });

  // Ícono junto al reloj, también con --minimizada. «Salir» pasa por
  // kMsgSalir: destruir la ventana dentro del menú no es seguro.
  bandeja_.Crear(GetHandle(),
                 {[this]() { Mostrar(); },
                  [this]() {
                    if (canal_) canal_->InvokeMethod("pausarAvisos", nullptr);
                  },
                  [this]() {
                    ::PostMessageW(GetHandle(), kMsgSalir, kSalirAvisando, 0);
                  },
                  [this]() {
                    if (canal_) canal_->InvokeMethod("deshacerTodo", nullptr);
                  },
                  [this](const std::wstring& id) { ClicNotificacion(id, L""); }});

  // Diagnóstico (sólo depuración): MONITOR_CLIC_NOTIFICACION=id.
  notificaciones::SimularClicSiCorresponde(GetHandle(), 10000);

  // La segunda instancia puede tener otro nivel de integridad.
  ::ChangeWindowMessageFilterEx(GetHandle(), MensajeMostrar(), MSGFLT_ALLOW,
                                nullptr);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    // Con --minimizada queda oculta (sólo en la bandeja) hasta que la pidan.
    if (!minimizada_) {
      this->Show();
    }
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // Red de seguridad: toda salida ya pasó por Salir(), que lo saca antes.
  bandeja_.Eliminar();
  notificaciones::OlvidarTodos();
  // Clics en toasts que quedaron en la cola: liberar sus textos.
  // GetHandle() ya es nullptr acá (WM_DESTROY): se usa el guardado en OnCreate.
  MSG pendiente;
  while (ventana_ != nullptr &&
         ::PeekMessageW(&pendiente, ventana_, notificaciones::kMsgToast,
                        notificaciones::kMsgToast, PM_REMOVE)) {
    delete reinterpret_cast<std::wstring*>(pendiente.lParam);
  }
  ventana_ = nullptr;
  canal_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::Mostrar() {
  HWND ventana = GetHandle();
  if (ventana == nullptr) return;
  Show();
  if (::IsIconic(ventana)) {
    ::ShowWindow(ventana, SW_RESTORE);
  }
  ::SetForegroundWindow(ventana);
  if (canal_) {
    canal_->InvokeMethod("mostrada", nullptr);
  }
}

void FlutterWindow::Ocultar() {
  HWND ventana = GetHandle();
  if (ventana == nullptr) return;
  GuardarPosicion();
  ::ShowWindow(ventana, SW_HIDE);
  // Cada vez y por cualquier camino (X o bandeja): el motor no avisa onHide al
  // ocultar con SW_HIDE, así que Dart se entera por acá para dejar de animar
  // (la lectura sigue cada 2 s). El globo de «sigue funcionando» sale una sola vez
  // (preferencia AvisoCerrar).
  if (canal_) {
    canal_->InvokeMethod("cerrada", nullptr);
  }
}

void FlutterWindow::ClicNotificacion(const std::wstring& id,
                                     const std::wstring& boton) {
  if (!canal_) return;
  canal_->InvokeMethod(
      "notificacion",
      std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
          {flutter::EncodableValue("id"),
           flutter::EncodableValue(Utf8FromUtf16(id.c_str()))},
          {flutter::EncodableValue("boton"),
           flutter::EncodableValue(Utf8FromUtf16(boton.c_str()))},
      }));
}

void FlutterWindow::Salir() {
  HWND ventana = GetHandle();
  if (ventana == nullptr) return;
  saliendo_ = true;
  // Primero el ícono: si el proceso muere después, no queda un fantasma.
  bandeja_.Eliminar();
  GuardarPosicion();
  ::DestroyWindow(ventana);
}

void FlutterWindow::SalirAvisando(DWORD espera_ms) {
  if (GetHandle() == nullptr || avisando_salida_) return;
  avisando_salida_ = true;
  if (canal_) {
    listo_para_salir_ = false;
    canal_->InvokeMethod(
        "saliendo",
        std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
            {flutter::EncodableValue("espera"),
             flutter::EncodableValue(static_cast<int32_t>(espera_ms))},
        }));
    // Se procesan mensajes mientras se espera: la respuesta de Dart llega por
    // la cola de tareas del motor, que vive en este hilo.
    const ULONGLONG fin = ::GetTickCount64() + espera_ms;
    bool salir_del_bucle = false;
    while (!listo_para_salir_ && !salir_del_bucle) {
      const ULONGLONG ahora = ::GetTickCount64();
      if (ahora >= fin) break;
      ::MsgWaitForMultipleObjectsEx(0, nullptr, static_cast<DWORD>(fin - ahora),
                                    QS_ALLINPUT, MWMO_INPUTAVAILABLE);
      MSG msg;
      while (!listo_para_salir_ &&
             ::PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        if (msg.message == WM_QUIT) {
          // Se devuelve al bucle principal para que termine como corresponde.
          ::PostQuitMessage(static_cast<int>(msg.wParam));
          salir_del_bucle = true;
          break;
        }
        ::TranslateMessage(&msg);
        ::DispatchMessageW(&msg);
      }
    }
  }
  Salir();
}

void FlutterWindow::GuardarPosicion() {
  WINDOWPLACEMENT posicion{};
  posicion.length = sizeof(posicion);
  if (GetHandle() == nullptr || !::GetWindowPlacement(GetHandle(), &posicion)) {
    return;
  }
  ::RegSetKeyValueW(HKEY_CURRENT_USER, kClave, kValorVentana, REG_BINARY,
                    &posicion, sizeof(posicion));
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Mientras se espera a Dart para salir no se abren menús ni ventanas: se ignoran
  // el pedido de mostrar, la X y lo que llegue del ícono. Un fin de sesión en
  // medio sale ya, sin esperar más.
  if (avisando_salida_) {
    if (message == WM_ENDSESSION && wparam) {
      listo_para_salir_ = true;
      Salir();
      return 0;
    }
    if (message == MensajeMostrar() || message == WM_CLOSE ||
        message == Bandeja::kMensaje || message == WM_COMMAND) {
      return 0;
    }
  }
  // Antes que Flutter: su manejo del ciclo de vida convierte WM_CLOSE en salida.
  switch (message) {
    case WM_CLOSE:
      if (!saliendo_) {
        Ocultar();
        return 0;
      }
      break;
    case WM_ENDSESSION:
      // Se apaga o se cierra la sesión: salir de verdad, nunca ocultar.
      if (wparam) {
        SalirAvisando(kEsperaFinSesion);
        return 0;
      }
      break;
    case kMsgSalir:
      if (avisando_salida_) {
        // Ya se está esperando a Dart: otro pedido de salida corta la espera.
        listo_para_salir_ = true;
      } else if (wparam == kSalirAvisando) {
        SalirAvisando(kEsperaSalir);
      } else {
        Salir();
      }
      return 0;
    case notificaciones::kMsgToast: {
      // Clic en un toast: llega desde el hilo de WinRT con los argumentos en
      // el heap. Acá, en el hilo de la ventana, ya se puede usar el canal.
      std::unique_ptr<std::wstring> argumentos(
          reinterpret_cast<std::wstring*>(lparam));
      if (argumentos) {
        const auto a = notificaciones::LeerArgumentos(*argumentos);
        notificaciones::Olvidar(wparam);
        ClicNotificacion(a.id, a.boton);
      }
      return 0;
    }
    case notificaciones::kMsgToastFin:
      notificaciones::Olvidar(wparam);
      return 0;
    case WM_GETMINMAXINFO: {
      auto info = reinterpret_cast<MINMAXINFO*>(lparam);
      const SIZE minimo =
          TamMinimo(::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                    ::GetDpiForWindow(hwnd));
      info->ptMinTrackSize.x = minimo.cx;
      info->ptMinTrackSize.y = minimo.cy;
      return 0;
    }
  }
  if (message == MensajeMostrar()) {
    Mostrar();
    return 0;
  }
  if (bandeja_.Manejar(message, wparam, lparam)) {
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
