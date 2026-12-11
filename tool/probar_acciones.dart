// ignore_for_file: avoid_print
// Prueba de punta a punta de las acciones sobre programas, con el código real de lib/acciones: isolate, ejecutor, archivo
// acciones.json y llamadas a Windows. Uso: dart run tool/probar_acciones.dart
//
// Sólo toca programas que crea: compila uno en una carpeta temporal nueva y lo copia con otros nombres. Como la clave de un
// programa lleva su ruta, ningún otro del equipo puede coincidir. No usa los datos de la app instalada.
//
// Los programas de prueba terminan solos si esta herramienta muere, porque vigilan al proceso que los abrió; en ese caso
// puede quedar la carpeta temporal `monitor-acciones-…`. Sale con 0 si las diez comprobaciones dan bien y con 1 si no.
//
// Lo que no pasa por acá es ControlAcciones (importa Flutter): la espera de 5 s del cierre se repite acá con los mismos
// pedidos, y el camino de salida es el mismo `revertirTodo` que usa la app.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:monitor_sistema/acciones/diario.dart';
import 'package:monitor_sistema/acciones/isolate.dart';
import 'package:monitor_sistema/acciones/modelo.dart';
import 'package:monitor_sistema/acciones/procesos.dart';
import 'package:monitor_sistema/inteligencia/umbrales.dart';
import 'package:monitor_sistema/nativo.dart';
import 'package:monitor_sistema/sensores/apps.dart' show claveApp;

const _windows = ProcesosWindows();
const EstadoEco _eficiente = (control: 1, estado: 1), _nuncaEficiente = (control: 1, estado: 0);

/// Tope de cada espera: con el equipo cargado todo tarda más, y no es una falla.
const _tope = Duration(seconds: 60);

/// Argumento con el que esta misma herramienta hace de app que se corta.
const _intermedio = '--intermedio';

/// El programa de prueba. Modos: `cpu` ocupa un hilo, `quieto` no hace nada, `ventana` se cierra al pedírselo, `terca` no y
/// `ventana-cpu` es una ventana que además ocupa un hilo.
/// Avisa por la salida «listo» y cada pedido de cierre. Recibe el modo, el pid de quien lo abre (si termina, termina) y, si
/// va a tener un hijo, el archivo que se lo pide: entonces abre otro igual y dice su pid. No se le habla por la entrada
/// porque a un programa .NET sin consola no le llega lo que escribe Dart.
const _fuente = r'''
using System;
using System.Diagnostics;
using System.Drawing;
using System.Threading;
using System.Windows.Forms;
class Ventana : Form {
  readonly bool terca;
  public Ventana(bool terca) {
    this.terca = terca;
    Text = "Prueba de acciones";
    ShowInTaskbar = false;
    StartPosition = FormStartPosition.Manual; // visible para Windows, pero fuera de la pantalla
    Location = new Point(-20000, -20000);
    Size = new Size(200, 100);
  }
  protected override bool ShowWithoutActivation { get { return true; } }
  protected override void OnShown(EventArgs e) { base.OnShown(e); Console.WriteLine("listo"); }
  protected override void WndProc(ref Message m) {
    if (m.Msg == 0x0010) { // WM_CLOSE
      Console.WriteLine("cierre");
      if (terca) return;
    }
    base.WndProc(ref m);
  }
}
static class Programa {
  static Process hijo;
  static void Vigilar(string pid) {
    using (var p = Process.GetProcessById(int.Parse(pid))) p.WaitForExit();
    Environment.Exit(3);
  }
  static void TenerHijo(string pedido) {
    while (!System.IO.File.Exists(pedido)) Thread.Sleep(50);
    using (var yo = Process.GetCurrentProcess()) {
      var i = new ProcessStartInfo(yo.MainModule.FileName, "quieto " + yo.Id);
      i.UseShellExecute = false;
      hijo = Process.Start(i);
    }
    Console.WriteLine("hijo " + hijo.Id);
  }
  static void Ocupar() { double d = 1; while (d > 0) d = d * 0.999999 + 1e-6; }
  [STAThread]
  static void Main(string[] a) {
    new Thread(delegate() { Vigilar(a[1]); }) { IsBackground = true }.Start();
    if (a.Length > 2) new Thread(delegate() { TenerHijo(a[2]); }) { IsBackground = true }.Start();
    using (new System.Threading.Timer(delegate { Environment.Exit(4); }, null, 900000, -1)) {
      if (a[0] == "ventana-cpu") new Thread(Ocupar) { IsBackground = true }.Start();
      if (a[0].StartsWith("ventana") || a[0] == "terca") { Application.Run(new Ventana(a[0] == "terca")); return; }
      Console.WriteLine("listo");
      if (a[0] == "cpu") Ocupar();
      Thread.Sleep(Timeout.Infinite);
    }
  }
}
''';

class _Falla implements Exception {
  const _Falla(this.motivo);
  final String motivo;
  @override
  String toString() => motivo;
}

void _exigir(bool ok, String que) {
  if (!ok) throw _Falla('no se cumplió: $que');
}

Future<void> _hasta(bool Function() listo, String que, {Duration tope = _tope}) async {
  final r = Stopwatch()..start();
  while (!listo()) {
    if (r.elapsed > tope) throw _Falla('no pasó en ${tope.inSeconds} s: $que');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

Proc _buscar(int pid) => procesos().firstWhere((q) => q.pid == pid, orElse: () => throw _Falla('el proceso $pid terminó antes de tiempo'));

/// Un proceso creado por esta herramienta, directa o indirectamente.
class _Propio {
  /// Con la misma clave que le pone la app.
  _Propio(Proc q, [this.proceso])
      : id = (pid: q.pid, creado: q.creado),
        clave = claveApp(q.nombre, rutaImagen(q.pid));
  final IdProceso id;
  final String clave;

  /// null en los que abrió otro programa de prueba.
  final Process? proceso;
  final lineas = <String>[];

  bool get vivo => _windows.evaluar(id) != Tocable.terminado;

  /// Modo eficiencia; falla si no se puede leer.
  EstadoEco get eco => _windows.leerEco(id) ?? (throw _Falla('no se pudo leer el modo eficiencia del proceso ${id.pid}'));

  int get _cpu {
    for (final q in procesos()) {
      if (q.pid == id.pid && q.creado == id.creado) return q.cpu100ns;
    }
    throw _Falla('el proceso ${id.pid} terminó antes de tiempo');
  }

  /// Espera a que use CPU, en vez de medir un rato fijo: con el equipo ocupado puede recibir poca.
  Future<void> trabaja(String cuando, {int ms = 300}) {
    final antes = _cpu;
    return _hasta(() => _cpu - antes > ms * 10000, 'usar $ms ms de CPU $cuando');
  }
}

class _Prueba {
  _Prueba(this.carpeta);
  final Directory carpeta;
  final _creados = <_Propio>[];
  final _canales = <CanalIsolate>[];
  final _otros = <Process>[];
  late final String _molde;

  String _en(String nombre) => '${carpeta.path}${Platform.pathSeparator}$nombre';

  Future<void> compilar() async {
    final csc = '${Platform.environment['WINDIR']}\\Microsoft.NET\\Framework64\\v4.0.30319\\csc.exe';
    if (!File(csc).existsSync()) throw _Falla('falta el compilador de .NET Framework: $csc');
    final fuente = File(_en('programa.cs'))..writeAsStringSync(_fuente);
    _molde = _en('molde.exe');
    final r = await Process.run(csc, [
      '/nologo', '/optimize+', '/codepage:65001', '/target:winexe', '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll', //
      '/out:$_molde', fuente.path,
    ]);
    if (r.exitCode != 0) throw _Falla('no compiló el programa de prueba: ${r.stdout}${r.stderr}');
  }

  /// Abre el programa de prueba con ese nombre. El mismo [nombre] en la misma [subcarpeta] es el mismo programa.
  Future<_Propio> abrir(String nombre, String modo, {String subcarpeta = '', bool conHijo = false}) async {
    final exe = File(_en(subcarpeta.isEmpty ? '$nombre.exe' : '$subcarpeta${Platform.pathSeparator}$nombre.exe'));
    if (!exe.existsSync()) {
      exe.parent.createSync(recursive: true);
      File(_molde).copySync(exe.path);
    }
    final x = await Process.start(exe.path, [modo, '$pid', if (conHijo) _pedido]);
    _otros.add(x); // hasta saber quién es
    unawaited(x.stderr.drain<void>());
    final p = _Propio(_buscar(x.pid), x);
    _otros.remove(x);
    _creados.add(p);
    x.stdout.transform(const SystemEncoding().decoder).transform(const LineSplitter()).listen(p.lineas.add);
    await _hasta(() => p.lineas.contains('listo'), 'que arranque $nombre');
    return p;
  }

  /// El archivo que pide el hijo.
  String get _pedido => _en('abrir-hijo');

  /// Le pide a [padre], abierto con `conHijo`, que abra otro proceso del mismo programa.
  Future<_Propio> abrirHijo(_Propio padre) async {
    File(_pedido).createSync();
    int? pidHijo() => padre.lineas.where((l) => l.startsWith('hijo ')).map((l) => int.parse(l.substring(5))).firstOrNull;
    await _hasta(() => pidHijo() != null, 'que abra un hijo');
    final q = _buscar(pidHijo()!);
    _exigir(q.ppid == padre.id.pid, 'el proceso nuevo es hijo del primero');
    final h = _Propio(q);
    _creados.add(h);
    return h;
  }

  Directory datos(String nombre) => Directory(_en('datos-$nombre'))..createSync();

  Future<CanalIsolate> canal(Directory datos) async {
    final c = await iniciarAcciones(datos, limite: _tope, arranque: _tope);
    _canales.add(c);
    return c;
  }

  /// No usa CPU. Se compara con otro programa que sí la está usando: así no se confunde con que el equipo esté ocupado.
  Future<void> quieto(_Propio p, _Propio testigo) async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final antes = p._cpu;
    await testigo.trabaja('el testigo', ms: 1000);
    final usado = (p._cpu - antes) / 10000;
    _exigir(usado < 50, 'en pausa no usa CPU (usó ${usado.toStringAsFixed(0)} ms mientras otro usaba 1000)');
  }

  /// Arranca la herramienta como si fuera la app: pausa uno, pone el otro en modo eficiencia y queda esperando. Devuelve
  /// el proceso que sostiene las acciones, que puede no ser el que se lanzó: `dart` puede abrir otro.
  Future<(Process, IdProceso)> appAparte(Directory datos, {required _Propio pausar, required _Propio frenar}) async {
    final x = await Process.start(Platform.resolvedExecutable, [Platform.script.toFilePath(), _intermedio, datos.path, pausar.clave, frenar.clave]);
    _otros.add(x);
    unawaited(x.stdin.done.catchError((Object _) {}));
    final lineas = <String>[], errores = StringBuffer();
    x.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(lineas.add);
    x.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(errores.write);
    var termino = false;
    unawaited(x.exitCode.then((_) => termino = true));
    String? listo() => lineas.where((l) => l.startsWith('listo ')).firstOrNull;
    await _hasta(() => listo() != null || termino, 'que el proceso intermedio ponga las dos acciones', tope: const Duration(minutes: 3));
    if (listo() == null) throw _Falla('el proceso intermedio terminó: ${lineas.join(' ')} $errores');
    final suyo = int.parse(listo()!.substring(6));
    final q = _buscar(suyo);
    _exigir(suyo == x.pid || q.ppid == x.pid, 'el proceso intermedio es de esta prueba');
    return (x, (pid: q.pid, creado: q.creado));
  }

  /// Entre una comprobación y la otra: nada queda puesto ni abierto. Hace todos los pasos aunque alguno falle, y al final
  /// lanza la primera falla: un error al deshacer no deja programas abiertos, ni queda tapado por otro posterior.
  Future<void> limpiar() async {
    (Object, StackTrace)? falla;
    for (final paso in <Future<void> Function()>[
      for (final c in _canales) ...[() => c.revertirTodo().timeout(const Duration(seconds: 10)), c.detener],
      _terminarProgramas,
    ]) {
      try {
        await paso();
      } catch (e, pila) {
        falla ??= (e, pila);
      }
    }
    _canales.clear();
    if (falla case (final e, final pila)) Error.throwWithStackTrace(e, pila);
  }

  Future<void> _terminarProgramas() async {
    cerrarProgramas();
    for (final x in [..._otros, for (final p in _creados) ?p.proceso]) {
      await x.exitCode.timeout(const Duration(seconds: 30), onTimeout: () => -1);
    }
    await _hasta(() => !_creados.any((p) => p.vivo), 'que terminen los programas de prueba', tope: const Duration(seconds: 30));
    _otros.clear();
    _creados.clear();
  }

  /// Los termina, también si están en pausa. Por el handle que guarda Dart o por pid y hora de creación, nunca por nombre.
  void cerrarProgramas() {
    for (final x in _otros) {
      x.kill();
    }
    for (final p in _creados) {
      p.proceso == null ? _windows.terminar(p.id) : p.proceso!.kill();
    }
  }

  /// El ejecutable de un programa que acaba de terminar puede seguir tomado un momento (antivirus).
  Future<void> borrarCarpeta() async {
    for (var i = 0; i < 20 && carpeta.existsSync(); i++) {
      try {
        carpeta.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    if (carpeta.existsSync()) print('No se pudo borrar ${carpeta.path}');
  }

  // ---------- Las comprobaciones ----------

  static void _bien(Hecho h, String que) => _exigir(h.resultado == Resultado.bien, '$que (dio ${h.resultado.name}, ${textoCodigo(h.codigo)})');
  static int _anotados(Directory d) => (Diario(d)..cargar()).procesos.length;

  Future<void> eficiencia() async {
    final d = datos('eficiencia'), p = await abrir('prueba_eficiencia', 'quieto'), c = await canal(d), antes = p.eco;
    _exigir(antes != _eficiente, 'el programa empieza sin modo eficiencia');
    _bien(await c.aplicar(p.clave, TipoAccion.eficiencia), 'poner el modo eficiencia');
    _exigir(p.eco == _eficiente, 'Windows dice que está en modo eficiencia');
    _exigir(_anotados(d) == 1, 'quedó anotado cómo estaba');
    _bien(await c.revertir(p.clave), 'quitarlo');
    _exigir(p.eco == antes, 'quedó como estaba');
    _exigir(_anotados(d) == 0 && c.estado.isEmpty, 'no quedó nada por deshacer');
  }

  Future<void> pausa() async {
    final p = await abrir('prueba_pausa', 'cpu'), testigo = await abrir('prueba_testigo', 'cpu'), c = await canal(datos('pausa'));
    _exigir(c.puedePausar, 'esta versión de Windows permite pausar');
    await p.trabaja('antes de la pausa');
    _bien(await c.aplicar(p.clave, TipoAccion.pausa), 'pausar');
    await quieto(p, testigo);
    _bien(await c.revertir(p.clave), 'reanudar');
    await p.trabaja('después de reanudar');
  }

  Future<void> cierre() async {
    final p = await abrir('prueba_ventana', 'ventana'), c = await canal(datos('cierre'));
    final r = await c.cerrar(p.clave);
    _exigir(r.resultado == Resultado.bien && r.ventanas == 1 && r.procesos == 1, 'el pedido llega a su única ventana (dio $r)');
    final codigo = await p.proceso!.exitCode.timeout(_tope, onTimeout: () => throw const _Falla('no se cerró'));
    _exigir(codigo == 0, 'termina por su cuenta, no a la fuerza (salió con $codigo)');
    _exigir(!await c.sigueAbierto(p.clave), 'se sabe que se cerró');
  }

  Future<void> cierreForzado() async {
    final p = await abrir('prueba_terca', 'terca'), c = await canal(datos('forzado')), reloj = Stopwatch()..start();
    final r = await c.cerrar(p.clave);
    _exigir(r.resultado == Resultado.bien && r.ventanas == 1, 'el pedido llega a su ventana (dio $r)');
    await _hasta(() => p.lineas.contains('cierre'), 'que la ventana reciba el pedido');
    int? salio; // lo dice Windows por el handle de Dart, no el canal
    unawaited(p.proceso!.exitCode.then((c) => salio = c));
    while (reloj.elapsed < U.esperaCierre) {
      await Future<void>.delayed(U.sondeoCierre);
      _exigir(await c.sigueAbierto(p.clave), 'el canal dice que sigue abierto a los ${reloj.elapsed.inMilliseconds} ms');
      _exigir(salio == null, 'el proceso sigue vivo a los ${reloj.elapsed.inMilliseconds} ms (salió con $salio)');
    }
    _bien(await c.forzar(p.clave), 'forzar el cierre');
    await p.proceso!.exitCode.timeout(_tope, onTimeout: () => throw const _Falla('no terminó al forzarlo'));
    _exigir(!await c.sigueAbierto(p.clave), 'se sabe que se cerró');
  }

  Future<void> sinVentanas() async {
    final p = await abrir('prueba_sin_ventana', 'quieto'), c = await canal(datos('sinventana'));
    final r = await c.cerrar(p.clave);
    // Es lo que ControlAcciones cuenta como EstadoCierre.sinVentanas.
    _exigir(r == (resultado: Resultado.bien, ventanas: 0, procesos: 1, reanudado: false), 'contesta que no tiene ventanas (dio $r)');
    _exigir(p.vivo && await c.sigueAbierto(p.clave), 'sigue abierto');
  }

  Future<void> hijoNuevo() async {
    final d = datos('hijo'), p = await abrir('prueba_familia', 'quieto', conHijo: true), c = await canal(d), antes = p.eco;
    _bien(await c.aplicar(p.clave, TipoAccion.eficiencia), 'poner el modo eficiencia');
    final h = await abrirHijo(p), antesHijo = h.eco;
    _exigir(h.clave == p.clave, 'el hijo es del mismo programa');
    _exigir(antesHijo != _eficiente, 'el hijo no lo hereda');
    c.extender(); // lo que hace la app en cada lectura
    await _hasta(() => h.eco == _eficiente, 'que el hijo lo reciba');
    await _hasta(() => _anotados(d) == 2, 'que los dos queden anotados');
    _bien(await c.revertir(p.clave), 'quitarlo');
    _exigir(p.eco == antes && h.eco == antesHijo, 'los dos quedan como estaban');
  }

  Future<void> otroPrograma() async {
    final p = await abrir('prueba_elegido', 'ventana');
    // El caso más parecido posible: el mismo nombre de archivo en otra carpeta.
    final igual = await abrir('prueba_elegido', 'ventana-cpu', subcarpeta: 'otra'), distinto = await abrir('prueba_ajeno', 'cpu');
    final otros = [igual, distinto], antes = [for (final o in otros) o.eco], c = await canal(datos('otro'));
    _exigir({p.clave, igual.clave, distinto.clave}.length == 3, 'son tres programas distintos');
    Future<void> intactos(String cuando) async {
      for (final (i, o) in otros.indexed) {
        _exigir(o.vivo && o.eco == antes[i], 'los otros siguen igual $cuando');
      }
      _exigir(!igual.lineas.contains('cierre'), 'al otro no le llega el pedido de cierre');
      await igual.trabaja('$cuando, el del mismo nombre');
      await distinto.trabaja('$cuando, el de otro nombre');
    }

    _bien(await c.aplicar(p.clave, TipoAccion.eficiencia), 'poner el modo eficiencia');
    c.extender();
    await intactos('con el modo eficiencia puesto');
    _bien(await c.aplicar(p.clave, TipoAccion.pausa), 'pausar');
    c.extender();
    await intactos('con la pausa puesta');
    final r = await c.cerrar(p.clave);
    _exigir(r.ventanas == 1 && r.reanudado, 'el cierre llega sólo al elegido, ya reanudado (dio $r)');
    await _hasta(() => !p.vivo, 'que se cierre el elegido');
    _exigir((await c.forzar(p.clave)).resultado == Resultado.terminado, 'ya no hay nada que forzar');
    await intactos('después de cerrar el elegido');
  }

  /// Lo que dejó el corte, para [recuperacion].
  (Directory, _Propio, EstadoEco)? _cortado;

  Future<void> corte() async {
    _cortado = null;
    final d = datos('corte');
    final pausado = await abrir('prueba_corte_pausa', 'cpu'), frenado = await abrir('prueba_corte_eficiencia', 'quieto');
    final testigo = await abrir('prueba_testigo', 'cpu'), antes = frenado.eco;
    _exigir(antes != _eficiente, 'el programa empieza sin modo eficiencia');
    final (lanzado, app) = await appAparte(d, pausar: pausado, frenar: frenado);
    _exigir(frenado.eco == _eficiente, 'el proceso intermedio puso el modo eficiencia');
    await quieto(pausado, testigo);
    _exigir(_windows.terminar(app), 'cortar de golpe el proceso intermedio');
    await _hasta(() => _windows.evaluar(app) == Tocable.terminado, 'que el proceso intermedio termine');
    lanzado.kill();
    await pausado.trabaja('solo, después del corte');
    _exigir(frenado.eco == _eficiente && _anotados(d) == 1, 'el modo eficiencia quedó puesto y anotado');
    _cortado = (d, frenado, antes);
  }

  Future<void> recuperacion() async {
    final c = _cortado;
    if (c == null) throw const _Falla('depende de la anterior, que no salió bien');
    final (d, frenado, antes) = c;
    await canal(d); // vuelve cuando ya revirtió
    _exigir(frenado.eco == antes, 'al volver a abrir queda como estaba');
    _exigir(_anotados(d) == 0, 'no queda nada por deshacer');
  }

  Future<void> salida() async {
    final d = datos('salida');
    final pausado = await abrir('prueba_salida_pausa', 'cpu'), frenado = await abrir('prueba_salida_eficiencia', 'quieto');
    final testigo = await abrir('prueba_testigo', 'cpu'), c = await canal(d);
    // Un programa que pidió no entrar nunca en ese modo: tiene que volver a eso, no a lo habitual.
    _exigir(_windows.ponerEco(frenado.id, _nuncaEficiente), 'preparar el programa');
    final antes = pausado.eco;
    _bien(await c.aplicar(pausado.clave, TipoAccion.pausa), 'pausar');
    _bien(await c.aplicar(frenado.clave, TipoAccion.eficiencia), 'poner el modo eficiencia');
    _exigir(c.estado.length == 2 && frenado.eco == _eficiente, 'hay dos acciones en curso');
    await quieto(pausado, testigo);
    final r = await c.revertirTodo();
    _exigir(r.sinDeshacer.isEmpty && c.estado.isEmpty, 'se deshizo todo (${r.sinDeshacer.length} sin deshacer, ${textoCodigo(r.codigo)})');
    _exigir(frenado.eco == _nuncaEficiente && pausado.eco == antes, 'los dos quedan como estaban');
    _exigir(_anotados(d) == 0, 'no queda nada por deshacer');
    await pausado.trabaja('después de salir');
  }
}

/// Hace de app: pone las dos acciones y espera a que la corten. Si se cierra la entrada, la herramienta murió: termina.
Future<void> _hacerDeApp(Directory datos, String pausar, String frenar) async {
  stdin.listen((_) {}, onDone: () => exit(3), onError: (Object _) => exit(3));
  final c = await iniciarAcciones(datos, limite: _tope, arranque: _tope);
  final a = await c.aplicar(pausar, TipoAccion.pausa), b = await c.aplicar(frenar, TipoAccion.eficiencia);
  if (a.resultado != Resultado.bien || b.resultado != Resultado.bien) {
    print('pausa ${a.resultado.name} (${textoCodigo(a.codigo)}), eficiencia ${b.resultado.name} (${textoCodigo(b.codigo)})');
    await stdout.flush();
    exit(2);
  }
  print('listo $pid');
}

Future<void> main(List<String> args) async {
  if (args case [_intermedio, final datos, final pausar, final frenar]) return _hacerDeApp(Directory(datos), pausar, frenar);

  // Con la ruta completa: el hijo que abre un programa de prueba tiene que tener la misma que él.
  final prueba = _Prueba(Directory(Directory.systemTemp.createTempSync('monitor-acciones-').resolveSymbolicLinksSync()));
  var cortando = false;
  for (final s in [ProcessSignal.sigint, ProcessSignal.sighup]) {
    s.watch().listen((_) async {
      if (cortando) return;
      cortando = true;
      print('Cortada: se cierran los programas de prueba.');
      prueba.cerrarProgramas(); // lo pausado también termina
      await prueba.borrarCarpeta();
      exit(130);
    });
  }

  final pasos = <(String, Future<void> Function(), {bool sigue})>[
    ('el modo eficiencia se pone y se quita', prueba.eficiencia, sigue: false),
    ('la pausa frena de verdad y reanudar lo devuelve', prueba.pausa, sigue: false),
    ('un programa con ventana se cierra al pedírselo', prueba.cierre, sigue: false),
    ('uno que no hace caso sigue abierto a los 5 s y se puede forzar', prueba.cierreForzado, sigue: false),
    ('uno sin ventanas lo dice y sigue abierto', prueba.sinVentanas, sigue: false),
    ('un proceso nuevo del mismo programa recibe el modo eficiencia', prueba.hijoNuevo, sigue: false),
    ('otro programa no se toca, ni con el mismo nombre', prueba.otroPrograma, sigue: false),
    ('si la app se corta, lo pausado sigue solo', prueba.corte, sigue: true), // la que sigue usa lo que quedó
    ('al volver a abrir se quita el modo eficiencia', prueba.recuperacion, sigue: false),
    ('al salir, dos programas quedan como estaban', prueba.salida, sigue: false),
  ];
  var bien = 0;
  try {
    await prueba.compilar();
    for (final (i, (que, hacer, :sigue)) in pasos.indexed) {
      final reloj = Stopwatch()..start();
      String? falla;
      try {
        await hacer();
      } catch (e) {
        falla = '$e';
      }
      if (!sigue) {
        try {
          await prueba.limpiar();
        } catch (e) {
          falla ??= 'al limpiar: $e';
        }
      }
      if (cortando) return; // termina quien atiende el corte
      if (falla == null) bien++;
      final segundos = (reloj.elapsedMilliseconds / 1000).toStringAsFixed(1);
      print('${'${i + 1}'.padLeft(2)} ${falla == null ? 'bien' : 'MAL '}  $que ($segundos s)${falla == null ? '' : ': $falla'}');
    }
  } catch (e) {
    print('No se pudo hacer la prueba: $e');
  } finally {
    if (!cortando) {
      prueba.cerrarProgramas();
      await prueba.borrarCarpeta();
    }
  }
  if (cortando) return;
  print('$bien de ${pasos.length} bien');
  await stdout.flush();
  exit(bien == pasos.length ? 0 : 1);
}
