// Placa de video sin HWiNFO: adaptadores por DXGI, carga y memoria por PDH, reloj y temperatura por D3DKMT.
// Corre en el isolate del lector. Las rutas PDH van en inglés (ver RutasGpu) y las funciones puras se prueban sin hardware.
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'pdh.dart';

abstract final class RutasGpu {
  static const motores = r'\GPU Engine(*)\Utilization Percentage';
  static const dedicada = r'\GPU Adapter Memory(*)\Dedicated Usage';
  static const compartida = r'\GPU Adapter Memory(*)\Shared Usage';
  static const todas = [motores, dedicada, compartida];
}

class GpuLeida {
  final String nombre;
  final bool integrada;
  final double? cargaPct, memUsadaMB, memTotalMB, mhz, tempC, ventiladorRpm;
  const GpuLeida({
    required this.nombre,
    required this.integrada,
    this.cargaPct,
    this.memUsadaMB,
    this.memTotalMB,
    this.mhz,
    this.tempC,
    this.ventiladorRpm,
  });
}

final _reMotor = RegExp(r'luid_0x([0-9a-fA-F]+)_0x([0-9a-fA-F]+)_phys_(\d+)_eng_(\d+)_engtype_(.*)$');

/// `pid_1234_luid_0x00000000_0x0000D1F2_phys_0_eng_3_engtype_3D` -> luid y tipo de motor; null si no calza.
({int luidAlto, int luidBajo, String tipo})? parsearInstanciaMotor(String instancia) {
  final m = _reMotor.firstMatch(instancia);
  if (m == null) return null;
  return (luidAlto: int.parse(m.group(1)!, radix: 16), luidBajo: int.parse(m.group(2)!, radix: 16), tipo: m.group(5)!);
}

/// Carga de un adaptador: máximo, entre sus motores, de la suma de los procesos de cada motor (0..100).
double cargaPorAdaptador(Map<String, double> motores, int luidBajo) {
  final porMotor = <String, double>{};
  for (final e in motores.entries) {
    final m = _reMotor.firstMatch(e.key);
    if (m == null || int.parse(m.group(2)!, radix: 16) != luidBajo) continue;
    final clave = '${m.group(3)}_${m.group(4)}_${m.group(5)}';
    porMotor[clave] = (porMotor[clave] ?? 0) + e.value;
  }
  var max = 0.0;
  for (final v in porMotor.values) {
    if (v > max) max = v;
  }
  return max > 100 ? 100 : max;
}

double? acotarMhz(double mhz, double maxMhz) => maxMhz == 0 || mhz > maxMhz || mhz < 0 ? null : mhz;

// Desplazamientos verificados con tool/offsets.ps1 (SDK 10.0.26100):
// DXGI_ADAPTER_DESC1 sizeof 312: Description@0 (WCHAR[128]), DedicatedVideoMemory@272, SharedSystemMemory@288, AdapterLuid@296, Flags@304.
const _tamDesc1 = 312, _offDedicada = 272, _offCompartida = 288, _offLuid = 296, _offFlags = 304;
const _flagSoftware = 2, _flagRemoto = 1; // se tratan igual: no son placas físicas (p. ej. Microsoft Remote Display Adapter)

({String nombre, int dedicadaMB, int compartidaMB, int luidBajo, bool software}) parsearDxgiDesc1(Uint8List b) {
  final d = ByteData.sublistView(b);
  final unidades = <int>[];
  for (var i = 0; i < 128; i++) {
    final u = d.getUint16(i * 2, Endian.little);
    if (u == 0) break;
    unidades.add(u);
  }
  const mb = 1024 * 1024;
  return (
    nombre: String.fromCharCodes(unidades),
    dedicadaMB: d.getUint64(_offDedicada, Endian.little) ~/ mb,
    compartidaMB: d.getUint64(_offCompartida, Endian.little) ~/ mb,
    luidBajo: d.getUint32(_offLuid, Endian.little),
    software: d.getUint32(_offFlags, Endian.little) & (_flagSoftware | _flagRemoto) != 0,
  );
}

// ---- DXGI por vtable ----
final _dxgi = DynamicLibrary.open('dxgi.dll');
final _crearFabrica = _dxgi.lookupFunction<Int32 Function(Pointer<Uint8>, Pointer<Pointer<Void>>), int Function(Pointer<Uint8>, Pointer<Pointer<Void>>)>('CreateDXGIFactory1');

Pointer<NativeFunction<T>> _vt<T extends Function>(Pointer<Void> obj, int indice) {
  final tabla = obj.cast<Pointer<Pointer<Void>>>().value;
  return tabla[indice].cast<NativeFunction<T>>();
}

int _liberar(Pointer<Void> obj) => _vt<Uint32 Function(Pointer<Void>)>(obj, 2).asFunction<int Function(Pointer<Void>)>()(obj);

/// Adaptador listado por DXGI (sin los de software ni remotos).
class AdaptadorDxgi {
  final String nombre;
  final int dedicadaMB, compartidaMB, luidAlto, luidBajo;
  int hKmt = 0; // 0 sin abrir; -1 falló
  AdaptadorDxgi(this.nombre, this.dedicadaMB, this.compartidaMB, this.luidAlto, this.luidBajo);
  bool get integrada => dedicadaMB < 256;
}

List<AdaptadorDxgi> _enumerarDxgi() {
  final salida = <AdaptadorDxgi>[];
  final iid = calloc<Uint8>(16); // IID_IDXGIFactory1 {770aae78-f26f-4dba-a829-253c83d1b387}
  final fabrica = calloc<Pointer<Void>>();
  final desc = calloc<Uint8>(_tamDesc1);
  final ad = calloc<Pointer<Void>>();
  try {
    const bytes = [0x78, 0xae, 0x0a, 0x77, 0x6f, 0xf2, 0xba, 0x4d, 0xa8, 0x29, 0x25, 0x3c, 0x83, 0xd1, 0xb3, 0x87];
    for (var i = 0; i < 16; i++) {
      iid[i] = bytes[i];
    }
    if (_crearFabrica(iid, fabrica) != 0) return salida;
    final f = fabrica.value;
    try {
    final enumAdapters = _vt<Int32 Function(Pointer<Void>, Uint32, Pointer<Pointer<Void>>)>(f, 12).asFunction<int Function(Pointer<Void>, int, Pointer<Pointer<Void>>)>();
    for (var i = 0; i < 32; i++) {
      if (enumAdapters(f, i, ad) != 0) break; // DXGI_ERROR_NOT_FOUND
      final a = ad.value;
      try {
        final getDesc = _vt<Int32 Function(Pointer<Void>, Pointer<Uint8>)>(a, 10).asFunction<int Function(Pointer<Void>, Pointer<Uint8>)>();
        if (getDesc(a, desc) != 0) continue;
        final bytesDesc = Uint8List.fromList(desc.asTypedList(_tamDesc1));
        final r = parsearDxgiDesc1(bytesDesc);
        if (r.software) continue;
        final alto = ByteData.sublistView(bytesDesc).getInt32(_offLuid + 4, Endian.little);
        salida.add(AdaptadorDxgi(r.nombre, r.dedicadaMB, r.compartidaMB, alto, r.luidBajo));
      } finally {
        _liberar(a);
      }
    }
    } finally {
      _liberar(f);
    }
  } finally {
    calloc.free(iid);
    calloc.free(fabrica);
    calloc.free(desc);
    calloc.free(ad);
  }
  return salida;
}

// ---- D3DKMT (gdi32). Desplazamientos verificados con tool/offsets.ps1 ----
// D3DKMT_OPENADAPTERFROMLUID sizeof 12: AdapterLuid@0 (LUID 8), hAdapter@8
// D3DKMT_QUERYADAPTERINFO sizeof 24: hAdapter@0, Type@4, pPrivateDriverData@8, PrivateDriverDataSize@16
// D3DKMT_NODE_PERFDATA sizeof 56: NodeOrdinal@0, Frequency@8 (Hz), MaxFrequency@16 (Hz)
// D3DKMT_ADAPTER_PERFDATA sizeof 64: FanRPM@48, Power@52, Temperature@56 (décimas de °C)
const _kmtNodePerf = 61, _kmtAdapterPerf = 62;
const _tamNodePerf = 56, _tamAdapterPerf = 64, _tamQuery = 24, _tamOpen = 12;

final _gdi32 = DynamicLibrary.open('gdi32.dll');
final _abrirLuid = _gdi32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('D3DKMTOpenAdapterFromLuid');
final _consultar = _gdi32.lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('D3DKMTQueryAdapterInfo');
final _cerrarKmt = _gdi32.lookupFunction<Int32 Function(Pointer<Uint32>), int Function(Pointer<Uint32>)>('D3DKMTCloseAdapter');

/// Cargas por LUID bajo en una sola pasada sobre las instancias de `GPU Engine`. [cache] guarda el resultado de
/// interpretar cada nombre de instancia (se repiten entre ticks; la expresión regular sobre cientos de nombres cuesta ~1 ms).
Map<int, double> _cargasPorLuid(Map<String, double> motores, Map<String, (int, String)?> cache) {
  if (cache.length > 8192) cache.clear(); // procesos que ya terminaron
  final porMotor = <int, Map<String, double>>{};
  for (final e in motores.entries) {
    final p = cache.putIfAbsent(e.key, () {
      final m = _reMotor.firstMatch(e.key);
      return m == null ? null : (int.parse(m.group(2)!, radix: 16), '${m.group(3)}_${m.group(4)}_${m.group(5)}');
    });
    if (p == null) continue;
    final (luid, clave) = p;
    final d = porMotor.putIfAbsent(luid, () => {});
    d[clave] = (d[clave] ?? 0) + e.value;
  }
  return {
    for (final e in porMotor.entries) e.key: e.value.values.fold<double>(0, (a, b) => a > b ? a : b).clamp(0, 100).toDouble(),
  };
}

final _reAdaptador = RegExp(r'luid_0x[0-9a-fA-F]+_0x([0-9a-fA-F]+)_phys', caseSensitive: false);

int? _luidDeAdaptadorPdh(String instancia) {
  final m = _reAdaptador.firstMatch(instancia);
  return m == null ? null : int.parse(m.group(1)!, radix: 16);
}

class LectorGpu {
  final FuentePdh _pdh;
  final List<AdaptadorDxgi> Function() _enumerar;
  final DateTime Function() _ahora;
  List<AdaptadorDxgi> _adaptadores = const [];
  DateTime? _ultimaEnumeracion;
  final _cargas = <int, double>{};
  final _conDatos = <int>{}; // LUID bajos con alguna instancia PDH (motor, memoria dedicada o compartida)
  final _nombresMotor = <String, (int, String)?>{};
  bool _cerrado = false;
  final Pointer<Uint8> _open = calloc<Uint8>(_tamOpen);
  final Pointer<Uint8> _query = calloc<Uint8>(_tamQuery);
  final Pointer<Uint8> _nodo = calloc<Uint8>(_tamNodePerf);
  final Pointer<Uint8> _adap = calloc<Uint8>(_tamAdapterPerf);
  final Pointer<Uint32> _cierre = calloc<Uint32>();

  /// `enumerar` y `ahora` sólo se reemplazan en pruebas.
  LectorGpu(this._pdh, {List<AdaptadorDxgi> Function()? enumerar, DateTime Function()? ahora})
      : _enumerar = enumerar ?? _enumerarDxgi,
        _ahora = ahora ?? DateTime.now;

  /// Lee todos los adaptadores. El llamador recolecta el PDH antes (se comparte con el resto de los sensores).
  /// Con `completo: false` no relee `GPU Engine` y reutiliza la última carga.
  List<GpuLeida> leer({bool completo = true}) {
    if (_cerrado) return const [];
    final ahora = _ahora();
    // Una enumeración vacía o fallida se reintenta a los 60 s (no en cada tick: DXGI cuesta); la buena se renueva cada
    // 10 minutos.
    final ult = _ultimaEnumeracion;
    if (ult == null || ahora.difference(ult) >= (_adaptadores.isEmpty ? const Duration(seconds: 60) : const Duration(minutes: 10))) {
      _cerrarHandles();
      _adaptadores = _enumerar();
      _ultimaEnumeracion = ahora;
    }
    final dedicada = _pdh.instancias(RutasGpu.dedicada);
    final compartida = _pdh.instancias(RutasGpu.compartida);
    if (completo) {
      final motores = _pdh.instancias(RutasGpu.motores);
      final porLuid = _cargasPorLuid(motores, _nombresMotor);
      _cargas
        ..clear()
        ..addAll(porLuid);
      _conDatos.addAll(porLuid.keys);
    }
    for (final k in [...dedicada.keys, ...compartida.keys]) {
      final l = _luidDeAdaptadorPdh(k);
      if (l != null) _conDatos.add(l);
    }
    const mb = 1024 * 1024;
    // Adaptador espejo: sin ninguna instancia PDH para su LUID y con el nombre de otro que sí las tiene.
    final espejos = <AdaptadorDxgi>{
      for (final a in _adaptadores)
        if (_conDatos.isNotEmpty &&
            !_conDatos.contains(a.luidBajo) &&
            _adaptadores.any((o) => !identical(o, a) && o.nombre == a.nombre && _conDatos.contains(o.luidBajo)))
          a,
    };
    final salida = <GpuLeida>[];
    for (final a in _adaptadores) {
      if (espejos.contains(a)) continue;
      final sufijo = '_0x${a.luidBajo.toRadixString(16).padLeft(8, '0')}_phys_0'.toLowerCase();
      double? buscar(Map<String, double> m) {
        for (final e in m.entries) {
          if (e.key.toLowerCase().endsWith(sufijo)) return e.value / mb;
        }
        return null;
      }

      final usada = a.integrada ? buscar(compartida) : buscar(dedicada);
      final total = a.integrada ? a.compartidaMB : a.dedicadaMB;
      final km = _perfKmt(a);
      salida.add(GpuLeida(
        nombre: a.nombre,
        integrada: a.integrada,
        cargaPct: _cargas[a.luidBajo],
        memUsadaMB: usada,
        memTotalMB: total > 0 ? total.toDouble() : null,
        mhz: km.mhz,
        tempC: km.tempC,
        ventiladorRpm: km.rpm,
      ));
    }
    return salida;
  }
  ({double? mhz, double? tempC, double? rpm}) _perfKmt(AdaptadorDxgi a) {
    const vacio = (mhz: null, tempC: null, rpm: null);
    if (a.hKmt == -1) return vacio;
    if (a.hKmt == 0) {
      _open.asTypedList(_tamOpen).fillRange(0, _tamOpen, 0);
      _open.cast<Uint32>().value = a.luidBajo;
      (_open + 4).cast<Int32>().value = a.luidAlto;
      if (_abrirLuid(_open) != 0) {
        a.hKmt = -1;
        return vacio;
      }
      a.hKmt = (_open + 8).cast<Uint32>().value;
    }
    double? mhz, temp, rpm;
    if (_pedir(a.hKmt, _kmtNodePerf, _nodo, _tamNodePerf)) {
      final hz = (_nodo + 8).cast<Uint64>().value, maxHz = (_nodo + 16).cast<Uint64>().value;
      mhz = hz == 0 ? null : acotarMhz(hz / 1e6, maxHz / 1e6);
    }
    if (_pedir(a.hKmt, _kmtAdapterPerf, _adap, _tamAdapterPerf)) {
      final f = (_adap + 48).cast<Uint32>().value, t = (_adap + 56).cast<Uint32>().value;
      rpm = f == 0 ? null : f.toDouble();
      temp = t == 0 ? null : t / 10;
    }
    return (mhz: mhz, tempC: temp, rpm: rpm);
  }

  bool _pedir(int h, int tipo, Pointer<Uint8> buf, int tam) {
    buf.asTypedList(tam).fillRange(0, tam, 0);
    _query.asTypedList(_tamQuery).fillRange(0, _tamQuery, 0);
    (_query + 0).cast<Uint32>().value = h;
    (_query + 4).cast<Uint32>().value = tipo;
    (_query + 8).cast<IntPtr>().value = buf.address;
    (_query + 16).cast<Uint32>().value = tam;
    return _consultar(_query) == 0;
  }

  void _cerrarHandles() {
    for (final a in _adaptadores) {
      if (a.hKmt > 0) {
        _cierre.value = a.hKmt;
        _cerrarKmt(_cierre);
      }
      a.hKmt = 0;
    }
  }

  void cerrar() {
    if (_cerrado) return;
    _cerrado = true;
    _cerrarHandles();
    for (final p in [_open, _query, _nodo, _adap, _cierre]) {
      calloc.free(p);
    }
  }
}

