#include "tarea.h"

#include <windows.h>
#include <oleauto.h>
#include <taskschd.h>
#include <wrl/client.h>

#include <vector>

namespace sensores {

namespace {

using Microsoft::WRL::ComPtr;

// BSTR con dueño (sin _bstr_t, que necesita excepciones).
class Bstr {
 public:
  explicit Bstr(const wchar_t* texto) : b_(::SysAllocString(texto)) {}
  ~Bstr() { ::SysFreeString(b_); }
  Bstr(const Bstr&) = delete;
  Bstr& operator=(const Bstr&) = delete;
  operator BSTR() const { return b_; }

 private:
  BSTR b_;
};

VARIANT VarVacio() {
  VARIANT v;
  ::VariantInit(&v);
  return v;
}

// VARIANT con un BSTR prestado (no se libera: lo hace el Bstr dueño).
VARIANT VarTexto(const Bstr& texto) {
  VARIANT v;
  ::VariantInit(&v);
  v.vt = VT_BSTR;
  v.bstrVal = texto;
  return v;
}

// «DOMINIO\usuario» del token del proceso (el que pidió la elevación).
std::wstring UsuarioActual() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return L"";
  }
  DWORD tam = 0;
  ::GetTokenInformation(token, TokenUser, nullptr, 0, &tam);
  std::vector<uint8_t> buffer(tam);
  std::wstring resultado;
  if (tam > 0 && ::GetTokenInformation(token, TokenUser, buffer.data(), tam,
                                       &tam)) {
    auto* usuario = reinterpret_cast<TOKEN_USER*>(buffer.data());
    wchar_t nombre[256];
    wchar_t dominio[256];
    DWORD nNombre = 256;
    DWORD nDominio = 256;
    SID_NAME_USE uso;
    if (::LookupAccountSidW(nullptr, usuario->User.Sid, nombre, &nNombre,
                            dominio, &nDominio, &uso)) {
      resultado = std::wstring(dominio) + L"\\" + nombre;
    }
  }
  ::CloseHandle(token);
  return resultado;
}

HRESULT Conectar(ComPtr<ITaskService>* servicio) {
  HRESULT hr = ::CoCreateInstance(CLSID_TaskScheduler, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(servicio->GetAddressOf()));
  if (FAILED(hr)) return hr;
  return (*servicio)->Connect(VarVacio(), VarVacio(), VarVacio(), VarVacio());
}

HRESULT CarpetaPropia(ITaskService* servicio, bool crear,
                      ComPtr<ITaskFolder>* carpeta) {
  Bstr ruta(kCarpetaTarea);
  HRESULT hr = servicio->GetFolder(ruta, carpeta->ReleaseAndGetAddressOf());
  if (SUCCEEDED(hr) || !crear) return hr;
  ComPtr<ITaskFolder> raiz;
  Bstr barra(L"\\");
  hr = servicio->GetFolder(barra, &raiz);
  if (FAILED(hr)) return hr;
  return raiz->CreateFolder(ruta, VarVacio(),
                            carpeta->ReleaseAndGetAddressOf());
}

HRESULT Tarea(ComPtr<IRegisteredTask>* tarea) {
  ComPtr<ITaskService> servicio;
  HRESULT hr = Conectar(&servicio);
  if (FAILED(hr)) return hr;
  ComPtr<ITaskFolder> carpeta;
  hr = CarpetaPropia(servicio.Get(), false, &carpeta);
  if (FAILED(hr)) return hr;
  Bstr nombre(kNombreTarea);
  return carpeta->GetTask(nombre, tarea->GetAddressOf());
}

bool NoExiste(HRESULT hr) {
  return hr == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND) ||
         hr == HRESULT_FROM_WIN32(ERROR_PATH_NOT_FOUND);
}

}  // namespace

long RegistrarTarea(const std::wstring& ejecutable,
                    const std::wstring& argumentos) {
  const std::wstring usuario = UsuarioActual();
  if (usuario.empty()) return HRESULT_FROM_WIN32(::GetLastError());

  ComPtr<ITaskService> servicio;
  HRESULT hr = Conectar(&servicio);
  if (FAILED(hr)) return hr;
  ComPtr<ITaskFolder> carpeta;
  hr = CarpetaPropia(servicio.Get(), true, &carpeta);
  if (FAILED(hr)) return hr;

  ComPtr<ITaskDefinition> definicion;
  hr = servicio->NewTask(0, &definicion);
  if (FAILED(hr)) return hr;

  ComPtr<IRegistrationInfo> info;
  if (SUCCEEDED(definicion->get_RegistrationInfo(&info))) {
    Bstr descripcion(
        L"Monitor del sistema: lee los grados del procesador con PawnIO.");
    info->put_Description(descripcion);
  }

  Bstr bUsuario(usuario.c_str());
  ComPtr<IPrincipal> principal;
  hr = definicion->get_Principal(&principal);
  if (FAILED(hr)) return hr;
  principal->put_UserId(bUsuario);
  principal->put_LogonType(TASK_LOGON_INTERACTIVE_TOKEN);
  hr = principal->put_RunLevel(TASK_RUNLEVEL_HIGHEST);
  if (FAILED(hr)) return hr;

  ComPtr<ITaskSettings> ajustes;
  hr = definicion->get_Settings(&ajustes);
  if (FAILED(hr)) return hr;
  Bstr sinLimite(L"PT0S");
  ajustes->put_ExecutionTimeLimit(sinLimite);
  ajustes->put_MultipleInstances(TASK_INSTANCES_IGNORE_NEW);
  ajustes->put_DisallowStartIfOnBatteries(VARIANT_FALSE);
  ajustes->put_StopIfGoingOnBatteries(VARIANT_FALSE);
  ajustes->put_AllowHardTerminate(VARIANT_TRUE);
  ajustes->put_StartWhenAvailable(VARIANT_FALSE);
  ajustes->put_RunOnlyIfNetworkAvailable(VARIANT_FALSE);
  ajustes->put_RunOnlyIfIdle(VARIANT_FALSE);
  // Si el servicio se cae, el Programador lo reinicia hasta 3 veces, cada
  // 1 minuto.
  Bstr unMinuto(L"PT1M");
  ajustes->put_RestartCount(3);
  ajustes->put_RestartInterval(unMinuto);
  ComPtr<IIdleSettings> inactividad;
  if (SUCCEEDED(ajustes->get_IdleSettings(&inactividad))) {
    inactividad->put_StopOnIdleEnd(VARIANT_FALSE);
  }

  ComPtr<ITriggerCollection> disparadores;
  hr = definicion->get_Triggers(&disparadores);
  if (FAILED(hr)) return hr;
  ComPtr<ITrigger> disparador;
  hr = disparadores->Create(TASK_TRIGGER_LOGON, &disparador);
  if (FAILED(hr)) return hr;
  ComPtr<ILogonTrigger> alIniciar;
  hr = disparador.As(&alIniciar);
  if (FAILED(hr)) return hr;
  alIniciar->put_UserId(bUsuario);

  ComPtr<IActionCollection> acciones;
  hr = definicion->get_Actions(&acciones);
  if (FAILED(hr)) return hr;
  ComPtr<IAction> accion;
  hr = acciones->Create(TASK_ACTION_EXEC, &accion);
  if (FAILED(hr)) return hr;
  ComPtr<IExecAction> ejecutar;
  hr = accion.As(&ejecutar);
  if (FAILED(hr)) return hr;
  Bstr bEjecutable(ejecutable.c_str());
  Bstr bArgumentos(argumentos.c_str());
  hr = ejecutar->put_Path(bEjecutable);
  if (FAILED(hr)) return hr;
  hr = ejecutar->put_Arguments(bArgumentos);
  if (FAILED(hr)) return hr;

  Bstr nombre(kNombreTarea);
  ComPtr<IRegisteredTask> registrada;
  return carpeta->RegisterTaskDefinition(
      nombre, definicion.Get(), TASK_CREATE_OR_UPDATE, VarTexto(bUsuario),
      VarVacio(), TASK_LOGON_INTERACTIVE_TOKEN, VarVacio(), &registrada);
}

long EjecutarTarea() {
  ComPtr<IRegisteredTask> tarea;
  HRESULT hr = Tarea(&tarea);
  if (FAILED(hr)) return hr;
  ComPtr<IRunningTask> enCurso;
  return tarea->Run(VarVacio(), &enCurso);
}

long BorrarTarea(bool detener) {
  ComPtr<ITaskService> servicio;
  HRESULT hr = Conectar(&servicio);
  if (FAILED(hr)) return hr;
  ComPtr<ITaskFolder> carpeta;
  hr = CarpetaPropia(servicio.Get(), false, &carpeta);
  if (NoExiste(hr)) return S_OK;
  if (FAILED(hr)) return hr;
  Bstr nombre(kNombreTarea);
  ComPtr<IRegisteredTask> tarea;
  if (SUCCEEDED(carpeta->GetTask(nombre, &tarea))) {
    if (detener) tarea->Stop(0);
    tarea.Reset();
    hr = carpeta->DeleteTask(nombre, 0);
    if (FAILED(hr) && !NoExiste(hr)) return hr;
  }
  // La carpeta sólo se borra si quedó vacía (si no, DeleteFolder falla y se
  // deja como está).
  ComPtr<IRegisteredTaskCollection> resto;
  LONG cantidad = 1;
  if (SUCCEEDED(carpeta->GetTasks(TASK_ENUM_HIDDEN, &resto))) {
    resto->get_Count(&cantidad);
  }
  ComPtr<ITaskFolderCollection> subcarpetas;
  LONG nSub = 1;
  if (SUCCEEDED(carpeta->GetFolders(0, &subcarpetas))) {
    subcarpetas->get_Count(&nSub);
  }
  if (cantidad == 0 && nSub == 0) {
    carpeta.Reset();
    ComPtr<ITaskFolder> raiz;
    Bstr barra(L"\\");
    if (SUCCEEDED(servicio->GetFolder(barra, &raiz))) {
      Bstr ruta(L"MonitorDelSistema");
      raiz->DeleteFolder(ruta, 0);
    }
  }
  return S_OK;
}

bool ExisteTarea() {
  ComPtr<IRegisteredTask> tarea;
  return SUCCEEDED(Tarea(&tarea));
}

}  // namespace sensores
