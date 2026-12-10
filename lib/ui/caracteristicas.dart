// Vista Características de Rendimiento: lo que tiene el equipo (no cambia mientras la app está abierta).
import 'package:material_ui/material_ui.dart';

import '../formato.dart';
import '../modelo.dart';
import '../paleta.dart';
import '../sensores/ficha.dart';
import '../textos.dart';
import 'comunes.dart';

/// Lo que se sabe del equipo al abrir la app.
class DatosEquipo {
  const DatosEquipo({this.ficha = const FichaEquipo(), this.procesador = '', this.windows = ''});
  final FichaEquipo ficha;
  final String procesador, windows;
}

/// «16 GB DDR4 3200 MT/s» para el encabezado; sólo el total si el firmware no informa más.
String resumenMemoria(int ramTotal, FichaEquipo f) =>
    [gb(ramTotal, dec: 0), f.tipo, if (f.mts != null) Tx.mts(f.mts!)].whereType<String>().join(' ');

class Caracteristicas extends StatelessWidget {
  const Caracteristicas({super.key, required this.m, required this.datos});
  final Muestra m;
  final DatosEquipo datos;

  @override
  Widget build(BuildContext context) {
    final f = datos.ficha;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: _Memoria(f: f, total: m.ramTotal)),
      const SizedBox(width: 10),
      Expanded(
        child: Tarjeta(
          etiqueta: Tx.sistema,
          child: Expanded(
            child: Recortado(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _Fila(Tx.procesador, datos.procesador),
                _Fila(Tx.nucleos, f.nucleos == null ? null : Tx.nucleosHilos(f.nucleos!, f.hilos ?? m.nucleosLogicos)),
                _Fila(Tx.zocalo, f.zocalo),
                _Fila(Tx.placaBase, f.placa),
                _Fila(Tx.bios, [f.bios, f.fechaBios].whereType<String>().join(sepPunto)),
                for (final g in m.gpus) _Fila(Tx.tarjetaGrafica, g.nombre),
                _Fila(Tx.windows, datos.windows),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}

class _Memoria extends StatelessWidget {
  const _Memoria({required this.f, required this.total});
  final FichaEquipo f;
  final int total;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final instalada = f.modulos.fold(0, (a, m) => a + m.bytes);
    final mts = f.mts, max = f.mtsMax;
    // Con muchos módulos, una línea por módulo para que entren.
    final detalle = f.modulos.length <= 4;
    return Tarjeta(
      etiqueta: Tx.memoria,
      child: Expanded(
        child: Recortado(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _Fila(Tx.instalada, gb(instalada == 0 ? total : instalada, dec: 0)),
            _Fila(Tx.tipo, [f.tipo, f.formato].whereType<String>().join(sepPunto)),
            _Fila(Tx.velocidad, mts == null ? null : (max != null && max > mts ? Tx.mtsDe(mts, max) : Tx.mts(mts))),
            if (f.ranuras > 0) _Fila(Tx.ranuras, Tx.ranurasEnUso(f.modulos.length, f.ranuras)),
            for (final (i, m) in f.modulos.indexed) ...[
              Divider(height: 9, thickness: 1, color: p.ln),
              _Fila(m.ranura ?? Tx.modulo(i + 1),
                  [gb(m.bytes, dec: 0), m.tipo, if ((m.mts ?? m.mtsMax) != null) Tx.mts((m.mts ?? m.mtsMax)!)].whereType<String>().join(sepPunto)),
              if (detalle && (m.fabricante ?? m.modelo) != null)
                Text([m.fabricante, m.modelo].whereType<String>().join(sepPunto),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.t2)),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Como FilaDato, para valores largos: el valor ocupa lo que queda y se recorta con «…».
class _Fila extends StatelessWidget {
  const _Fila(this.etiqueta, this.valor);
  final String etiqueta;
  final String? valor;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final v = valor == null || valor!.isEmpty ? sinDato : valor!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 130),
          child: Text(etiqueta, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.t2)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(v,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.tx, fontFeatures: tabulares)),
        ),
      ]),
    );
  }
}
