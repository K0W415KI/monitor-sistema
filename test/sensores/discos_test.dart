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
  final llamadas = <int, int>{}; // propiedad -> veces consultada
  final _ticks = <int, int>{};
  final Map<int, int> bus;
  final _rutas = <int, String>{};
  int _sig = 1;
  int numeroConsultas = 0;
  bool fallaNumero = false;
  final Set<int> ausentes = {}; // discos físicos que ya no se pueden abrir
  final Set<int> rotativos = {}; // discos con partes móviles (IncursSeekPenalty)
  final Set<int> sinSeek = {}; // la consulta de seek penalty falla
  _FalsoIo({required this.discos, required this.fallaNvmeEn, required this.bus});

  @override
  int abrir(String ruta, {int acceso = 0}) {
    if (ruta.startsWith(r'\\.\PhysicalDrive') &&ausentes.contains(int.parse(ruta.substring(17)))) return -1;
    final h = _sig++;
    _rutas[h] = ruta;
    return h;
  }

  @override
  void cerrar(int h) => _rutas.remove(h);

  int get abiertos => _rutas.length;

  // C: está en el disco 0 y D: en el 1.
  int _num(String ruta) => ruta.startsWith(r'\\.\PhysicalDrive') ? int.parse(ruta.substring(17)) : (ruta.endsWith('C:') ? 0 : 1);

  @override
  Uint8List? ioctl(int h, int codigo, Uint8List entrada, int largoSalida) {
    final n = _num(_rutas[h]!);
    switch (codigo) {
      case 0x2D1080:
        numeroConsultas++;
        if (fallaNumero) return null;
        return _u32([0x07, n, 1]);
      case 0x70020:
        final t = _ticks[n] = (_ticks[n] ?? 0) + 1;
        return _bytesCont(t * 1000, 0, 0, t, t * 10000000);
      case 0x2D1400:
        final id = ByteData.sublistView(entrada).getUint32(0, Endian.little);
        llamadas[id] = (llamadas[id] ?? 0) + 1;
        if (id == 50) {
          if (fallaNvmeEn.contains(n)) return null;
          final r = Uint8List(48 + 512);
          ByteData.sublistView(r).setUint32(8 + 16, 40, Endian.little); // ProtocolDataOffset
          r.setRange(48, 48 + 512, _log(tempK: 318, usado: 3));
          return r;
        }
        if (id == 7) {
          if (sinSeek.contains(n)) return null;
          final r = ByteData(12);
          r.setUint32(4, 12, Endian.little); // Size
          r.setUint8(8, rotativos.contains(n) ? 1 : 0); // IncursSeekPenalty
          return r.buffer.asUint8List();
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
    final io = _FalsoIo(discos: 2, fallaNvmeEn: {1}, bus: {0: 17, 1: 8});
    final l = LectorDiscos(io: io, letras: () => ['C', 'D']);
    final d = l.leer(DateTime(2026, 12, 8));
    expect(d, hasLength(2));
    expect(d[0].salud, isNotNull);
    expect(d[0].bus, 'nvme');
    expect(d[0].modelo, 'MODELO0');
    expect(d[0].tempC, 41);
    expect(d[1].salud, isNull);
    expect(d[1].bus, 'raid');
    expect(d[1].letras, ['D']);
    expect(io.abiertos, 0);
  });

  test('bus nvme con la consulta de protocolo fallando: sólo salud queda null, rend y temperatura siguen', () {
    final io = _FalsoIo(discos: 1, fallaNvmeEn: {0}, bus: {0: 17});
    final l = LectorDiscos(io: io, letras: () => ['C']);
    l.leer(DateTime(2026, 12, 8, 10, 0, 0));
    final d = l.leer(DateTime(2026, 12, 8, 10, 0, 5)).single;
    expect(d.bus, 'nvme');
    expect(d.salud, isNull);
    expect(d.rend, isNotNull);
    expect(d.tempC, 41);
    expect(io.abiertos, 0);
  });

  test('SATA rotativo: nunca se consulta la temperatura (no lo despierta); SATA SSD sí', () {
    final io = _FalsoIo(discos: 2, fallaNvmeEn: {}, bus: {0: 11, 1: 11})..rotativos.add(0);
    final l = LectorDiscos(io: io, letras: () => ['C', 'D']);
    final t0 = DateTime(2026, 12, 8, 10);
    for (var i = 0; i < 5; i++) {
      final d = l.leer(t0.add(Duration(seconds: 5 * i)));
      expect(d.firstWhere((x) => x.numero == 0).tempC, isNull);
      expect(d.firstWhere((x) => x.numero == 1).tempC, 41);
    }
    expect(io.llamadas[52], 5, reason: 'sólo el SSD');
    expect(io.llamadas[7], 2, reason: 'el seek penalty se consulta una vez por disco');
    // Sin saber si tiene partes móviles, tampoco se consulta.
    final io2 = _FalsoIo(discos: 1, fallaNvmeEn: {}, bus: {0: 11})..sinSeek.add(0);
    expect(LectorDiscos(io: io2, letras: () => ['C']).leer(t0).single.tempC, isNull);
    expect(io2.llamadas[52], isNull);
  });

  test('con las letras ya pedidas en el tick no vuelve a pedirlas', () {
    var pedidas = 0;
    final io = _FalsoIo(discos: 1, fallaNvmeEn: {}, bus: {0: 17});
    final l = LectorDiscos(io: io, letras: () {
      pedidas++;
      return ['C'];
    });
    expect(l.leer(DateTime(2026, 12, 8, 10), unidades: const ['C']).single.letras, ['C']);
    expect(pedidas, 0);
  });

  test('cadencia: dos ticks dentro de 4 s no repiten las consultas 50 y 52', () {
    final io = _FalsoIo(discos: 1, fallaNvmeEn: {}, bus: {0: 17});
    final l = LectorDiscos(io: io, letras: () => ['C']);
    final t0 = DateTime(2026, 12, 8, 10);
    l.leer(t0);
    l.leer(t0.add(const Duration(seconds: 2)));
    expect(io.llamadas[50], 1);
    expect(io.llamadas[52], 1);
    l.leer(t0.add(const Duration(seconds: 5)));
    expect(io.llamadas[50], 1);
    expect(io.llamadas[52], 2);
    l.leer(t0.add(const Duration(seconds: 31)));
    expect(io.llamadas[50], 2);
    expect(io.llamadas[0], 1, reason: 'el modelo se consulta una sola vez');
  });

  test('una salud que falla durante dos períodos deja de mostrarse', () {
    final io = _FalsoIo(discos: 1, fallaNvmeEn: {}, bus: {0: 17});
    final l = LectorDiscos(io: io, letras: () => ['C']);
    final t0 = DateTime(2026, 12, 8, 10);
    expect(l.leer(t0).single.salud, isNotNull);
    io.fallaNvmeEn.add(0);
    expect(l.leer(t0.add(const Duration(seconds: 31))).single.salud, isNotNull, reason: 'un período fallido aún usa el último valor');
    expect(l.leer(t0.add(const Duration(seconds: 62))).single.salud, isNull);
  });

  test('la asignación letra → disco se vuelve a resolver cada 10 minutos', () {
    final io = _FalsoIo(discos: 1, fallaNvmeEn: {}, bus: {0: 17});
    final l = LectorDiscos(io: io, letras: () => ['C']);
    final t0 = DateTime(2026, 12, 8, 10);
    l.leer(t0);
    l.leer(t0.add(const Duration(minutes: 5)));
    expect(io.numeroConsultas, 1);
    l.leer(t0.add(const Duration(minutes: 10)));
    expect(io.numeroConsultas, 2);
  });

  test('si al renovar las letras falla la consulta, se conserva la asignación y se reintenta en la próxima renovación', () {
    final io = _FalsoIo(discos: 1, fallaNvmeEn: {}, bus: {0: 17});
    final l = LectorDiscos(io: io, letras: () => ['C']);
    final t0 = DateTime(2026, 12, 8, 10);
    expect(l.leer(t0).single.letras, ['C']);
    io.fallaNumero = true;
    final d = l.leer(t0.add(const Duration(minutes: 10)));
    expect(d, hasLength(1), reason: 'el disco no desaparece por un tick');
    expect(d.single.letras, ['C']);
    expect(io.numeroConsultas, 2);
    for (var i = 1; i <= 5; i++) {
      expect(l.leer(t0.add(Duration(minutes: 10, seconds: 2 * i))).single.letras, ['C']);
    }
    expect(io.numeroConsultas, 2, reason: 'una letra que sigue fallando no fuerza una renovación en cada tick');
    io.fallaNumero = false;
    l.leer(t0.add(const Duration(minutes: 20)));
    expect(io.numeroConsultas, 3);
  });

  test('una letra nueva que no se resuelve se reintenta cada 30 s, no en cada tick', () {
    final io = _FalsoIo(discos: 1, fallaNvmeEn: {}, bus: {0: 17})..fallaNumero = true;
    final l = LectorDiscos(io: io, letras: () => ['C']);
    final t0 = DateTime(2026, 12, 8, 10);
    expect(l.leer(t0), isEmpty);
    expect(l.leer(t0.add(const Duration(seconds: 2))), isEmpty);
    expect(io.numeroConsultas, 1);
    io.fallaNumero = false;
    expect(l.leer(t0.add(const Duration(seconds: 30))).single.letras, ['C']);
    expect(io.numeroConsultas, 2);
  });

  test('un disco que se quitó (USB) deja de leerse y su estado se descarta a los pocos ticks', () {
    var letras = ['C', 'D'];
    final io = _FalsoIo(discos: 2, fallaNvmeEn: {}, bus: {0: 17, 1: 7});
    final l = LectorDiscos(io: io, letras: () => letras);
    final t0 = DateTime(2026, 12, 8, 10);
    expect(l.leer(t0), hasLength(2));
    expect(l.estados, 2);
    letras = ['C'];
    io.ausentes.add(1);
    for (var i = 1; i <= LectorDiscos.ticksParaOlvidar; i++) {
      expect(l.leer(t0.add(Duration(seconds: 2 * i))), hasLength(1));
    }
    expect(l.estados, 1);
    expect(io.abiertos, 0);
  });

  test('contadores de 32 bits que dan la vuelta no producen operaciones negativas', () {
    final r = derivarRendimiento(_cont(consulta: 0, lecturas: 0xFFFFFFF0), _cont(consulta: 1e7, lecturas: 5))!;
    expect(r.iops, closeTo(21, 1e-9));
  });

  test('temperatura 0 K en el log NVMe es null', () {
    expect(parsearSaludNvme(_log(tempK: 0)).tempC, isNull);
  });

  test('lector real: C: está en algún disco', () {
    final d = LectorDiscos().leer(DateTime.now());
    expect(d.any((x) => x.letras.contains('C')), isTrue);
  }, tags: ['nativo']);
}
