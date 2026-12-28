import 'package:material_ui/material_ui.dart';

import '../../app/theme/accent.dart';
import '../../app/theme/tokens/tokens.dart';

/// Painted at the lightness the current theme would give each hue.
class AccentHueSlider extends StatelessWidget {
  const AccentHueSlider({
    required this.hue,
    required this.onChanged,
    required this.onCommitted,
    required this.semanticLabel,
    super.key,
  });

  final double hue;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onCommitted;
  final String semanticLabel;

  static const int _stops = 12;

  @override
  Widget build(BuildContext context) {
    final palette = context.colors;
    return AppGradientSlider(
      value: hue,
      maximum: 360,
      semanticLabel: semanticLabel,
      semanticValue: '${hue.round()}°',
      gradient: LinearGradient(
        colors: [
          for (var stop = 0; stop <= _stops; stop++)
            accentFill(
              AccentSettings(hue: stop * 360 / _stops, saturation: 1),
              palette,
            ),
        ],
      ),
      onChanged: onChanged,
      onCommitted: onCommitted,
    );
  }
}

class AccentSaturationSlider extends StatelessWidget {
  const AccentSaturationSlider({
    required this.hue,
    required this.saturation,
    required this.onChanged,
    required this.onCommitted,
    required this.semanticLabel,
    super.key,
  });

  final double hue;
  final double saturation;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onCommitted;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final palette = context.colors;
    return AppGradientSlider(
      value: saturation,
      maximum: 1,
      semanticLabel: semanticLabel,
      semanticValue: '${(saturation * 100).round()}%',
      gradient: LinearGradient(
        colors: [
          accentFill(AccentSettings(hue: hue, saturation: 0), palette),
          accentFill(AccentSettings(hue: hue, saturation: 1), palette),
        ],
      ),
      onChanged: onChanged,
      onCommitted: onCommitted,
    );
  }
}

/// Public because the palette generator needs three tracks.
class AppGradientSlider extends StatelessWidget {
  const AppGradientSlider({
    required this.value,
    required this.maximum,
    required this.gradient,
    required this.onChanged,
    required this.semanticLabel,
    required this.semanticValue,
    this.onCommitted,
    super.key,
  });

  final double value;
  final double maximum;
  final Gradient gradient;
  final ValueChanged<double> onChanged;

  /// For a caller too expensive to answer every move of the drag.
  final ValueChanged<double>? onCommitted;

  final String semanticLabel;
  final String semanticValue;

  /// The row is [kMinInteractiveDimension] tall: a 24 px thumb is too small for a
  /// finger.
  static const double _track = 14;
  static const double _thumb = 24;

  void _report(double localX, double width, {bool settled = false}) {
    final usable = width - _thumb;
    if (usable <= 0) return;
    final position = (localX - _thumb / 2).clamp(0.0, usable);
    final chosen = position / usable * maximum;
    onChanged(chosen);
    if (settled) onCommitted?.call(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Semantics(
      slider: true,
      label: semanticLabel,
      value: semanticValue,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final fraction = maximum == 0
              ? 0.0
              : (value / maximum).clamp(0.0, 1.0);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) =>
                _report(details.localPosition.dx, width, settled: true),
            onHorizontalDragStart: (details) =>
                _report(details.localPosition.dx, width),
            onHorizontalDragUpdate: (details) =>
                _report(details.localPosition.dx, width),
            onHorizontalDragEnd: (_) => onCommitted?.call(value),
            child: SizedBox(
              height: kMinInteractiveDimension,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  Center(
                    child: Container(
                      height: _track,
                      margin: EdgeInsets.symmetric(horizontal: _thumb / 2),
                      decoration: BoxDecoration(
                        gradient: gradient,
                        borderRadius: BorderRadius.circular(_track / 2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: fraction * (width - _thumb),
                    child: Container(
                      width: _thumb,
                      height: _thumb,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.accentText,
                        border: Border.all(color: colors.background, width: 3),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class AppSliderLabel extends StatelessWidget {
  const AppSliderLabel({required this.title, required this.value, super.key});

  final String title;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: context.spacing.sm),
    child: Row(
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
          value,
          style: context.typography.mono.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
      ],
    ),
  );
}
