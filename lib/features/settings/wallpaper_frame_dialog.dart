import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/icons/icon_picture.dart';
import '../../data/wallpaper/wallpaper_picture.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/nudge_keys.dart';
import '../../shared/widgets/app_modal.dart';

typedef WallpaperFraming = ({int quarterTurns, WallpaperFocus focus});

/// How [image] is turned and which point of it stays in sight, or null when
/// cancelled. The dialog takes [image] over: its closing transition still
/// paints it after this returns.
Future<WallpaperFraming?> showWallpaperFrameDialog(
  BuildContext context,
  ui.Image image, {
  WallpaperFocus focus = WallpaperFocus.centre,
}) => showAppDialog<WallpaperFraming>(
  context: context,
  builder: (context) => _WallpaperFrameDialog(image: image, focus: focus),
);

/// Where in [image] a colour is taken from, turned by [quarterTurns] as well.
/// Takes [image] over, as [showWallpaperFrameDialog] does.
Future<WallpaperFraming?> showColorPointDialog(
  BuildContext context,
  ui.Image image,
) => showAppDialog<WallpaperFraming>(
  context: context,
  builder: (context) => _WallpaperFrameDialog(
    image: image,
    focus: WallpaperFocus.centre,
    title: AppLocalizations.of(context).appearanceThemePhotoTitle,
    hint: AppLocalizations.of(context).appearanceThemePhotoHint,
    showsWindows: false,
  ),
);

/// A press moves the mark by this share of the picture.
const double _nudgeStep = 0.02;

class _WallpaperFrameDialog extends StatefulWidget {
  const _WallpaperFrameDialog({
    required this.image,
    required this.focus,
    this.title,
    this.hint,
    this.showsWindows = true,
  });

  final ui.Image image;
  final WallpaperFocus focus;

  /// The wallpaper's own wording when null.
  final String? title;
  final String? hint;

  /// Whether the screens the picture is cut to are outlined.
  final bool showsWindows;

  @override
  State<_WallpaperFrameDialog> createState() => _WallpaperFrameDialogState();
}

class _WallpaperFrameDialogState extends State<_WallpaperFrameDialog> {
  late final ValueNotifier<WallpaperFocus> _focus = ValueNotifier(widget.focus);
  final ValueNotifier<bool> _focusShown = ValueNotifier(false);
  int _quarterTurns = 0;

  Size get _turnedSize {
    final width = widget.image.width.toDouble();
    final height = widget.image.height.toDouble();
    return _quarterTurns.isOdd ? Size(height, width) : Size(width, height);
  }

  @override
  void dispose() {
    _focus.dispose();
    _focusShown.dispose();
    widget.image.dispose();
    super.dispose();
  }

  void _set(double x, double y) =>
      _focus.value = WallpaperFocus(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));

  void _place(Offset position, Size shown) =>
      _set(position.dx / shown.width, position.dy / shown.height);

  void _nudge(NudgeIntent intent) => _set(
    _focus.value.x + intent.dx * _nudgeStep,
    _focus.value.y + intent.dy * _nudgeStep,
  );

  void _rotate() => setState(() {
    _quarterTurns = (_quarterTurns + 1) % 4;
    _focus.value = _focus.value.turnedClockwise();
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final hint = widget.hint ?? l10n.wallpaperFrameHint;

    return AppDialog(
      icon: AppIcons.picture,
      title: widget.title ?? l10n.wallpaperFrameTitle,
      // Not scrolled: a scroll view would take the drag from the picture.
      content: Flexible(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    hint,
                    style: context.typography.label.copyWith(
                      color: context.colors.textMuted,
                    ),
                  ),
                ),
                SizedBox(width: spacing.sm),
                AppIconButton(
                  icon: AppIcons.rotate,
                  tooltip: l10n.wallpaperFrameRotate,
                  onPressed: _rotate,
                ),
              ],
            ),
            SizedBox(height: spacing.lg),
            Flexible(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final shown = applyBoxFit(
                    BoxFit.contain,
                    _turnedSize,
                    constraints.biggest,
                  ).destination;
                  return Center(
                    child: FocusableActionDetector(
                      shortcuts: nudgeKeys,
                      actions: {
                        NudgeIntent: CallbackAction<NudgeIntent>(
                          onInvoke: _nudge,
                        ),
                      },
                      onShowFocusHighlight: (shown) =>
                          _focusShown.value = shown,
                      child: Semantics(
                        label: hint,
                        child: GestureDetector(
                          onTapDown: (details) =>
                              _place(details.localPosition, shown),
                          onPanUpdate: (details) =>
                              _place(details.localPosition, shown),
                          child: CustomPaint(
                            size: shown,
                            painter: _FramePainter(
                              image: widget.image,
                              quarterTurns: _quarterTurns,
                              focus: _focus,
                              shade: context.colors.scrim,
                              mark: context.colors.accent,
                              focusShown: _focusShown,
                              focusRing: context.colors.accentText,
                              showsWindows: widget.showsWindows,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      answers: [
        AppAnswer.dismiss(
          label: l10n.commonCancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(
          label: l10n.commonApply,
          onPressed: () =>
              Navigator.of(context)
                  .pop((quarterTurns: _quarterTurns, focus: _focus.value)),
        ),
      ],
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter({
    required this.image,
    required this.quarterTurns,
    required this.focus,
    required this.shade,
    required this.mark,
    required this.focusShown,
    required this.focusRing,
    required this.showsWindows,
  }) : super(repaint: Listenable.merge([focus, focusShown]));

  static const double _markRadius = 12;

  /// A phone held upright and a wide window: the two ends of what the main
  /// screen can be.
  static const double _uprightAspect = 9 / 20;
  static const double _wideAspect = 16 / 9;

  static const double _dash = 8;

  final ui.Image image;
  final int quarterTurns;
  final ValueListenable<WallpaperFocus> focus;
  final Color shade;
  final Color mark;
  final ValueListenable<bool> focusShown;
  final Color focusRing;
  final bool showsWindows;

  @override
  void paint(Canvas canvas, Size size) {
    final turnedWidth = quarterTurns.isOdd ? image.height : image.width;
    canvas
      ..save()
      ..scale(size.width / turnedWidth);
    drawTurnedImage(
      canvas,
      image,
      quarterTurns,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
    if (showsWindows) {
      final upright = focus.value.windowIn(size, _uprightAspect);
      final wide = focus.value.windowIn(size, _wideAspect);
      for (final (width, color) in [(4.0, shade), (2.0, mark)]) {
        final stroke = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color;
        canvas
          ..drawRect(upright.deflate(1), stroke)
          ..drawPath(_dashed(Path()..addRect(wide.deflate(1))), stroke);
      }
    }
    final centre = Offset(
      focus.value.x * size.width,
      focus.value.y * size.height,
    );
    canvas
      ..drawCircle(
        centre,
        _markRadius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = shade,
      )
      ..drawCircle(
        centre,
        _markRadius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = mark,
      );
    if (focusShown.value) {
      canvas.drawRect(
        (Offset.zero & size).deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = focusRing,
      );
    }
  }

  static Path _dashed(Path source) {
    final dashed = Path();
    for (final metric in source.computeMetrics()) {
      for (var start = 0.0; start < metric.length; start += _dash * 2) {
        dashed.addPath(metric.extractPath(start, start + _dash), Offset.zero);
      }
    }
    return dashed;
  }

  @override
  bool shouldRepaint(_FramePainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.quarterTurns != quarterTurns ||
      oldDelegate.focus != focus ||
      oldDelegate.shade != shade ||
      oldDelegate.mark != mark ||
      oldDelegate.focusShown != focusShown ||
      oldDelegate.focusRing != focusRing ||
      oldDelegate.showsWindows != showsWindows;
}
