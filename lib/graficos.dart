// Gráficos dibujados a mano con CustomPainter.
// La curva se calcula una vez por dato (caché por versión y tamaño); al deslizarse sólo se traslada el lienzo.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'textos.dart';
import 'diagnostico.dart';

/// Reenvía la animación a la mitad de cuadros (≈30 fps), siempre con el primero y el último.
/// Entrega el valor ya suavizado (easeInOutCubic).
class Cuadros extends ChangeNotifier implements ValueListenable<double> {
  final AnimationController c;
  int _n = 0;
  Cuadros(this.c) {
    c.addListener(() {
      _n++;
      if (c.value == 0 || c.value >= 1 || _n.isEven) notifyListeners();
    });
  }
  @override
  double get value => Curves.easeInOutCubic.transform(c.value);
}

/// Número que viaja del valor anterior al nuevo con la animación compartida, en su propia capa.
class Animado extends StatefulWidget {
  final double valor;
  final ValueListenable<double> anim;
  final Widget Function(double v) builder;
  const Animado({super.key, required this.valor, required this.anim, required this.builder});
  @override
  State<Animado> createState() => _AnimadoState();
}

class _AnimadoState extends State<Animado> {
  late double _desde = widget.valor, _hasta = widget.valor, _mostrado = widget.valor;

  @override
  void didUpdateWidget(Animado old) {
    super.didUpdateWidget(old);
    if (widget.valor != _hasta) {
      _desde = _mostrado;
      _hasta = widget.valor;
    }
  }

  @override
  Widget build(BuildContext context) => Diag.sinNumeros
      ? widget.builder(_mostrado = _hasta)
      : RepaintBoundary(
        child: ValueListenableBuilder<double>(
          valueListenable: widget.anim,
          builder: (_, t, _) => widget.builder(_mostrado = _desde + (_hasta - _desde) * t),
        ),
      );
}

const _fuente = 'Segoe UI Variable Text';

class _Cache {
  int version = -1;
  Size size = Size.zero;
  double lo = 0, hi = 0;
  bool desliza = false;
  Path linea = Path(), relleno = Path();
  double dx = 0;
  Color? color;
  Shader? shader;
  ui.Image? imagen;
  final textos = <String, TextPainter>{};

  TextPainter texto(String s, Color c) => textos.putIfAbsent('$s|${c.toARGB32()}', () {
        return TextPainter(text: TextSpan(text: s, style: TextStyle(color: c, fontSize: 10, fontFamily: _fuente)), textDirection: TextDirection.ltr)..layout();
      });
}

class Grafico extends StatefulWidget {
  final List<double> datos;
  /// Puntos que entran a lo ancho (la ventana completa); si hay menos datos, se alinean a la derecha.
  final int total;
  final int version;
  final double lo, hi;
  /// Color de la serie principal; [linea2] es el de la segunda serie opcional [datos2] (mismos lo/hi/total).
  final Color linea;
  final Color? linea2;
  final List<double>? datos2;
  /// Líneas de la grilla y rótulos de los ejes.
  final Color grilla, texto;
  /// Color del umbral punteado (se usa [critico], o [advertencia] si no hay).
  final Color? advertencia, critico;
  final bool ejes, desliza;
  final ValueListenable<double> anim;
  final double? umbral;
  final String? umbralTxt, izquierda;

  const Grafico({
    super.key,
    required this.datos,
    required this.total,
    required this.version,
    required this.lo,
    required this.hi,
    required this.linea,
    required this.grilla,
    required this.texto,
    required this.anim,
    this.advertencia,
    this.critico,
    this.datos2,
    this.linea2,
    this.ejes = true,
    this.desliza = true,
    this.umbral,
    this.umbralTxt,
    this.izquierda,
  });

  @override
  State<Grafico> createState() => _GraficoState();
}

class _GraficoState extends State<Grafico> {
  final _cache = _Cache(), _cache2 = _Cache();
  late Color _desde = widget.linea, _hasta = widget.linea;

  @override
  void didUpdateWidget(Grafico old) {
    super.didUpdateWidget(old);
    if (widget.linea != _hasta) {
      _desde = _cache.color ?? _hasta;
      _hasta = widget.linea;
    }
  }

  @override
  void dispose() {
    _cache.imagen?.dispose();
    _cache2.imagen?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (Diag.sinCurvas) return const SizedBox.expand();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return RepaintBoundary(
      child: Stack(fit: StackFit.expand, children: [
        // Ejes, guías y umbral: capa estática, no se repinta con la animación.
        if (widget.ejes) RepaintBoundary(child: CustomPaint(painter: _FondoPainter(widget, _cache))),
        if (widget.datos2 != null && widget.linea2 != null)
          CustomPaint(painter: _CurvaPainter(widget, widget.datos2!, widget.linea2!, widget.linea2!, _cache2, dpr, principal: false)),
        CustomPaint(painter: _CurvaPainter(widget, widget.datos, _desde, _hasta, _cache, dpr)),
      ]),
    );
  }
}

/// Geometría común a las dos capas.
({double left, double top, double w, double h}) _geo(Grafico g, Size size) {
  final left = g.ejes ? 30.0 : 0.0, top = 6.0, bottom = g.ejes ? 16.0 : 0.0, right = g.ejes ? 8.0 : 0.0;
  return (left: left, top: top, w: size.width - left - right, h: size.height - top - bottom);
}

double _y(Grafico g, double top, double h, double v) => top + (1 - ((v.clamp(g.lo, g.hi) - g.lo) / (g.hi - g.lo))) * h;

void _guion(Canvas c, double x0, double x1, double y, Paint p, double on, double off) {
  for (var x = x0; x < x1; x += on + off) {
    c.drawLine(Offset(x, y), Offset(math.min(x + on, x1), y), p);
  }
}

class _FondoPainter extends CustomPainter {
  final Grafico g;
  final _Cache cache;
  _FondoPainter(this.g, this.cache);

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = g.grilla
      ..strokeWidth = 1;
    final (:left, :top, :w, :h) = _geo(g, size);
    for (final f in const [0.0, 0.25, 0.5, 0.75, 1.0]) {
      final yy = top + f * h;
      if (f == 0.25 || f == 0.75) {
        _guion(canvas, left, left + w, yy, grid, 2, 4);
      } else {
        canvas.drawLine(Offset(left, yy), Offset(left + w, yy), grid);
      }
    }
    for (final f in const [0.0, 0.5, 1.0]) {
      final tp = cache.texto('${(g.hi - f * (g.hi - g.lo)).round()}', g.texto);
      tp.paint(canvas, Offset(left - 6 - tp.width, top + f * h - tp.height / 2));
    }
    final a = cache.texto(g.izquierda ?? '', g.texto), b = cache.texto(Tx.ahora, g.texto);
    a.paint(canvas, Offset(left, size.height - a.height));
    b.paint(canvas, Offset(left + w - b.width, size.height - b.height));
    final cu = g.critico ?? g.advertencia;
    if (g.umbral != null && cu != null) {
      final yy = _y(g, top, h, g.umbral!);
      _guion(canvas, left, left + w, yy, Paint()..color = cu.withValues(alpha: 0.55), 4, 4);
      cache.texto(g.umbralTxt ?? '', cu.withValues(alpha: 0.85)).paint(canvas, Offset(left + 4, yy - 14));
    }
  }

  @override
  bool shouldRepaint(covariant _FondoPainter old) => old.g.lo != g.lo || old.g.hi != g.hi || old.g.umbral != g.umbral || old.g.izquierda != g.izquierda || old.g.grilla != g.grilla || old.g.texto != g.texto || old.g.critico != g.critico || old.g.advertencia != g.advertencia;
}

class _CurvaPainter extends CustomPainter {
  final Grafico g;
  final List<double> datos;
  final Color desde, hasta;
  final _Cache cache;
  final double dpr;
  /// La serie principal lleva relleno y marcador; la segunda sólo la línea.
  final bool principal;
  _CurvaPainter(this.g, this.datos, this.desde, this.hasta, this.cache, this.dpr, {this.principal = true}) : super(repaint: g.desliza || desde != hasta ? g.anim : null);

  void _preparar(Size size, double top, double w, double h) {
    final d = datos;
    if (cache.version == g.version && cache.size == size && cache.lo == g.lo && cache.hi == g.hi && cache.desliza == g.desliza) return;
    cache
      ..version = g.version
      ..size = size
      ..lo = g.lo
      ..hi = g.hi
      ..desliza = g.desliza
      ..dx = w / (math.max(g.total, d.length) - (g.desliza ? 2 : 1));
    // Curva Catmull-Rom → Bézier en coordenadas locales (x = i·dx), alineada a la derecha.
    final x0 = (math.max(g.total, d.length) - d.length) * cache.dx;
    final pts = [for (var i = 0; i < d.length; i++) Offset(x0 + i * cache.dx, _y(g, top, h, d[i]))];
    final p = Path()..moveTo(pts[0].dx, pts[0].dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = i > 0 ? pts[i - 1] : pts[i], p1 = pts[i], p2 = pts[i + 1], p3 = i + 2 < pts.length ? pts[i + 2] : p2;
      const k = 0.18;
      p.cubicTo(p1.dx + (p2.dx - p0.dx) * k, p1.dy + (p2.dy - p0.dy) * k, p2.dx - (p3.dx - p1.dx) * k, p2.dy - (p3.dy - p1.dy) * k, p2.dx, p2.dy);
    }
    cache.linea = p;
    cache.relleno = Path.from(p)
      ..lineTo(pts.last.dx, top + h)
      ..lineTo(pts.first.dx, top + h)
      ..close();
    cache.color = null;
    cache.imagen?.dispose();
    cache.imagen = null;
  }

  void _curva(Canvas canvas, Color color) {
    if (principal) canvas.drawPath(cache.relleno, Paint()..shader = cache.shader);
    canvas.drawPath(
      cache.linea,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final d = datos;
    if (d.length < 2) return;
    final (:left, :top, :w, :h) = _geo(g, size);
    _preparar(size, top, w, h);
    final t = g.desliza ? g.anim.value : 0.0;
    final color = Color.lerp(desde, hasta, desde == hasta ? 1.0 : g.anim.value)!;
    if (cache.color != color) {
      cache.color = color;
      cache.shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [color.withValues(alpha: 0.42), color.withValues(alpha: 0.0)])
          .createShader(Rect.fromLTWH(0, top, 10, h));
      cache.imagen?.dispose();
      cache.imagen = null;
    }

    canvas.save();
    canvas.clipRect(Rect.fromLTWH(left, 0, w, size.height));
    canvas.translate(left - t * cache.dx, 0);
    final enMovimiento = !Diag.sinImagen && t > 0 && t < 1 && desde == hasta;
    if (enMovimiento) {
      // Rasterizar la curva cuesta (Skia la suaviza por CPU): se hace una vez por dato y el deslizamiento mueve la imagen.
      if (cache.imagen == null) {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec)..scale(dpr);
        _curva(c, color);
        final pic = rec.endRecording();
        cache.imagen = pic.toImageSync(((cache.dx * (math.max(g.total, d.length) - 1) + 4) * dpr).ceil(), (size.height * dpr).ceil());
        pic.dispose();
      }
      canvas.scale(1 / dpr);
      canvas.drawImage(cache.imagen!, Offset.zero, Paint()..filterQuality = FilterQuality.low);
    } else {
      _curva(canvas, color); // en reposo, vectorial y nítida
    }
    canvas.restore();

    if (g.ejes && principal) {
      final n = d.length;
      final v = g.desliza && n > 1 ? d[n - 2] + (d[n - 1] - d[n - 2]) * t : d[n - 1];
      final p = Offset(left + w, _y(g, top, h, v));
      canvas.drawCircle(p, 4 + 5 * (1 - t), Paint()..color = color.withValues(alpha: 0.25 * (1 - t) + 0.12));
      canvas.drawCircle(p, 3.4, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _CurvaPainter old) =>
      old.g.version != g.version || old.datos != datos || old.hasta != hasta || old.desde != desde || old.g.lo != g.lo || old.g.hi != g.hi || old.g.desliza != g.desliza || old.dpr != dpr;
}

class Anillo extends CustomPainter {
  final double f;
  final Color color, pista;
  Anillo(this.f, this.color, this.pista);

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(6, 6, size.width - 12, size.height - 12);
    canvas.drawArc(r, 0, math.pi * 2, false, Paint()
      ..color = pista
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9);
    if (f <= 0) return;
    canvas.drawArc(
      r,
      -math.pi / 2,
      math.pi * 2 * f.clamp(0, 1),
      false,
      Paint()
        ..shader = SweepGradient(colors: [color.withValues(alpha: 0.6), color], transform: const GradientRotation(-math.pi / 2)).createShader(r)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 9,
    );
  }

  @override
  bool shouldRepaint(covariant Anillo old) => old.f != f || old.color != color || old.pista != pista;
}

/// Reduce [v] a como máximo [max] valores sin perder picos (M4 simplificado): conserva el primero y el último
/// y, de lo que queda en medio, el mínimo y el máximo de cada cubo en orden temporal.
/// Muestras (2 s) que necesita un gráfico de tiempo antes de dibujarse: un minuto. Antes dice «Juntando datos…».
const minimoGrafico = 30;

List<double> reducirConPicos(List<double> v, int max) {
  if (v.length <= max || max < 4) return v.length <= max ? v : v.sublist(v.length - max);
  final cubos = (max - 2) ~/ 2;
  final medio = v.length - 2;
  final out = <double>[v.first];
  for (var c = 0; c < cubos; c++) {
    final a = 1 + c * medio ~/ cubos, b = 1 + (c + 1) * medio ~/ cubos;
    if (b <= a) continue;
    var iMin = a, iMax = a;
    for (var i = a; i < b; i++) {
      if (v[i] < v[iMin]) iMin = i;
      if (v[i] > v[iMax]) iMax = i;
    }
    if (iMin == iMax) {
      out.add(v[iMin]);
    } else if (iMin < iMax) {
      out..add(v[iMin])..add(v[iMax]);
    } else {
      out..add(v[iMax])..add(v[iMin]);
    }
  }
  out.add(v.last);
  return out;
}
