import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show lerpDouble;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../app/theme/wallpaper_contrast.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/settings/connect_button_skin.dart';
import '../../shared/format/session_duration.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/wallpaper_backing.dart';
import 'connection_providers.dart';
import 'next_attempt_providers.dart';

/// The connect button as drawn: it reads no choice and takes no press, so the
/// settings show every skin in any state with it.
class ConnectButtonFace extends StatefulWidget {
  const ConnectButtonFace({
    required this.status,
    required this.skin,
    this.picture,
    this.paused = false,
    this.retrying = false,
    this.focused = false,
    this.elapsed,
    this.diameter = defaultDiameter,
    super.key,
  });

  static const double defaultDiameter = 208;

  final ConnectionStatus status;
  final ConnectButtonSkin skin;

  /// The encoded square that fills the inside, grey until connected.
  final Uint8List? picture;

  final bool paused;

  /// Down until the next try, which the button counts down to.
  final bool retrying;

  final bool focused;

  /// In place of the live session's time.
  final Duration? elapsed;

  final double diameter;

  @override
  State<ConnectButtonFace> createState() => _ConnectButtonFaceState();
}

class _ConnectButtonFaceState extends State<ConnectButtonFace>
    with TickerProviderStateMixin {
  late final AnimationController _engaged = AnimationController(vsync: this);
  late final AnimationController _pulse = AnimationController(vsync: this);

  /// The first status is shown as it stands, not engaged into.
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final motion = context.motion;
    _engaged.duration = motion.engage;
    _pulse.duration = motion.pulse;
    if (!_shown && widget.status == ConnectionStatus.connected) {
      _engaged.value = 1;
    }
    _shown = true;
    _apply();
  }

  @override
  void didUpdateWidget(ConnectButtonFace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != widget.status) _apply();
  }

  @override
  void dispose() {
    _engaged.dispose();
    _pulse.dispose();
    super.dispose();
  }

  void _apply() {
    if (widget.status == ConnectionStatus.connected) {
      _engaged.forward();
    } else {
      _engaged.reverse();
    }
    if (widget.status == ConnectionStatus.connecting &&
        !context.motion.isInstant) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ConnectButtonFace(
      :skin,
      :picture,
      :paused,
      :retrying,
      :elapsed,
      :diameter,
    ) = widget;
    final status = retrying ? ConnectionStatus.disconnected : widget.status;
    final colors = context.colors;
    final filled =
        picture == null &&
        skin == ConnectButtonSkin.disc &&
        status == ConnectionStatus.connected;
    final content = _ConnectContent(
      status: status,
      paused: paused,
      retrying: retrying,
      withGlyph: picture == null,
      elapsed: elapsed,
      color: filled ? colors.onAccent : null,
      backed: picture == null && !filled,
    );

    final face = SizedBox.square(
      dimension: diameter,
      child: AnimatedBuilder(
        animation: Listenable.merge([_engaged, _pulse]),
        builder: (context, child) => CustomPaint(
          painter: _ConnectPainter(
            skin: skin,
            engaged: _engaged.value,
            pulse: _pulse.value,
            focused: widget.focused,
            filled: filled,
            status: status,
            colors: colors,
          ),
          child: child,
        ),
        child: picture == null
            ? Center(
                child: SizedBox(
                  width: diameter * 0.68,
                  child: FittedBox(fit: BoxFit.scaleDown, child: content),
                ),
              )
            : _Pictured(
                bytes: picture,
                skin: skin,
                diameter: diameter,
                engaged: _engaged,
                child: content,
              ),
      ),
    );
    if (!retrying) return face;
    return Stack(
      children: [
        face,
        Positioned.fill(child: _AttemptArc(skin: skin)),
      ],
    );
  }
}

/// The wait running out along the edge, over whatever the skin draws there.
class _AttemptArc extends ConsumerWidget {
  const _AttemptArc({required this.skin});

  final ConnectButtonSkin skin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(nextAttemptCountdownProvider);
    return RepaintBoundary(
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: ref.watch(nextAttemptProvider)?.share ?? 0),
        duration: context.motion.isInstant
            ? Duration.zero
            : const Duration(seconds: 1),
        builder: (context, share, _) => CustomPaint(
          painter: _AttemptPainter(
            skin: skin,
            share: share,
            color: context.colors.warning,
          ),
        ),
      ),
    );
  }
}

/// The picture whole, and the state on a plate over its lower part.
class _Pictured extends StatelessWidget {
  const _Pictured({
    required this.bytes,
    required this.skin,
    required this.diameter,
    required this.engaged,
    required this.child,
  });

  final Uint8List bytes;
  final ConnectButtonSkin skin;
  final double diameter;
  final Animation<double> engaged;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final inset = _pictureInsetOf(skin);
    final side = diameter - 2 * inset;
    final plateHeight = diameter * 0.13;
    final pixels = (side * MediaQuery.devicePixelRatioOf(context)).ceil();

    return Stack(
      alignment: Alignment.center,
      children: [
        ClipPath(
          clipper: ShapeBorderClipper(
            shape: skin == ConnectButtonSkin.tile
                ? RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      diameter * _tileRounding - inset,
                    ),
                  )
                : const CircleBorder(),
          ),
          child: AnimatedBuilder(
            animation: engaged,
            builder: (context, child) => ColorFiltered(
              colorFilter: ColorFilter.matrix(_saturation(engaged.value)),
              child: child,
            ),
            child: Image.memory(
              bytes,
              width: side,
              height: side,
              fit: BoxFit.cover,
              cacheWidth: pixels,
              gaplessPlayback: true,
              excludeFromSemantics: true,
              filterQuality: FilterQuality.medium,
            ),
          ),
        ),
        Align(
          alignment: const Alignment(0, 0.56),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.background.withValues(
                alpha: wallpaperBackingOpacity(
                  background: colors.background,
                  text: colors.textMuted,
                  fadePercent: 0,
                ),
              ),
              borderRadius: BorderRadius.circular(context.radii.pill),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: spacing.md,
                vertical: spacing.xs,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: diameter * 0.42,
                  minHeight: plateHeight,
                  maxHeight: plateHeight,
                ),
                child: FittedBox(child: child),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Grey at 0, the picture's own colours at 1, by the weights of Rec. 709.
List<double> _saturation(double amount) {
  const red = 0.2126;
  const green = 0.7152;
  const blue = 0.0722;
  final grey = 1 - amount;
  return [
    ...[red * grey + amount, green * grey, blue * grey, 0, 0],
    ...[red * grey, green * grey + amount, blue * grey, 0, 0],
    ...[red * grey, green * grey, blue * grey + amount, 0, 0],
    ...[0, 0, 0, 1, 0],
  ];
}

class _ConnectContent extends StatelessWidget {
  const _ConnectContent({
    required this.status,
    required this.paused,
    required this.retrying,
    required this.withGlyph,
    required this.elapsed,
    required this.color,
    required this.backed,
  });

  final ConnectionStatus status;
  final bool paused;
  final bool retrying;

  /// The plate over a picture has room for the figures alone.
  final bool withGlyph;

  final Duration? elapsed;

  /// In place of the timer's colour, over a fill that one would not read on.
  final Color? color;

  /// Whether a wallpaper can show through behind the figures.
  final bool backed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    if (paused && status == ConnectionStatus.disconnected) {
      return _PauseCountdown(backed: backed);
    }
    if (retrying) {
      return _AttemptCountdown(withGlyph: withGlyph, backed: backed);
    }
    final timer = color ?? colors.accentText;
    return switch (status) {
      ConnectionStatus.connected => switch (elapsed) {
        final elapsed? => _Figures(
          text: formatSessionDuration(elapsed),
          color: timer,
          backed: backed,
        ),
        null => _SessionTimer(color: timer, backed: backed),
      },
      ConnectionStatus.connecting => const _ConnectingDots(),
      ConnectionStatus.failed => Icon(
        AppIcons.error,
        size: 56,
        color: colors.danger,
      ),
      ConnectionStatus.disconnected || ConnectionStatus.disconnecting => Icon(
        AppIcons.connect,
        size: 56,
        color: colors.textMuted,
      ),
    };
  }
}

class _Figures extends StatelessWidget {
  const _Figures({
    required this.text,
    required this.color,
    required this.backed,
  });

  final String text;
  final Color color;
  final bool backed;

  @override
  Widget build(BuildContext context) {
    final figures = Text(
      text,
      style: context.typography.display.copyWith(color: color),
    );
    return backed ? WallpaperBacking(text: color, child: figures) : figures;
  }
}

class _PauseCountdown extends ConsumerWidget {
  const _PauseCountdown({required this.backed});

  final bool backed;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _Figures(
    text: formatCountdown(ref.watch(pauseCountdownControllerProvider)),
    color: context.colors.textSecondary,
    backed: backed,
  );
}

class _AttemptCountdown extends ConsumerWidget {
  const _AttemptCountdown({required this.withGlyph, required this.backed});

  final bool withGlyph;
  final bool backed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final figures = _Figures(
      text: formatCountdown(ref.watch(nextAttemptCountdownProvider)),
      color: context.colors.textPrimary,
      backed: backed,
    );
    if (!withGlyph) return figures;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.connect, size: 56, color: context.colors.textMuted),
        SizedBox(height: context.spacing.sm),
        figures,
      ],
    );
  }
}

/// Ticks once a second in its own widget so the screen around it never rebuilds.
class _SessionTimer extends ConsumerWidget {
  const _SessionTimer({required this.color, required this.backed});

  final Color color;
  final bool backed;

  @override
  Widget build(BuildContext context, WidgetRef ref) => _Figures(
    text: formatSessionDuration(
      ref.watch(connectionDurationControllerProvider),
    ),
    color: color,
    backed: backed,
  );
}

class _ConnectingDots extends StatefulWidget {
  const _ConnectingDots();

  @override
  State<_ConnectingDots> createState() => _ConnectingDotsState();
}

class _ConnectingDotsState extends State<_ConnectingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (context.motion.isInstant) {
      _controller.value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < 3; index++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Opacity(
                opacity: _opacityFor(index),
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.accentText,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  double _opacityFor(int index) {
    final phase = (_controller.value - index / 3) % 1;
    return 0.3 + 0.7 * (phase < 0.5 ? phase * 2 : (1 - phase) * 2);
  }
}

/// How deep from the edge the state is drawn. The focus ring and the picture
/// stand inside it.
double _bandOf(ConnectButtonSkin skin) => switch (skin) {
  ConnectButtonSkin.ring ||
  ConnectButtonSkin.disc ||
  ConnectButtonSkin.tile => 5,
  ConnectButtonSkin.arc => 8,
  ConnectButtonSkin.ticks => 14,
};

const double _focusGap = 6;
const double _focusStroke = 3;

double _pictureInsetOf(ConnectButtonSkin skin) =>
    _bandOf(skin) + _focusGap + _focusStroke + 2;

/// The corner of the tile as a share of its side.
const double _tileRounding = 0.28;

class _ConnectPainter extends CustomPainter {
  const _ConnectPainter({
    required this.skin,
    required this.engaged,
    required this.pulse,
    required this.focused,
    required this.filled,
    required this.status,
    required this.colors,
  });

  final ConnectButtonSkin skin;

  /// How far the button has travelled towards its raised look, 0 to 1.
  final double engaged;

  final double pulse;

  /// Inside the state's band: outside it would paint past the square.
  final bool focused;

  /// The inside is covered by the accent, so the focus is drawn over it.
  final bool filled;

  final ConnectionStatus status;
  final AppColors colors;

  static const double _engagedStroke = 2;
  static const double _haloDepth = 0.45;

  static const double _arcSweep = math.pi * 1.5;
  static const double _arcPieceGap = math.pi / 7;

  static const int _tickCount = 60;
  static const int _failedTickStep = 5;

  Color get _stateColor => switch (status) {
    ConnectionStatus.failed => colors.danger,
    ConnectionStatus.disconnected => colors.textMuted,
    _ => colors.accentText,
  };

  /// The share lit while connecting, short of whole even when held still.
  double get _lit => 0.3 + 0.5 * pulse;

  @override
  void paint(Canvas canvas, Size size) {
    switch (skin) {
      case ConnectButtonSkin.ring ||
          ConnectButtonSkin.disc ||
          ConnectButtonSkin.tile:
        _paintOutlined(canvas, size);
      case ConnectButtonSkin.arc:
        _paintArc(canvas, size);
      case ConnectButtonSkin.ticks:
        _paintTicks(canvas, size);
    }
    if (focused) {
      _outline(
        canvas,
        size,
        _bandOf(skin) + _focusGap + _focusStroke / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _focusStroke
          ..color = filled ? colors.onAccent : colors.textPrimary,
      );
    }
  }

  /// The button's own shape, [inset] from the edge.
  void _outline(Canvas canvas, Size size, double inset, Paint paint) {
    if (skin == ConnectButtonSkin.tile) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(inset),
          Radius.circular(
            math.max(0, size.shortestSide * _tileRounding - inset),
          ),
        ),
        paint,
      );
    } else {
      canvas.drawCircle(
        size.center(Offset.zero),
        size.shortestSide / 2 - inset,
        paint,
      );
    }
  }

  void _paintOutlined(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final color = _stateColor;
    final width =
        switch (status) {
          ConnectionStatus.disconnected => 2.0,
          ConnectionStatus.failed => 4.0,
          _ => 3.0,
        } +
        _engagedStroke * engaged;

    if (pulse > 0) {
      _outline(
        canvas,
        size,
        width / 2 - pulse * 8,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color.withValues(alpha: 0.35 * (1 - pulse)),
      );
    }

    if (skin != ConnectButtonSkin.ring) {
      _outline(canvas, size, 0, Paint()..color = colors.surfaceRaised);
    }

    if (engaged > 0 && skin == ConnectButtonSkin.disc) {
      canvas.drawCircle(
        center,
        radius * engaged,
        Paint()..color = colors.accent,
      );
    } else if (engaged > 0) {
      // A gradient rather than a blur: a blur blooms past its square.
      _outline(
        canvas,
        size,
        width,
        Paint()
          ..shader =
              RadialGradient(
                colors: [
                  color.withValues(alpha: 0),
                  color.withValues(alpha: 0.22 * engaged),
                ],
                stops: const [1 - _haloDepth, 1],
              ).createShader(
                Rect.fromCircle(center: center, radius: radius - width),
              ),
      );
    }

    _outline(
      canvas,
      size,
      width / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color,
    );
  }

  void _paintArc(Canvas canvas, Size size) {
    final band = _bandOf(skin);
    final rect = (Offset.zero & size).deflate(band / 2);
    void arc(double middle, double sweep, double width, Color color) =>
        canvas.drawArc(
          rect,
          middle - sweep / 2,
          sweep,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeWidth = width
            ..color = color,
        );
    const top = -math.pi / 2;
    final color = _stateColor;

    switch (status) {
      case ConnectionStatus.failed:
        const piece = (_arcSweep - 2 * _arcPieceGap) / 3;
        for (final step in const [-1, 0, 1]) {
          arc(top + step * (piece + _arcPieceGap), piece, band, color);
        }
      case ConnectionStatus.connecting:
        arc(top, _arcSweep, 3, colors.textMuted.withValues(alpha: 0.5));
        arc(top, _arcSweep * _lit, band, color);
      case ConnectionStatus.disconnected:
        arc(top, _arcSweep, 3, color);
      case ConnectionStatus.connected || ConnectionStatus.disconnecting:
        arc(
          top,
          lerpDouble(_arcSweep, 2 * math.pi, engaged) ?? _arcSweep,
          lerpDouble(3, band, engaged) ?? band,
          color,
        );
    }
  }

  void _paintTicks(Canvas canvas, Size size) {
    const rest = 6.0;
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final whole = _bandOf(skin);
    final color = _stateColor;
    final failed = status == ConnectionStatus.failed;
    final connecting = status == ConnectionStatus.connecting;

    for (var tick = 0; tick < _tickCount; tick++) {
      if (failed && tick % _failedTickStep != 0) continue;
      final fromTop = math.min(tick, _tickCount - tick) / (_tickCount / 2);
      final lit = !connecting || fromTop <= _lit;
      final length = switch (status) {
        ConnectionStatus.failed => whole,
        ConnectionStatus.connecting => lit ? 10.0 : rest,
        _ => lerpDouble(rest, whole, engaged) ?? rest,
      };
      final width = failed ? 5.0 : 2 + engaged;
      final angle = 2 * math.pi * tick / _tickCount - math.pi / 2;
      final ray = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(
        center + ray * (radius - width / 2),
        center + ray * (radius - length + width / 2),
        Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = width
          ..color = lit ? color : colors.textMuted.withValues(alpha: 0.5),
      );
    }
  }

  @override
  bool shouldRepaint(_ConnectPainter oldDelegate) =>
      skin != oldDelegate.skin ||
      engaged != oldDelegate.engaged ||
      pulse != oldDelegate.pulse ||
      focused != oldDelegate.focused ||
      filled != oldDelegate.filled ||
      status != oldDelegate.status ||
      colors != oldDelegate.colors;
}

class _AttemptPainter extends CustomPainter {
  const _AttemptPainter({
    required this.skin,
    required this.share,
    required this.color,
  });

  final ConnectButtonSkin skin;
  final double share;
  final Color color;

  static const double _width = 5;
  static const double _top = -math.pi / 2;

  @override
  void paint(Canvas canvas, Size size) {
    if (share <= 0) return;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = _width
      ..color = color;
    final edge = (Offset.zero & size).deflate(_width / 2);
    switch (skin) {
      case ConnectButtonSkin.ring || ConnectButtonSkin.disc:
        canvas.drawArc(edge, _top, 2 * math.pi * share, false, stroke);
      case ConnectButtonSkin.tile:
        final outline = _tileFromTop(
          edge,
          size.shortestSide * _tileRounding - _width / 2,
        ).computeMetrics().first;
        canvas.drawPath(outline.extractPath(0, outline.length * share), stroke);
      case ConnectButtonSkin.arc:
        const sweep = _ConnectPainter._arcSweep;
        canvas.drawArc(edge, _top - sweep / 2, sweep * share, false, stroke);
      case ConnectButtonSkin.ticks:
        const count = _ConnectPainter._tickCount;
        final center = size.center(Offset.zero);
        final radius = size.shortestSide / 2;
        for (var tick = 0; tick < (count * share).ceil(); tick++) {
          final angle = 2 * math.pi * tick / count + _top;
          final ray = Offset(math.cos(angle), math.sin(angle));
          canvas.drawLine(
            center + ray * (radius - 1.5),
            center + ray * (radius - 10),
            stroke..strokeWidth = 3,
          );
        }
    }
  }

  @override
  bool shouldRepaint(_AttemptPainter oldDelegate) =>
      skin != oldDelegate.skin ||
      share != oldDelegate.share ||
      color != oldDelegate.color;
}

/// Clockwise from the middle of the top edge, where a circle's arc starts too.
Path _tileFromTop(Rect rect, double rounding) {
  final corner = Radius.circular(rounding);
  return Path()
    ..moveTo(rect.center.dx, rect.top)
    ..lineTo(rect.right - rounding, rect.top)
    ..arcToPoint(Offset(rect.right, rect.top + rounding), radius: corner)
    ..lineTo(rect.right, rect.bottom - rounding)
    ..arcToPoint(Offset(rect.right - rounding, rect.bottom), radius: corner)
    ..lineTo(rect.left + rounding, rect.bottom)
    ..arcToPoint(Offset(rect.left, rect.bottom - rounding), radius: corner)
    ..lineTo(rect.left, rect.top + rounding)
    ..arcToPoint(Offset(rect.left + rounding, rect.top), radius: corner)
    ..close();
}
