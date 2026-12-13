import 'package:flutter_test/flutter_test.dart';
import 'package:monitor_sistema/formato.dart';
import 'package:monitor_sistema/incidentes.dart';
import 'package:monitor_sistema/modelo.dart';
import 'package:monitor_sistema/paleta.dart';
import 'package:monitor_sistema/reglas.dart';
import 'package:monitor_sistema/textos.dart';

import 'ayudas.dart';

List<Incidente> _repetir(ReglasDePiso r, int n, {double ram = 40}) {
  var out = <Incidente>[];
  for (var i = 0; i < n; i++) {
    out = r.actualizar(muestra(ramPct: ram));
  }
  return out;
}

void main() {
  test('umbrales', () {
    expect(nivelDe(Metrica.memoria, 74.9), isNull);
    expect(nivelDe(Metrica.memoria, 86), Nivel.advertencia);
    expect(nivelDe(Metrica.memoria, 90), Nivel.critico);
    expect(nivelDe(Metrica.espacio, 97), Nivel.critico);
    expect(nivelDe(Metrica.cpu, 60), Nivel.advertencia);
    expect(nivelDe(Metrica.cpu, 85), Nivel.critico);
    expect(nivelDe(Metrica.temperatura, 75), Nivel.advertencia);
    expect(nivelDe(Metrica.espacio, 90), Nivel.advertencia);
  });

  test('abre tras 15 muestras críticas y no antes', () {
    final r = ReglasDePiso();
    for (var i = 0; i < 14; i++) {
      expect(r.actualizar(muestra(ramPct: 95)), isEmpty);
    }
    final abiertos = r.actualizar(muestra(ramPct: 95));
    expect(abiertos.single.tipo, TipoIncidente.memoria);
    expect(abiertos.single.nivel, Nivel.critico);
    expect(abiertos.single.titulo, Tx.memoriaAlta);
    expect(abiertos.single.dato, Tx.enUso(pct(95)));
    expect(abiertos.single.id, 'memoria:');
    expect(abiertos.single.confianza, Confianza.baja);
    expect(abiertos.single.causa, isNull);
    expect(abiertos.single.involucrados, isEmpty);
    expect(abiertos.single.limite, 90);
    expect(abiertos.single.serie, hasLength(15));
  });

  test('desde es la hora de la primera muestra crítica de la racha', () {
    final r = ReglasDePiso();
    final primera = muestra(ramPct: 95);
    r.actualizar(primera);
    final abiertos = _repetir(r, 14, ram: 95);
    expect(abiertos.single.desde, primera.hora);
  });

  test('una muestra no crítica reinicia la cuenta de apertura', () {
    final r = ReglasDePiso();
    _repetir(r, 14, ram: 95);
    r.actualizar(muestra(ramPct: 80));
    expect(_repetir(r, 14, ram: 95), isEmpty);
    expect(_repetir(r, 1, ram: 95), hasLength(1));
  });

  test('cierra tras 30 muestras bajo advertencia', () {
    final r = ReglasDePiso();
    expect(_repetir(r, 15, ram: 95), hasLength(1));
    expect(_repetir(r, 29, ram: 50), hasLength(1));
    expect(_repetir(r, 1, ram: 50), isEmpty);
  });

  test('una muestra en advertencia o crítica reinicia el cierre', () {
    final r = ReglasDePiso();
    _repetir(r, 15, ram: 95);
    _repetir(r, 20, ram: 50);
    r.actualizar(muestra(ramPct: 80)); // advertencia: no cuenta como calma
    expect(_repetir(r, 29, ram: 50), hasLength(1));
    expect(_repetir(r, 1, ram: 50), isEmpty);
    // y si vuelve a crítico, sigue abierto con su desde original
    final r2 = ReglasDePiso();
    final abierto = _repetir(r2, 15, ram: 95).single;
    _repetir(r2, 29, ram: 50);
    final sigue = _repetir(r2, 1, ram: 95).single;
    expect(sigue.desde, abierto.desde);
    expect(_repetir(r2, 29, ram: 50), hasLength(1));
  });

  test('cpu sostenida abre incidente de CPU', () {
    final r = ReglasDePiso();
    var out = <Incidente>[];
    for (var i = 0; i < 15; i++) {
      out = r.actualizar(muestra(cpu: 92));
    }
    expect(out.single.tipo, TipoIncidente.cpu);
    expect(out.single.titulo, Tx.cpuAlta);
    expect(out.single.dato, Tx.sostenido(pct(92)));
    expect(out.single.limite, 85);
  });

  test('la serie guarda como máximo 1800 valores', () {
    final r = ReglasDePiso();
    var out = <Incidente>[];
    for (var i = 0; i < 2000; i++) {
      out = r.actualizar(muestra(ramPct: 95));
    }
    expect(out.single.serie, hasLength(1800));
  });

  test('S.M.A.R.T. abre saludDisco al instante, en la sección Disco', () {
    final i = ReglasDePiso().actualizar(muestra(discos: [discoMap(fallo: true, letras: ['C'])])).single;
    expect(i.tipo, TipoIncidente.saludDisco);
    expect(seccionDe(i.tipo), Seccion.disco);
    expect(i.unidad, 'C');
    expect(i.nivel, Nivel.critico);
    expect(i.id, 'saludDisco:C');
    expect(i.titulo, Tx.saludDisco('NVMe 512 GB'));
  });

  test('disco sin letras usa su nombre como unidad', () {
    final i = ReglasDePiso().actualizar(muestra(discos: [discoMap(adv: true, letras: const [], nombre: 'USB 1 TB')])).single;
    expect(i.unidad, 'USB 1 TB');
  });

  test('espacio: un incidente por unidad, tras 15 muestras', () {
    final r = ReglasDePiso();
    final lleno = discoMap(libre: 10 * (1 << 30), total: 500 * (1 << 30)); // 98 % usado
    final sano = discoMap(nombre: 'SSD 1 TB', letras: ['D']);
    var out = <Incidente>[];
    for (var i = 0; i < 15; i++) {
      out = r.actualizar(muestra(discos: [lleno, sano]));
    }
    expect(out.single.id, 'espacio:C');
    expect(out.single.unidad, 'C');
    expect(out.single.tipo, TipoIncidente.espacio);
    expect(out.single.titulo, Tx.discoCasiLleno('C'));
    expect(out.single.dato, Tx.quedanLibres(gb(10 * (1 << 30))));
    expect(out.single.limite, 95);
  });

  test('freno de CPU abre temperatura crítica al instante y manda sobre la sostenida', () {
    final r = ReglasDePiso();
    final i = r.actualizar(muestra(freno: true, temp: 95)).single;
    expect(i.id, 'temperatura:');
    expect(i.nivel, Nivel.critico);
    expect(i.titulo, Tx.frenoCpu);
    var out = <Incidente>[];
    for (var k = 0; k < 15; k++) {
      out = r.actualizar(muestra(freno: true, temp: 95));
    }
    expect(out.single.titulo, Tx.frenoCpu);
  });

  test('temperatura sostenida en 90 abre con Tx.temperaturaAlta', () {
    final r = ReglasDePiso();
    var out = <Incidente>[];
    for (var k = 0; k < 15; k++) {
      out = r.actualizar(muestra(temp: 92));
    }
    expect(out.single.titulo, Tx.temperaturaAlta);
    expect(out.single.dato, grados(92));
  });

  test('freno sin grados abre advertencia con el rendimiento; con grados, crítico', () {
    final sin = ReglasDePiso().actualizar(muestra(freno: true, temp: null, hwOk: false, limiteRend: 62)).single;
    expect(sin.tipo, TipoIncidente.temperatura);
    expect(sin.nivel, Nivel.advertencia);
    expect(sin.titulo, Tx.frenoRendimiento);
    expect(sin.dato, 'rinde al 62 %');
    final con = ReglasDePiso().actualizar(muestra(freno: true, temp: 95, limiteRend: 62)).single;
    expect(con.nivel, Nivel.critico);
    expect(con.titulo, Tx.frenoCpu);
  });

  test('freno por límite con grados fríos es advertencia; sin límite no hay texto vacío', () {
    final fria = ReglasDePiso().actualizar(muestra(freno: true, temp: 60, limiteRend: 62)).single;
    expect(fria.nivel, Nivel.advertencia);
    expect(fria.titulo, Tx.frenoRendimiento);
    expect(fria.dato, 'rinde al 62 %');
    final caliente = ReglasDePiso().actualizar(muestra(freno: true, temp: 85, limiteRend: 62)).single;
    expect(caliente.nivel, Nivel.critico);
    final sinLimite = ReglasDePiso().actualizar(muestra(freno: true, temp: null, hwOk: false)).single;
    expect(sinLimite.dato, isNot(contains('rinde al')));
  });

  test('presión elevada o normal no abre incidente de freno', () {
    expect(ReglasDePiso().actualizar(muestra(presion: Presion.elevada, temp: null, hwOk: false)), isEmpty);
  });

  test('sin condiciones no hay incidentes y no hay proyecciones', () {
    final r = ReglasDePiso();
    expect(r.actualizar(muestra()), isEmpty);
    expect(r.proyecciones, isEmpty);
    expect(r.aprendiendo, isNull);
  });

  test('la barra no pinta rojo sin incidente crítico', () {
    expect(nivelBarra(Metrica.memoria, 95, const []), Nivel.advertencia);
    expect(nivelBarra(Metrica.memoria, 95, [incidente(TipoIncidente.memoria, Nivel.critico)]), Nivel.critico);
    expect(nivelBarra(Metrica.memoria, 50, const []), isNull);
    // Placa de video: umbral propio (83 / 92 °C) y sin incidente que la respalde, nunca en rojo.
    expect(nivelBarra(Metrica.temperaturaGpu, 80, const []), isNull);
    expect(nivelBarra(Metrica.temperaturaGpu, 85, const []), Nivel.advertencia);
    expect(nivelBarra(Metrica.temperaturaGpu, 99, [incidente(TipoIncidente.temperatura, Nivel.critico)]), Nivel.advertencia);
    expect(nivelBarra(Metrica.memoria, 80, const []), Nivel.advertencia);
    expect(nivelBarra(Metrica.cpu, 95, [incidente(TipoIncidente.memoria, Nivel.critico)]), Nivel.advertencia);
  });

  test('la barra de espacio es por unidad', () {
    final c = incidente(TipoIncidente.espacio, Nivel.critico, unidad: 'C');
    expect(nivelBarra(Metrica.espacio, 96, [c], unidad: 'C'), Nivel.critico);
    expect(nivelBarra(Metrica.espacio, 96, [c], unidad: 'D'), Nivel.advertencia);
  });

  test('la barra no es roja con valor calmo aunque haya incidente abierto', () {
    final i = incidente(TipoIncidente.memoria, Nivel.critico);
    expect(nivelBarra(Metrica.memoria, 80, [i]), Nivel.advertencia);
    expect(nivelBarra(Metrica.memoria, 50, [i]), isNull);
  });

  test('sin sensor de temperatura el incidente sostenido se cierra', () {
    final r = ReglasDePiso();
    var out = <Incidente>[];
    for (var k = 0; k < 15; k++) {
      out = r.actualizar(muestra(temp: 92));
    }
    expect(out, hasLength(1));
    for (var k = 0; k < 29; k++) {
      out = r.actualizar(muestra(temp: null));
    }
    expect(out, hasLength(1));
    expect(r.actualizar(muestra(temp: null)), isEmpty);
  });

  test('seccionDe y colorDeNivel', () {
    expect(seccionDe(TipoIncidente.cpu), Seccion.rendimiento);
    expect(seccionDe(TipoIncidente.espacio), Seccion.disco);
    const p = Paleta.oscura;
    expect(colorDeNivel(p, null), p.t2);
    expect(colorDeNivel(p, Nivel.info), p.t2);
    expect(colorDeNivel(p, Nivel.advertencia), p.warn);
    expect(colorDeNivel(p, Nivel.critico), p.crit);
  });
}
