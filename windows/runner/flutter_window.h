#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "bandeja.h"
#include "win32_window.h"

// Ventana que aloja la vista de Flutter. Cerrar con la X la oculta (la app
// sigue junto al reloj); sólo «salir» (por el canal 'monitor/ventana') o el fin
// de la sesión de Windows la destruyen. Recuerda posición y tamaño en
// HKCU\Software\MonitorDelSistema\Ventana.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  // Crea la ventana en la posición guardada (si cae en algún monitor) o
  // centrada con el tamaño inicial. Con |minimizada| no se muestra nunca sola:
  // espera a «mostrar» o al mensaje de otra instancia.
  bool CrearEnPosicion(const std::wstring& title, bool minimizada);

  // Mensaje registrado que manda una segunda instancia para traer la ventana.
  static UINT MensajeMostrar();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Canal 'monitor/ventana' con Dart.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> canal_;

  // Ícono junto al reloj. Se saca (NIM_DELETE) en toda salida.
  Bandeja bandeja_;

  void Mostrar();
  // Único lugar que oculta: guarda la posición y avisa «cerrada» a Dart.
  void Ocultar();
  void Salir();
  // Salida que no pidió Dart (menú «Salir», fin de sesión): avisa «saliendo» a
  // Dart y espera hasta |espera_ms| (procesando mensajes) a que conteste
  // «listoParaSalir» después de guardar el historial; después sale igual.
  void SalirAvisando(DWORD espera_ms);
  // Avisa a Dart el clic en un aviso ('notificacion' con id y botón; botón
  // vacío = cuerpo). Sólo desde el hilo de la ventana.
  void ClicNotificacion(const std::wstring& id, const std::wstring& boton);
  void GuardarPosicion();

  // Arrancó con --minimizada: no mostrar al dibujar el primer cuadro.
  bool minimizada_ = false;

  // Handle de la ventana, también durante OnDestroy (cuando GetHandle() ya es
  // nullptr), para vaciar los mensajes de toasts pendientes.
  HWND ventana_ = nullptr;

  // La salida es de verdad (no ocultar).
  bool saliendo_ = false;

  // SalirAvisando en curso, y si Dart ya contestó «listoParaSalir».
  bool avisando_salida_ = false;
  bool listo_para_salir_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
