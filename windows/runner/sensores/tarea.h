#ifndef RUNNER_SENSORES_TAREA_H_
#define RUNNER_SENSORES_TAREA_H_

#include <string>

// Tarea programada \MonitorDelSistema\Sensores (ITaskService). Requiere un
// proceso elevado y COM inicializado en el hilo.

namespace sensores {

constexpr wchar_t kCarpetaTarea[] = L"\\MonitorDelSistema";
constexpr wchar_t kNombreTarea[] = L"Sensores";

// Registra (o reemplaza) la tarea: al iniciar sesión el usuario actual, con
// los privilegios más altos, sin límite de tiempo, IgnoreNew, sin condiciones
// de batería, con hasta 3 reinicios cada 1 minuto (RestartCount 3,
// RestartInterval PT1M); ejecuta `ejecutable argumentos`. Devuelve el HRESULT.
long RegistrarTarea(const std::wstring& ejecutable,
                    const std::wstring& argumentos);

// Arranca la tarea ya registrada.
long EjecutarTarea();

// Borra la tarea (y la carpeta si queda vacía); con `detener`, antes detiene
// las instancias en curso (no usarlo desde el propio servicio: se mataría
// antes de borrarla). S_OK si no existía.
long BorrarTarea(bool detener);

// true si la tarea existe.
bool ExisteTarea();

}  // namespace sensores

#endif  // RUNNER_SENSORES_TAREA_H_
