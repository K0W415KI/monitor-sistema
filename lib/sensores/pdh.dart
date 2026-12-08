// Contadores de rendimiento de Windows (PDH) con nombres en inglés: funcionan igual con Windows en cualquier idioma.
// Corre en el isolate del lector. Los buffers se reservan una vez por consulta (sin basura por tick).
import 'dart:ffi';

import 'package:ffi/ffi.dart';

abstract interface class FuentePdh {
  /// Toma una muestra. Los contadores de tasa o porcentaje (por segundo, % de uso) necesitan dos llamadas separadas
  /// por un intervalo antes de devolver valores: tras la primera, `valor` e `instancias` no tienen datos válidos.
  void recolectar();

  /// Valor de un contador de una sola instancia; null si no existe o su estado no es válido.
  double? valor(String ruta);

  /// Valores por instancia de una ruta con comodín `(*)`; vacío si no existe.
  Map<String, double> instancias(String rutaComodin);
  void cerrar();
}

abstract final class RutasPdh {
  static const perf = r'\Processor Information(_Total)\% Processor Performance';
  static const frecuencia = r'\Processor Information(_Total)\Processor Frequency';
  static const limite = r'\Processor Information(_Total)\% Performance Limit';
  static const flags = r'\Processor Information(_Total)\Performance Limit Flags';
  static const cola = r'\System\Processor Queue Length';
  static const paginasLeidas = r'\Memory\Page Reads/sec';
  static const transicion = r'\Memory\Transition Faults/sec';
  static const energia = r'\Energy Meter(*)\Power';
  static const zonas = r'\Thermal Zone Information(*)\Temperature';
  static const todas = [perf, frecuencia, limite, flags, cola, paginasLeidas, transicion, energia, zonas];
}

final _pdh = DynamicLibrary.open('pdh.dll');

final _openQuery = _pdh.lookupFunction<Int32 Function(Pointer<Utf16>, IntPtr, Pointer<IntPtr>), int Function(Pointer<Utf16>, int, Pointer<IntPtr>)>('PdhOpenQueryW');
final _addEnglishCounter = _pdh.lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>, IntPtr, Pointer<IntPtr>), int Function(int, Pointer<Utf16>, int, Pointer<IntPtr>)>(
    'PdhAddEnglishCounterW');
final _collectQueryData = _pdh.lookupFunction<Int32 Function(IntPtr), int Function(int)>('PdhCollectQueryData');
final _getFormattedCounterValue = _pdh.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Uint32>, Pointer<Uint8>), int Function(int, int, Pointer<Uint32>, Pointer<Uint8>)>(
    'PdhGetFormattedCounterValue');
final _getFormattedCounterArray = _pdh.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>),
    int Function(int, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>)>('PdhGetFormattedCounterArrayW');
final _closeQuery = _pdh.lookupFunction<Int32 Function(IntPtr), int Function(int)>('PdhCloseQuery');

const _fmtDouble = 0x200, _fmtNoCap100 = 0x8000, _formato = _fmtDouble | _fmtNoCap100;
const _moreData = 0x800007D2; // PDH_MORE_DATA (como Int32 es negativo; se compara con máscara)

/// PDH_CSTATUS_VALID_DATA (0) y PDH_CSTATUS_NEW_DATA (1) indican datos utilizables; el resto
/// (p. ej. PDH_CSTATUS_INVALID_DATA) es un error. Ver la documentación de PDH_FMT_COUNTERVALUE (CStatus).
const pdhDatosValidos = 0, pdhDatosNuevos = 1;

bool estadoPdhValido(int cStatus) => cStatus == pdhDatosValidos || cStatus == pdhDatosNuevos;

// Desplazamientos verificados con tool/offsets.ps1 (SDK de Windows):
// PDH_FMT_COUNTERVALUE = { DWORD CStatus @0; union { double @8 } }  sizeof 16
// PDH_FMT_COUNTERVALUE_ITEM_W = { LPWSTR szName @0; PDH_FMT_COUNTERVALUE FmtValue @8 }  sizeof 24
// offsetof(PDH_FMT_COUNTERVALUE_ITEM_W, FmtValue.doubleValue) = 16 (lo imprime tool/offsets.ps1; _offItemValor debe valer eso).
const _offEstado = 0, _offValor = 8, _tamItem = 24, _offItemNombre = 0, _offItemEstado = 8, _offItemValor = 16;

class Pdh implements FuentePdh {
  int _consulta = 0;
  bool _cerrado = false;
  final _contadores = <String, int>{};
  final Pointer<Uint8> _valor = calloc<Uint8>(16);
  final Pointer<Uint32> _tipo = calloc<Uint32>();
  final Pointer<Uint32> _tam = calloc<Uint32>();
  final Pointer<Uint32> _cant = calloc<Uint32>();
  final Pointer<IntPtr> _tmp = calloc<IntPtr>();
  Pointer<Uint8> _arreglo = calloc<Uint8>(2048);
  int _capArreglo = 2048;

  Pdh(List<String> rutas) {
    if (_openQuery(nullptr, 0, _tmp) != 0) return;
    _consulta = _tmp.value;
    for (final r in rutas) {
      final p = r.toNativeUtf16();
      try {
        if (_addEnglishCounter(_consulta, p, 0, _tmp) == 0) _contadores[r] = _tmp.value;
      } finally {
        calloc.free(p);
      }
    }
  }

  @override
  void recolectar() {
    if (!_cerrado && _consulta != 0) _collectQueryData(_consulta);
  }

  @override
  double? valor(String ruta) {
    final c = _cerrado ? null : _contadores[ruta];
    if (c == null) return null;
    if (_getFormattedCounterValue(c, _formato, _tipo, _valor) != 0) return null;
    if (!estadoPdhValido((_valor + _offEstado).cast<Uint32>().value)) return null;
    return (_valor + _offValor).cast<Double>().value;
  }

  @override
  Map<String, double> instancias(String rutaComodin) {
    final c = _cerrado ? null : _contadores[rutaComodin];
    if (c == null) return const {};
    _tam.value = 0;
    _cant.value = 0;
    var st = _getFormattedCounterArray(c, _formato, _tam, _cant, nullptr);
    if (st & 0xFFFFFFFF != _moreData) return const {};
    if (_tam.value > _capArreglo) {
      calloc.free(_arreglo);
      _capArreglo = _tam.value * 2;
      _arreglo = calloc<Uint8>(_capArreglo);
    }
    st = _getFormattedCounterArray(c, _formato, _tam, _cant, _arreglo);
    if (st != 0) return const {};
    final out = <String, double>{};
    for (var i = 0; i < _cant.value; i++) {
      final item = _arreglo + i * _tamItem;
      if (!estadoPdhValido((item + _offItemEstado).cast<Uint32>().value)) continue;
      final nombre = (item + _offItemNombre).cast<Pointer<Utf16>>().value.toDartString();
      out[nombre] = (item + _offItemValor).cast<Double>().value;
    }
    return out;
  }

  @override
  void cerrar() {
    if (_cerrado) return;
    _cerrado = true;
    if (_consulta != 0) _closeQuery(_consulta);
    _consulta = 0;
    _contadores.clear();
    for (final p in [_valor, _tipo, _tam, _cant, _tmp, _arreglo]) {
      calloc.free(p);
    }
  }
}

class LecturaPdh {
  final double? perfPct, mhzBase, limiteRendPct, cola, paginasLeidasSeg, fallosTransicionSeg, potenciaCpuW, zonaTermicaC;
  final int? limiteFlags;
  const LecturaPdh({
    this.perfPct,
    this.mhzBase,
    this.limiteRendPct,
    this.cola,
    this.paginasLeidasSeg,
    this.fallosTransicionSeg,
    this.potenciaCpuW,
    this.zonaTermicaC,
    this.limiteFlags,
  });

  double? get mhzEfectivo => perfPct == null || mhzBase == null ? null : mhzBase! * perfPct! / 100;
}

LecturaPdh leerPdh(FuentePdh f) {
  double? potencia;
  for (final e in f.instancias(RutasPdh.energia).entries) {
    if (e.key.contains('PKG')) {
      potencia = e.value / 1000; // mW -> W [NV]: confirmado en la tarea 1, paso 5
      break;
    }
  }
  double? zona;
  for (final k in f.instancias(RutasPdh.zonas).values) {
    final c = k - 273.15;
    if (k <= 0 || c <= 0) continue;
    if (zona == null || c > zona) zona = c;
  }
  return LecturaPdh(
    perfPct: f.valor(RutasPdh.perf),
    mhzBase: f.valor(RutasPdh.frecuencia),
    limiteRendPct: f.valor(RutasPdh.limite),
    limiteFlags: _aEntero(f.valor(RutasPdh.flags)),
    cola: f.valor(RutasPdh.cola),
    paginasLeidasSeg: f.valor(RutasPdh.paginasLeidas),
    fallosTransicionSeg: f.valor(RutasPdh.transicion),
    potenciaCpuW: potencia,
    zonaTermicaC: zona,
  );
}

int? _aEntero(double? v) => v == null || !v.isFinite ? null : v.round();
