#include "notificaciones.h"

#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>

#include <winrt/Windows.Data.Xml.Dom.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.UI.Notifications.h>

#include <algorithm>
#include <cwchar>
#include <optional>
#include <thread>
#include <utility>
#include <vector>

#include "utils.h"

namespace notificaciones {

namespace {

using winrt::Windows::Data::Xml::Dom::XmlDocument;
using winrt::Windows::Foundation::IInspectable;
using winrt::Windows::UI::Notifications::NotificationSetting;
using winrt::Windows::UI::Notifications::ToastActivatedEventArgs;
using winrt::Windows::UI::Notifications::ToastDismissalReason;
using winrt::Windows::UI::Notifications::ToastDismissedEventArgs;
using winrt::Windows::UI::Notifications::ToastFailedEventArgs;
using winrt::Windows::UI::Notifications::ToastNotification;
using winrt::Windows::UI::Notifications::ToastNotificationManager;

struct Guardado {
  WPARAM numero;
  std::wstring id;
  ToastNotification toast;
};

// Toasts mostrados, del más viejo al más nuevo. Si el objeto se libera, el
// evento Activated no llega: se guardan hasta que se usan, se descartan o se
// reemplazan. Sólo se tocan desde el hilo de la ventana.
std::vector<Guardado>& Guardados() {
  static std::vector<Guardado> guardados;
  return guardados;
}

// Tag de un aviso: como mucho 64 caracteres. Un id más largo (las fugas llevan
// el del programa) va con una huella FNV-1a, siempre la misma.
std::wstring Etiqueta(const std::wstring& id) {
  if (id.size() <= 64) return id;
  uint64_t h = 0xcbf29ce484222325ull;
  for (const unsigned char c : Utf8FromUtf16(id.c_str())) {
    h = (h ^ c) * 0x100000001b3ull;
  }
  wchar_t texto[17];
  swprintf_s(texto, L"%016llx", h);
  return texto;
}
// Tope por si Windows nunca avisa (el toast quedó en el centro de actividades).
constexpr size_t kMaxGuardados = 32;

// PKEY_AppUserModel_ID (propkey.h), definida acá para no depender de propsys.lib.
constexpr PROPERTYKEY kClaveAumid = {
    {0x9F4C2855, 0x9F79, 0x4B39, {0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3}},
    5};

// Nombre del acceso directo que crea Velopack (el título de la app).
constexpr wchar_t kNombreAccesoDirecto[] = L"Monitor del sistema.lnk";

// El acceso directo .lnk de |ruta| tiene el AUMID de la app.
bool TieneAumid(const std::wstring& ruta) {
  winrt::com_ptr<IShellLinkW> enlace;
  if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(enlace.put())))) {
    return false;
  }
  const auto archivo = enlace.try_as<IPersistFile>();
  if (!archivo || FAILED(archivo->Load(ruta.c_str(), STGM_READ))) return false;
  const auto propiedades = enlace.try_as<IPropertyStore>();
  if (!propiedades) return false;
  PROPVARIANT valor;
  ::PropVariantInit(&valor);
  bool igual = false;
  if (SUCCEEDED(propiedades->GetValue(kClaveAumid, &valor))) {
    // Velopack lo guarda como vector de un texto; otros, como texto suelto.
    const wchar_t* aumid = nullptr;
    if (valor.vt == VT_LPWSTR) {
      aumid = valor.pwszVal;
    } else if (valor.vt == (VT_VECTOR | VT_LPWSTR) &&
               valor.calpwstr.cElems > 0) {
      aumid = valor.calpwstr.pElems[0];
    }
    igual = aumid != nullptr &&
            ::CompareStringOrdinal(aumid, -1, kAumid, -1, TRUE) == CSTR_EQUAL;
  }
  ::PropVariantClear(&valor);
  return igual;
}

// Busca un .lnk con el AUMID en |carpeta| y, si |profundidad| > 0, en sus
// subcarpetas.
bool BuscarAccesoDirecto(const std::wstring& carpeta, int profundidad) {
  WIN32_FIND_DATAW datos;
  HANDLE busqueda = ::FindFirstFileW((carpeta + L"\\*").c_str(), &datos);
  if (busqueda == INVALID_HANDLE_VALUE) return false;
  bool encontrado = false;
  do {
    const std::wstring nombre = datos.cFileName;
    if (nombre == L"." || nombre == L"..") continue;
    const std::wstring ruta = carpeta + L"\\" + nombre;
    if ((datos.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
      encontrado = profundidad > 0 && BuscarAccesoDirecto(ruta, profundidad - 1);
    } else if (nombre.size() > 4 &&
               ::CompareStringOrdinal(nombre.c_str() + nombre.size() - 4, -1,
                                      L".lnk", -1, TRUE) == CSTR_EQUAL) {
      encontrado = TieneAumid(ruta);
    }
  } while (!encontrado && ::FindNextFileW(busqueda, &datos));
  ::FindClose(busqueda);
  return encontrado;
}

// Windows sólo muestra los toasts de una app sin empaquetar si hay un acceso
// directo del menú Inicio con su AUMID (lo crea el instalador de Velopack). Sin
// él (build de desarrollo en otra máquina) Show no falla pero no aparece nada.
// Se busca una sola vez por sesión.
bool HayAccesoDirecto() {
  static std::optional<bool> hay;
  if (hay) return *hay;
#ifndef NDEBUG
  // Diagnóstico (sólo depuración): MONITOR_SIN_ACCESO_DIRECTO=1 se porta como
  // una máquina sin la app instalada (tool/probar_avisos.ps1).
  wchar_t forzar[4];
  if (::GetEnvironmentVariableW(L"MONITOR_SIN_ACCESO_DIRECTO", forzar, 4) == 1 &&
      forzar[0] == L'1') {
    hay = false;
    Anotar(L"acceso directo con el AUMID: no (forzado)");
    return false;
  }
#endif
  // Primero donde lo deja el instalador de Velopack (menú Inicio del usuario,
  // con el nombre de la app); si no está, se recorre el menú Inicio.
  {
    PWSTR ruta = nullptr;
    if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_Programs, 0, nullptr, &ruta))) {
      const std::wstring conocido =
          std::wstring(ruta) + L"\\" + kNombreAccesoDirecto;
      if (::GetFileAttributesW(conocido.c_str()) != INVALID_FILE_ATTRIBUTES &&
          TieneAumid(conocido)) {
        hay = true;
      }
    }
    ::CoTaskMemFree(ruta);
    if (hay.value_or(false)) {
      Anotar(L"acceso directo con el AUMID: sí (el de Velopack)");
      return true;
    }
  }
  bool encontrado = false;
  std::wstring donde;
  for (const KNOWNFOLDERID& id : {FOLDERID_Programs, FOLDERID_CommonPrograms}) {
    PWSTR ruta = nullptr;
    if (SUCCEEDED(::SHGetKnownFolderPath(id, 0, nullptr, &ruta))) {
      donde += std::wstring(donde.empty() ? L"" : L"; ") + ruta;
      encontrado = BuscarAccesoDirecto(ruta, 1);
    }
    ::CoTaskMemFree(ruta);
    if (encontrado) break;
  }
  hay = encontrado;
  Anotar(std::wstring(L"acceso directo con el AUMID: ") +
         (encontrado ? L"sí" : L"no") + L" (" + donde + L")");
  return encontrado;
}

// Texto para un atributo o un nodo XML.
std::wstring EscaparXml(const std::wstring& texto) {
  std::wstring r;
  r.reserve(texto.size());
  for (const wchar_t c : texto) {
    switch (c) {
      case L'&': r += L"&amp;"; break;
      case L'<': r += L"&lt;"; break;
      case L'>': r += L"&gt;"; break;
      case L'"': r += L"&quot;"; break;
      case L'\'': r += L"&apos;"; break;
      default:
        // Los caracteres de control (salvo tab y saltos) no son XML válido.
        if (c < 0x20 && c != L'\t' && c != L'\n' && c != L'\r') break;
        r += c;
    }
  }
  return r;
}

// Percent-encoding de los bytes UTF-8 (todo salvo letras, dígitos y -_.~).
std::wstring Codificar(const std::wstring& texto) {
  const std::string utf8 = Utf8FromUtf16(texto.c_str());
  static const wchar_t kHex[] = L"0123456789ABCDEF";
  std::wstring r;
  for (const unsigned char c : utf8) {
    if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
        (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' ||
        c == '~') {
      r += static_cast<wchar_t>(c);
    } else {
      r += L'%';
      r += kHex[c >> 4];
      r += kHex[c & 0xF];
    }
  }
  return r;
}

int ValorHex(wchar_t c) {
  if (c >= L'0' && c <= L'9') return c - L'0';
  if (c >= L'A' && c <= L'F') return c - L'A' + 10;
  if (c >= L'a' && c <= L'f') return c - L'a' + 10;
  return -1;
}

// Inversa de Codificar; un % mal formado queda tal cual.
std::wstring Decodificar(const std::wstring& texto) {
  std::string bytes;
  for (size_t i = 0; i < texto.size(); ++i) {
    const wchar_t c = texto[i];
    if (c == L'%' && i + 2 < texto.size()) {
      const int alto = ValorHex(texto[i + 1]), bajo = ValorHex(texto[i + 2]);
      if (alto >= 0 && bajo >= 0) {
        bytes += static_cast<char>((alto << 4) | bajo);
        i += 2;
        continue;
      }
    }
    if (c == L'+') {
      bytes += ' ';
    } else if (c < 0x80) {
      bytes += static_cast<char>(c);
    } else {
      bytes += Utf8FromUtf16(std::wstring(1, c).c_str());
    }
  }
  if (bytes.empty()) return {};
  const int n = ::MultiByteToWideChar(CP_UTF8, 0, bytes.data(),
                                      static_cast<int>(bytes.size()), nullptr, 0);
  std::wstring r(static_cast<size_t>(n), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, bytes.data(),
                        static_cast<int>(bytes.size()), r.data(), n);
  return r;
}

std::wstring Hex(int32_t hr) {
  wchar_t texto[16];
  swprintf_s(texto, L"0x%08X", static_cast<uint32_t>(hr));
  return texto;
}

// Manda el clic al hilo de la ventana; si no se pudo, libera el texto acá.
void EnviarClic(HWND ventana, WPARAM numero, const std::wstring& argumentos) {
  auto* copia = new std::wstring(argumentos);
  if (!::PostMessageW(ventana, kMsgToast, numero,
                      reinterpret_cast<LPARAM>(copia))) {
    delete copia;
  }
}

std::wstring Xml(const std::wstring& id, const std::wstring& titulo,
                 const std::wstring& cuerpo,
                 const std::vector<std::pair<std::wstring, std::wstring>>& botones) {
  std::wstring xml = L"<toast launch=\"" +
                     EscaparXml(ArmarArgumentos(id, L"")) +
                     L"\" activationType=\"foreground\"><visual>"
                     L"<binding template=\"ToastGeneric\"><text>" +
                     EscaparXml(titulo) + L"</text>";
  if (!cuerpo.empty()) xml += L"<text>" + EscaparXml(cuerpo) + L"</text>";
  xml += L"</binding></visual>";
  if (!botones.empty()) {
    xml += L"<actions>";
    // Windows acepta hasta 5 botones.
    for (size_t i = 0; i < botones.size() && i < 5; ++i) {
      xml += L"<action content=\"" + EscaparXml(botones[i].second) +
             L"\" activationType=\"foreground\" arguments=\"" +
             EscaparXml(ArmarArgumentos(id, botones[i].first)) + L"\"/>";
    }
    xml += L"</actions>";
  }
  xml += L"</toast>";
  return xml;
}

}  // namespace

void Anotar(const std::wstring& texto) {
  const std::wstring linea = L"[toast] " + texto + L"\n";
  ::OutputDebugStringW(linea.c_str());
  wchar_t ruta[MAX_PATH];
  const DWORD n =
      ::GetEnvironmentVariableW(L"MONITOR_LOG_AVISOS", ruta, MAX_PATH);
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

std::wstring ArmarArgumentos(const std::wstring& id, const std::wstring& boton) {
  std::wstring r = L"id=" + Codificar(id);
  if (!boton.empty()) r += L"&boton=" + Codificar(boton);
  return r;
}

Activacion LeerArgumentos(const std::wstring& argumentos) {
  Activacion r;
  size_t inicio = 0;
  while (inicio <= argumentos.size()) {
    size_t fin = argumentos.find(L'&', inicio);
    if (fin == std::wstring::npos) fin = argumentos.size();
    const std::wstring par = argumentos.substr(inicio, fin - inicio);
    const size_t igual = par.find(L'=');
    if (igual != std::wstring::npos) {
      const std::wstring clave = par.substr(0, igual);
      const std::wstring valor = Decodificar(par.substr(igual + 1));
      if (clave == L"id") {
        r.id = valor;
      } else if (clave == L"boton") {
        r.boton = valor;
      }
    }
    inicio = fin + 1;
  }
  return r;
}

Resultado Notificar(HWND ventana, const std::wstring& id, const std::wstring& titulo,
                    const std::wstring& cuerpo,
                    const std::vector<std::pair<std::wstring, std::wstring>>& botones) {
  if (!HayAccesoDirecto()) {
    Anotar(L"notificar " + id + L" sin acceso directo con el AUMID");
    return Resultado::kNoDisponible;
  }
  try {
    const auto notificador = ToastNotificationManager::CreateToastNotifier(kAumid);
    // Apagados por el usuario o por directiva. Si la app nunca avisó, Windows
    // todavía no la conoce y Setting() falla con ERROR_NOT_FOUND: se intenta
    // igual (el acceso directo ya está).
    try {
      const NotificationSetting ajuste = notificador.Setting();
      if (ajuste != NotificationSetting::Enabled) {
        Anotar(L"notificar " + id + L" desactivado setting=" +
               std::to_wstring(static_cast<int>(ajuste)));
        return Resultado::kDeshabilitado;
      }
    } catch (const winrt::hresult_error& e) {
      if (e.code() != HRESULT_FROM_WIN32(ERROR_NOT_FOUND)) throw;
      Anotar(L"notificar " + id + L" setting desconocido (primer aviso)");
    }
    XmlDocument documento;
    documento.LoadXml(Xml(id, titulo, cuerpo, botones));
    ToastNotification toast(documento);
    // Un aviso nuevo del mismo incidente reemplaza al anterior en el centro de
    // actividades. El id entero va en los argumentos.
    if (!id.empty()) toast.Tag(Etiqueta(id));
    static WPARAM ultimo = 0;
    const WPARAM numero = ++ultimo;

    toast.Activated([ventana, numero](const ToastNotification&,
                                      const IInspectable& argumentos) {
      try {
        std::wstring texto;
        if (const auto a = argumentos.try_as<ToastActivatedEventArgs>()) {
          texto = a.Arguments().c_str();
        }
        Anotar(L"activado " + texto);
        EnviarClic(ventana, numero, texto);
      } catch (...) {
        Anotar(L"activado: error al leer los argumentos");
      }
    });
    toast.Dismissed([ventana, id, numero](const ToastNotification&,
                                          const ToastDismissedEventArgs& a) {
      try {
        const ToastDismissalReason motivo = a.Reason();
        Anotar(L"descartado " + id + L" motivo=" +
               std::to_wstring(static_cast<int>(motivo)));
        // Si se venció queda en el centro de actividades y todavía se puede
        // tocar: se sigue guardando.
        if (motivo != ToastDismissalReason::TimedOut) {
          ::PostMessageW(ventana, kMsgToastFin, numero, 0);
        }
      } catch (...) {
      }
    });
    toast.Failed([ventana, id, numero](const ToastNotification&,
                                       const ToastFailedEventArgs& a) {
      try {
        Anotar(L"falló " + id + L" " + Hex(a.ErrorCode().value));
      } catch (...) {
      }
      ::PostMessageW(ventana, kMsgToastFin, numero, 0);
    });

    notificador.Show(toast);

    // El reemplazado sale; si se pasa del tope, sale el más viejo.
    auto& guardados = Guardados();
    guardados.erase(std::remove_if(guardados.begin(), guardados.end(),
                                   [&](const auto& g) { return g.id == id; }),
                    guardados.end());
    if (guardados.size() >= kMaxGuardados) guardados.erase(guardados.begin());
    guardados.push_back({numero, id, toast});
    Anotar(L"notificar " + id + L" ok");
    return Resultado::kMostrado;
  } catch (const winrt::hresult_error& e) {
    Anotar(L"notificar " + id + L" error " + Hex(e.code().value) + L" " +
           std::wstring(e.message().c_str()));
  } catch (...) {
    Anotar(L"notificar " + id + L" error desconocido");
  }
  return Resultado::kNoDisponible;
}

bool PantallaCompleta() {
  QUERY_USER_NOTIFICATION_STATE estado{};
  if (FAILED(::SHQueryUserNotificationState(&estado))) return false;
  return estado == QUNS_BUSY || estado == QUNS_RUNNING_D3D_FULL_SCREEN ||
         estado == QUNS_PRESENTATION_MODE;
}

void Olvidar(WPARAM numero) {
  auto& guardados = Guardados();
  guardados.erase(
      std::remove_if(guardados.begin(), guardados.end(),
                     [&](const auto& g) { return g.numero == numero; }),
      guardados.end());
}

void OlvidarTodos() { Guardados().clear(); }

void SimularClicSiCorresponde(HWND ventana, DWORD ms) {
#ifdef NDEBUG
  (void)ventana;
  (void)ms;
#else
  wchar_t id[256];
  const DWORD n =
      ::GetEnvironmentVariableW(L"MONITOR_CLIC_NOTIFICACION", id, 256);
  if (n == 0 || n >= 256) return;
  const std::wstring argumentos = ArmarArgumentos(id, L"ver");
  Anotar(L"simular clic en " + argumentos + L" a los " + std::to_wstring(ms) +
         L" ms");
  // Desde otro hilo, como el evento Activated.
  std::thread([ventana, ms, argumentos]() {
    ::Sleep(ms);
    Anotar(L"activado (simulado) " + argumentos);
    EnviarClic(ventana, 0, argumentos);
  }).detach();
#endif
}

}  // namespace notificaciones
