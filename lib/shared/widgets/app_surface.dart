import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/glass_look.dart';
import 'glass_backdrop.dart';

/// A pane in the theme's material. Solid, it is [color]. Glass adds grain, a
/// sheen and a lit rim. A [floating] pane blurs what moves under it, any other
/// shows its piece of the copy [GlassBackdropScope] blurred once.
class AppSurface extends StatelessWidget {
  const AppSurface({
    required this.child,
    this.color,
    this.borderRadius = BorderRadius.zero,
    this.floating = false,
    this.part = GlassPart.cards,
    super.key,
  });

  final Widget child;

  /// The surface colour by default.
  final Color? color;

  final BorderRadiusGeometry borderRadius;
  final bool floating;

  /// Which pane this is, for whether it draws the rim.
  final GlassPart part;

  /// Of the colour, where a floating pane cannot blur: what moves under it
  /// would otherwise read through.
  static const double _unblurredShare = 0.94;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final fill = color ?? colors.surface;
    final glass = context.glass;
    if (glass == null) {
      return ClipRRect(
        borderRadius: borderRadius,
        child: ColoredBox(color: fill, child: child),
      );
    }

    final blurs = floating && context.blurs && glass.blur > 0;
    final radius = borderRadius.resolve(Directionality.of(context));
    Widget pane = CustomPaint(
      painter: _GlassFill(
        fill: floating && !blurs
            ? fill.withValues(alpha: math.max(fill.a, _unblurredShare))
            : fill,
        finish: glass,
        dark: colors.isDark,
      ),
      foregroundPainter: glass.edge > 0 && context.glassRims(part)
          ? _GlassEdge(
              radius: radius,
              strength: glass.edge,
              light: colors.isDark ? Colors.white : colors.textPrimary,
            )
          : null,
      child: child,
    );
    if (blurs) {
      pane = BackdropFilter.grouped(filter: glassFilterOf(glass), child: pane);
    } else if (GlassBackdropScope.sampleOf(context) case final sample?) {
      pane = Stack(
        children: [
          Positioned.fill(
            child: GlassSample(
              sample: sample,
              scroll: Scrollable.maybeOf(context)?.position,
            ),
          ),
          pane,
        ],
      );
    }
    return ClipRRect(borderRadius: radius, child: pane);
  }
}

/// The blur of [finish], with its saturation over it.
ui.ImageFilter glassFilterOf(GlassFinish finish) {
  final blur = ui.ImageFilter.blur(sigmaX: finish.blur, sigmaY: finish.blur);
  if (finish.saturation == 1) return blur;
  return ui.ImageFilter.compose(
    outer: ColorFilter.matrix(_saturation(finish.saturation)),
    inner: blur,
  );
}

/// Rec. 709 luminance keeps the brightness while the colour grows.
List<double> _saturation(double amount) {
  const red = 0.2126;
  const green = 0.7152;
  const blue = 0.0722;
  final rest = 1 - amount;
  return [
    red * rest + amount, green * rest, blue * rest, 0, 0, //
    red * rest, green * rest + amount, blue * rest, 0, 0,
    red * rest, green * rest, blue * rest + amount, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

class _GlassFill extends CustomPainter {
  const _GlassFill({
    required this.fill,
    required this.finish,
    required this.dark,
  });

  final Color fill;
  final GlassFinish finish;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas.drawRect(area, Paint()..color = fill);
    if (finish.sheen) {
      canvas.drawRect(
        area,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [
            Colors.white.withValues(alpha: dark ? 0.08 : 0.35),
            Colors.white.withValues(alpha: 0),
          ]),
      );
    }
    if (finish.grain > 0) {
      canvas.drawRect(
        area,
        Paint()
          ..shader = _grain
          ..color = Colors.black.withValues(
            alpha: finish.grain * (dark ? 1 : 0.7),
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_GlassFill oldDelegate) =>
      oldDelegate.fill != fill ||
      oldDelegate.finish != finish ||
      oldDelegate.dark != dark;
}

/// One tile of noise for every pane, drawn once: half its specks light and
/// half dark, so it mattes without shifting the tone.
final ImageShader _grain = () {
  const side = 96;
  final random = math.Random(7);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  for (final shade in [Colors.white, Colors.black]) {
    final points = Float32List(side * side ~/ 4);
    for (var index = 0; index < points.length; index++) {
      points[index] = random.nextDouble() * side;
    }
    canvas.drawRawPoints(
      ui.PointMode.points,
      points,
      Paint()
        ..color = shade
        ..strokeWidth = 1,
    );
  }
  final tile = recorder.endRecording().toImageSync(side, side);
  return ImageShader(
    tile,
    TileMode.repeated,
    TileMode.repeated,
    Matrix4.identity().storage,
  );
}();

/// A thin rim all the way round, lit brighter at the top start. The light
/// reaches a fixed distance, so a tall list has the same rim as a short card.
class _GlassEdge extends CustomPainter {
  const _GlassEdge({
    required this.radius,
    required this.strength,
    required this.light,
  });

  final BorderRadius radius;
  final double strength;
  final Color light;

  static const double _rimShare = 0.4;
  static const double _reach = 160;

  @override
  void paint(Canvas canvas, Size size) {
    final rim = radius.toRRect(Offset.zero & size).deflate(0.5);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas
      ..drawRRect(
        rim,
        stroke..color = light.withValues(alpha: strength * _rimShare),
      )
      ..drawRRect(
        rim,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..shader = ui.Gradient.linear(
            Offset.zero,
            const Offset(_reach, _reach),
            [
              light.withValues(alpha: strength * (1 - _rimShare)),
              light.withValues(alpha: 0),
            ],
          ),
      );
  }

  @override
  bool shouldRepaint(_GlassEdge oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.strength != strength ||
      oldDelegate.light != light;
}
