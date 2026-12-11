#include "bandeja.h"

#include <shellapi.h>
#include <windowsx.h>

#include <algorithm>
#include <cstdint>
#include <cwchar>
#include <string>
#include <vector>

#include "resource.h"
#include "utils.h"

namespace {

constexpr UINT kId = 1;

// Reintento de NIM_ADD desde Actualizar como mucho cada 10 s (si no,
// TaskbarCreated lo vuelve a agregar cuando Explorer esté listo).
constexpr ULONGLONG kReintentoMs = 10000;

// Colores del punto (paleta warn / crit de lib/paleta.dart), en RGB.
constexpr uint32_t kColorAdvertencia = 0xF28C28;
constexpr uint32_t kColorCritico = 0xEF5350;

// Diagnóstico: MONITOR_LOG_BANDEJA=ruta (y siempre OutputDebugString).
void Anotar(const std::wstring& texto) {
  const std::wstring linea = L"[bandeja] " + texto + L"\n";
  ::OutputDebugStringW(linea.c_str());
  wchar_t ruta[MAX_PATH];
  const DWORD n =
      ::GetEnvironmentVariableW(L"MONITOR_LOG_BANDEJA", ruta, MAX_PATH);
  if (n == 0 || n >= MAX_PATH) return;
  HANDLE archivo =
      ::CreateFileW(ruta, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                    nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (archivo == INVALID_HANDLE_VALUE) return;
  SYSTEMTIME t;
  ::GetLocalTime(&t);
  wchar_t hora[32];
  swprintf_s(hora, L"%02d:%02d:%02d.%03d ", t.wHour, t.wMinute, t.wSecond,
             t.wMilliseconds);
  const std::string utf8 = Utf8FromUtf16((hora + linea).c_str());
  DWORD escritos = 0;
  ::WriteFile(archivo, utf8.data(), static_cast<DWORD>(utf8.size()), &escritos,
              nullptr);
  ::CloseHandle(archivo);
}

// DPI de la barra de tareas principal (donde está el reloj); si no hay
// Explorer, el del sistema.
UINT DpiBandeja() {
  HWND barra = ::FindWindowW(L"Shell_TrayWnd", nullptr);
  const UINT dpi = barra != nullptr ? ::GetDpiForWindow(barra) : 0;
  return dpi != 0 ? dpi : ::GetDpiForSystem();
}

// Mezcla |color| con cobertura |a| (0..1) sobre un píxel BGRA de alfa directo
// (no premultiplicado, como piden los íconos).
uint32_t Mezclar(uint32_t destino, uint32_t color, double a) {
  if (a <= 0) return destino;
  const double da = ((destino >> 24) & 0xFF) / 255.0;
  const double oa = a + da * (1 - a);
  auto canal = [&](int desplazamiento_color, int desplazamiento_destino) {
    const double s = (color >> desplazamiento_color) & 0xFF;
    const double d = (destino >> desplazamiento_destino) & 0xFF;
    return static_cast<uint32_t>((s * a + d * da * (1 - a)) / oa + 0.5);
  };
  // color es 0xRRGGBB; el píxel es 0xAARRGGBB en memoria BGRA.
  const uint32_t r = canal(16, 16), g = canal(8, 8), b = canal(0, 0);
  const uint32_t alfa = static_cast<uint32_t>(oa * 255 + 0.5);
  return (alfa << 24) | (r << 16) | (g << 8) | b;
}

// El ícono |base| con un círculo lleno de 40 % del lado abajo a la derecha.
// Devuelve nullptr si no se pudo (el que llama usa el ícono sin punto).
HICON ConPunto(HICON base, uint32_t color) {
  ICONINFO info{};
  if (!::GetIconInfo(base, &info)) return nullptr;
  HICON resultado = nullptr;
  BITMAP bm{};
  if (info.hbmColor != nullptr &&
      ::GetObjectW(info.hbmColor, sizeof(bm), &bm) == sizeof(bm) &&
      bm.bmWidth > 0 && bm.bmWidth == bm.bmHeight) {
    const int n = bm.bmWidth;
    BITMAPINFO bi{};
    bi.bmiHeader.biSize = sizeof(bi.bmiHeader);
    bi.bmiHeader.biWidth = n;
    bi.bmiHeader.biHeight = -n;  // de arriba hacia abajo
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    std::vector<uint32_t> px(static_cast<size_t>(n) * n);
    HDC dc = ::GetDC(nullptr);
    if (::GetDIBits(dc, info.hbmColor, 0, n, px.data(), &bi, DIB_RGB_COLORS) ==
        n) {
      // Íconos viejos sin alfa: la transparencia sale de la máscara.
      const bool con_alfa = std::any_of(
          px.begin(), px.end(), [](uint32_t p) { return (p >> 24) != 0; });
      if (!con_alfa && info.hbmMask != nullptr) {
        std::vector<uint32_t> mascara(px.size());
        if (::GetDIBits(dc, info.hbmMask, 0, n, mascara.data(), &bi,
                        DIB_RGB_COLORS) != n) {
          px.clear();  // sin transparencia confiable: no se compone
        }
        for (size_t i = 0; i < px.size(); ++i) {
          px[i] = (px[i] & 0xFFFFFF) |
                  ((mascara[i] & 0xFFFFFF) != 0 ? 0u : 0xFF000000u);
        }
      }
      // Círculo con borde suavizado (4 × 4 submuestras por píxel).
      const double radio = n * 0.4 / 2;
      const double cx = n - radio, cy = n - radio;
      const int desde = static_cast<int>(n - 2 * radio) - 1;
      for (int y = std::max(0, desde); !px.empty() && y < n; ++y) {
        for (int x = std::max(0, desde); x < n; ++x) {
          int dentro = 0;
          for (int sy = 0; sy < 4; ++sy) {
            for (int sx = 0; sx < 4; ++sx) {
              const double dx = x + (sx + 0.5) / 4 - cx;
              const double dy = y + (sy + 0.5) / 4 - cy;
              if (dx * dx + dy * dy <= radio * radio) ++dentro;
            }
          }
          uint32_t& p = px[static_cast<size_t>(y) * n + x];
          p = Mezclar(p, color, dentro / 16.0);
        }
      }
      void* bits = nullptr;
      HBITMAP color_bm = px.empty() ? nullptr :
          ::CreateDIBSection(dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
      // Máscara en cero: con un color de 32 bits manda el alfa.
      std::vector<BYTE> ceros(static_cast<size_t>((n + 15) / 16) * 2 * n, 0);
      HBITMAP mascara_bm = ::CreateBitmap(n, n, 1, 1, ceros.data());
      if (color_bm != nullptr && bits != nullptr && mascara_bm != nullptr) {
        std::copy(px.begin(), px.end(), static_cast<uint32_t*>(bits));
        ICONINFO nuevo{};
        nuevo.fIcon = TRUE;
        nuevo.hbmColor = color_bm;
        nuevo.hbmMask = mascara_bm;
        resultado = ::CreateIconIndirect(&nuevo);
      }
      if (color_bm != nullptr) ::DeleteObject(color_bm);
      if (mascara_bm != nullptr) ::DeleteObject(mascara_bm);
    }
    ::ReleaseDC(nullptr, dc);
  }
  if (info.hbmColor != nullptr) ::DeleteObject(info.hbmColor);
  if (info.hbmMask != nullptr) ::DeleteObject(info.hbmMask);
  return resultado;
}

// Ícono de la app de |lado| × |lado|. LoadIconWithScaleDown (Common Controls
// 6, por el manifiesto) achica bien desde el tamaño mayor; se busca en tiempo
// de ejecución para que el exe arranque igual si falta esa versión, y entonces
// se usa LoadImageW.
HICON CargarIcono(int lado) {
  using Funcion = HRESULT(WINAPI*)(HINSTANCE, PCWSTR, int, int, HICON*);
  HINSTANCE exe = ::GetModuleHandleW(nullptr);
  HICON icono = nullptr;
  if (HMODULE comctl = ::LoadLibraryExW(L"comctl32.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32)) {
    auto cargar = reinterpret_cast<Funcion>(
        ::GetProcAddress(comctl, "LoadIconWithScaleDown"));
    if (cargar == nullptr ||
        FAILED(cargar(exe, MAKEINTRESOURCEW(IDI_APP_ICON), lado, lado,
                      &icono))) {
      icono = nullptr;
    }
    // comctl32 queda cargada (el ícono no depende de ella, pero es barato).
  }
  if (icono == nullptr) {
    icono = static_cast<HICON>(::LoadImageW(exe, MAKEINTRESOURCEW(IDI_APP_ICON),
                                            IMAGE_ICON, lado, lado,
                                            LR_DEFAULTCOLOR));
  }
  return icono;
}

// Copia |texto| en un campo de tamaño fijo de NOTIFYICONDATAW, cortando.
template <size_t N>
void Copiar(wchar_t (&campo)[N], const std::wstring& texto) {
  wcsncpy_s(campo, texto.c_str(), _TRUNCATE);
}

}  // namespace

Bandeja::~Bandeja() {
  Eliminar();
  LiberarIconos();
}

// static
UINT Bandeja::MensajeTaskbarCreated() {
  static const UINT mensaje = ::RegisterWindowMessageW(L"TaskbarCreated");
  return mensaje;
}

bool Bandeja::Crear(HWND ventana, Acciones acciones) {
  ventana_ = ventana;
  acciones_ = std::move(acciones);
  // Si la app corre con otro nivel de integridad que Explorer.
  ::ChangeWindowMessageFilterEx(ventana_, MensajeTaskbarCreated(),
                                MSGFLT_ALLOW, nullptr);
  CargarIconos();
  return Agregar(L"inicio");
}

NOTIFYICONDATAW Bandeja::Datos(UINT flags) const {
  NOTIFYICONDATAW d{};
  d.cbSize = sizeof(d);
  d.hWnd = ventana_;
  d.uID = kId;
  d.uFlags = flags;
  return d;
}

bool Bandeja::Agregar(const wchar_t* motivo) {
  if (ventana_ == nullptr || eliminado_) return false;
  NOTIFYICONDATAW d =
      Datos(NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP);
  d.uCallbackMessage = kMensaje;
  d.hIcon = IconoActual();
  Copiar(d.szTip, tooltip_);
  const wchar_t* como = L"NIM_ADD";
  agregado_ = ::Shell_NotifyIconW(NIM_ADD, &d) != FALSE;
  if (!agregado_) {
    // Al iniciar sesión NIM_ADD puede devolver FALSE (Explorer ocupado) aunque
    // el ícono haya quedado: si NIM_MODIFY funciona, está.
    const DWORD error = ::GetLastError();
    agregado_ = ::Shell_NotifyIconW(NIM_MODIFY, &d) != FALSE;
    if (!agregado_) {
      Anotar(std::wstring(L"NIM_ADD falla (") + motivo + L") error=" +
             std::to_wstring(error));
      return false;
    }
    como = L"NIM_ADD falla, NIM_MODIFY";
  }
  d.uVersion = NOTIFYICON_VERSION_4;
  version4_ = ::Shell_NotifyIconW(NIM_SETVERSION, &d) != FALSE;
  Anotar(std::wstring(como) + L" ok (" + motivo + L") dpi=" +
         std::to_wstring(dpi_iconos_) + L" version4=" +
         (version4_ ? L"ok" : L"falla") + L" nivel=" + std::to_wstring(nivel_));
  return true;
}

void Bandeja::Actualizar(const std::wstring& tooltip, int nivel,
                         bool deshacer) {
  const bool cambia_nivel = nivel != nivel_;
  tooltip_ = tooltip;
  nivel_ = std::clamp(nivel, 0, 2);
  hay_deshacer_ = deshacer;
  if (!agregado_) {
    // No se pudo agregar al arrancar (Explorer todavía no estaba): reintentar,
    // como mucho cada 10 s; si no, lo agrega TaskbarCreated.
    const ULONGLONG ahora = ::GetTickCount64();
    if (!eliminado_ && ahora - ultimo_reintento_ >= kReintentoMs) {
      ultimo_reintento_ = ahora;
      Agregar(L"reintento");
    }
    return;
  }
  NOTIFYICONDATAW d = Datos(NIF_ICON | NIF_TIP | NIF_SHOWTIP);
  d.hIcon = IconoActual();
  Copiar(d.szTip, tooltip_);
  const bool ok = ::Shell_NotifyIconW(NIM_MODIFY, &d) != FALSE;
  if (cambia_nivel || !ok) {
    Anotar(std::wstring(L"NIM_MODIFY ") + (ok ? L"ok" : L"falla") +
           L" nivel=" + std::to_wstring(nivel_) + L" tip=" + tooltip_);
  }
}

void Bandeja::Textos(const std::wstring& abrir, const std::wstring& pausar,
                     const std::wstring& deshacer,
                     const std::wstring& salir) {
  if (!abrir.empty()) abrir_ = abrir;
  if (!pausar.empty()) pausar_ = pausar;
  if (!deshacer.empty()) deshacer_ = deshacer;
  if (!salir.empty()) salir_ = salir;
}

bool Bandeja::Globo(const std::wstring& titulo, const std::wstring& cuerpo,
                    const std::wstring& id) {
  if (!agregado_) return false;
  NOTIFYICONDATAW d = Datos(NIF_INFO);
  // Con szInfo vacío Windows borra el globo en vez de mostrarlo: si no hay
  // cuerpo, el título va como texto.
  if (cuerpo.empty()) {
    Copiar(d.szInfo, titulo);
  } else {
    Copiar(d.szInfoTitle, titulo);
    Copiar(d.szInfo, cuerpo);
  }
  d.dwInfoFlags = NIIF_NOSOUND | NIIF_RESPECT_QUIET_TIME;
  const bool ok = ::Shell_NotifyIconW(NIM_MODIFY, &d) != FALSE;
  if (ok) id_globo_ = id;
  Anotar(std::wstring(L"globo ") + (ok ? L"ok" : L"falla") +
         (id.empty() ? L"" : L" id=" + id));
  return ok;
}

void Bandeja::Eliminar() {
  // Siempre, aunque NIM_ADD haya dado FALSE: el ícono pudo haber quedado.
  if (ventana_ == nullptr || eliminado_) return;
  eliminado_ = true;
  NOTIFYICONDATAW d = Datos(0);
  const bool ok = ::Shell_NotifyIconW(NIM_DELETE, &d) != FALSE;
  agregado_ = false;
  Anotar(std::wstring(L"NIM_DELETE ") + (ok ? L"ok" : L"falla"));
}

bool Bandeja::Manejar(UINT mensaje, WPARAM wparam, LPARAM lparam) {
  if (ventana_ == nullptr) return false;
  if (mensaje == MensajeTaskbarCreated()) {
    if (eliminado_) return true;
    // Explorer se reinició (o cambió la escala de la barra): el ícono ya no
    // está. Por las dudas se borra antes de volver a agregarlo.
    NOTIFYICONDATAW d = Datos(0);
    ::Shell_NotifyIconW(NIM_DELETE, &d);
    agregado_ = false;
    Anotar(L"TaskbarCreated");
    CargarIconos();
    Agregar(L"TaskbarCreated");
    return true;
  }
  switch (mensaje) {
    case kMensaje:
      // NOTIFYICON_VERSION_4: LOWORD(lparam) es el evento; wparam trae las
      // coordenadas del ancla.
      switch (LOWORD(lparam)) {
        case NIN_BALLOONUSERCLICK:
          if (!id_globo_.empty() && acciones_.clic_globo) {
            Anotar(L"clic en el globo id=" + id_globo_);
            acciones_.clic_globo(id_globo_);
            return true;
          }
          Ejecutar(kCmdAbrir);
          return true;
        case NIN_SELECT:
        case NIN_KEYSELECT:
          Ejecutar(kCmdAbrir);
          return true;
        case WM_CONTEXTMENU:
          MostrarMenu(GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam));
          return true;
        case WM_LBUTTONUP:
          // Sin versión 4 (NIM_SETVERSION falló) llegan los mensajes viejos.
          if (!version4_) Ejecutar(kCmdAbrir);
          return true;
        case WM_RBUTTONUP:
          if (!version4_) {
            POINT p{};
            ::GetCursorPos(&p);
            MostrarMenu(p.x, p.y);
          }
          return true;
      }
      return true;
    case WM_COMMAND:
      if (HIWORD(wparam) == 0 &&
          (LOWORD(wparam) == kCmdAbrir || LOWORD(wparam) == kCmdPausar ||
           LOWORD(wparam) == kCmdDeshacer || LOWORD(wparam) == kCmdSalir)) {
        Ejecutar(LOWORD(wparam));
        return true;
      }
      return false;
    case WM_DPICHANGED:
    case WM_DISPLAYCHANGE:
      // Puede haber cambiado la escala de la barra de tareas.
      if (DpiBandeja() != dpi_iconos_) {
        CargarIconos();
        if (agregado_) {
          NOTIFYICONDATAW d = Datos(NIF_ICON);
          d.hIcon = IconoActual();
          ::Shell_NotifyIconW(NIM_MODIFY, &d);
          Anotar(L"iconos recargados dpi=" + std::to_wstring(dpi_iconos_));
        }
      }
      return false;  // la ventana también lo procesa
  }
  return false;
}

void Bandeja::MostrarMenu(int x, int y) {
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) return;
  ::AppendMenuW(menu, MF_STRING, kCmdAbrir, abrir_.c_str());
  ::AppendMenuW(menu, MF_STRING, kCmdPausar, pausar_.c_str());
  if (hay_deshacer_) {
    ::AppendMenuW(menu, MF_STRING, kCmdDeshacer, deshacer_.c_str());
  }
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kCmdSalir, salir_.c_str());
  ::SetMenuDefaultItem(menu, kCmdAbrir, FALSE);
  // Sin esto el menú no se cierra al hacer clic afuera.
  ::SetForegroundWindow(ventana_);
  const UINT alineacion = ::GetSystemMetrics(SM_MENUDROPALIGNMENT) != 0
                              ? TPM_RIGHTALIGN
                              : TPM_LEFTALIGN;
  const UINT comando = static_cast<UINT>(::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN | alineacion, x,
      y, 0, ventana_, nullptr));
  ::DestroyMenu(menu);
  if (!::IsWindow(ventana_)) return;
  ::PostMessageW(ventana_, WM_NULL, 0, 0);
  if (comando != 0) Ejecutar(comando);
}

void Bandeja::Ejecutar(UINT comando) {
  Anotar(L"comando " + std::to_wstring(comando));
  switch (comando) {
    case kCmdAbrir:
      if (acciones_.abrir) acciones_.abrir();
      break;
    case kCmdPausar:
      if (acciones_.pausar) acciones_.pausar();
      break;
    case kCmdDeshacer:
      if (acciones_.deshacer) acciones_.deshacer();
      break;
    case kCmdSalir:
      if (acciones_.salir) acciones_.salir();
      break;
  }
}

void Bandeja::CargarIconos() {
  const UINT dpi = DpiBandeja();
  const int lado = ::GetSystemMetricsForDpi(SM_CXSMICON, dpi);
  // Tamaño LIM_SMALL para la escala de la barra de tareas (LoadIconMetric usa
  // la del sistema al arrancar, que puede ser otra).
  HICON base = CargarIcono(lado);
  if (base == nullptr) {
    Anotar(L"no se pudo cargar el icono");
    return;  // se conservan los anteriores
  }
  LiberarIconos();
  iconos_[kSinPunto] = base;
  iconos_[kAdvertencia] = ConPunto(base, kColorAdvertencia);
  iconos_[kCritico] = ConPunto(base, kColorCritico);
  dpi_iconos_ = dpi;
}

void Bandeja::LiberarIconos() {
  for (HICON& icono : iconos_) {
    if (icono != nullptr) ::DestroyIcon(icono);
    icono = nullptr;
  }
}

HICON Bandeja::IconoActual() const {
  HICON icono = iconos_[std::clamp(nivel_, 0, 2)];
  return icono != nullptr ? icono : iconos_[kSinPunto];
}
