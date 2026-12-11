// Control de procesos ajenos con la API de Windows (dart:ffi), sin administrador: modo eficiencia, pausa y cierre.
// Corre en el isolate de acciones, nunca en el de la interfaz. Constantes de los encabezados del SDK 10.0.26100
// (processthreadsapi.h, winnt.h, winuser.h), salvo las de ntdll que el SDK no declara.
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../nativo.dart' show Proc, procesos, rutaImagen;
import '../sensores/apps.dart' show claveApp;
import 'modelo.dart';

abstract interface class ControlProcesos {
  /// Procesos vivos con esa clave (imagen|hash de ruta). Sólo pide la ruta de los que coinciden en imagen.
  /// Vacía si el programa no está abierto; null si no se pudo leer la lista de procesos, que no dice nada de él.
  List<IdProceso>? deClave(String clave);

  /// [deClave] para varios programas con una sola lectura de la lista. Trae todas las claves pedidas.
  Map<String, List<IdProceso>>? deClaves(Set<String> claves);

  /// Si se puede actuar sobre el proceso. Las demás funciones no lo repiten: quien las llama evalúa antes.
  /// `terminado` es seguro: ese proceso ya no existe. Si Windows no deja averiguarlo por un motivo inesperado, da
  /// `nunca`: no se actúa sobre lo que no se puede inspeccionar, pero tampoco se lo da por cerrado.
  Tocable evaluar(IdProceso p);

  /// null si el proceso terminó o no se puede consultar.
  EstadoEco? leerEco(IdProceso p);
  bool ponerEco(IdProceso p, EstadoEco e);

  /// false si ntdll no trae NtCreateProcessStateChange (Windows 10).
  bool get puedePausar;

  /// Handle que sostiene la pausa; null si no se pudo. Si este programa termina, Windows lo cierra y el otro sigue.
  int? pausar(IdProceso p);

  /// Reanuda lo que pausó [pausar]. Una sola vez por handle: Windows reutiliza los números.
  void soltar(int handle);

  /// Ese handle de este programa es hoy uno de los que da [pausar]. Para no cerrar otra cosa con un número viejo.
  bool esPausa(int handle);

  /// Ventanas visibles de esos procesos.
  int ventanas(List<IdProceso> ps);

  /// Pide el cierre (WM_CLOSE) a las ventanas visibles de esos procesos; devuelve cuántas lo recibieron.
  int pedirCierre(List<IdProceso> ps);

  /// Termina el proceso sin avisarle.
  bool terminar(IdProceso p);

  /// NTSTATUS de la última llamada a [leerEco], [ponerEco], [pausar] o [terminar]: 0 si salió bien, null si falló sin un
  /// código confiable. Las demás no lo cambian.
  int? get ultimoError;
}

/// Programas que nunca se tocan (§3 del diseño), en minúsculas y sin `.exe`. Además de éstos, los de algunas carpetas:
/// ver [rutaIntocable]. Los nombres hacen falta igual: de un proceso que no se deja abrir no se conoce la ruta, y algunas
/// partes de Windows están en otra carpeta.
const imagenesIntocables = <String>{
  'system', 'registry', 'memory compression', 'secure system', 'lsass', 'services', 'svchost', 'csrss', 'wininit', //
  'winlogon', 'smss', 'dwm', 'explorer', 'audiodg', 'fontdrvhost', 'sihost', 'ctfmon', 'taskmgr',
  'startmenuexperiencehost', 'shellexperiencehost', 'searchhost', 'textinputhost', 'applicationframehost',
  'runtimebroker', 'vmmem', 'vmmemwsl', 'vmcompute', 'hwinfo64', 'hwinfo32',
  'shellhost', 'taskhostw', 'dllhost', 'conhost', 'openconsole', 'backgroundtaskhost', 'unsecapp', 'wmiprvse', 'wudfhost', //
  'spoolsv', 'msiexec', 'lsaiso', 'userinit', 'logonui', 'lockapp', 'useroobebroker', 'microsoft.aad.brokerplugin', 'rdpclip',
  'searchapp', 'systemsettings', 'crossdeviceresume', 'appactions', 'wsl', 'wslhost', 'wslservice',
  'wslrelay', 'msrdc', 'windowspackagemanagerserver', 'gameinputredistservice', 'gameinputrawinputproxy', 'xboxservice',
  // La protección del equipo: frenarla o cerrarla lo debilita. La de Windows y las más comunes de otras marcas.
  'smartscreen', 'securityhealthsystray', 'securityhealthservice', 'securityhealthhost', 'mpdefendercoreservice', 'nissrv', //
  'dlpuseragent', 'mpextms', 'sechealthui', 'csfalconuihost', 'msddsk',
  'mssense', 'sensendr', 'csfalconservice', 'csfalconcontainer', 'fortiesnac', 'forticlient', 'fortitray', 'sentinelagent',
  'cybereason', 'ekrn', 'egui', 'avp', 'avgui', 'avastui', 'mbam', 'mbamservice',
  // La app (al compilar y ya instalada) y su lector de sensores.
  'monitor_sistema', 'monitordelsistema', 'monitor_sensores',
  // Las cargas conocidas del sistema (cargas_conocidas.dart), sin los compiladores.
  'msmpeng', 'tiworker', 'trustedinstaller', 'mousocoreworker', 'searchindexer', 'searchprotocolhost',
};

/// Lo único de la carpeta de Windows que se puede tocar: herramientas que la persona abre, o que corren sus tareas, y que
/// puede querer frenar. Nada que Windows necesite para funcionar.
const herramientasDeWindows = <String>{
  'powershell', 'cmd', 'cscript', 'wscript', // consolas y guiones
  'robocopy', 'xcopy', 'tar', 'curl', 'ssh', // copias y transferencias
  'notepad', 'mspaint', 'calc', 'mstsc', // programas con ventana
};

/// El ejecutable [ruta] está dentro de la carpeta de Windows ([raiz]) y no es una de las [herramientasDeWindows]. Sin saber
/// cuál es esa carpeta, se supone que sí.
bool esParteDeWindows(String ruta, String? raiz) {
  if (raiz == null || raiz.isEmpty) return true;
  final partes = _partesDeRuta(ruta);
  return _empiezaCon(partes, _partesDeRuta(raiz)) && !herramientasDeWindows.contains(_sinExe(partes.last));
}

/// Carpetas de programas de seguridad, en minúsculas. Vale el nombre entero, solo o seguido de más palabras: «norton» es
/// también «Norton Security», pero «eset» no es «ESETools».
const carpetasDeSeguridad = <String>{
  'windows defender', 'microsoft defender', 'windows security', 'microsoft.sechealthui', // de Windows
  'crowdstrike', 'fortinet', 'mimecast', 'sentinelone', 'eset', 'avast', 'avg', 'bitdefender', 'kaspersky', 'mcafee', //
  'trellix', 'norton', 'nortonlifelock', 'symantec', 'sophos', 'trend micro', 'malwarebytes', 'cylance', 'carbon black',
  'palo alto networks', 'cybereason', 'webroot', 'f-secure', 'withsecure', 'panda security', 'check point', 'checkpoint',
  'cisco anyconnect', 'cisco secure client', 'zscaler', 'netskope', 'tanium', 'qualys', 'secureworks',
};

/// El ejecutable [ruta] está en una de las [carpetasDeSeguridad], en el primer o segundo nivel de las carpetas donde se
/// instalan los programas (la del fabricante o la del producto), o en la de WSL.
bool esCarpetaProtegida(String ruta) {
  final p = _partesDeRuta(ruta);
  if (p.length < 4 || !p.first.endsWith(':')) return false; // unidad, carpeta de programas, la del programa y el archivo
  final int desde;
  if (p[1] == 'program files' || p[1] == 'program files (x86)' || p[1] == 'programdata') {
    desde = 2;
  } else if (p[1] == 'users' && p.length > 7 && p[3] == 'appdata' && p[4] == 'local' && p[5] == 'programs') {
    desde = 6;
  } else {
    return false;
  }
  if (p[1] == 'program files' && p[2] == 'wsl') return true;
  bool seguridad(String carpeta) =>
      carpetasDeSeguridad.any((s) => carpeta.startsWith(s) && (carpeta.length == s.length || ' _'.contains(carpeta[s.length])));
  return p.sublist(desde, p.length - 1).take(2).any(seguridad);
}

/// Por la carpeta en la que está, ese ejecutable no se toca.
bool rutaIntocable(String ruta, String? raizWindows) => esParteDeWindows(ruta, raizWindows) || esCarpetaProtegida(ruta);

/// Las partes de una ruta en minúsculas, con `.` y `..` resueltos y sin el prefijo `\\?\`. Una de red empieza con `\\`, para
/// no confundirla con una de este equipo.
List<String> _partesDeRuta(String ruta) {
  var r = ruta.toLowerCase();
  if (r.startsWith(r'\\?\unc\')) {
    r = '\\\\${r.substring(8)}';
  } else if (r.startsWith(r'\\?\')) {
    r = r.substring(4);
  }
  final partes = [if (r.startsWith(r'\\')) r'\\'];
  for (final x in r.split(r'\')) {
    if (x.isEmpty || x == '.') continue;
    if (x != '..') {
      partes.add(x);
    } else if (partes.length > 1) {
      partes.removeLast();
    }
  }
  return partes;
}

bool _empiezaCon(List<String> partes, List<String> base) {
  if (partes.length <= base.length) return false;
  for (var i = 0; i < base.length; i++) {
    if (partes[i] != base[i]) return false;
  }
  return true;
}

String _sinExe(String imagen) {
  final n = imagen.toLowerCase();
  return n.endsWith('.exe') ? n.substring(0, n.length - 4) : n;
}

/// Separa una clave en imagen (sin `.exe`) y huella de la ruta.
(String, String) _partes(String clave) {
  final i = clave.lastIndexOf('|');
  return i < 0 ? (_sinExe(clave), '') : (_sinExe(clave.substring(0, i)), clave.substring(i + 1));
}

/// El programa de esa clave está entre los que nunca se tocan.
bool claveIntocable(String clave) => imagenesIntocables.contains(_partes(clave).$1);

/// Qué significa el NTSTATUS de abrir un proceso. Sólo un pid que no existe prueba que terminó.
Tocable tocablePorApertura(int estado) => switch (estado) {
      >= 0 => Tocable.si,
      _accesoDenegado => Tocable.requiereAdmin,
      _pidInvalido => Tocable.terminado,
      _ => Tocable.nunca,
    };

/// La decisión de [ControlProcesos.evaluar], sin llamar a Windows. Lo que nunca se toca gana sobre lo que requiere
/// administrador. [esElMismo] e [imagen] son null si no se pudieron averiguar. [carpetaIntocable], por su ruta: ver
/// [rutaIntocable]. [permisos] abre el proceso con los
/// permisos para actuar y sólo se llama si todo lo demás lo permite.
Tocable decidirTocable({
  required bool? esElMismo,
  required String? imagen,
  required bool carpetaIntocable,
  required bool criticoOProtegido,
  required bool otraSesion,
  required bool otroUsuarioOElevado,
  required Tocable Function() permisos,
}) {
  if (esElMismo == false) return Tocable.terminado;
  if (esElMismo == null || imagen == null || imagenesIntocables.contains(_sinExe(imagen))) return Tocable.nunca;
  if (carpetaIntocable || criticoOProtegido || otraSesion) return Tocable.nunca;
  return otroUsuarioOElevado ? Tocable.requiereAdmin : permisos();
}

// ---------- Funciones de Windows ----------
final _k32 = DynamicLibrary.open('kernel32.dll');
final _ntdll = DynamicLibrary.open('ntdll.dll');
final _advapi = DynamicLibrary.open('advapi32.dll');
final _user32 = DynamicLibrary.open('user32.dll');

// NtOpenProcess y no OpenProcess: devuelve el motivo del rechazo. GetLastError no es confiable desde Dart, porque el
// propio entorno de ejecución puede llamar a Windows entre las dos llamadas.
final _ntOpenProcess = _ntdll.lookupFunction<Int32 Function(Pointer<IntPtr>, Uint32, Pointer<IntPtr>, Pointer<IntPtr>),
    int Function(Pointer<IntPtr>, int, Pointer<IntPtr>, Pointer<IntPtr>)>('NtOpenProcess');
final _closeHandle = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
final _ntQueryObject = _ntdll.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Void>, Uint32, Pointer<Uint32>),
    int Function(int, int, Pointer<Void>, int, Pointer<Uint32>)>('NtQueryObject');
final _getProcessTimes = _k32.lookupFunction<Int32 Function(IntPtr, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>),
    int Function(int, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>)>('GetProcessTimes');
final _getExitCodeProcess = _k32.lookupFunction<Int32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetExitCodeProcess');
final _getProcessInformation = _k32.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Uint32>, Uint32), int Function(int, int, Pointer<Uint32>, int)>(
    'GetProcessInformation');
final _setProcessInformation = _k32.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Uint32>, Uint32), int Function(int, int, Pointer<Uint32>, int)>(
    'SetProcessInformation');
final _isProcessCritical = _k32.lookupFunction<Int32 Function(IntPtr, Pointer<Int32>), int Function(int, Pointer<Int32>)>('IsProcessCritical');
final _processIdToSessionId = _k32.lookupFunction<Int32 Function(Uint32, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('ProcessIdToSessionId');
final _getCurrentProcessId = _k32.lookupFunction<Uint32 Function(), int Function()>('GetCurrentProcessId');
final _getCurrentProcess = _k32.lookupFunction<IntPtr Function(), int Function()>('GetCurrentProcess');
final _queryFullName = _k32.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
    int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)>('QueryFullProcessImageNameW');
final _getSystemWindowsDirectory =
    _k32.lookupFunction<Uint32 Function(Pointer<Utf16>, Uint32), int Function(Pointer<Utf16>, int)>('GetSystemWindowsDirectoryW');
// Las versiones Nt devuelven el motivo en el valor de retorno (ver NtOpenProcess).
final _ntTerminateProcess = _ntdll.lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>('NtTerminateProcess');
final _ntSetInformationProcess = _ntdll.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Uint32>, Uint32), int Function(int, int, Pointer<Uint32>, int)>(
    'NtSetInformationProcess');

final _openProcessToken = _advapi.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<IntPtr>), int Function(int, int, Pointer<IntPtr>)>('OpenProcessToken');
final _getTokenInformation = _advapi.lookupFunction<Int32 Function(IntPtr, Int32, Pointer<Void>, Uint32, Pointer<Uint32>),
    int Function(int, int, Pointer<Void>, int, Pointer<Uint32>)>('GetTokenInformation');
final _equalSid = _advapi.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Void>), int Function(Pointer<Void>, Pointer<Void>)>('EqualSid');

final _enumWindows = _user32.lookupFunction<Int32 Function(Pointer<NativeFunction<_PorVentana>>, IntPtr), int Function(Pointer<NativeFunction<_PorVentana>>, int)>(
    'EnumWindows');
typedef _PorVentana = Int32 Function(IntPtr, IntPtr);
final _isWindowVisible = _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsWindowVisible');
final _getWindowThreadProcessId = _user32.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
final _postMessage = _user32.lookupFunction<Int32 Function(IntPtr, Uint32, IntPtr, IntPtr), int Function(int, int, int, int)>('PostMessageW');

// Windows 11. El handle que devuelve la primera sostiene el cambio: al cerrarse, el proceso se reanuda.
typedef _CrearCambioN = Int32 Function(Pointer<IntPtr>, Uint32, Pointer<Void>, IntPtr, Uint64);
typedef _CrearCambio = int Function(Pointer<IntPtr>, int, Pointer<Void>, int, int);
typedef _CambiarN = Int32 Function(IntPtr, IntPtr, Int32, Pointer<Void>, IntPtr, Uint64);
typedef _Cambiar = int Function(int, int, int, Pointer<Void>, int, int);
final (_CrearCambio, _Cambiar)? _cambioDeEstado = _ntdll.providesSymbol('NtCreateProcessStateChange') && _ntdll.providesSymbol('NtChangeProcessState')
    ? (
        _ntdll.lookupFunction<_CrearCambioN, _CrearCambio>('NtCreateProcessStateChange'),
        _ntdll.lookupFunction<_CambiarN, _Cambiar>('NtChangeProcessState'),
      )
    : null;

// Permisos sobre un proceso (winnt.h).
const _terminar = 0x0001; // PROCESS_TERMINATE
const _configurar = 0x0200; // PROCESS_SET_INFORMATION
const _suspender = 0x0800; // PROCESS_SUSPEND_RESUME
const _consultar = 0x1000; // PROCESS_QUERY_LIMITED_INFORMATION

// NTSTATUS (ntstatus.h), con signo.
const _accesoDenegado = 0xC0000022 - 0x100000000; // STATUS_ACCESS_DENIED
const _pidInvalido = 0xC000000B - 0x100000000; // STATUS_INVALID_CID

/// Permiso del objeto que sostiene una pausa, PROCESS_STATE_CHANGE_STATE. Es de una API sin documentar y no está en el
/// SDK: el valor se comprobó en Windows 11 sobre un proceso propio. Es el mínimo: sin este bit, NtChangeProcessState da
/// acceso denegado.
const _cambiarEstado = 0x0001;

/// Nombre del tipo de objeto que crea NtCreateProcessStateChange. Tampoco está documentado: se leyó de una pausa propia en
/// Windows 11.
const _tipoPausa = 'ProcessStateChange';

/// Tipo del objeto de un handle de este programa; null si el handle no es válido.
String? _tipoDeHandle(int h) => using((m) {
      const tope = 1024; // PUBLIC_OBJECT_TYPE_INFORMATION (104) y el nombre, que va a continuación
      final b = m<Uint8>(tope);
      if (_ntQueryObject(h, 2, b.cast(), tope, nullptr) < 0) return null; // ObjectTypeInformation
      // Empieza con un UNICODE_STRING {Length en bytes, MaximumLength, Buffer en el offset 8}.
      final nombre = (b + 8).cast<Pointer<Utf16>>().value;
      return nombre == nullptr ? null : nombre.toDartString(length: b.cast<Uint16>().value ~/ 2);
    });

/// Abre un proceso: (handle, 0), o (0, NTSTATUS) si no se pudo.
(int, int) _abrir(int pid, int permisos) => using((m) {
      final h = m<IntPtr>(), id = m<IntPtr>(2)..[0] = pid; // CLIENT_ID {UniqueProcess, UniqueThread}
      final atributos = m<IntPtr>(6)..[0] = 48; // OBJECT_ATTRIBUTES: sólo Length; el handle no se hereda
      final st = _ntOpenProcess(h, permisos, atributos, id);
      return st < 0 ? (0, st) : (h.value, 0);
    });

/// El proceso de ese handle es el que se buscaba (misma hora de creación) y sigue vivo; null si Windows no contesta.
bool? _es(int h, int creado) => using((m) {
      final t = m<Int64>(4), salida = m<Uint32>();
      if (_getProcessTimes(h, t, t + 1, t + 2, t + 3) == 0) return null;
      if (t[0] != creado) return false;
      return _getExitCodeProcess(h, salida) == 0 ? null : salida.value == 259; // STILL_ACTIVE
    });

/// Abre, comprueba la identidad sobre ese mismo handle y recién ahí actúa con él. null si algo de eso falla.
/// Deja el motivo en [_ultimoError]; [accion] pone el suyo, y sin código si no lo pone.
T? _con<T>(IdProceso p, int permisos, T? Function(int h) accion) {
  final (h, estado) = _abrir(p.pid, permisos | _consultar);
  _ultimoError = estado;
  if (h == 0) return null;
  try {
    _ultimoError = null;
    return _es(h, p.creado) == true ? accion(h) : null;
  } finally {
    _closeHandle(h);
  }
}

/// Uno por isolate. Ver [ControlProcesos.ultimoError].
int? _ultimoError = 0;

final int? _sesionPropia = _sesion(_getCurrentProcessId());

int? _sesion(int pid) => using((m) {
      final s = m<Uint32>();
      return _processIdToSessionId(pid, s) == 0 ? null : s.value;
    });

bool _esOtraSesion(int? sesion) => sesion == null || sesion != _sesionPropia;

/// Ruta completa del ejecutable de un proceso abierto, o null.
String? _ruta(int h) => using((m) {
      final buf = m<Uint16>(1024).cast<Utf16>(), largo = m<Uint32>()..value = 1024;
      return _queryFullName(h, 0, buf, largo) == 0 ? null : buf.toDartString(length: largo.value);
    });

/// La carpeta de Windows, de Windows y no del entorno, que cualquiera puede cambiar. null si no contesta.
final String? _raizWindows = using((m) {
  final buf = m<Uint16>(260).cast<Utf16>(), n = _getSystemWindowsDirectory(buf, 260);
  return n == 0 || n >= 260 ? null : buf.toDartString(length: n);
});

/// Crítico o protegido. Si Windows no contesta, se supone que sí.
bool _criticoOProtegido(int h) => using((m) {
      final critico = m<Int32>(), nivel = m<Uint32>();
      if (_isProcessCritical(h, critico) == 0 || critico.value != 0) return true;
      // ProcessProtectionLevelInfo = 7; PROTECTION_LEVEL_NONE = 0xFFFFFFFE
      return _getProcessInformation(h, 7, nivel, 4) == 0 || nivel.value != 0xFFFFFFFE;
    });

/// De otro usuario, o abierto como administrador. Es el camino normal para los programas elevados de esta sesión: sin ser
/// administrador, Windows deja consultarlos y leer su token. Si no se puede leer, false: deciden los permisos.
bool _deOtroUsuarioOElevado(int h) => using((m) {
      final token = m<IntPtr>(), propio = m<IntPtr>(), largo = m<Uint32>();
      const topeUsuario = 256; // TOKEN_USER: SID_AND_ATTRIBUTES (16) + SID (68 como máximo)
      final a = m<Uint8>(topeUsuario), b = m<Uint8>(topeUsuario), tipo = m<Uint32>();
      try {
        const consultar = 0x0008; // TOKEN_QUERY
        if (_openProcessToken(h, consultar, token) == 0 || _openProcessToken(_getCurrentProcess(), consultar, propio) == 0) return false;
        // TokenElevationType = 18; TokenElevationTypeFull = 2. Con el UAC apagado es 1 para todos, y no cuenta.
        if (_getTokenInformation(token.value, 18, tipo.cast(), 4, largo) != 0 && tipo.value == 2) return true;
        // TokenUser = 1
        if (_getTokenInformation(token.value, 1, a.cast(), topeUsuario, largo) == 0) return false;
        if (_getTokenInformation(propio.value, 1, b.cast(), topeUsuario, largo) == 0) return false;
        return _equalSid(a.cast<Pointer<Void>>().value, b.cast<Pointer<Void>>().value) == 0;
      } finally {
        if (token.value != 0) _closeHandle(token.value);
        if (propio.value != 0) _closeHandle(propio.value);
      }
    });

/// Bytes de PROCESS_POWER_THROTTLING_STATE {Version, ControlMask, StateMask} y su clase (ProcessPowerThrottling).
const _tamEco = 12, _claseEco = 4;

/// La misma clase para NtSetInformationProcess (ProcessPowerThrottlingState). No está en el SDK: se comprobó en Windows 11
/// sobre un proceso propio.
const _claseEcoNt = 77;
const _velocidad = 1; // PROCESS_POWER_THROTTLING_EXECUTION_SPEED

/// ControlMask y StateMask completos, con todos sus bits.
EstadoEco? _leerMascaras(int h) => using((m) {
      final s = m<Uint32>(3)..[0] = 1; // PROCESS_POWER_THROTTLING_CURRENT_VERSION
      return _getProcessInformation(h, _claseEco, s, _tamEco) == 0 ? null : (control: s[1], estado: s[2]);
    });

class ProcesosWindows implements ControlProcesos {
  /// [listar] se cambia sólo en las pruebas.
  const ProcesosWindows({this.listar = procesos});

  /// Lista de procesos; vacía si no se pudo leer (en un equipo en marcha siempre hay alguno).
  final List<Proc> Function() listar;

  @override
  List<IdProceso>? deClave(String clave) => deClaves({clave})?[clave];

  @override
  Map<String, List<IdProceso>>? deClaves(Set<String> claves) {
    final todos = listar();
    if (todos.isEmpty) return null;
    final r = {for (final c in claves) c: <IdProceso>[]};
    final partes = {for (final c in claves) c: _partes(c)};
    final imagenes = {for (final (imagen, _) in partes.values) imagen};
    for (final p in todos) {
      final imagen = _partes(claveApp(p.nombre, null)).$1;
      if (p.pid == 0 || !imagenes.contains(imagen)) continue;
      // Si el pid cambió de dueño entre la lista y la ruta, la hora de creación no va a coincidir al actuar.
      final suya = (imagen, _partes(claveApp(p.nombre, rutaImagen(p.pid))).$2);
      for (final MapEntry(key: clave, value: buscada) in partes.entries) {
        if (buscada == suya) r[clave]!.add((pid: p.pid, creado: p.creado));
      }
    }
    return r;
  }

  @override
  Tocable evaluar(IdProceso p) {
    final (h, estado) = _abrir(p.pid, _consultar);
    if (h == 0) return estado == _accesoDenegado ? _evaluarPorLista(p) : tocablePorApertura(estado);
    try {
      final ruta = _ruta(h);
      return decidirTocable(
        esElMismo: _es(h, p.creado),
        imagen: ruta?.split(r'\').last,
        carpetaIntocable: ruta == null || rutaIntocable(ruta, _raizWindows),
        criticoOProtegido: _criticoOProtegido(h),
        otraSesion: _esOtraSesion(_sesion(p.pid)),
        otroUsuarioOElevado: _deOtroUsuarioOElevado(h),
        permisos: () {
          // Con el primer handle abierto el pid no se puede reutilizar: éste es del mismo proceso.
          final (a, rechazo) = _abrir(p.pid, _consultar | _configurar | _suspender | _terminar);
          if (a != 0) _closeHandle(a);
          return tocablePorApertura(rechazo);
        },
      );
    } finally {
      _closeHandle(h);
    }
  }

  /// Para los que ni siquiera se dejan consultar: lo que dice la lista de procesos, que no necesita abrirlos.
  Tocable _evaluarPorLista(IdProceso p) {
    final todos = listar();
    if (todos.isEmpty) return Tocable.requiereAdmin; // no se pudo leer: queda lo que dijo la apertura
    for (final x in todos) {
      if (x.pid != p.pid || x.creado != p.creado) continue;
      return decidirTocable(
        esElMismo: true,
        imagen: x.nombre,
        carpetaIntocable: false, // sin abrirlo no se conoce su ruta; igual no se toca
        criticoOProtegido: false, // no se puede saber; igual no se toca
        otraSesion: _esOtraSesion(x.sesion),
        otroUsuarioOElevado: false,
        permisos: () => Tocable.requiereAdmin,
      );
    }
    return Tocable.terminado;
  }

  @override
  EstadoEco? leerEco(IdProceso p) => _con(p, 0, (h) {
        final e = _leerMascaras(h);
        if (e == null) return null;
        _ultimoError = 0;
        return (control: e.control & _velocidad, estado: e.estado & _velocidad);
      });

  @override
  bool ponerEco(IdProceso p, EstadoEco e) =>
      _con(p, _configurar, (h) {
        // SetProcessInformation reemplaza las dos máscaras enteras. Los demás bits (como el de la resolución del reloj)
        // no son de esta app: se vuelven a poner como estaban.
        final antes = _leerMascaras(h);
        if (antes == null) return false;
        return using((m) {
          final s = m<Uint32>(3)
            ..[0] = 1
            ..[1] = (antes.control & ~_velocidad) | (e.control & _velocidad)
            ..[2] = (antes.estado & ~_velocidad) | (e.estado & _velocidad);
          if (_setProcessInformation(h, _claseEco, s, _tamEco) != 0) {
            _ultimoError = 0;
            return true;
          }
          // La documentada no dice por qué: se repite con la que sí.
          final st = _ntSetInformationProcess(h, _claseEcoNt, s, _tamEco);
          _ultimoError = st < 0 ? st : 0;
          return st >= 0;
        });
      }) ??
      false;

  @override
  bool get puedePausar => _cambioDeEstado != null;

  @override
  int? pausar(IdProceso p) {
    final f = _cambioDeEstado;
    if (f == null) {
      _ultimoError = null;
      return null;
    }
    final (crear, cambiar) = f;
    // Comprobado: crear el cambio exige PROCESS_SET_INFORMATION y aplicarlo, PROCESS_SUSPEND_RESUME.
    return _con(p, _configurar | _suspender, (h) => using((m) {
          final cambio = m<IntPtr>();
          var st = crear(cambio, _cambiarEstado, nullptr, h, 0);
          if (st >= 0) {
            st = cambiar(cambio.value, h, 0, nullptr, 0, 0); // ProcessStateChangeSuspend
            if (st < 0) _closeHandle(cambio.value);
          }
          _ultimoError = st < 0 ? st : 0;
          return st < 0 ? null : cambio.value;
        }));
  }

  @override
  void soltar(int handle) {
    if (handle != 0) _closeHandle(handle);
  }

  @override
  bool esPausa(int handle) => handle > 0 && _tipoDeHandle(handle) == _tipoPausa;

  @override
  int ventanas(List<IdProceso> ps) => _porVentana(ps, (_) => true);

  @override
  int pedirCierre(List<IdProceso> ps) =>
      _porVentana(ps, (w) => _postMessage(w, 0x0010, 0, 0) != 0); // WM_CLOSE. Post y no Send: no espera a un programa que no responde

  /// Llama a [hacer] con cada ventana visible de esos procesos y cuenta en cuántas dio true.
  static int _porVentana(List<IdProceso> ps, bool Function(int ventana) hacer) {
    // Los handles quedan abiertos hasta el final: mientras tanto Windows no puede dar esos pid a otro proceso.
    final abiertos = <int, int>{};
    try {
      for (final p in ps) {
        if (abiertos.containsKey(p.pid)) continue;
        final (h, _) = _abrir(p.pid, _consultar);
        if (h == 0) continue;
        if (_es(h, p.creado) == true) {
          abiertos[p.pid] = h;
        } else {
          _closeHandle(h);
        }
      }
      if (abiertos.isEmpty) return 0;
      return using((m) {
        final duenio = m<Uint32>();
        var n = 0;
        final porVentana = NativeCallable<_PorVentana>.isolateLocal((int w, int _) {
          duenio.value = 0;
          _getWindowThreadProcessId(w, duenio);
          if (abiertos.containsKey(duenio.value) && _isWindowVisible(w) != 0 && hacer(w)) n++;
          return 1;
        }, exceptionalReturn: 0);
        try {
          _enumWindows(porVentana.nativeFunction, 0);
        } finally {
          porVentana.close();
        }
        return n;
      });
    } finally {
      abiertos.values.forEach(_closeHandle);
    }
  }

  @override
  bool terminar(IdProceso p) =>
      _con(p, _terminar, (h) {
        final st = _ntTerminateProcess(h, 1);
        _ultimoError = st < 0 ? st : 0;
        return st >= 0;
      }) ??
      false;

  @override
  int? get ultimoError => _ultimoError;
}
