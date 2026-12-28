import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/icons/icon_picture.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/nudge_keys.dart';
import '../../shared/widgets/app_modal.dart';

/// The square of [image] to keep, or null when cancelled. The dialog takes
/// [image] over: its closing transition still paints it after this returns.
Future<IconCrop?> showIconCropDialog(BuildContext context, ui.Image image) =>
    showAppDialog<IconCrop>(
      context: context,
      builder: (context) => _IconCropDialog(image: image),
    );

enum _CropMode { centered, free }

/// A press moves the frame by this share of the shorter side.
const double _nudgeStep = 0.02;

class _IconCropDialog extends StatefulWidget {
  const _IconCropDialog({required this.image});

  final ui.Image image;

  @override
  State<_IconCropDialog> createState() => _IconCropDialogState();
}

class _IconCropDialogState extends State<_IconCropDialog> {
  final ValueNotifier<IconCrop> _crop = ValueNotifier(IconCrop.whole);
  final ValueNotifier<bool> _focusShown = ValueNotifier(false);
  _CropMode _mode = _CropMode.centered;
  double _sideAtScaleStart = 1;

  Size get _turnedSize => _crop.value.turned(
    Size(widget.image.width.toDouble(), widget.image.height.toDouble()),
  );

  @override
  void dispose() {
    _crop.dispose();
    _focusShown.dispose();
    widget.image.dispose();
    super.dispose();
  }

  void _set({double? centerX, double? centerY, double? side}) {
    final current = _crop.value;
    final centered = _mode == _CropMode.centered;
    _crop.value = IconCrop(
      centerX: centered ? 0.5 : centerX ?? current.centerX,
      centerY: centered ? 0.5 : centerY ?? current.centerY,
      side: side ?? current.side,
      quarterTurns: current.quarterTurns,
    ).within(_turnedSize);
  }

  void _reset() => _set(centerX: 0.5, centerY: 0.5, side: IconCrop.whole.side);

  void _rotate() => setState(() {
    _crop.value = _crop.value.turnedClockwise();
    _set();
  });

  void _nudge(NudgeIntent intent) {
    final turned = _turnedSize;
    final step = _nudgeStep * turned.shortestSide;
    _set(
      centerX: _crop.value.centerX + intent.dx * step / turned.width,
      centerY: _crop.value.centerY + intent.dy * step / turned.height,
    );
  }

  void _setMode(_CropMode mode) {
    setState(() => _mode = mode);
    _set();
  }

  /// [delta] is in the pixels of the picture as shown, [shown] across.
  void _move(Offset delta, Size shown) => _set(
    centerX: _crop.value.centerX + delta.dx / shown.width,
    centerY: _crop.value.centerY + delta.dy / shown.height,
  );

  void _onScaleUpdate(ScaleUpdateDetails details, Size shown) {
    if (_mode == _CropMode.free) _move(details.focalPointDelta, shown);
    if (details.scale != 1) _set(side: _sideAtScaleStart * details.scale);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => _set(
        side: _crop.value.side * math.pow(2, -event.scrollDelta.dy / 400),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return AppDialog(
      icon: AppIcons.picture,
      title: l10n.iconCropTitle,
      // Not scrolled: a scroll view would take the drag and the wheel from the frame.
      content: Flexible(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: AppSegmented<_CropMode>(
                    segments: [
                      AppSegment(
                        value: _CropMode.centered,
                        label: l10n.iconCropCentered,
                      ),
                      AppSegment(
                        value: _CropMode.free,
                        label: l10n.iconCropFree,
                      ),
                    ],
                    value: _mode,
                    onChanged: _setMode,
                  ),
                ),
                SizedBox(width: spacing.sm),
                AppIconButton(
                  icon: AppIcons.rotate,
                  tooltip: l10n.iconCropRotate,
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
                    Size(
                      constraints.maxWidth,
                      math.min(constraints.maxWidth, constraints.maxHeight),
                    ),
                  ).destination;
                  return Center(
                    child: FocusableActionDetector(
                      enabled: _mode == _CropMode.free,
                      shortcuts: nudgeKeys,
                      actions: {
                        NudgeIntent: CallbackAction<NudgeIntent>(
                          onInvoke: _nudge,
                        ),
                      },
                      onShowFocusHighlight: (shown) =>
                          _focusShown.value = shown,
                      child: Listener(
                        onPointerSignal: _onPointerSignal,
                        child: GestureDetector(
                          onDoubleTap: _reset,
                          onScaleStart: (_) =>
                              _sideAtScaleStart = _crop.value.side,
                          onScaleUpdate: (details) =>
                              _onScaleUpdate(details, shown),
                          child: CustomPaint(
                            size: shown,
                            painter: _CropAreaPainter(
                              image: widget.image,
                              crop: _crop,
                              shade: context.colors.scrim,
                              frame: context.colors.accent,
                              focusShown: _focusShown,
                              focusRing: context.colors.accentText,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            SizedBox(height: spacing.lg),
            ValueListenableBuilder<IconCrop>(
              valueListenable: _crop,
              builder: (context, crop, _) => _SizeSlider(
                image: widget.image,
                crop: crop,
                onChanged: (side) => _set(side: side),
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
          onPressed: () => Navigator.of(context).pop(_crop.value),
        ),
      ],
    );
  }
}

/// Whole percent of the shorter side, next to the icon as the list draws it.
class _SizeSlider extends StatelessWidget {
  const _SizeSlider({
    required this.image,
    required this.crop,
    required this.onChanged,
  });

  final ui.Image image;
  final IconCrop crop;
  final ValueChanged<double> onChanged;

  static const double _previewSize = 48;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final percent = (crop.side * 100).round();
    final title = l10n.iconCropSize;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: context.typography.body.copyWith(
                        color: context.colors.textPrimary,
                      ),
                    ),
                  ),
                  SizedBox(width: context.spacing.sm),
                  Text(
                    l10n.iconCropSizeValue(percent),
                    style: context.typography.mono.copyWith(
                      color: context.colors.textSecondary,
                    ),
                  ),
                ],
              ),
              Semantics(
                label: title,
                child: Slider(
                  value: percent.toDouble(),
                  min: IconCrop.minimumSide * 100,
                  max: 100,
                  divisions: 90,
                  semanticFormatterCallback: (chosen) =>
                      l10n.iconCropSizeValue(chosen.round()),
                  onChanged: (chosen) => onChanged(chosen.round() / 100),
                ),
              ),
            ],
          ),
        ),
        SizedBox(width: context.spacing.md),
        ExcludeSemantics(
          child: ClipRRect(
            // The radius of a picture icon in the list.
            borderRadius: BorderRadius.circular(_previewSize * 0.18),
            child: CustomPaint(
              size: const Size.square(_previewSize),
              painter: _CropPreviewPainter(image: image, crop: crop),
            ),
          ),
        ),
      ],
    );
  }
}

class _CropAreaPainter extends CustomPainter {
  _CropAreaPainter({
    required this.image,
    required this.crop,
    required this.shade,
    required this.frame,
    required this.focusShown,
    required this.focusRing,
  }) : super(repaint: Listenable.merge([crop, focusShown]));

  final ui.Image image;
  final ValueListenable<IconCrop> crop;
  final Color shade;
  final Color frame;
  final ValueListenable<bool> focusShown;
  final Color focusRing;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final turned = crop.value.turned(
      Size(image.width.toDouble(), image.height.toDouble()),
    );
    canvas
      ..save()
      ..scale(size.width / turned.width);
    drawTurnedImage(
      canvas,
      image,
      crop.value.quarterTurns,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
    final square = crop.value.rectIn(size);
    canvas
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(bounds)
          ..addRect(square),
        Paint()..color = shade,
      )
      ..drawRect(
        square,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = shade,
      )
      ..drawRect(
        square,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = frame,
      );
    if (focusShown.value) {
      canvas.drawRect(
        bounds.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = focusRing,
      );
    }
  }

  @override
  bool shouldRepaint(_CropAreaPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.crop != crop ||
      oldDelegate.shade != shade ||
      oldDelegate.frame != frame ||
      oldDelegate.focusShown != focusShown ||
      oldDelegate.focusRing != focusRing;
}

class _CropPreviewPainter extends CustomPainter {
  _CropPreviewPainter({required this.image, required this.crop});

  final ui.Image image;
  final IconCrop crop;

  @override
  void paint(Canvas canvas, Size size) {
    final square = crop.rectIn(
      crop.turned(Size(image.width.toDouble(), image.height.toDouble())),
    );
    canvas
      ..scale(size.width / square.width)
      ..translate(-square.left, -square.top);
    drawTurnedImage(
      canvas,
      image,
      crop.quarterTurns,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_CropPreviewPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.crop != crop;
}
