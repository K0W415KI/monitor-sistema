import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/nativo.dart';
import 'package:monitor_sistema/preferencias.dart';
import 'package:monitor_sistema/sensores/pawnio.dart';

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

void main() {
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

    test('marca de hace 11 s → null', () {
      expect(parsearCompartida(compartida(marcaMs: 100000), 111000), isNull);
      expect(parsearCompartida(compartida(marcaMs: 100000), 109000), isNotNull);
    });

    test('magia distinta → null', () {
      expect(parsearCompartida(compartida(magia: 0x12345678), 101000), isNull);
      expect(parsearCompartida(Uint8List(10), 101000), isNull);
    });

    test('sin dato (-32768) queda en null o fuera de la lista', () {
      final l = parsearCompartida(compartida(paqueteDc: -32768, nucleosDc: [600, -32768, 620]), 101000)!;
      expect(l.paqueteC, isNull);
      expect(l.nucleosC, [60.0, 62.0]);
    });

    test('la cantidad de núcleos se acota a 64', () {
      final b = compartida();
      ByteData.sublistView(b).setUint16(28, 500, Endian.little);
      expect(parsearCompartida(b, 101000)!.nucleosC, hasLength(8)); // los demás son sin dato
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

    test('sin helper en este equipo: la sección no abre y el lector da null sin lanzar', () {
      final l = LectorPawnio();
      expect(l.leer(), isNull);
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

  group('ControlPawnio', () {
    test('pedir manda el mensaje y queda ocupado; el resultado guarda «habilitado»', () {
      final enviados = <Object?>[];
      final a = AlmacenMemoria();
      final c = ControlPawnio(enviar: enviados.add, almacen: a);
      c.pedir(AccionPawnio.instalar);
      expect(enviados, ['pawnio:instalar']);
      expect(c.ocupado, isTrue);
      c.pedir(AccionPawnio.instalar);
      expect(enviados, hasLength(1), reason: 'no se lanza dos veces');
      c.recibirEvento(const {'evento': 'pawnio', 'accion': 'instalar', 'codigo': 0});
      expect(c.ocupado, isFalse);
      expect(leerPawnioHabilitado(a), isTrue);
      c.pedir(AccionPawnio.quitar);
      expect(enviados.last, 'pawnio:quitar');
      c.recibirEvento(const {'evento': 'pawnio', 'accion': 'quitar', 'codigo': 0});
      expect(leerPawnioHabilitado(a), isFalse);
      expect(c.ultimoCodigo, isNull);
    });

    test('cancelar el UAC no deja error; un fallo sí', () {
      final c = ControlPawnio(enviar: (_) {}, almacen: AlmacenMemoria());
      c.pedir(AccionPawnio.instalar);
      c.recibirEvento(const {'evento': 'pawnio', 'accion': 'instalar', 'codigo': -1});
      expect(c.ultimoCodigo, isNull);
      c.pedir(AccionPawnio.instalar);
      c.recibirEvento(const {'evento': 'pawnio', 'accion': 'instalar', 'codigo': 13});
      expect(c.ultimoCodigo, 13);
    });

    test('la muestra trae la lectura', () {
      final c = ControlPawnio(enviar: (_) {}, almacen: AlmacenMemoria());
      c.recibirMuestra({'pawnio': parsearCompartida(compartida(), 101000)!.aMapa()});
      expect(c.lectura!.paqueteC, 61.0);
      c.recibirMuestra(const {'pawnio': null});
      expect(c.lectura, isNull);
    });
  });
}
