#ifndef RUNNER_NOTIFICACIONES_H_
#define RUNNER_NOTIFICACIONES_H_

#include <windows.h>

#include <string>
#include <utility>
#include <vector>

// Notificaciones de Windows (toasts) con C++/WinRT, sin paquetes de terceros.
//
// Usan el AUMID que Velopack pone en los accesos directos
// (velopack.MonitorDelSistema); main.cpp lo fija para el proceso con
// SetCurrentProcessExplicitAppUserModelID. Sin un acceso directo del menú
// Inicio con ese AUMID (build de desarrollo en una máquina sin la app
// instalada) Windows puede rechazar o tragarse el toast: Notificar devuelve
// false y Dart usa el globo NIF_INFO de la bandeja.
//
// El clic (cuerpo o botón) llega por el evento Activated en otro hilo: se copia
// el texto de los argumentos en el heap y se manda con PostMessageW(kMsgToast)
// a la ventana; recién en el hilo de la ventana se avisa a Dart y se libera.
//
// Diagnóstico: con MONITOR_LOG_AVISOS=ruta anota cada intento (además de
// OutputDebugString).
namespace notificaciones {

// AUMID de la app instalada por Velopack.
constexpr wchar_t kAumid[] = L"velopack.MonitorDelSistema";

// wparam: número del toast (ver Olvidar). lparam: std::wstring* con sus
// argumentos ("id=…&boton=…"). Lo libera quien lo recibe.
constexpr UINT kMsgToast = WM_APP + 11;
// wparam: número de un toast que ya no hace falta guardar (el usuario lo
// descartó, lo reemplazó otro o falló).
constexpr UINT kMsgToastFin = WM_APP + 12;

enum class Resultado {
  kMostrado,
  // Windows no lo va a mostrar (sin AUMID registrado o error de WinRT): Dart
  // usa el globo de la bandeja.
  kNoDisponible,
  // El usuario o una directiva apagó los avisos de la app: no se avisa por
  // ningún otro lado.
  kDeshabilitado,
};

// Muestra un toast ToastGeneric con |titulo|, |cuerpo| y |botones| (id, texto).
// Sólo desde el hilo de la ventana.
Resultado Notificar(HWND ventana, const std::wstring& id, const std::wstring& titulo,
               const std::wstring& cuerpo,
               const std::vector<std::pair<std::wstring, std::wstring>>& botones);

// Hay una app en pantalla completa, un juego D3D o una presentación.
bool PantallaCompleta();

// Argumentos de un toast: "id=<urlencoded>&boton=<urlencoded>". Si falta
// algo queda vacío; nunca falla.
struct Activacion {
  std::wstring id;
  std::wstring boton;
};
Activacion LeerArgumentos(const std::wstring& argumentos);
std::wstring ArmarArgumentos(const std::wstring& id, const std::wstring& boton);

// Suelta el toast guardado número |numero| (ya se usó o se descartó). Por número
// y no por id: el descarte de un aviso reemplazado llega cuando el nuevo, con el
// mismo id, ya está guardado.
void Olvidar(WPARAM numero);

// Suelta todos los toasts guardados (al destruir la ventana).
void OlvidarTodos();

// Diagnóstico (sólo en builds de depuración): con
// MONITOR_CLIC_NOTIFICACION=id simula, a los |ms| milisegundos y desde otro
// hilo, el clic en «Ver detalles» de ese incidente por el mismo camino que el
// evento Activated.
void SimularClicSiCorresponde(HWND ventana, DWORD ms);

void Anotar(const std::wstring& texto);

}  // namespace notificaciones

#endif  // RUNNER_NOTIFICACIONES_H_
