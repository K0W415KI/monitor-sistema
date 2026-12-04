// Actualizaciones con Velopack (velopack_libc, API en C) desde los Releases de GitHub.
// Corre en su propio isolate: las llamadas bloquean mientras consultan y descargan.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

const repoActualizaciones = 'https://github.com/K0W415KI/monitor-sistema';

/// Estado que ve la interfaz.
class EstadoAct {
  /// inactivo · buscando · al-dia · descargando · lista · aplicando · error · no-instalada
  final String fase;
  final String? version, detalle;
  const EstadoAct(this.fase, {this.version, this.detalle});
}

typedef _NuevaFuente = Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, bool);
typedef _NuevoGestor = bool Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>);
typedef _Version = int Function(Pointer<Void>, Pointer<Utf8>, int);
typedef _Pendiente = bool Function(Pointer<Void>, Pointer<Pointer<Pointer<Utf8>>>);
typedef _Buscar = int Function(Pointer<Void>, Pointer<Pointer<Pointer<Pointer<Utf8>>>>);
typedef _Bajar = bool Function(Pointer<Void>, Pointer<Pointer<Pointer<Utf8>>>, Pointer<Void>, Pointer<Void>);
typedef _Aplicar = bool Function(Pointer<Void>, Pointer<Pointer<Utf8>>, bool, bool, Pointer<Pointer<Utf8>>, int);
typedef _Error = int Function(Pointer<Utf8>, int);

class _Velopack {
  final _NuevaFuente nuevaFuente;
  final _NuevoGestor nuevoGestor;
  final _Version versionActual;
  final _Pendiente pendiente;
  final _Buscar buscar;
  final _Bajar bajar;
  final _Aplicar aplicar;
  final _Error ultimoError;

  _Velopack(DynamicLibrary l)
      : nuevaFuente = l.lookupFunction<Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Bool), _NuevaFuente>('vpkc_new_source_github'),
        nuevoGestor = l.lookupFunction<Bool Function(Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Void>>), _NuevoGestor>('vpkc_new_update_manager_with_source'),
        versionActual = l.lookupFunction<Size Function(Pointer<Void>, Pointer<Utf8>, Size), _Version>('vpkc_get_current_version'),
        pendiente = l.lookupFunction<Bool Function(Pointer<Void>, Pointer<Pointer<Pointer<Utf8>>>), _Pendiente>('vpkc_update_pending_restart'),
        buscar = l.lookupFunction<Int8 Function(Pointer<Void>, Pointer<Pointer<Pointer<Pointer<Utf8>>>>), _Buscar>('vpkc_check_for_updates'),
        bajar = l.lookupFunction<Bool Function(Pointer<Void>, Pointer<Pointer<Pointer<Utf8>>>, Pointer<Void>, Pointer<Void>), _Bajar>('vpkc_download_updates'),
        aplicar = l.lookupFunction<Bool Function(Pointer<Void>, Pointer<Pointer<Utf8>>, Bool, Bool, Pointer<Pointer<Utf8>>, Size), _Aplicar>('vpkc_wait_exit_then_apply_updates'),
        ultimoError = l.lookupFunction<Size Function(Pointer<Utf8>, Size), _Error>('vpkc_get_last_error');
}

/// Mensajes: 'buscar' (busca y, si hay, descarga) · 'aplicar' (cierra y aplica; la app tiene que salir).
Future<(Stream<EstadoAct>, SendPort)> iniciarActualizador() async {
  final entrada = ReceivePort();
  final dll = '${File(Platform.resolvedExecutable).parent.path}\\velopack_libc_win_x64_msvc.dll';
  await Isolate.spawn(_principal, (entrada.sendPort, dll, Platform.environment['MONITOR_ACTUALIZAR_DESDE']), debugName: 'actualizador');
  final c = StreamController<EstadoAct>.broadcast();
  final control = Completer<SendPort>();
  entrada.listen((m) {
    if (m is SendPort) {
      control.complete(m);
    } else if (m is List) {
      c.add(EstadoAct(m[0] as String, version: m[1] as String?, detalle: m[2] as String?));
    }
  });
  return (c.stream, await control.future);
}

void _principal((SendPort, String, String?) args) {
  final (salida, dll, desde) = args;
  final comandos = ReceivePort();
  salida.send(comandos.sendPort);
  void enviar(String fase, [String? version, String? detalle]) => salida.send([fase, version, detalle]);

  // Fuera de una instalación de Velopack (desarrollo) no hay nada que actualizar.
  if (!File(dll).existsSync()) {
    enviar('no-instalada', null, 'Falta velopack_libc: la app no fue instalada con el instalador.');
    comandos.listen((_) {});
    return;
  }
  final v = _Velopack(DynamicLibrary.open(dll));
  String error() {
    final b = calloc<Uint8>(1024).cast<Utf8>();
    try {
      v.ultimoError(b, 1024);
      return b.toDartString();
    } finally {
      calloc.free(b);
    }
  }

  // Fuente: los Releases públicos del repo, o una carpeta local (MONITOR_ACTUALIZAR_DESDE) para probar.
  final pGestor = calloc<Pointer<Void>>();
  bool ok;
  if (desde != null) {
    final ruta = desde.toNativeUtf8();
    final fuente = DynamicLibrary.open(dll).lookupFunction<Pointer<Void> Function(Pointer<Utf8>), Pointer<Void> Function(Pointer<Utf8>)>('vpkc_new_source_file')(ruta);
    ok = v.nuevoGestor(fuente, nullptr, nullptr, pGestor);
  } else {
    final fuente = v.nuevaFuente(repoActualizaciones.toNativeUtf8(), nullptr, false);
    ok = fuente != nullptr && v.nuevoGestor(fuente, nullptr, nullptr, pGestor);
  }
  if (!ok) {
    enviar('no-instalada', null, error());
    comandos.listen((_) {});
    return;
  }
  final gestor = pGestor.value;
  final buf = calloc<Uint8>(64).cast<Utf8>();
  v.versionActual(gestor, buf, 64);
  final actual = buf.toDartString();

  Pointer<Pointer<Utf8>> listo = nullptr; // asset descargado, pendiente de aplicar
  String? versionLista;
  final pAsset = calloc<Pointer<Pointer<Utf8>>>();
  if (v.pendiente(gestor, pAsset)) {
    listo = pAsset.value;
    versionLista = listo[1].toDartString(); // vpkc_asset_t: PackageId, Version, ...
    enviar('lista', versionLista);
  } else {
    enviar('inactivo', actual);
  }

  comandos.listen((m) {
    if (m == 'buscar') {
      if (listo != nullptr) return enviar('lista', versionLista);
      enviar('buscando', actual);
      final pInfo = calloc<Pointer<Pointer<Pointer<Utf8>>>>();
      try {
        final r = v.buscar(gestor, pInfo);
        if (r == 1 || r == 2) return enviar('al-dia', actual); // sin novedades / no hay releases
        if (r != 0) return enviar('error', actual, error());
        final info = pInfo.value; // vpkc_update_info_t: TargetFullRelease, ...
        final destino = info[0];
        final version = destino[1].toDartString();
        enviar('descargando', version);
        if (!v.bajar(gestor, info, nullptr, nullptr)) return enviar('error', actual, error());
        listo = destino;
        versionLista = version;
        enviar('lista', version);
      } finally {
        calloc.free(pInfo);
      }
    } else if (m == 'aplicar' && listo != nullptr) {
      enviar('aplicando', versionLista);
      // El actualizador espera a que la app salga, aplica en silencio y la vuelve a abrir.
      if (v.aplicar(gestor, listo, true, true, nullptr, 0)) {
        enviar('salir', versionLista);
      } else {
        enviar('error', actual, error());
      }
    }
  });
}
