import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/nativo.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/sensores/pawnio.dart';
import 'package:monitor_sistema/sensores/pawnio_control.dart';

import '../ayudas.dart';

class _FuenteFalsa implements FuenteCompartida {
  _FuenteFalsa(this.bytes);
  Uint8List? bytes;
  bool cerrada = false;
  @override
  Uint8List? leerBytes() => bytes;
  @override
  void cerrar() => cerrada = true;
}

/// Registros `SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX` de RelationProcessorCore (48 bytes con un grupo), como los da
/// Windows: [nucleos] = (clase de eficiencia, máscara del grupo 0).
Uint8List _topologia(List<(int, int)> nucleos) {
  final b = ByteData(48 * nucleos.length);
  for (var i = 0; i < nucleos.length; i++) {
    final o = 48 * i;
    b.setUint32(o, 0, Endian.little); // RelationProcessorCore
    b.setUint32(o + 4, 48, Endian.little);
    b.setUint8(o + 8, nucleos[i].$2.bitLength > 1 && (nucleos[i].$2 & (nucleos[i].$2 - 1)) != 0 ? 1 : 0); // LTP_PC_SMT
    b.setUint8(o + 9, nucleos[i].$1);
    b.setUint16(o + 30, 1, Endian.little); // GroupCount
    b.setUint64(o + 32, nucleos[i].$2, Endian.little);
    b.setUint16(o + 40, 0, Endian.little);
  }
  return b.buffer.asUint8List();
}

/// El equipo del dueño: 2 P-cores con Hyper-Threading (lógicos 0–3) y 8 E-cores (lógicos 4–11), 12 lógicos.
final _hibrido = _topologia([(1, 0x3), (1, 0xC), for (var i = 4; i < 12; i++) (0, 1 << i)]);

void main() {
  group('topología de núcleos', () {
    test('2P+8E: clases y lógicos de cada núcleo, en orden', () {
      final t = parsearTopologia(_hibrido);
      expect(t, hasLength(10));
      expect(t[0].eficiencia, 1);
      expect(t[0].logicos, [0, 1]);
      expect(t[1].logicos, [2, 3]);
      expect(t[2].eficiencia, 0);
      expect(t[2].logicos, [4]);
      expect(t[9].logicos, [11]);
    });

    test('otros grupos suman la base; registros con máscara vacía se saltean (como el helper)', () {
      final b = _topologia([(0, 0x1), (0, 0), (0, 0x2)]);
      ByteData.sublistView(b).setUint16(48 * 2 + 40, 1, Endian.little); // el tercero, en el grupo 1
      final t = parsearTopologia(b, bases: const [0, 64]);
      expect([for (final n in t) n.logicos], [
        [0],
        [65],
      ]);
    });

    test('el equipo real: un núcleo por registro y lógicos dentro de los que hay', () {
      final t = topologiaNucleos();
      expect(t, isNotEmpty);
      final todos = [for (final n in t) ...n.logicos];
      expect(todos.toSet(), hasLength(todos.length));
      expect(todos.every((i) => i >= 0 && i < Platform.numberOfProcessors), isTrue);
    }, tags: ['nativo']);
  });

  group('núcleos de PawnIO (Intel)', () {
    Muestra conLogicos(Map<String, Object?> hw, List<double> logicos) {
      final m = mapaMuestra();
      m['hw'] = hw;
      m['logicos'] = logicos;
      return Muestra.desde(m);
    }

    // Uso por lógico: el lógico i está al i·5 %.
    final logicos = [for (var i = 0; i < 12; i++) i * 5.0];
    final grados = [70.0, 71.0, 60.0, 61.0, 62.0, 63.0, 64.0, 65.0, 66.0, 67.0];

    test('2P+8E / 12 lógicos: P-core 0 = promedio de LP0 y LP1, E-core 0 = LP4', () {
      final l = LecturaPawnio(paqueteC: 72, nucleosC: grados, estado: 0, version: 1, fabricante: 1);
      final hw = combinarTemperaturas(l, const {'ok': false}, parsearTopologia(_hibrido));
      final nombres = [for (final n in hw['nucleos'] as List) (n as List).first];
      expect(nombres, ['P-core 0', 'P-core 1', for (var i = 0; i < 8; i++) 'E-core $i']);
      final m = conLogicos(hw, logicos);
      expect(m.nucleos, hasLength(10));
      expect(m.nucleos[0].nombre, 'P0');
      expect(m.nucleos[0].uso, (0 + 5) / 2);
      expect(m.nucleos[0].temp, 70.0);
      expect(m.nucleos[1].uso, (10 + 15) / 2);
      expect(m.nucleos[2].nombre, 'E0');
      expect(m.nucleos[2].uso, 20.0); // LP4
      expect(m.nucleos[2].temp, 60.0);
      expect(m.nucleos[9].nombre, 'E7');
      expect(m.nucleos[9].uso, 55.0); // LP11
    });

    test('un núcleo sin dato en el medio no corre a los demás', () {
      final conHueco = <double?>[...grados]..[3] = null;
      final b = compartida(nucleosDc: [for (final g in conHueco) g == null ? -32768 : (g * 10).round()]);
      final l = parsearCompartida(b, 101000)!;
      expect(l.nucleosC, hasLength(10));
      expect(l.nucleosC[3], isNull);
      final m = conLogicos(combinarTemperaturas(l, const {'ok': false}, parsearTopologia(_hibrido)), logicos);
      expect(m.nucleos[3].nombre, 'E1');
      expect(m.nucleos[3].temp, isNull);
      expect(m.nucleos[3].uso, 25.0, reason: 'el uso sigue siendo el de su lógico');
      expect(m.nucleos[4].nombre, 'E2');
      expect(m.nucleos[4].temp, 62.0);
      expect(m.nucleos[4].uso, 30.0);
    });

    test('clases iguales (no híbrido): «Core n» y uso de sus dos lógicos', () {
      final uniforme = parsearTopologia(_topologia([for (var i = 0; i < 4; i++) (0, 0x3 << (2 * i))]));
      final l = LecturaPawnio(paqueteC: 60, nucleosC: const [50, 51, 52, 53], estado: 0, version: 1, fabricante: 1);
      final hw = combinarTemperaturas(l, const {'ok': false}, uniforme);
      expect([for (final n in hw['nucleos'] as List) (n as List).first], ['Core 0', 'Core 1', 'Core 2', 'Core 3']);
      final m = conLogicos(hw, [10, 20, 30, 40, 50, 60, 70, 80]);
      expect(m.nucleos[1].nombre, 'Núcleo 1');
      expect(m.nucleos[1].uso, 35.0);
    });

    test('sin topología quedan «Core n» sin emparejar', () {
      final l = LecturaPawnio(paqueteC: 60, nucleosC: const [50, 51], estado: 0, version: 1, fabricante: 1);
      expect(combinarTemperaturas(l, const {'ok': false})['nucleos'], [
        ['Core 0', 50.0],
        ['Core 1', 51.0],
      ]);
    });
  });

  group('seqlock', () {
    test('la copia vale si la secuencia no cambió y sus bytes 8–11 son esa secuencia', () {
      final b = compartida(secuencia: 4);
      expect(copiarConSeqlock(() => 4, () => b), same(b));
    });

    test('bytes 8–11 de la copia distintos de la secuencia leída antes → se reintenta y da null', () {
      final b = compartida(secuencia: 6); // la copia salió de otra escritura
      var copias = 0;
      expect(copiarConSeqlock(() => 4, () {
        copias++;
        return b;
      }), isNull);
      expect(copias, 4);
    });

    test('impar al empezar → reintenta; después lee', () {
      final secuencias = [5, 6, 6];
      var i = 0;
      final b = compartida(secuencia: 6);
      expect(copiarConSeqlock(() => secuencias[i++], () => b), same(b));
    });

    test('cambió durante la copia → reintenta', () {
      final secuencias = [4, 6, 6, 6];
      var i = 0;
      final copiasHechas = [compartida(secuencia: 4), compartida(secuencia: 6)];
      var c = 0;
      expect(ByteData.sublistView(copiarConSeqlock(() => secuencias[i++], () => copiasHechas[c++])!).getUint32(8, Endian.little), 6);
    });
  });

  group('parsearCompartida', () {
    test('un buffer válido da 61,0 °C de paquete y 8 núcleos', () {
      final l = parsearCompartida(compartida(), 101000)!;
      expect(l.paqueteC, 61.0);
      expect(l.tjMaxC, 100.0);
      expect(l.nucleosC, hasLength(8));
      expect(l.nucleosC.first, 60.0);
      expect(l.estado, 0);
      expect(l.version, 1);
      expect(l.fabricante, 1);
    });

    test('secuencia impar → null', () {
      expect(parsearCompartida(compartida(secuencia: 5), 101000), isNull);
    });

    test('marca de hace 11 s → null; el corte es a los 6 s (contrato de la tarea 7)', () {
      expect(parsearCompartida(compartida(marcaMs: 100000), 111000), isNull);
      expect(parsearCompartida(compartida(marcaMs: 100000), 107000), isNull);
      expect(parsearCompartida(compartida(marcaMs: 100000), 105000), isNotNull);
      expect(vencidaMsPawnio, 6000);
    });

    test('magia distinta → null', () {
      expect(parsearCompartida(compartida(magia: 0x12345678), 101000), isNull);
      expect(parsearCompartida(Uint8List(10), 101000), isNull);
    });

    test('sin dato (-32768) queda en null, en su posición', () {
      final l = parsearCompartida(compartida(paqueteDc: -32768, nucleosDc: [600, -32768, 620]), 101000)!;
      expect(l.paqueteC, isNull);
      expect(l.nucleosC, [60.0, null, 62.0]);
    });

    test('la cantidad de núcleos se acota a 64', () {
      final b = compartida();
      ByteData.sublistView(b).setUint16(28, 500, Endian.little);
      final n = parsearCompartida(b, 101000)!.nucleosC;
      expect(n, hasLength(64));
      expect(n.whereType<double>(), hasLength(8)); // los demás son sin dato
    });

    test('versión 2 → lectura con versión, sin valores, y estado desactualizado', () {
      final l = parsearCompartida(compartida(version: 2), 101000)!;
      expect(l.version, 2);
      expect(l.paqueteC, isNull);
      expect(estadoPawnio(instalado: true, habilitado: true, hayModulos: true, lectura: l), EstadoPawnio.desactualizado);
    });

    test('ida y vuelta por mapa (cruza el isolate)', () {
      final l = parsearCompartida(compartida(), 101000)!;
      final m = jsonDecode(jsonEncode(l.aMapa()));
      final d = LecturaPawnio.desde(m)!;
      expect(d.paqueteC, l.paqueteC);
      expect(d.nucleosC, l.nucleosC);
      final conHueco = LecturaPawnio.desde(jsonDecode(jsonEncode(parsearCompartida(compartida(nucleosDc: [600, -32768]), 101000)!.aMapa())))!;
      expect(conHueco.nucleosC, [60.0, null]);
      expect(d.estado, l.estado);
      expect(d.version, l.version);
      expect(LecturaPawnio.desde(null), isNull);
    });
  });

  group('estadoPawnio', () {
    final buena = parsearCompartida(compartida(), 101000)!;
    test('matriz', () {
      expect(estadoPawnio(instalado: false, habilitado: false, hayModulos: true), EstadoPawnio.noInstalado);
      expect(estadoPawnio(instalado: false, habilitado: true, hayModulos: true, lectura: buena), EstadoPawnio.noInstalado);
      expect(estadoPawnio(instalado: true, habilitado: false, hayModulos: true), EstadoPawnio.sinHabilitar);
      expect(estadoPawnio(instalado: true, habilitado: true, hayModulos: true), EstadoPawnio.esperando);
      expect(estadoPawnio(instalado: true, habilitado: true, hayModulos: true, lectura: buena), EstadoPawnio.activo);
      expect(estadoPawnio(instalado: true, habilitado: false, hayModulos: true, ultimoCodigo: 11), EstadoPawnio.sinModulos);
      expect(estadoPawnio(instalado: true, habilitado: false, hayModulos: false), EstadoPawnio.sinModulos);
      expect(estadoPawnio(instalado: true, habilitado: false, hayModulos: true, ultimoCodigo: 13), EstadoPawnio.error);
      expect(estadoPawnio(instalado: true, habilitado: false, hayModulos: true, ultimoCodigo: codigoHelperAlterado), EstadoPawnio.error);
    });

    test('cancelar el UAC deja el estado como estaba', () {
      expect(estadoPawnio(instalado: true, habilitado: false, hayModulos: true, ultimoCodigo: codigoCancelado), EstadoPawnio.sinHabilitar);
    });

    test('estados del helper: módulo ausente o alterado → sinModulos; CPU no soportada → error; PCI ocupado → activo', () {
      LecturaPawnio con(int e) => parsearCompartida(compartida(estado: e), 101000)!;
      expect(estadoPawnio(instalado: true, habilitado: true, hayModulos: true, lectura: con(2)), EstadoPawnio.sinModulos);
      expect(estadoPawnio(instalado: true, habilitado: true, hayModulos: true, lectura: con(5)), EstadoPawnio.sinModulos);
      expect(estadoPawnio(instalado: true, habilitado: true, hayModulos: true, lectura: con(3)), EstadoPawnio.error);
      expect(estadoPawnio(instalado: true, habilitado: true, hayModulos: true, lectura: con(6)), EstadoPawnio.activo);
    });
  });

  group('combinarTemperaturas', () {
    const hw = {
      'ok': true,
      'fuente': 'hwinfo',
      'cpuTemp': 55.0,
      'nucleos': [
        ['Core 0', 54.0],
      ],
    };
    test('prefiere PawnIO sobre HWiNFO cuando hay los dos', () {
      final r = combinarTemperaturas(parsearCompartida(compartida(), 101000), hw);
      expect(r['fuente'], 'pawnio');
      expect(r['cpuTemp'], 61.0);
      expect((r['nucleos'] as List), hasLength(8));
      expect((r['nucleos'] as List).first, ['Core 0', 60.0]);
    });

    test('sin PawnIO queda HWiNFO', () {
      expect(combinarTemperaturas(null, hw), hw);
    });

    test('PawnIO sin paquete toma el de HWiNFO; AMD (CCD) deja los núcleos de HWiNFO', () {
      final amd = parsearCompartida(compartida(fabricante: 2, paqueteDc: 700, nucleosDc: [650, 660]), 101000);
      final r = combinarTemperaturas(amd, hw);
      expect(r['cpuTemp'], 70.0);
      expect(r['fuente'], 'pawnio');
      expect(r['nucleos'], hw['nucleos']);
      final sinPaquete = parsearCompartida(compartida(paqueteDc: -32768), 101000);
      final r2 = combinarTemperaturas(sinPaquete, hw);
      expect(r2['cpuTemp'], 55.0);
      expect(r2['fuente'], 'hwinfo');
      expect((r2['nucleos'] as List), hasLength(8), reason: 'los núcleos de PawnIO igual se prefieren');
    });

    test('versión distinta o estado con error no aporta grados', () {
      final r = combinarTemperaturas(parsearCompartida(compartida(version: 2), 101000), hw);
      expect(r['fuente'], 'hwinfo');
      expect(combinarTemperaturas(parsearCompartida(compartida(version: 2), 101000), const {'ok': false})['ok'], isFalse);
    });
  });

  group('LectorPawnio', () {
    test('AMD con el PCI ocupado (estado 6) más de 5 lecturas seguidas: sin dato, no el último como vivo', () {
      var ahora = 100000;
      final f = _FuenteFalsa(compartida(marcaMs: ahora, estado: 6, fabricante: 2));
      final l = LectorPawnio(abrir: () => f, reloj: () => ahora);
      for (var i = 0; i < 5; i++) {
        expect(l.leer()!.paqueteC, 61.0, reason: 'lectura $i');
        ahora += 2000;
        f.bytes = compartida(marcaMs: ahora, estado: 6, fabricante: 2);
      }
      final sexta = l.leer()!;
      expect(sexta.estado, 6);
      expect(sexta.paqueteC, isNull);
      expect(sexta.nucleosC, isEmpty);
      // Vuelve a leer bien: los grados vuelven y la cuenta empieza de nuevo.
      ahora += 2000;
      f.bytes = compartida(marcaMs: ahora, fabricante: 2);
      expect(l.leer()!.paqueteC, 61.0);
      ahora += 2000;
      f.bytes = compartida(marcaMs: ahora, estado: 6, fabricante: 2);
      expect(l.leer()!.paqueteC, 61.0);
    });


    test('lee de la fuente, reintenta abrir cada 30 s y cierra la que quedó vieja', () {
      var ahora = 100000;
      var aperturas = 0;
      _FuenteFalsa? fuente;
      final l = LectorPawnio(
        abrir: () {
          aperturas++;
          return fuente;
        },
        reloj: () => ahora,
      );
      expect(l.leer(), isNull);
      expect(aperturas, 1);
      ahora += 10000;
      expect(l.leer(), isNull);
      expect(aperturas, 1, reason: 'no reintenta antes de 30 s');
      fuente = _FuenteFalsa(compartida(marcaMs: 130500));
      ahora = 131000;
      expect(l.leer()!.paqueteC, 61.0);
      expect(aperturas, 2);
      // El helper dejó de publicar: los datos quedan viejos y a los 30 s se cierra y se vuelve a abrir.
      ahora = 150000;
      expect(l.leer(), isNull);
      ahora = 170000;
      expect(l.leer(), isNull);
      expect(fuente.cerrada, isTrue);
      expect(aperturas, 3);
    });
  });

  group('lanzarHelperVerificado', () {
    late Directory dir;
    late String exe;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('pawnio_test');
      exe = '${dir.path}\\monitor_sensores.exe';
      File(exe).writeAsBytesSync(utf8.encode('helper de prueba'));
    });
    tearDown(() => dir.deleteSync(recursive: true));

    String hashDe(String ruta) => hex(sha256(File(ruta).readAsBytesSync()));

    test('con el hash correcto lanza y devuelve el código; mientras tanto el archivo no se puede escribir ni borrar', () {
      final llamadas = <(String, String)>[];
      final codigo = lanzarHelperVerificado(exe, '--quitar', esperado: hashDe(exe), lanzar: (e, p) {
        llamadas.add((e, p));
        expect(() => File(exe).writeAsStringSync('otro'), throwsA(isA<FileSystemException>()));
        expect(() => File(exe).deleteSync(), throwsA(isA<FileSystemException>()));
        return 0;
      });
      expect(codigo, 0);
      expect(llamadas, hasLength(1));
      expect(llamadas.single.$1.toLowerCase(), endsWith(r'\monitor_sensores.exe'));
      expect(llamadas.single.$2, '--quitar');
      File(exe).writeAsStringSync('ya se puede'); // el handle se cerró
    }, tags: ['nativo']);

    test('con otro hash no lanza y avisa', () {
      var lanzo = false;
      final codigo = lanzarHelperVerificado(exe, '--quitar', esperado: 'ab' * 32, lanzar: (_, _) {
        lanzo = true;
        return 0;
      });
      expect(codigo, codigoHelperAlterado);
      expect(lanzo, isFalse);
    }, tags: ['nativo']);

    test('sin hash esperado (compilación sin helper) no lanza', () {
      expect(lanzarHelperVerificado(exe, '--quitar', esperado: null, lanzar: (_, _) => 0), codigoHelperAlterado);
    }, tags: ['nativo']);

    test('sin el exe → codigoSinHelper', () {
      expect(lanzarHelperVerificado('${dir.path}\\no_esta.exe', '--quitar', esperado: 'ab' * 32, lanzar: (_, _) => 0), codigoSinHelper);
    }, tags: ['nativo']);

    test('el UAC cancelado se devuelve tal cual', () {
      expect(lanzarHelperVerificado(exe, '--quitar', esperado: hashDe(exe), lanzar: (_, _) => codigoCancelado), codigoCancelado);
    }, tags: ['nativo']);
  });

  group('nativo', () {
    test('sha256 de «abc» (FIPS 180-2) y de vacío', () {
      expect(hex(sha256(Uint8List.fromList(utf8.encode('abc')))), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(hex(sha256(Uint8List(0))), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
    }, tags: ['nativo']);

    test('los módulos del repo (windows/pawnio-modulos) son los que espera la app', () {
      final d = Directory.systemTemp.createTempSync('pawnio_mod');
      try {
        Directory('${d.path}/pawnio-modulos').createSync();
        for (final m in sha256ModulosPawnio.keys) {
          File('windows/pawnio-modulos/$m').copySync('${d.path}/pawnio-modulos/$m');
          expect(hex(sha256(File('windows/pawnio-modulos/$m').readAsBytesSync())), sha256ModulosPawnio[m]);
        }
        expect(hayModulosPawnio(d.path), isTrue);
      } finally {
        d.deleteSync(recursive: true);
      }
      expect(File('windows/pawnio-modulos/COPYING').readAsStringSync(), contains('LESSER GENERAL PUBLIC LICENSE'));
      expect(File('windows/pawnio-modulos/LEEME.txt').readAsStringSync(), contains('github.com/namazso/PawnIO.Modules'));
    }, tags: ['nativo']);

    test('el lector real no lanza: da null sin helper, o una lectura de la versión esperada si está habilitado', () {
      final l = LectorPawnio();
      expect(l.leer()?.version, anyOf(isNull, versionCompartida));
      l.cerrar();
    }, tags: ['nativo']);

    test('en las pruebas no hay hash incrustado del helper', () {
      expect(sha256EsperadoHelper(), isNull);
    }, tags: ['nativo']);

    test('hayModulosPawnio verifica el SHA-256 de cada módulo', () {
      final d = Directory.systemTemp.createTempSync('pawnio_mod');
      try {
        expect(hayModulosPawnio(d.path), isFalse);
        Directory('${d.path}\\pawnio-modulos').createSync();
        File('${d.path}\\pawnio-modulos\\IntelMSR.bin').writeAsStringSync('falso');
        expect(hayModulosPawnio(d.path), isFalse);
      } finally {
        d.deleteSync(recursive: true);
      }
      expect(sha256ModulosPawnio.keys, containsAll(['IntelMSR.bin', 'AMDFamily17.bin']));
      expect(urlModulosPawnio, isEmpty, reason: 'los módulos vienen en el paquete: no se descargan');
    }, tags: ['nativo']);
  });

  group('ServicioPawnio (isolate del lector)', () {
    Map<String, Object?> disp() => {'evento': 'pawnioDisponible', 'instalado': true, 'modulos': true, 'habilitado': false};

    test('pawnio:revisar manda la disponibilidad; otro mensaje no es suyo; uno desconocido no se abre como URI', () {
      final enviados = <Map<String, Object?>>[];
      final s = ServicioPawnio(enviar: enviados.add, disponibilidad: disp, ejecutar: (_) async => 0);
      expect(s.atender('pawnio:revisar'), isTrue);
      expect(enviados, [disp()]);
      expect(s.atender('pawnio:borrar-todo'), isTrue);
      expect(enviados, hasLength(1));
      expect(s.atender('visible'), isFalse);
      expect(s.atender('https://pawnio.eu'), isFalse);
    });

    test('instalar bien: guarda «Sensores», reabre la sección y manda el resultado y la disponibilidad', () async {
      final enviados = <Map<String, Object?>>[];
      final a = AlmacenMemoria();
      var reabrir = 0;
      final s = ServicioPawnio(enviar: enviados.add, disponibilidad: disp, ejecutar: (_) async => 0, almacen: a, alTerminar: () => reabrir++);
      s.atender('pawnio:instalar');
      expect(s.atender('pawnio:quitar'), isTrue, reason: 'una acción a la vez');
      await pumpEventQueue();
      expect(leerPawnioHabilitado(a), isTrue);
      expect(reabrir, 1);
      expect(enviados, [
        {'evento': 'pawnio', 'accion': 'instalar', 'codigo': 0},
        disp(),
      ]);
      s.atender('pawnio:quitar');
      await pumpEventQueue();
      expect(leerPawnioHabilitado(a), isFalse);
    });

    test('UAC cancelado: no guarda ni reabre; un fallo de lanzamiento da codigoFalloLanzar', () async {
      final enviados = <Map<String, Object?>>[];
      final a = AlmacenMemoria();
      var reabrir = 0;
      var codigo = codigoCancelado;
      final s = ServicioPawnio(
          enviar: enviados.add, disponibilidad: disp, ejecutar: (_) async => codigo < -10 ? throw StateError('x') : codigo, almacen: a, alTerminar: () => reabrir++);
      s.atender('pawnio:instalar');
      await pumpEventQueue();
      expect(leerPawnioHabilitado(a), isFalse);
      expect(reabrir, 0);
      expect(enviados.first['codigo'], codigoCancelado);
      codigo = -100;
      enviados.clear();
      s.atender('pawnio:instalar');
      await pumpEventQueue();
      expect(enviados.first['codigo'], codigoFalloLanzar);
    });
  });

  group('ServicioPawnio: nada deja los botones trabados', () {
    Map<String, Object?> disp() => {'evento': 'pawnioDisponible', 'instalado': true, 'modulos': true, 'habilitado': false};

    test('ejecutar lanza en forma síncrona: el evento sale con codigoFalloLanzar y se puede volver a pedir', () async {
      final enviados = <Map<String, Object?>>[];
      var lanzar = true;
      final s = ServicioPawnio(enviar: enviados.add, disponibilidad: disp, ejecutar: (_) => lanzar ? throw StateError('x') : Future.value(codigoCancelado));
      s.atender('pawnio:instalar');
      await pumpEventQueue();
      expect(enviados.first, {'evento': 'pawnio', 'accion': 'instalar', 'codigo': codigoFalloLanzar});
      lanzar = false;
      enviados.clear();
      s.atender('pawnio:instalar');
      await pumpEventQueue();
      expect(enviados.first['codigo'], codigoCancelado, reason: 'ya no está ocupado');
    });

    test('guardar la preferencia lanza: igual sale el evento (con error) y se libera', () async {
      final enviados = <Map<String, Object?>>[];
      final s = ServicioPawnio(enviar: enviados.add, disponibilidad: disp, ejecutar: (_) async => 0, almacen: _AlmacenRoto());
      s.atender('pawnio:instalar');
      await pumpEventQueue();
      expect(enviados.first['codigo'], codigoFalloLanzar);
      enviados.clear();
      s.atender('pawnio:instalar');
      await pumpEventQueue();
      expect(enviados, isNotEmpty);
    });
  });

  group('instalador de PawnIO', () {
    late Directory d;
    late String exe;
    late String hash;
    setUp(() {
      d = Directory.systemTemp.createTempSync('setup');
      exe = '${d.path}\\PawnIO_setup.exe';
      final b = Uint8List.fromList([1, 2, 3]);
      File(exe).writeAsBytesSync(b);
      hash = hex(sha256(b));
    });
    tearDown(() => d.deleteSync(recursive: true));

    test('sólo corre el oficial, en silencio', () {
      final pedidos = <String>[];
      expect(instalarDriverPawnio(exe, (e, p) { pedidos.add(p); return 0; }, esperado: hash), 0);
      expect(pedidos, ['-install -silent']);
      expect(instalarDriverPawnio(exe, (e, p) { pedidos.add(p); return 0; }), codigoInstaladorAlterado);
      expect(instalarDriverPawnio('$exe.no', (e, p) { pedidos.add(p); return 0; }), codigoSinInstalador);
      expect(pedidos, hasLength(1));
    });

    test('los errores de Windows no se confunden con los del helper', () {
      int con(int c) => instalarDriverPawnio(exe, (_, _) => c, esperado: hash);
      expect(con(14), 10014);
      expect(con(5), 10005);
      expect(con(codigoReiniciar), codigoReiniciar);
      expect(con(codigoCancelado), codigoCancelado);
      expect(con(codigoFalloLanzar), codigoFalloLanzar);
      expect(falloInstalador(con(14)), isTrue);
      expect(falloInstalador(codigoReiniciar), isFalse);
    });

    test('instalar PawnIO no activa la lectura por su cuenta', () async {
      final a = AlmacenMemoria(), enviados = <Map<String, Object?>>[];
      final s = ServicioPawnio(enviar: enviados.add, ejecutar: (_) async => 0, disponibilidad: () => {'evento': 'pawnioDisponible'}, almacen: a);
      expect(s.atender('pawnio:driver'), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(enviados.first, {'evento': 'pawnio', 'accion': 'driver', 'codigo': 0});
      expect(leerPawnioHabilitado(a), isFalse);
      expect(() => parametrosHelper(AccionPawnio.driver, 'x'), throwsArgumentError);
    });

    test('si después PawnIO aparece instalado, el intento fallido se olvida', () {
      final c = ControlPawnio(enviar: (_) {})..recibirEvento({'evento': 'pawnio', 'accion': 'driver', 'codigo': 10005});
      addTearDown(c.dispose);
      expect(c.ultimoCodigo, 10005);
      c.recibirEvento({'evento': 'pawnioDisponible', 'instalado': true});
      expect(c.ultimoCodigo, isNull);
      // No se pudo ni lanzar: ídem. El mismo código del helper, en cambio, queda.
      c.recibirEvento({'evento': 'pawnio', 'accion': 'driver', 'codigo': codigoFalloLanzar});
      c.recibirEvento({'evento': 'pawnioDisponible', 'instalado': true});
      expect(c.ultimoCodigo, isNull);
      c.recibirEvento({'evento': 'pawnio', 'accion': 'instalar', 'codigo': codigoFalloLanzar});
      c.recibirEvento({'evento': 'pawnioDisponible', 'instalado': true});
      expect(c.ultimoCodigo, codigoFalloLanzar);
    });

    test('la app, publicar.ps1 y el LEEME fijan el mismo SHA-256', () {
      for (final f in ['tool/publicar.ps1', 'windows/pawnio-instalador/LEEME.txt']) {
        expect(File(f).readAsStringSync().toLowerCase(), contains(sha256InstaladorPawnio), reason: f);
      }
    });
  });

  group('argumentos del helper', () {
    test('sinPrefijoLargo', () {
      expect(sinPrefijoLargo('\\\\?\\C:\\app\\h.exe'), 'C:\\app\\h.exe');
      expect(sinPrefijoLargo('\\\\?\\UNC\\srv\\sh\\h.exe'), '\\\\srv\\sh\\h.exe');
      expect(sinPrefijoLargo(r'C:\app\h.exe'), r'C:\app\h.exe');
    });

    test('parametrosHelper: sin barra final ni comillas dentro', () {
      expect(parametrosHelper(AccionPawnio.quitar, r'C:\app'), '--quitar');
      expect(parametrosHelper(AccionPawnio.instalar, r'C:\app'), r'--instalar "C:\app"');
      expect(parametrosHelper(AccionPawnio.instalar, 'C:\\app\\'), '--instalar "C:\\app"');
      expect(parametrosHelper(AccionPawnio.instalar, '\\\\?\\C:\\Mi app\\\\'), '--instalar "C:\\Mi app"');
      expect(parametrosHelper(AccionPawnio.instalar, r'C:\a"b'), r'--instalar "C:\ab"');
    });
  });

  group('ControlPawnio (isolate de la interfaz)', () {
    test('pedir manda el mensaje y queda ocupado; revisar pide la disponibilidad al lector', () {
      final enviados = <Object?>[];
      final c = ControlPawnio(enviar: enviados.add);
      c.revisar();
      expect(enviados, ['pawnio:revisar']);
      c.pedir(AccionPawnio.instalar);
      expect(enviados.last, 'pawnio:instalar');
      expect(c.ocupado, isTrue);
      c.pedir(AccionPawnio.instalar);
      expect(enviados, hasLength(2), reason: 'no se lanza dos veces');
      c.recibirEvento(const {'evento': 'pawnio', 'accion': 'instalar', 'codigo': 0});
      expect(c.ocupado, isFalse);
      expect(c.ultimoCodigo, 0);
    });

    test('la disponibilidad llega del lector', () {
      final c = ControlPawnio(enviar: (_) {});
      expect(c.disponible, isNull);
      c.recibirEvento(const {'evento': 'pawnioDisponible', 'instalado': true, 'modulos': false, 'habilitado': true});
      expect(c.disponible, (instalado: true, modulos: false, habilitado: true, instalador: false));
    });

    test('quitar bien borra la lectura guardada: la tarjeta cambia sin esperar la próxima muestra', () {
      final c = ControlPawnio(enviar: (_) {});
      c.recibirMuestra({'pawnio': parsearCompartida(compartida(), 101000)!.aMapa()});
      c.pedir(AccionPawnio.quitar);
      c.recibirEvento(const {'evento': 'pawnio', 'accion': 'quitar', 'codigo': 0});
      expect(c.lectura, isNull);
      expect(c.ultimoCodigo, isNull);
    });

    test('cancelar el UAC no deja error; un fallo sí', () {
      final c = ControlPawnio(enviar: (_) {});
      c.pedir(AccionPawnio.instalar);
      c.recibirEvento(const {'evento': 'pawnio', 'accion': 'instalar', 'codigo': -1});
      expect(c.ultimoCodigo, isNull);
      c.pedir(AccionPawnio.instalar);
      c.recibirEvento(const {'evento': 'pawnio', 'accion': 'instalar', 'codigo': 13});
      expect(c.ultimoCodigo, 13);
    });

    test('la muestra trae la lectura', () {
      final c = ControlPawnio(enviar: (_) {});
      c.recibirMuestra({'pawnio': parsearCompartida(compartida(), 101000)!.aMapa()});
      expect(c.lectura!.paqueteC, 61.0);
      c.recibirMuestra(const {'pawnio': null});
      expect(c.lectura, isNull);
    });
  });

  group('abrirElevado', () {
    test('en las pruebas no hay MonitorAbrirElevado: no se lanza nada y da codigoFalloLanzar', () {
      expect(hayAbrirElevado, isFalse);
      expect(abrirElevado(r'C:\Windows\System32\cmd.exe', '/c exit 0'), codigoFalloLanzar);
    }, tags: ['nativo']);
  });
}

class _AlmacenRoto implements AlmacenPref {
  @override
  String? leer(String nombre) => throw StateError('roto');
  @override
  bool escribir(String nombre, String valor) => throw StateError('roto');
  @override
  bool borrar(String nombre) => throw StateError('roto');
}
