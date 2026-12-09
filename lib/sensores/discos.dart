// Discos físicos por IOCTL con handles de acceso 0 (sin admin, nunca se lee ni escribe el contenido del disco).
// Desplazamientos verificados con tool/offsets.ps1:
// STORAGE_DEVICE_NUMBER sizeof 12: DeviceNumber 4. STORAGE_PROPERTY_QUERY sizeof 12: QueryType 4, AdditionalParameters 8.
// STORAGE_DEVICE_DESCRIPTOR sizeof 40: VendorIdOffset 12, ProductIdOffset 16, BusType 28.
// STORAGE_PROTOCOL_SPECIFIC_DATA sizeof 40 (dentro de la consulta a +8): DataType 4, RequestValue 8, SubValue 12, DataOffset 16, DataLength 20.
// STORAGE_PROTOCOL_DATA_DESCRIPTOR sizeof 48: ProtocolSpecificData 8.
// STORAGE_TEMPERATURE_DATA_DESCRIPTOR: InfoCount 12, TemperatureInfo 24 (Temperature +2).
// StorageDeviceSeekPenaltyProperty 7; DEVICE_SEEK_PENALTY_DESCRIPTOR sizeof 12: IncursSeekPenalty 8.
// DISK_PERFORMANCE sizeof 88: BytesRead 0, BytesWritten 8, ReadTime 16, WriteTime 24, IdleTime 32, ReadCount 40,
// WriteCount 44, QueueDepth 48, QueryTime 56.
import 'dart:typed_data';

import '../nativo.dart' show unidadesFijas;
import 'dispositivos.dart';

const _ioctlNumero = 0x2D1080, _ioctlConsulta = 0x2D1400, _ioctlRendimiento = 0x70020;
const _propDispositivo = 0, _propSeek = 7, _propProtocolo = 50, _propTemperatura = 52;

/// Períodos de lectura (investigación 11): el health log cambia lento, la temperatura más rápido.
const saludCada = Duration(seconds: 30);
const tempCada = Duration(seconds: 4);

/// Una salud que falla durante este tiempo deja de mostrarse (dos períodos).
const saludVigencia = Duration(seconds: 60);

/// La asignación letra → disco se vuelve a resolver cada tanto (cambian con discos externos o volúmenes nuevos).
const letrasCada = Duration(minutes: 10);

/// Una letra nueva que no se pudo resolver se reintenta con esta pausa (no en cada tick).
const letraNuevaCada = Duration(seconds: 30);

class SaludNvme {
  /// Null si el controlador informa 0 K (sin dato).
  final double? tempC;
  final int avisoCritico, reservaPct, reservaUmbral, usadoPct, horas, erroresMedio;
  final double leidoGB, escritoGB;
  const SaludNvme({
    this.tempC,
    required this.avisoCritico,
    required this.reservaPct,
    required this.reservaUmbral,
    required this.usadoPct,
    required this.horas,
    required this.erroresMedio,
    required this.leidoGB,
    required this.escritoGB,
  });

  /// Reserva bajo el umbral, fiabilidad degradada o medio en sólo lectura.
  bool get fallo => avisoCritico & 0x0D != 0;

  /// Temperatura fuera de rango o respaldo volátil fallado.
  bool get adv => avisoCritico & 0x12 != 0;
}

SaludNvme parsearSaludNvme(Uint8List log512) {
  final b = ByteData.sublistView(log512);
  // Unidades de datos de 512 000 bytes; se usa la parte baja de 64 bits (suficiente para petabytes).
  double gb(int off) => b.getUint64(off, Endian.little) * 512000 / 1e9;
  return SaludNvme(
    tempC: b.getUint16(1, Endian.little) == 0 ? null : b.getUint16(1, Endian.little) - 273.15,
    avisoCritico: b.getUint8(0),
    reservaPct: b.getUint8(3),
    reservaUmbral: b.getUint8(4),
    usadoPct: b.getUint8(5),
    leidoGB: gb(32),
    escritoGB: gb(48),
    horas: b.getUint64(128, Endian.little),
    erroresMedio: b.getUint64(160, Endian.little),
  );
}

class ContadoresDisco {
  final int bytesLeidos, bytesEscritos, tLectura, tEscritura, tOcioso, lecturas, escrituras, cola, tConsulta;
  const ContadoresDisco({
    required this.bytesLeidos,
    required this.bytesEscritos,
    required this.tLectura,
    required this.tEscritura,
    required this.tOcioso,
    required this.lecturas,
    required this.escrituras,
    required this.cola,
    required this.tConsulta,
  });
}

ContadoresDisco parsearDiskPerformance(Uint8List b88) {
  final b = ByteData.sublistView(b88);
  return ContadoresDisco(
    bytesLeidos: b.getInt64(0, Endian.little),
    bytesEscritos: b.getInt64(8, Endian.little),
    tLectura: b.getInt64(16, Endian.little),
    tEscritura: b.getInt64(24, Endian.little),
    tOcioso: b.getInt64(32, Endian.little),
    lecturas: b.getUint32(40, Endian.little),
    escrituras: b.getUint32(44, Endian.little),
    cola: b.getUint32(48, Endian.little),
    tConsulta: b.getInt64(56, Endian.little),
  );
}

class RendimientoDisco {
  final double activoPct, latenciaMs, leidoBps, escritoBps, iops;
  final int cola;
  const RendimientoDisco({required this.activoPct, required this.latenciaMs, required this.leidoBps, required this.escritoBps, required this.iops, required this.cola});
}

/// Tiempos en unidades de 100 ns (investigación 03). Null si no transcurrió tiempo entre las lecturas.
RendimientoDisco? derivarRendimiento(ContadoresDisco a, ContadoresDisco b) {
  final dt = b.tConsulta - a.tConsulta;
  if (dt <= 0) return null;
  final seg = dt * 1e-7;
  // ReadCount y WriteCount son de 32 bits: la resta se hace módulo 2^32.
  final ops = ((b.lecturas - a.lecturas) & 0xFFFFFFFF) + ((b.escrituras - a.escrituras) & 0xFFFFFFFF);
  final tiempoOps = (b.tLectura - a.tLectura) + (b.tEscritura - a.tEscritura);
  final activo = (1 - (b.tOcioso - a.tOcioso) / dt) * 100;
  return RendimientoDisco(
    activoPct: activo.clamp(0.0, 100.0).toDouble(),
    latenciaMs: ops <= 0 ? 0 : tiempoOps / ops / 1e4,
    leidoBps: (b.bytesLeidos - a.bytesLeidos) / seg,
    escritoBps: (b.bytesEscritos - a.bytesEscritos) / seg,
    iops: ops / seg,
    cola: b.cola,
  );
}

class DiscoFisico {
  final int numero;
  final String modelo, bus;
  final List<String> letras;
  final SaludNvme? salud;
  final RendimientoDisco? rend;
  final double? tempC;
  const DiscoFisico({required this.numero, required this.modelo, required this.bus, required this.letras, this.salud, this.rend, this.tempC});
}

String _nombreBus(int t) => switch (t) { 17 => 'nvme', 11 => 'sata', 8 => 'raid', 7 => 'usb', _ => 'otro' };

class _EstadoDisco {
  String modelo = '';
  String bus = 'otro';
  SaludNvme? salud;
  DateTime? saludEn, saludOkEn;
  double? tempC;
  DateTime? tempEn;

  /// Sin partes móviles (DEVICE_SEEK_PENALTY_DESCRIPTOR.IncursSeekPenalty == false); null si no se sabe.
  bool? sinPartesMoviles;
  ContadoresDisco? previo;
  RendimientoDisco? rend;
}

class LectorDiscos {
  /// Ticks seguidos sin aparecer tras los que se descarta el estado de un disco (p. ej. un USB que se quitó).
  static const ticksParaOlvidar = 3;
  final Dispositivos io;
  final List<String> Function() letras;
  final _letraDisco = <String, int>{};
  final _discos = <int, _EstadoDisco>{};
  final _faltas = <int, int>{};
  final _letraFallida = <String, DateTime>{};
  DateTime? _letrasEn;

  LectorDiscos({this.io = const DispositivosWin(), this.letras = unidadesFijas});

  /// Discos físicos con estado guardado (para pruebas).
  int get estados => _discos.length;

  /// Lee cada disco físico que tiene alguna letra fija. Un error en un dato lo deja en null y sigue con el resto.
  /// [unidades]: las letras fijas ya pedidas en este tick (si no, se piden con [letras]).
  List<DiscoFisico> leer(DateTime ahora, {List<String>? unidades}) {
    final renovar = _letrasEn == null || ahora.difference(_letrasEn!) >= letrasCada;
    if (renovar) _letrasEn = ahora;
    final actuales = unidades ?? letras();
    // Una unidad que ya no está (un USB que se quitó) se olvida.
    _letraDisco.removeWhere((l, _) => !actuales.contains(l));
    _letraFallida.removeWhere((l, _) => !actuales.contains(l));
    final porDisco = <int, List<String>>{};
    for (final l in actuales) {
      var n = _letraDisco[l];
      // Al renovar, si la consulta falla se conserva la asignación anterior (el disco no desaparece) y se vuelve a
      // intentar en la próxima renovación. Una letra nueva que no se resuelve se reintenta cada [letraNuevaCada].
      final fallo = _letraFallida[l];
      if (renovar || (n == null && (fallo == null || ahora.difference(fallo) >= letraNuevaCada))) {
        final nuevo = _numeroDe(l);
        if (nuevo != null) {
          n = _letraDisco[l] = nuevo;
          _letraFallida.remove(l);
        } else if (n == null) {
          _letraFallida[l] = ahora;
        }
      }
      if (n != null) porDisco.putIfAbsent(n, () => []).add(l);
    }
    for (final n in _discos.keys.where((n) => !porDisco.containsKey(n)).toList()) {
      final f = _faltas[n] = (_faltas[n] ?? 0) + 1;
      if (f >= ticksParaOlvidar) {
        _discos.remove(n);
        _faltas.remove(n);
      }
    }
    final out = <DiscoFisico>[];
    for (final n in porDisco.keys.toList()..sort()) {
      _faltas.remove(n);
      final e = _discos.putIfAbsent(n, _EstadoDisco.new);
      _actualizar(n, e, ahora);
      out.add(DiscoFisico(numero: n, modelo: e.modelo, bus: e.bus, letras: porDisco[n]!, salud: e.salud, rend: e.rend, tempC: e.tempC));
    }
    return out;
  }

  int? _numeroDe(String letra) {
    final h = io.abrir('\\\\.\\$letra:');
    if (h == -1) return null;
    try {
      final r = io.ioctl(h, _ioctlNumero, Uint8List(0), 12);
      if (r == null || r.length < 12) return null;
      return ByteData.sublistView(r).getUint32(4, Endian.little);
    } catch (_) {
      return null;
    } finally {
      io.cerrar(h);
    }
  }

  Uint8List _consulta(int propiedad, [List<int> extra = const []]) {
    final b = Uint8List(12 + extra.length);
    ByteData.sublistView(b).setUint32(0, propiedad, Endian.little);
    b.setAll(12, extra);
    return b;
  }

  void _actualizar(int n, _EstadoDisco e, DateTime ahora) {
    final h = io.abrir('\\\\.\\PhysicalDrive$n');
    if (h == -1) {
      e.rend = null;
      e.previo = null;
      return;
    }
    try {
      if (e.modelo.isEmpty) _identificar(h, e);
      if (e.bus == 'nvme' && (e.saludEn == null || ahora.difference(e.saludEn!) >= saludCada)) {
        e.saludEn = ahora;
        final s = _saludNvme(h);
        if (s != null) {
          e.salud = s;
          e.saludOkEn = ahora;
        } else if (e.saludOkEn == null || ahora.difference(e.saludOkEn!) >= saludVigencia) {
          e.salud = null;
        }
      }
      // La temperatura cada 4 s podría no dejar dormir a un disco rotativo: en SATA, sólo sin partes móviles (SSD).
      final conTemp = e.bus == 'nvme' || (e.bus == 'sata' && e.sinPartesMoviles == true);
      if (conTemp && (e.tempEn == null || ahora.difference(e.tempEn!) >= tempCada)) {
        e.tempEn = ahora;
        e.tempC = _temperatura(h);
      }
      final cont = _contadores(h);
      e.rend = (e.previo != null && cont != null) ? derivarRendimiento(e.previo!, cont) : null;
      e.previo = cont;
    } finally {
      io.cerrar(h);
    }
  }

  void _identificar(int h, _EstadoDisco e) {
    try {
      final r = io.ioctl(h, _ioctlConsulta, _consulta(_propDispositivo), 1024);
      if (r == null || r.length < 40) return;
      final b = ByteData.sublistView(r);
      String texto(int off) {
        if (off <= 0 || off >= r.length) return '';
        var fin = off;
        while (fin < r.length && r[fin] != 0) {
          fin++;
        }
        return String.fromCharCodes(r.sublist(off, fin)).trim();
      }

      final m = '${texto(b.getUint32(12, Endian.little))} ${texto(b.getUint32(16, Endian.little))}'.trim();
      e.modelo = m.isEmpty ? 'Disco' : m;
      e.bus = _nombreBus(b.getUint32(28, Endian.little));
      if (e.bus == 'sata') e.sinPartesMoviles = _sinPartesMoviles(h);
    } catch (_) {}
  }

  /// StorageDeviceSeekPenaltyProperty: DEVICE_SEEK_PENALTY_DESCRIPTOR (Version, Size, IncursSeekPenalty en +8). null
  /// si la consulta falla.
  bool? _sinPartesMoviles(int h) {
    try {
      final r = io.ioctl(h, _ioctlConsulta, _consulta(_propSeek), 12);
      if (r == null || r.length < 9) return null;
      return r[8] == 0;
    } catch (_) {
      return null;
    }
  }

  SaludNvme? _saludNvme(int h) {
    try {
      // STORAGE_PROPERTY_QUERY (8) + STORAGE_PROTOCOL_SPECIFIC_DATA (40): ProtocolTypeNvme 3, NVMeDataTypeLogPage 2,
      // página 2 (SMART / health), sin subvalor, datos a +40 bytes de la estructura, 512 bytes.
      final q = Uint8List(48);
      final b = ByteData.sublistView(q);
      b.setUint32(0, _propProtocolo, Endian.little);
      b.setUint32(8, 3, Endian.little);
      b.setUint32(12, 2, Endian.little);
      b.setUint32(16, 2, Endian.little);
      b.setUint32(24, 40, Endian.little);
      b.setUint32(28, 512, Endian.little);
      final r = io.ioctl(h, _ioctlConsulta, q, 48 + 512);
      if (r == null || r.length < 48) return null;
      final off = 8 + ByteData.sublistView(r).getUint32(8 + 16, Endian.little);
      if (off + 512 > r.length) return null;
      return parsearSaludNvme(Uint8List.sublistView(r, off, off + 512));
    } catch (_) {
      return null;
    }
  }

  double? _temperatura(int h) {
    try {
      final r = io.ioctl(h, _ioctlConsulta, _consulta(_propTemperatura), 64);
      if (r == null || r.length < 28) return null;
      final b = ByteData.sublistView(r);
      if (b.getUint16(12, Endian.little) < 1) return null;
      final t = b.getInt16(26, Endian.little);
      return t == 0 ? null : t.toDouble(); // 0 °C se toma como «sin dato»
    } catch (_) {
      return null;
    }
  }

  ContadoresDisco? _contadores(int h) {
    try {
      final r = io.ioctl(h, _ioctlRendimiento, Uint8List(0), 88);
      if (r == null || r.length < 64) return null;
      return parsearDiskPerformance(r.length >= 88 ? r : (Uint8List(88)..setAll(0, r)));
    } catch (_) {
      return null;
    }
  }
}
