import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../app/theme/wallpaper_providers.dart';
import '../../data/platform/platform_providers.dart';
import '../../domain/settings/haze_look.dart';

/// The chosen picture, blobs or haze under the theme's background, filling
/// what it is given. Its own repaint layer, so the ring's animation does not
/// redraw the picture and the blur every frame.
class WallpaperBackdrop extends ConsumerWidget {
  const WallpaperBackdrop({super.key});

  static const double _blurSigma = 12;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final fade = ColoredBox(
      color: colors.background.withValues(
        alpha: ref.watch(wallpaperFadeControllerProvider) / 100,
      ),
    );
    final tone = ref.watch(blobToneControllerProvider);
    final pattern = ref.watch(blobPatternControllerProvider);
    final kind = ref.watch(wallpaperKindControllerProvider);
    Widget drawn(Widget ground) => RepaintBoundary(
      child: Stack(fit: StackFit.expand, children: [ground, fade]),
    );

    switch (kind) {
      case WallpaperKind.none:
        return const SizedBox.shrink();
      case WallpaperKind.blobs || WallpaperKind.haze:
        final haze = kind == WallpaperKind.haze;
        final program = haze ? ref.watch(hazeProgramProvider).value : null;
        if (!haze && !ref.watch(blobsMovingControllerProvider)) {
          return drawn(
            CustomPaint(
              painter: BlobsPainter(
                colors: colors,
                tone: tone,
                pattern: pattern,
              ),
            ),
          );
        }
        return drawn(
          LiveBackdrop(
            colors: colors,
            tone: tone,
            pattern: pattern,
            haze: haze ? ref.watch(hazeLookControllerProvider) : null,
            program: program,
            flash: ref.watch(backdropFlashControllerProvider),
            clock: ref.watch(backdropClockProvider),
            moves:
                context.blurs &&
                !(ref.watch(powerSavingProvider).value ?? false),
          ),
        );
      case WallpaperKind.picture:
        final picture = ref.watch(shownWallpaperProvider);
        if (picture == null) return const SizedBox.shrink();
        final focus = ref.watch(wallpaperFocusControllerProvider);
        final image = Image.memory(
          picture,
          fit: BoxFit.cover,
          alignment: Alignment(focus.x * 2 - 1, focus.y * 2 - 1),
          gaplessPlayback: true,
          excludeFromSemantics: true,
        );
        return drawn(
          ref.watch(wallpaperBlurControllerProvider)
              ? ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: _blurSigma,
                    sigmaY: _blurSigma,
                  ),
                  child: image,
                )
              : image,
        );
    }
  }
}

/// Blobs that drift, or the haze given a [program] and [haze] numbers.
/// Painted at most [BackdropClock.framesPerSecond] times a second and only when
/// it [moves]: not on a television, under reduced motion or in power saving.
class LiveBackdrop extends StatefulWidget {
  const LiveBackdrop({
    required this.colors,
    required this.tone,
    required this.pattern,
    required this.haze,
    required this.program,
    required this.flash,
    required this.clock,
    required this.moves,
    super.key,
  });

  final AppColors colors;
  final BlobTone tone;
  final int pattern;
  final HazeLook? haze;
  final ui.FragmentProgram? program;

  /// When the tunnel last came up or went down.
  final DateTime? flash;
  final BackdropClock clock;
  final bool moves;

  @override
  State<LiveBackdrop> createState() => _LiveBackdropState();
}

class _LiveBackdropState extends State<LiveBackdrop>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  ui.FragmentShader? _shader;

  @override
  void initState() {
    super.initState();
    _shader = widget.program?.fragmentShader();
    if (widget.moves) unawaited(_ticker.start());
  }

  @override
  void didUpdateWidget(LiveBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.program != widget.program) {
      _shader?.dispose();
      _shader = widget.program?.fragmentShader();
    }
    if (widget.moves && !_ticker.isActive) {
      unawaited(_ticker.start());
    } else if (!widget.moves && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _shader?.dispose();
    super.dispose();
  }

  void _tick(Duration _) => widget.clock.advance(
    SchedulerBinding.instance.currentFrameTimeStamp,
    haze: widget.haze,
    flash: widget.flash,
  );

  @override
  Widget build(BuildContext context) {
    final shader = _shader;
    final haze = widget.haze;
    return CustomPaint(
      painter: shader != null && haze != null
          ? HazePainter(
              shader: shader,
              colors: widget.colors,
              tone: widget.tone,
              look: haze,
              pattern: widget.pattern,
              motion: widget.clock,
            )
          : BlobsPainter(
              colors: widget.colors,
              tone: widget.tone,
              pattern: widget.pattern,
              motion: widget.clock,
            ),
    );
  }
}

/// The colour of a blob turned [turn] degrees from the accent and stepped
/// [step] in lightness from the first shade.
Color _backdropColor(
  AppColors colors,
  BlobTone tone, {
  required double turn,
  required double step,
}) {
  final accent = HSLColor.fromColor(colors.accent);
  final saturation = tone == BlobTone.shades
      ? 0.0
      : math.min(accent.saturation, 0.75);
  return HSLColor.fromAHSL(1, (accent.hue + turn) % 360, saturation, switch ((
    saturation == 0,
    colors.isDark,
  )) {
    (true, true) => 0.85 - step,
    (true, false) => 0.15 + step,
    (false, true) => 0.55,
    (false, false) => 0.6,
  }).toColor();
}

/// Three soft blobs on the theme's background: the accent's hue and its two
/// neighbours, or [BlobTone.shades] standing out by lightness alone. A neutral
/// accent gives shades either way. With [motion] they drift and breathe.
class BlobsPainter extends CustomPainter {
  BlobsPainter({
    required this.colors,
    required this.tone,
    this.pattern = BlobPatternController.first,
    this.motion,
  }) : super(repaint: motion);

  final AppColors colors;
  final BlobTone tone;

  /// Seeds the layout, so a pattern looks the same on every screen and start.
  final int pattern;

  final ValueListenable<({double phase, double glow})>? motion;

  /// How far a drifting blob strays, as a share of the screen.
  static const double _drift = 0.08;

  /// Where a blob stands as shares of the screen, how far its hue turns from
  /// the accent and how far its shade steps from the first.
  static List<({Offset at, double size, double turn, double step})> _layoutOf(
    int pattern,
  ) {
    if (pattern == BlobPatternController.first) {
      return const [
        (at: Offset(0.15, 0.18), size: 0.8, turn: -45, step: 0),
        (at: Offset(0.95, 0.45), size: 0.8, turn: 0, step: 0.1),
        (at: Offset(0.3, 0.88), size: 0.8, turn: 50, step: 0.2),
      ];
    }
    final random = math.Random(pattern);
    double between(double low, double high) =>
        low + random.nextDouble() * (high - low);
    final count = 3 + random.nextInt(3);
    return [
      for (var index = 0; index < count; index++)
        (
          at: Offset(between(-0.1, 1.1), between(-0.05, 1.05)),
          size: between(0.5, 1),
          turn: between(-70, 70),
          step: index * 0.08,
        ),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    // A blob is larger than its share of the screen and must not spill past it.
    canvas
      ..save()
      ..clipRect(area)
      ..drawRect(area, Paint()..color = colors.background);
    // Scaled so blobs drift at a few screen widths a minute, not a second.
    final phase = (motion?.value.phase ?? 0) * 20;
    for (final (index, blob) in _layoutOf(pattern).indexed) {
      final stray = Offset(
        math.sin(phase * 0.7 + index * 1.3),
        math.cos(phase * 0.5 + index * 2.1),
      );
      final at = blob.at + stray * (motion == null ? 0 : _drift);
      final centre = Offset(size.width * at.dx, size.height * at.dy);
      final breath = motion == null ? 1 : 1 + 0.05 * math.sin(phase + index);
      final radius = size.shortestSide * blob.size * breath;
      final color = _backdropColor(
        colors,
        tone,
        turn: blob.turn,
        step: blob.step,
      );
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..shader = ui.Gradient.radial(centre, radius, [
            color.withValues(alpha: 0.85),
            color.withValues(alpha: 0),
          ]),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(BlobsPainter oldDelegate) =>
      oldDelegate.colors != colors ||
      oldDelegate.tone != tone ||
      oldDelegate.pattern != pattern ||
      oldDelegate.motion != motion;
}

/// The haze shader over the whole area, in the colours the blobs would have.
class HazePainter extends CustomPainter {
  HazePainter({
    required this.shader,
    required this.colors,
    required this.tone,
    required this.look,
    required this.pattern,
    required this.motion,
  }) : super(repaint: motion);

  final ui.FragmentShader shader;
  final AppColors colors;
  final BlobTone tone;
  final HazeLook look;
  final int pattern;
  final ValueListenable<({double phase, double glow})> motion;

  @override
  void paint(Canvas canvas, Size size) {
    final now = motion.value;
    final palette = [
      for (final (turn, step) in const [(-45.0, 0.0), (0.0, 0.1), (50.0, 0.2)])
        _backdropColor(colors, tone, turn: turn, step: step),
    ];
    var index = 0;
    void put(double value) => shader.setFloat(index++, value);
    void putColor(Color color) {
      put(color.r);
      put(color.g);
      put(color.b);
    }

    put(size.width);
    put(size.height);
    put(now.phase);
    put(look.swirl);
    put(look.vividness);
    put(now.glow);
    put(pattern.toDouble());
    putColor(colors.background);
    palette.forEach(putColor);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(HazePainter oldDelegate) =>
      oldDelegate.shader != shader ||
      oldDelegate.colors != colors ||
      oldDelegate.tone != tone ||
      oldDelegate.look != look ||
      oldDelegate.pattern != pattern ||
      oldDelegate.motion != motion;
}
