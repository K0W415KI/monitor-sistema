#ifndef RUNNER_BANDEJA_H_
#define RUNNER_BANDEJA_H_

#include <windows.h>

#include <functional>
#include <string>

// Ícono junto al reloj (área de notificación): tooltip con CPU, RAM y
// temperatura, un punto de color según el incidente más grave abierto, menú
// Abrir · Pausar avisos 1 h · Deshacer todo (sólo si hay algo en curso) · Salir
// y el globo de «sigue funcionando».
//
// Usa uID = 1 (sin NIF_GUID: el GUID queda atado a la ruta del exe y el build
// de desarrollo chocaría con el instalado) y NOTIFYICON_VERSION_4. Guarda el
// último estado para volver a agregarlo cuando Explorer se reinicia
// (TaskbarCreated). Toda salida de la app pasa por Eliminar() (NIM_DELETE)
// para no dejar un ícono fantasma.
//
// Diagnóstico: con MONITOR_LOG_BANDEJA=ruta anota cada llamada a
// Shell_NotifyIcon (además de OutputDebugString).
class Bandeja {
 public:
  // Mensaje con el que Explorer avisa los eventos del ícono.
  static constexpr UINT kMensaje = WM_APP + 1;
  // Comandos del menú. También se aceptan como WM_COMMAND enviados a la
  // ventana (así los prueba tool/probar_bandeja.ps1).
  static constexpr UINT kCmdAbrir = 40101;
  static constexpr UINT kCmdPausar = 40102;
  static constexpr UINT kCmdSalir = 40103;
  static constexpr UINT kCmdDeshacer = 40104;

  // Niveles del punto: 0 sin punto, 1 advertencia, 2 crítico.
  enum Nivel { kSinPunto = 0, kAdvertencia = 1, kCritico = 2 };

  struct Acciones {
    std::function<void()> abrir;
    std::function<void()> pausar;
    std::function<void()> salir;
    // «Deshacer todo»: las acciones en curso sobre programas.
    std::function<void()> deshacer;
    // Clic en un globo que se mostró con id (aviso de un incidente, cuando el
    // toast no está disponible). Sin id, el clic en el globo es «Abrir».
    std::function<void(const std::wstring&)> clic_globo;
  };

  Bandeja() = default;
  ~Bandeja();
  Bandeja(const Bandeja&) = delete;
  Bandeja& operator=(const Bandeja&) = delete;

  // Agrega el ícono de la app (IDI_APP_ICON) a la bandeja.
  bool Crear(HWND ventana, Acciones acciones);
  // Cambia el tooltip (se corta a 127 caracteres), el punto y si el menú ofrece
  // «Deshacer todo».
  void Actualizar(const std::wstring& tooltip, int nivel, bool deshacer);
  // Textos del menú (los manda Dart al arrancar; hasta entonces, los de acá).
  void Textos(const std::wstring& abrir, const std::wstring& pausar,
              const std::wstring& deshacer, const std::wstring& salir);
  // Globo NIF_INFO sin sonido y respetando el modo silencioso. Devuelve true
  // sólo si Shell_NotifyIcon lo aceptó. |id|: incidente al que lleva el clic.
  bool Globo(const std::wstring& titulo, const std::wstring& cuerpo,
             const std::wstring& id = L"");
  // NIM_DELETE. Se puede llamar varias veces.
  void Eliminar();
  // Mensajes de la ventana que le tocan a la bandeja. Devuelve true si lo
  // consumió (WM_DPICHANGED se procesa pero no se consume).
  bool Manejar(UINT mensaje, WPARAM wparam, LPARAM lparam);

  static UINT MensajeTaskbarCreated();

 private:
  bool Agregar(const wchar_t* motivo);
  void CargarIconos();
  void LiberarIconos();
  HICON IconoActual() const;
  void MostrarMenu(int x, int y);
  void Ejecutar(UINT comando);
  NOTIFYICONDATAW Datos(UINT flags) const;

  HWND ventana_ = nullptr;
  Acciones acciones_;
  // El ícono está en la bandeja (NIM_ADD o, si éste falló, NIM_MODIFY).
  bool agregado_ = false;
  // NIM_SETVERSION aceptó la versión 4; si no, se interpretan los mensajes
  // viejos del mouse (WM_LBUTTONUP / WM_RBUTTONUP).
  bool version4_ = false;
  // Ya se mandó NIM_DELETE al salir: no se vuelve a agregar.
  bool eliminado_ = false;
  // Último reintento de NIM_ADD desde Actualizar (GetTickCount64).
  ULONGLONG ultimo_reintento_ = 0;
  std::wstring tooltip_ = L"Monitor del sistema";
  int nivel_ = kSinPunto;
  // Hay acciones en curso: el menú lo lee al abrirse.
  bool hay_deshacer_ = false;
  // Id del último globo (vacío si no era de un incidente). Sólo se ve el
  // último, así que no hace falta borrarlo cuando se va.
  std::wstring id_globo_;
  std::wstring abrir_ = L"Abrir";
  std::wstring pausar_ = L"Pausar avisos 1 h";
  std::wstring deshacer_ = L"Deshacer todo";
  std::wstring salir_ = L"Salir";
  // Íconos para el DPI actual: sin punto, advertencia, crítico.
  HICON iconos_[3] = {nullptr, nullptr, nullptr};
  UINT dpi_iconos_ = 0;
};

#endif  // RUNNER_BANDEJA_H_
