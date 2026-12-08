import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/sensores/discos.dart';
import 'package:monitor_sistema/sensores/dispositivos.dart';

Uint8List _log({int tempK = 300, int reserva = 100, int umbral = 10, int usado = 0, int escritas = 0, int leidas = 0, int aviso = 0, int horas = 0, int errores = 0}) {
  final b = ByteData(512);
  b.setUint8(0, aviso);
  b.setUint16(1, tempK, Endian.little);
  b.setUint8(3, reserva);
  b.setUint8(4, umbral);
  b.setUint8(5, usado);
  b.setUint64(32, leidas, Endian.little);
  b.setUint64(48, escritas, Endian.little);
  b.setUint64(128, horas, Endian.little);
  b.setUint64(160, errores, Endian.little);
  return b.buffer.asUint8List();
}

Uint8List _bytesCont(int bytesLeidos, int tLectura, int tOcioso, int lecturas, int tConsulta,
    {int bytesEscritos = 0, int tEscritura = 0, int escrituras = 0, int cola = 0}) {
  final b = ByteData(88);
  b.setInt64(0, bytesLeidos, Endian.little);
  b.setInt64(8, bytesEscritos, Endian.little);
  b.setInt64(16, tLectura, Endian.little);
  b.setInt64(24, tEscritura, Endian.little);
  b.setInt64(32, tOcioso, Endian.little);
  b.setUint32(40, lecturas, Endian.little);
  b.setUint32(44, escrituras, Endian.little);
  b.setUint32(48, cola, Endian.little);
  b.setInt64(56, tConsulta, Endian.little);
  return b.buffer.asUint8List();
}

ContadoresDisco _cont({num ocioso = 0, num consulta = 0, num lectura = 0, int lecturas = 0, int bytesLeidos = 0}) =>
    parsearDiskPerformance(_bytesCont(bytesLeidos, lectura.toInt(), ocioso.toInt(), lecturas, consulta.toInt()));

Uint8List _u32(List<int> v) {
  final b = ByteData(v.length * 4);
  for (var i = 0; i < v.length; i++) {
    b.setUint32(i * 4, v[i], Endian.little);
  }
  return b.buffer.asUint8List();
}

class _FalsoIo implements Dispositivos {
  final int discos;
  final Set<int> fallaNvmeEn;
  final Map<int, int> bus;
  final _rutas = <int, String>{};
  int _sig = 1;
  _FalsoIo({required this.discos, required this.fallaNvmeEn, required this.bus});

  @override
  int abrir(String ruta, {int acceso = 0}) {
    final h = _sig++;
    _rutas[h] = ruta;
    return h;
  }

  @override
  void cerrar(int h) => _rutas.remove(h);

  // C: está en el disco 0 y D: en el 1.
  int _num(String ruta) => ruta.startsWith(r'\\.\PhysicalDrive') ? int.parse(ruta.substring(17)) : (ruta.endsWith('C:') ? 0 : 1);

  @override
  Uint8List? ioctl(int h, int codigo, Uint8List entrada, int largoSalida) {
    final n = _num(_rutas[h]!);
    switch (codigo) {
      case 0x2D1080:
        return _u32([0x07, n, 1]);
      case 0x70020:
        return _bytesCont(0, 0, 0, 0, 10000000);
      case 0x2D1400:
        final id = ByteData.sublistView(entrada).getUint32(0, Endian.little);
        if (id == 50) {
          if (fallaNvmeEn.contains(n)) return null;
          final r = Uint8List(48 + 512);
          ByteData.sublistView(r).setUint32(8 + 16, 40, Endian.little); // ProtocolDataOffset
          r.setRange(48, 48 + 512, _log(tempK: 318, usado: 3));
          return r;
        }
        if (id == 52) {
          final r = ByteData(40);
          r.setUint16(12, 1, Endian.little); // InfoCount
          r.setInt16(26, 41, Endian.little); // TemperatureInfo[0].Temperature
          return r.buffer.asUint8List();
        }
        final modelo = 'MODELO$n';
        final r = Uint8List(40 + modelo.length + 1);
        final bd = ByteData.sublistView(r);
        bd.setUint32(16, 40, Endian.little); // ProductIdOffset
        bd.setUint32(28, bus[n]!, Endian.little); // BusType
        r.setRange(40, 40 + modelo.length, modelo.codeUnits);
        return r;
    }
    return null;
  }
}

void main() {
  test('NVMe: 318 K, 3 % usado, aviso de temperatura', () {
    final s = parsearSaludNvme(_log(tempK: 318, reserva: 100, umbral: 10, usado: 3, escritas: 2000000, aviso: 0x02));
    expect(s.tempC, closeTo(44.85, 1e-9));
    expect(s.usadoPct, 3);
    expect(s.escritoGB, closeTo(1024, 1e-9));
    expect(s.adv, isTrue);
    expect(s.fallo, isFalse);
  });

  test('NVMe: reserva baja, fiabilidad y sólo lectura son fallo', () {
    expect(parsearSaludNvme(_log(aviso: 0x01)).fallo, isTrue);
    expect(parsearSaludNvme(_log(aviso: 0x04)).fallo, isTrue);
    expect(parsearSaludNvme(_log(aviso: 0x08)).fallo, isTrue);
    expect(parsearSaludNvme(_log(aviso: 0x10)).adv, isTrue);
  });

  test('rendimiento entre dos lecturas', () {
    final r = derivarRendimiento(_cont(ocioso: 0, consulta: 0), _cont(ocioso: 4e6, consulta: 1e7, lectura: 2e5, lecturas: 100, bytesLeidos: 50 << 20))!;
    expect(r.activoPct, closeTo(60, 1e-9));
    expect(r.latenciaMs, closeTo(0.2, 1e-9));
    expect(r.leidoBps, closeTo((50 << 20).toDouble(), 1e-3));
    expect(r.iops, closeTo(100, 1e-9));
  });

  test('rendimiento: sin tiempo transcurrido es null; sin operaciones la latencia es 0', () {
    expect(derivarRendimiento(_cont(consulta: 5), _cont(consulta: 5)), isNull);
    expect(derivarRendimiento(_cont(consulta: 0), _cont(ocioso: 1e7, consulta: 1e7))!.latenciaMs, 0);
  });

  test('disco detrás de VMD: la consulta NVMe falla y sólo ese dato queda null', () {
    final l = LectorDiscos(io: _FalsoIo(discos: 2, fallaNvmeEn: {1}, bus: {0: 17, 1: 8}), letras: () => ['C', 'D']);
    final d = l.leer(DateTime(2026, 12, 8));
    expect(d, hasLength(2));
    expect(d[0].salud, isNotNull);
    expect(d[0].bus, 'nvme');
    expect(d[0].modelo, 'MODELO0');
    expect(d[0].tempC, 41);
    expect(d[1].salud, isNull);
    expect(d[1].bus, 'raid');
    expect(d[1].letras, ['D']);
  });

  test('lector real: C: está en algún disco', () {
    final d = LectorDiscos().leer(DateTime.now());
    expect(d.any((x) => x.letras.contains('C')), isTrue);
  }, tags: ['nativo']);
}
