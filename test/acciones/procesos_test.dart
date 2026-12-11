// Pruebas sobre procesos que crea la propia prueba; ninguna actúa sobre un proceso ajeno.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/acciones/procesos.dart';
import 'package:monitor_sistema/inteligencia/cargas_conocidas.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/nativo.dart';
import 'package:monitor_sistema/sensores/apps.dart';

final _k32 = DynamicLibrary.open('kernel32.dll');
final _advapi = DynamicLibrary.open('advapi32.dll');

/// Handles abiertos por este proceso, para ver que no se pierde ninguno.
int _handlesPropios() {
  final actual = _k32.lookupFunction<IntPtr Function(), int Function()>('GetCurrentProcess');
  final contar = _k32.lookupFunction<Int32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetProcessHandleCount');
  final n = calloc<Uint32>();
  try {
    expect(contar(actual(), n), isNot(0));
    return n.value;
  } finally {
    calloc.free(n);
  }
}

const _accesoDenegado = 0xC0000022 - 0x100000000, _pidInvalido = 0xC000000B - 0x100000000; // NTSTATUS, con signo

typedef _InformacionN = Int32 Function(IntPtr, Int32, Pointer<Uint32>, Uint32);
typedef _Informacion = int Function(int, int, Pointer<Uint32>, int);

/// Máscaras completas de ProcessPowerThrottling de un proceso de la prueba; con [poner], antes las cambia.
(int, int) _mascaras(int pid, {(int, int)? poner}) {
  final abrir = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
  final cerrar = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  final s = calloc<Uint32>(3)..[0] = 1;
  final h = abrir(0x1200, 0, pid);
  try {
    if (poner != null) {
      s[1] = poner.$1;
      s[2] = poner.$2;
      expect(_k32.lookupFunction<_InformacionN, _Informacion>('SetProcessInformation')(h, 4, s, 12), isNot(0));
    }
    expect(_k32.lookupFunction<_InformacionN, _Informacion>('GetProcessInformation')(h, 4, s, 12), isNot(0));
    return (s[1], s[2]);
  } finally {
    if (h != 0) cerrar(h);
    calloc.free(s);
  }
}

/// Cambia los permisos de un proceso de la prueba para que nadie lo pueda configurar, pausar ni terminar: lo mismo que
/// ve la app ante uno abierto como administrador.
void _negarPermisos(int pid) {
  final abrir = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
  final cerrar = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
  final liberar = _k32.lookupFunction<IntPtr Function(Pointer<Void>), int Function(Pointer<Void>)>('LocalFree');
  final convertir = _advapi.lookupFunction<Int32 Function(Pointer<Utf16>, Uint32, Pointer<Pointer<Void>>, Pointer<Uint32>),
      int Function(Pointer<Utf16>, int, Pointer<Pointer<Void>>, Pointer<Uint32>)>('ConvertStringSecurityDescriptorToSecurityDescriptorW');
  final poner = _advapi.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Void>), int Function(int, int, Pointer<Void>)>('SetKernelObjectSecurity');
  final texto = 'D:(D;;0x0A01;;;WD)(A;;0x1FFFFF;;;WD)'.toNativeUtf16(), sd = calloc<Pointer<Void>>();
  final h = abrir(0x40000, 0, pid); // WRITE_DAC
  try {
    expect(h, isNot(0));
    expect(convertir(texto, 1, sd, nullptr), isNot(0));
    expect(poner(h, 4, sd.value), isNot(0)); // DACL_SECURITY_INFORMATION
  } finally {
    if (h != 0) cerrar(h);
    if (sd.value != nullptr) liberar(sd.value);
    calloc.free(sd);
    calloc.free(texto);
  }
}

List<Proc> _sinLista() => const [];
List<Proc> _soloOtro() => const [Proc(pid: 4, nombre: 'System', cpu100ns: 0, workingSet: 0)];

App _app(String imagen) => App(
      clave: claveApp(imagen, null),
      nombre: imagen,
      procesos: 1,
      privBytes: 0,
      wsPrivBytes: 0,
      cpuPct: 0,
      fallosDurosSeg: 0,
      fallosBlandosSeg: 0,
      ioBytesSeg: 0,
      cpuSeg: 0,
      primerPlano: false,
    );

void main() {
  const p = ProcesosWindows();

  group('lista de intocables', () {
    test('lo del sistema es nunca', () {
      for (final i in ['lsass.exe', 'svchost.exe', 'explorer.exe', 'MonitorDelSistema.exe', 'monitor_sistema.exe', 'monitor_sensores.exe', 'vmmemWSL']) {
        expect(claveIntocable(claveApp(i, r'C:\x')), isTrue, reason: i);
      }
    });

    test('las partes de Windows de la sesión del usuario', () {
      for (final i in [
        'smartscreen', 'securityhealthsystray', 'securityhealthservice', 'securityhealthhost', 'shellhost', 'taskhostw', 'dllhost', //
        'useroobebroker', 'microsoft.aad.brokerplugin', 'rdpclip', 'unsecapp', 'conhost', 'openconsole', 'searchapp', 'lockapp', 'logonui',
        'backgroundtaskhost', 'systemsettings', 'wslhost', 'wslservice', 'wsl', 'spoolsv', 'wudfhost', 'wmiprvse', 'lsaiso', 'userinit',
        'crossdeviceresume', 'appactions', 'msiexec', 'wslrelay', 'msrdc', 'windowspackagemanagerserver', 'gameinputredistservice',
        'gameinputrawinputproxy', 'xboxservice',
      ]) {
        expect(claveIntocable(claveApp(i, r'C:\x')), isTrue, reason: i);
      }
    });

    test('la protección del equipo', () {
      for (final i in [
        'msmpeng', 'mpdefendercoreservice', 'nissrv', 'mssense', 'sensendr', 'csfalconservice', 'csfalconcontainer', 'fortiesnac', 'forticlient', //
        'fortitray', 'sentinelagent', 'cybereason', 'ekrn', 'egui', 'avp', 'avgui', 'avastui', 'mbam', 'mbamservice',
        'csfalconuihost', 'dlpuseragent', 'mpextms', 'msddsk', 'sechealthui',
      ]) {
        expect(claveIntocable(claveApp(i, r'C:\Program Files\x')), isTrue, reason: i);
      }
    });

    test('la clave sin .exe, como la arma el lector, da lo mismo', () {
      expect(claveIntocable(claveApp('lsass', null)), isTrue);
      expect(claveIntocable(claveApp('Memory Compression', null)), isTrue);
    });

    test('un programa común no está, aunque el nombre se parezca', () {
      for (final i in ['chrome.exe', 'explorer2.exe', 'misvchost.exe', 'HandBrake']) {
        expect(claveIntocable(claveApp(i, r'C:\x')), isFalse, reason: i);
      }
    });

    test('las cargas conocidas del sistema están; los compiladores no', () {
      for (final i in ['msmpeng', 'tiworker', 'trustedinstaller', 'mousocoreworker', 'searchindexer', 'searchprotocolhost']) {
        expect(cargaConocida(_app(i)), isNotNull, reason: i);
        expect(claveIntocable(claveApp(i, null)), isTrue, reason: i);
      }
      for (final i in ['cl', 'link', 'msbuild', 'gradle']) {
        expect(claveIntocable(claveApp(i, null)), isFalse, reason: i);
      }
    });

    test('la lista está en minúsculas y sin .exe', () {
      for (final i in imagenesIntocables) {
        expect(i, i.toLowerCase());
        expect(i, isNot(endsWith('.exe')));
      }
    });
  });

  group('parte de Windows por su carpeta', () {
    bool parte(String ruta, {String? raiz = r'C:\Windows'}) => esParteDeWindows(ruta, raiz);

    test('todo lo que está en la carpeta de Windows, sin importar mayúsculas', () {
      for (final r in [
        r'C:\Windows\System32\loquesea.exe',
        r'c:\WINDOWS\system32\wbem\unsecapp.exe',
        r'C:\Windows\SysWOW64\otro.exe',
        r'C:\Windows\SystemApps\Microsoft.X_cw5n1h2txyewy\X.exe',
        r'C:\Windows\ImmersiveControlPanel\SystemSettings.exe',
        r'C:\Windows\WinSxS\a\b.exe',
        r'C:\Windows\System32\DriverStore\FileRepository\audio.inf\Audio64.exe',
        r'C:\Windows\System32\msiexec.exe',
        r'C:\Windows\nuevo.exe',
      ]) {
        expect(parte(r), isTrue, reason: r);
      }
      expect(parte(r'D:\WinNT\x.exe', raiz: 'd:\\winnt\\'), isTrue);
    });

    test('lo de afuera no, aunque la carpeta se parezca', () {
      for (final r in [r'C:\Program Files\A\a.exe', r'C:\Windows2\a.exe', r'C:\WindowsApps\a.exe', r'D:\Windows\a.exe', r'C:\Users\p\Windows\System32\a.exe']) {
        expect(parte(r), isFalse, reason: r);
      }
    });

    test('las herramientas que usa la persona se pueden tocar', () {
      for (final n in ['powershell', 'cmd', 'notepad', 'mspaint', 'calc', 'mstsc', 'robocopy', 'xcopy', 'tar', 'curl', 'ssh', 'cscript', 'WScript']) {
        expect(parte('C:\\Windows\\System32\\$n.exe'), isFalse, reason: n);
      }
      expect(herramientasDeWindows.intersection(imagenesIntocables), isEmpty);
      for (final n in herramientasDeWindows) {
        expect(n, n.toLowerCase());
      }
    });

    test('sin saber cuál es la carpeta de Windows, todo puede ser parte', () {
      expect(parte(r'C:\Program Files\A\a.exe', raiz: null), isTrue);
      expect(parte(r'C:\Program Files\A\a.exe', raiz: ''), isTrue);
    });

    test('las otras formas de escribir la misma ruta', () {
      for (final r in [r'\\?\C:\Windows\System32\x.exe', r'C:\Windows\System32\..\x.exe', r'C:\Temp\..\Windows\.\x.exe']) {
        expect(parte(r), isTrue, reason: r);
      }
      for (final r in [r'\\?\C:\Windows\System32\cmd.exe', r'\\?\UNC\servidor\c\x.exe', r'\\servidor\Windows\x.exe', r'C:\Windows\..\x\a.exe']) {
        expect(parte(r), isFalse, reason: r);
      }
      expect(esParteDeWindows(r'\\?\UNC\servidor\win\x.exe', r'\\servidor\win'), isTrue);
    });
  });

  group('programas de seguridad por su carpeta', () {
    test('están en el primer o segundo nivel de las carpetas de programas', () {
      for (final r in [
        r'C:\Program Files\CrowdStrike\CsOtro.exe',
        r'c:\PROGRAM FILES\crowdstrike\x.exe',
        r'\\?\C:\Program Files\Fortinet\FortiClient\x.exe',
        r'D:\Program Files (x86)\Mimecast\Servicio\x.exe',
        r'C:\ProgramData\Microsoft\Windows Defender\Platform\4.18\x.exe',
        r'C:\Program Files\Windows Defender Advanced Threat Protection\x.exe',
        r'C:\Program Files\Common Files\McAfee\Platform\x.exe',
        r'C:\Program Files\Norton Security\Engine\x.exe',
        r'C:\Program Files (x86)\Cisco\Cisco AnyConnect Secure Mobility Client\vpnui.exe',
        r'C:\Program Files (x86)\Cisco\Cisco Secure Client\UI\csc_ui.exe',
        r'C:\Users\persona\AppData\Local\Programs\Zscaler\x.exe',
        r'C:\Program Files\Git\..\ESET\x.exe',
        r'C:\Program Files\WindowsApps\Microsoft.SecHealthUI_1000.1_x64__8wekyb3d8bbwe\x.exe',
        r'C:\Program Files\WSL\x.exe',
      ]) {
        expect(esCarpetaProtegida(r), isTrue, reason: r);
      }
      for (final v in carpetasDeSeguridad) {
        expect(v, v.toLowerCase());
        expect(esCarpetaProtegida('C:\\Program Files\\$v\\x.exe'), isTrue, reason: v);
      }
    });

    test('lo demás no: nombre parecido, más adentro, otra carpeta o sólo el nombre del archivo', () {
      for (final r in [
        r'C:\Program Files\ESETools\x.exe',
        r'C:\Program Files\AVGenio\x.exe',
        r'C:\Program Files\Mi ESET\x.exe',
        r'C:\Program Files\A\B\ESET\x.exe',
        r'C:\Program Files\ESET.exe',
        r'C:\Program Files\Cisco\Webex\x.exe',
        r'C:\Program Files\WSLTools\x.exe',
        r'C:\Program Files\A\WSL\x.exe',
        r'C:\Proyectos\ESET\x.exe',
        r'C:\Users\persona\ESET\x.exe',
        r'C:\Users\persona\AppData\Local\ESET\x.exe',
        r'C:\Otra\Program Files\ESET\x.exe',
        r'C:\Program Files\HandBrake\HandBrake.exe',
      ]) {
        expect(esCarpetaProtegida(r), isFalse, reason: r);
      }
    });
  });

  group('qué se puede tocar', () {
    // Un programa común, al que se le cambia un dato por vez.
    Tocable decidir({
      bool? esElMismo = true,
      String? ruta = r'C:\Program Files\HandBrake\HandBrake.exe',
      bool criticoOProtegido = false,
      bool otraSesion = false,
      bool otroUsuarioOElevado = false,
      Tocable permisos = Tocable.si,
    }) =>
        decidirTocable(
          esElMismo: esElMismo,
          imagen: ruta?.split(r'\').last,
          carpetaIntocable: ruta == null || rutaIntocable(ruta, r'C:\Windows'),
          criticoOProtegido: criticoOProtegido,
          otraSesion: otraSesion,
          otroUsuarioOElevado: otroUsuarioOElevado,
          permisos: () => permisos,
        );

    test('un programa común depende de los permisos', () {
      for (final t in Tocable.values) {
        expect(decidir(permisos: t), t);
      }
    });

    test('elevado o de otro usuario requiere administrador, aunque se deje abrir', () {
      expect(decidir(otroUsuarioOElevado: true), Tocable.requiereAdmin);
      expect(decidir(otroUsuarioOElevado: true, permisos: Tocable.requiereAdmin), Tocable.requiereAdmin);
    });

    test('lo que nunca se toca gana, también si es elevado o faltan permisos', () {
      for (final elevado in [false, true]) {
        for (final permisos in [Tocable.si, Tocable.requiereAdmin]) {
          final caso = 'elevado: $elevado, permisos: $permisos';
          expect(decidir(criticoOProtegido: true, otroUsuarioOElevado: elevado, permisos: permisos), Tocable.nunca, reason: caso);
          expect(decidir(otraSesion: true, otroUsuarioOElevado: elevado, permisos: permisos), Tocable.nunca, reason: caso);
          expect(decidir(ruta: r'C:\x\Taskmgr.exe', otroUsuarioOElevado: elevado, permisos: permisos), Tocable.nunca, reason: caso);
          expect(decidir(ruta: r'C:\Windows\System32\x.exe', otroUsuarioOElevado: elevado, permisos: permisos), Tocable.nunca, reason: caso);
          expect(decidir(ruta: r'C:\Program Files\CrowdStrike\x.exe', otroUsuarioOElevado: elevado, permisos: permisos), Tocable.nunca, reason: caso);
          expect(decidir(ruta: null, otroUsuarioOElevado: elevado, permisos: permisos), Tocable.nunca, reason: caso);
        }
      }
    });

    test('otro proceso con el mismo pid es terminado; si no se pudo comprobar, nunca', () {
      expect(decidir(esElMismo: false), Tocable.terminado);
      expect(decidir(esElMismo: false, ruta: r'C:\Windows\System32\lsass.exe', criticoOProtegido: true, otraSesion: true, otroUsuarioOElevado: true), Tocable.terminado);
      expect(decidir(esElMismo: null), Tocable.nunca);
    });

    test('no pide permisos para actuar si ya se sabe que no se puede', () {
      Tocable noLlamar() => fail('pidió permisos');
      for (final (mismo, imagen, critico, sesion, elevado) in [
        (false, 'a.exe', false, false, false),
        (true, 'lsass.exe', false, false, false),
        (true, 'a.exe', true, false, false),
        (true, 'a.exe', false, true, false),
        (true, 'a.exe', false, false, true),
      ]) {
        decidirTocable(
            esElMismo: mismo, imagen: imagen, carpetaIntocable: false, criticoOProtegido: critico, otraSesion: sesion, otroUsuarioOElevado: elevado, permisos: noLlamar);
      }
    });

    test('al abrir, sólo un pid que no existe es terminado', () {
      int st(int x) => x - 0x100000000; // NTSTATUS de error, con signo
      expect(tocablePorApertura(0), Tocable.si);
      expect(tocablePorApertura(st(0xC000000B)), Tocable.terminado); // STATUS_INVALID_CID
      expect(tocablePorApertura(st(0xC0000022)), Tocable.requiereAdmin); // STATUS_ACCESS_DENIED
      for (final x in [0xC000009A, 0xC0000001, 0xC000000D, 0xC000010A]) {
        expect(tocablePorApertura(st(x)), Tocable.nunca, reason: x.toRadixString(16));
      }
    });
  });

  group('deClave con una lista dada', () {
    test('null si no se pudo leer la lista', () {
      expect(const ProcesosWindows(listar: _sinLista).deClave(claveApp('cmd', null)), isNull);
    });

    test('vacía si se leyó y el programa no está', () {
      expect(const ProcesosWindows(listar: _soloOtro).deClave(claveApp('cmd', null)), isEmpty);
    });
  });

  group('sobre procesos propios', () {
    final creados = <Process>[];
    final pausas = <int>[];

    tearDown(() async {
      for (final h in pausas) {
        p.soltar(h);
      }
      pausas.clear();
      for (final x in creados) {
        x.kill(); // por el handle que guarda Dart, no por nombre
      }
      for (final x in creados) {
        await x.exitCode.timeout(const Duration(seconds: 30));
      }
      creados.clear();
    });

    Proc leer(IdProceso id) => procesos().firstWhere((x) => x.pid == id.pid && x.creado == id.creado);

    Future<(Process, IdProceso)> lanzar(String exe, List<String> args) async {
      final x = await Process.start(exe, args);
      creados.add(x);
      return (x, (pid: x.pid, creado: procesos().firstWhere((q) => q.pid == x.pid).creado));
    }

    /// Espera una tecla que nunca llega: vivo y sin gastar CPU.
    Future<IdProceso> quieto() async => (await lanzar('cmd.exe', ['/c', 'pause'])).$2;

    Future<(Process, IdProceso)> powershell(String guion) => lanzar('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', guion]);

    Future<void> hasta(bool Function() listo, String que, {int segundos = 60}) async {
      final r = Stopwatch()..start();
      while (!listo()) {
        if (r.elapsed.inSeconds >= segundos) fail('No pasó en $segundos s: $que');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    test('un proceso propio se puede tocar', () async {
      expect(p.evaluar(await quieto()), Tocable.si);
    }, tags: ['nativo']);

    test('una parte de Windows no, aunque sea propia y Windows la deje abrir', () async {
      // Un programa de System32 que abre la prueba y que no está en ninguna lista por su nombre.
      final (_, id) = await lanzar('ping.exe', ['-n', '60', '127.0.0.1']);
      expect(imagenesIntocables, isNot(contains('ping')));
      expect(p.evaluar(id), Tocable.nunca);
    }, tags: ['nativo']);

    test('eco: se pone, se lee y se quita', () async {
      final id = await quieto();
      expect(p.leerEco(id), (control: 0, estado: 0));
      expect(p.ponerEco(id, (control: 1, estado: 1)), isTrue);
      expect(p.leerEco(id), (control: 1, estado: 1));
      expect(p.ponerEco(id, (control: 0, estado: 0)), isTrue);
      expect(p.leerEco(id), (control: 0, estado: 0));
    }, tags: ['nativo']);

    test('eco no toca lo que el programa pidió sobre la resolución del reloj', () async {
      final id = await quieto();
      expect(_mascaras(id.pid, poner: (4, 4)), (4, 4)); // PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION
      expect(p.leerEco(id), (control: 0, estado: 0));
      expect(p.ponerEco(id, (control: 1, estado: 1)), isTrue);
      expect(_mascaras(id.pid), (5, 5));
      expect(p.ponerEco(id, (control: 0, estado: 0)), isTrue);
      expect(_mascaras(id.pid), (4, 4));
    }, tags: ['nativo']);

    test('pausar frena y soltar reanuda', () async {
      if (!p.puedePausar) return markTestSkipped('Esta versión de Windows no trae NtCreateProcessStateChange');
      // Con tope, por si la prueba se corta antes de cerrarlo.
      final (_, id) = await powershell(r'$r=[Diagnostics.Stopwatch]::StartNew(); while($r.Elapsed.TotalSeconds -lt 180){}');
      // Se espera el consumo en vez de medirlo en 1 s: con el equipo ocupado el proceso puede recibir poca CPU.
      Future<void> trabaja(String cuando) {
        final antes = leer(id).cpu100ns;
        return hasta(() => leer(id).cpu100ns - antes > 5000000, 'usar 500 ms de CPU $cuando');
      }

      await trabaja('antes de la pausa');
      final h = p.pausar(id);
      expect(h, isNotNull);
      pausas.add(h!);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final quieta = leer(id).cpu100ns;
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(leer(id).cpu100ns - quieta, lessThan(500000)); // 50 ms
      pausas.remove(h);
      p.soltar(h);
      await trabaja('después de soltar');
    }, timeout: const Timeout(Duration(minutes: 3)), tags: ['nativo']);

    test('esPausa reconoce sólo el handle de una pausa', () async {
      if (!p.puedePausar) return markTestSkipped('Esta versión de Windows no trae NtCreateProcessStateChange');
      final h = p.pausar(await quieto())!;
      pausas.add(h);
      expect(p.esPausa(h), isTrue);
      pausas.remove(h);
      p.soltar(h);
      expect(p.esPausa(h), isFalse);
      // Handles de otro tipo, abiertos por la propia prueba: su proceso y un evento.
      final cerrar = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
      final propio = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess')(0x1000, 0, pid);
      final evento = _k32.lookupFunction<IntPtr Function(Pointer<Void>, Int32, Int32, Pointer<Void>), int Function(Pointer<Void>, int, int, Pointer<Void>)>(
          'CreateEventW')(nullptr, 0, 0, nullptr);
      for (final otro in [propio, evento]) {
        expect(otro, isNot(0));
        expect(p.esPausa(otro), isFalse);
        cerrar(otro);
      }
      expect([p.esPausa(0), p.esPausa(-1), p.esPausa(0x7FFFFFFC)], [false, false, false]);
    }, tags: ['nativo']);

    test('con otra hora de creación no hace nada', () async {
      final real = await quieto();
      final falso = (pid: real.pid, creado: real.creado + 1);
      expect(p.evaluar(falso), Tocable.terminado);
      expect(p.leerEco(falso), isNull);
      expect([p.ponerEco(falso, (control: 1, estado: 1)), p.terminar(falso)], [false, false]);
      expect(p.pausar(falso), isNull);
      expect(p.pedirCierre([falso]), 0);
      expect(p.evaluar(real), Tocable.si);
      expect(p.leerEco(real), (control: 0, estado: 0));
    }, tags: ['nativo']);

    test('terminar cierra el proceso propio', () async {
      final id = await quieto();
      expect(p.terminar(id), isTrue);
      await hasta(() => p.evaluar(id) == Tocable.terminado, 'que termine');
      expect(p.terminar(id), isFalse);
      expect(p.leerEco(id), isNull);
    }, tags: ['nativo']);

    test('sin permisos pide administrador y no cambia nada', () async {
      final id = await quieto();
      _negarPermisos(id.pid);
      expect(p.evaluar(id), Tocable.requiereAdmin);
      expect([p.ponerEco(id, (control: 1, estado: 1)), p.terminar(id)], [false, false]);
      expect(p.pausar(id), isNull);
    }, tags: ['nativo']);

    test('ultimoError: 0 si salió bien, el motivo si Windows lo dio y null si no lo hay', () async {
      final id = await quieto();
      for (final (que, hacer) in <(String, Object? Function(IdProceso))>[
        ('leer', p.leerEco),
        ('poner', (q) => p.ponerEco(q, (control: 0, estado: 0))),
      ]) {
        hacer(id);
        expect(p.ultimoError, 0, reason: que);
        hacer((pid: 0x7FFFFFFC, creado: 1));
        expect(p.ultimoError, _pidInvalido, reason: que);
        hacer((pid: id.pid, creado: id.creado + 1));
        expect(p.ultimoError, isNull, reason: '$que: es otro proceso, no hay código');
      }
      if (p.puedePausar) {
        p.soltar(p.pausar(id)!);
        expect(p.ultimoError, 0);
      }
      _negarPermisos(id.pid);
      for (final (que, hacer) in <(String, Object? Function())>[
        ('poner', () => p.ponerEco(id, (control: 1, estado: 1))),
        ('pausar', () => p.pausar(id)),
        ('terminar', () => p.terminar(id)),
      ]) {
        p.leerEco(id);
        expect(p.ultimoError, 0);
        hacer();
        if (que != 'pausar' || p.puedePausar) expect(p.ultimoError, _accesoDenegado, reason: que);
        p.evaluar(id);
        p.ventanas([id]);
        if (que != 'pausar' || p.puedePausar) expect(p.ultimoError, _accesoDenegado, reason: 'evaluar y ventanas no lo cambian');
      }
      final otro = await quieto();
      expect(p.terminar(otro), isTrue);
      expect(p.ultimoError, 0);
    }, tags: ['nativo']);

    test('NtSetInformationProcess con la clase 77 pone lo mismo que la función documentada y da el motivo', () async {
      final id = await quieto();
      final abrir = _k32.lookupFunction<IntPtr Function(Uint32, Int32, Uint32), int Function(int, int, int)>('OpenProcess');
      final cerrar = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');
      final poner = DynamicLibrary.open('ntdll.dll').lookupFunction<_InformacionN, _Informacion>('NtSetInformationProcess');
      final s = calloc<Uint32>(3)
        ..[0] = 1
        ..[1] = 1
        ..[2] = 1;
      final bien = abrir(0x1200, 0, id.pid), sinPermiso = abrir(0x1000, 0, id.pid);
      try {
        expect(poner(sinPermiso, 77, s, 12), _accesoDenegado);
        expect(_mascaras(id.pid), (0, 0));
        expect(poner(bien, 77, s, 12), 0);
        expect(_mascaras(id.pid), (1, 1));
      } finally {
        cerrar(bien);
        cerrar(sinPermiso);
        calloc.free(s);
      }
    }, tags: ['nativo']);

    test('pedir el cierre llega a la ventana visible del proceso y sólo si es ese proceso', () async {
      // Ventana de 1×1 fuera de la pantalla, sin foco ni botón en la barra de tareas.
      final (x, id) = await powershell(r'''
Add-Type -AssemblyName System.Windows.Forms
$c = New-Object System.Windows.Forms.CreateParams
$c.Caption = 'prueba'; $c.X = -32000; $c.Y = -32000; $c.Width = 1; $c.Height = 1
# WS_POPUP | WS_VISIBLE, y WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW
$c.Style = -1879048192; $c.ExStyle = 0x08000080
$v = New-Object System.Windows.Forms.NativeWindow
$v.CreateHandle($c)
[Console]::Out.WriteLine('lista'); [Console]::Out.Flush()
$r = [Diagnostics.Stopwatch]::StartNew()
while ($v.Handle -ne [IntPtr]::Zero -and $r.Elapsed.TotalSeconds -lt 180) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 }
''');
      final errores = x.stderr.transform(utf8.decoder).join();
      final linea = await x.stdout.transform(utf8.decoder).transform(const LineSplitter()).firstWhere((_) => true, orElse: () => '').timeout(const Duration(seconds: 90));
      if (linea != 'lista') fail('La ventana de prueba no se abrió: ${await errores}');
      expect(p.pedirCierre([(pid: id.pid, creado: id.creado + 1)]), 0);
      final sinVentana = await quieto();
      expect(p.pedirCierre([sinVentana]), 0);
      expect([p.ventanas([sinVentana]), p.ventanas([sinVentana, id])], [0, 1]);
      expect(p.evaluar(id), Tocable.si, reason: 'contar no cierra');
      expect(p.pedirCierre([sinVentana, id]), 1);
      await hasta(() => p.evaluar(id) == Tocable.terminado, 'que el programa se cierre');
      expect(p.evaluar(sinVentana), Tocable.si);
    }, timeout: const Timeout(Duration(minutes: 3)), tags: ['nativo']);

    test('no deja handles abiertos', () async {
      final id = await quieto(), falso = (pid: id.pid, creado: id.creado + 1);
      void vuelta() {
        for (final q in [id, falso]) {
          p.evaluar(q);
          p.leerEco(q);
          p.ponerEco(q, (control: 0, estado: 0));
          p.pedirCierre([q]);
          final h = p.pausar(q);
          p.esPausa(h ?? 0);
          if (h != null) p.soltar(h);
        }
        p.terminar(falso);
      }

      vuelta(); // la primera carga funciones y buffers
      final antes = _handlesPropios();
      for (var i = 0; i < 100; i++) {
        vuelta();
      }
      expect(_handlesPropios() - antes, lessThan(50)); // una pérdida por vuelta daría 100 o más
    }, tags: ['nativo']);

    test('un pid que no existe es terminado', () {
      const inexistente = 0x7FFFFFFC; // múltiplo de 4, como todo pid
      expect(procesos().any((x) => x.pid == inexistente), isFalse);
      expect(p.evaluar((pid: inexistente, creado: 1)), Tocable.terminado);
    }, tags: ['nativo']);

    test('deClave junta los procesos del mismo programa', () async {
      final a = await quieto(), b = await quieto();
      final clave = claveApp('cmd', rutaImagen(a.pid));
      expect(p.deClave(clave), containsAll([a, b]));
      expect(p.deClave(claveApp('cmd', r'C:\otra\cmd.exe')), isEmpty);
      // Varias claves con una sola lectura; las dos formas de escribir la misma valen igual.
      var lecturas = 0;
      final contado = ProcesosWindows(listar: () {
        lecturas++;
        return procesos();
      });
      final otra = claveApp('cmd', r'C:\otra\cmd.exe'), conExe = claveApp('cmd.exe', rutaImagen(a.pid));
      final r = contado.deClaves({clave, conExe, otra})!;
      expect(lecturas, 1);
      expect(r[clave], containsAll([a, b]));
      expect(r[conExe], containsAll([a, b]));
      expect(r[otra], isEmpty);
    }, tags: ['nativo']);
  });

  test('el propio proceso de la prueba se encuentra por su clave', () {
    final ruta = rutaImagen(pid)!, imagen = ruta.split(r'\').last;
    expect(p.deClave(claveApp(imagen, ruta))!.map((x) => x.pid), contains(pid));
    expect(p.deClave(claveApp(imagen.replaceAll('.exe', ''), ruta))!.map((x) => x.pid), contains(pid));
  }, tags: ['nativo']);

  test('los procesos del sistema en marcha se evalúan como nunca', () {
    // evaluar sólo consulta: ante uno de éstos no llega a pedir permisos para actuar.
    for (final n in ['csrss', 'svchost', 'winlogon']) {
      final x = procesos().firstWhere((q) => q.nombre.toLowerCase() == n);
      expect(p.evaluar((pid: x.pid, creado: x.creado)), Tocable.nunca, reason: n);
    }
  }, tags: ['nativo']);
}
