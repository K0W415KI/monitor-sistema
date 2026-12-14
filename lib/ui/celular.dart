// Diálogo «Celular» (Ajustes › Privacidad): activar la API local y mostrar el código para vincular WOL-Android.
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../formato.dart';
import '../paleta.dart';
import '../remoto/control.dart';
import '../textos.dart';
import 'comunes.dart';
import 'dialogos.dart';

class DialogoCelular extends StatefulWidget {
  const DialogoCelular({super.key, required this.control});
  final ControlRemoto control;

  @override
  State<DialogoCelular> createState() => _DialogoCelularEstado();
}

class _DialogoCelularEstado extends State<DialogoCelular> {
  @override
  void initState() {
    super.initState();
    // La red pudo cambiar desde que se activó (otro Wi-Fi, Tailscale encendido).
    widget.control.refrescar();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final c = widget.control;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final cerrar = Boton(Tx.cerrar, onTap: () => Navigator.of(context).pop());
        final error = switch (c.error) {
          ErrorRemoto.puertoOcupado => Tx.celularPuertoOcupado(c.puerto),
          ErrorRemoto.otro => Tx.celularError,
          null => null,
        };
        if (!c.activo) {
          return MarcoDialogo(
            titulo: Tx.celularTitulo,
            hijos: [
              _Texto(Tx.celularQueEs),
              _Texto(Tx.celularPrivacidad),
              _Texto(Tx.celularFirewall),
              if (error != null) _Texto(error, color: p.crit),
            ],
            botones: [
              cerrar,
              Boton(c.ocupado ? Tx.celularActivando : Tx.celularActivar, tipo: TipoBoton.principal, onTap: c.ocupado ? null : c.activar),
            ],
          );
        }
        final ultimo = c.ultimoAcceso;
        final enlace = c.enlace;
        return MarcoDialogo(
          titulo: Tx.celularTitulo,
          ancho: 520,
          hijos: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (enlace != null && c.direcciones.isNotEmpty) ...[
                CodigoQr(enlace.toString(), lado: 176),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _Texto(Tx.celularEscanear, color: p.tx),
                  _Texto(Tx.celularEquipo(c.equipo, c.puertoReal ?? c.puerto)),
                  if (c.direcciones.isEmpty) _Texto(Tx.celularSinRed, color: p.warn),
                  for (final d in c.direcciones) _Texto(Tx.celularDireccion(d.ip, d.interfaz, d.tailscale), tabular: true),
                  _Texto(c.mac == null ? Tx.celularSinMac : Tx.celularMac(c.mac!), tabular: true),
                  const SizedBox(height: 4),
                  _Texto(ultimo == null ? Tx.celularNunca : Tx.celularUltimo(ultimo.ip, hora(ultimo.hora)), tabular: true),
                ]),
              ),
            ]),
            const SizedBox(height: 8),
            _Texto(Tx.celularPrivacidad),
            _Texto(Tx.celularCambiarClaveAyuda),
          ],
          botones: [
            Boton(Tx.celularDesactivar, tipo: TipoBoton.peligro, onTap: c.desactivar),
            Boton(Tx.celularCambiarClave, onTap: c.cambiarClave),
            Boton(Tx.cerrar, tipo: TipoBoton.principal, onTap: () => Navigator.of(context).pop()),
          ],
        );
      },
    );
  }
}

class _Texto extends StatelessWidget {
  const _Texto(this.texto, {this.color, this.tabular = false});
  final String texto;
  final Color? color;
  final bool tabular;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(texto,
            style: TextStyle(fontSize: 12, color: color ?? context.p.t2, fontFeatures: tabular ? tabulares : null)),
      );
}

/// Código QR negro sobre blanco con margen, también en el tema oscuro: las cámaras leen mejor así.
class CodigoQr extends StatelessWidget {
  const CodigoQr(this.datos, {super.key, this.lado = 176});
  final String datos;
  final double lado;

  @override
  Widget build(BuildContext context) {
    final img = QrImage(QrCode(payload: QrPayload.fromString(datos)));
    return Container(
      width: lado,
      height: lado,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: qrFondo, borderRadius: BorderRadius.circular(6)),
      child: CustomPaint(painter: _PintorQr(img)),
    );
  }
}

class _PintorQr extends CustomPainter {
  _PintorQr(this.img);
  final QrImage img;

  @override
  void paint(Canvas canvas, Size size) {
    final n = img.moduleCount;
    final m = size.shortestSide / n;
    final pincel = Paint()..color = qrModulo;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (img.isDark(y, x)) canvas.drawRect(Rect.fromLTWH(x * m, y * m, m + 0.3, m + 0.3), pincel);
      }
    }
  }

  @override
  bool shouldRepaint(_PintorQr old) => old.img != img;
}
