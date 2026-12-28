import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../icons/app_icons.dart';
import 'app_glyph_button.dart';
import 'app_selection.dart';

@immutable
class AppSegment<T> {
  const AppSegment({
    required this.value,
    required this.label,
    this.icon,
    this.enabled = true,
  });

  final T value;
  final String label;
  final IconData? icon;

  /// Greyed rather than hidden, or the setting reads as gone.
  final bool enabled;
}

/// Two or three segments. Anything longer belongs in a list.
class AppSegmented<T> extends StatelessWidget {
  const AppSegmented({
    required this.segments,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final List<AppSegment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radii = context.radii;
    final spacing = context.spacing;

    return Container(
      padding: EdgeInsets.symmetric(horizontal: spacing.xs),
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        borderRadius: radii.mdAll,
      ),
      // Width follows label length, so no translation cuts the longer label.
      child: Row(
        children: [
          for (final segment in segments)
            Expanded(
              flex: segment.label.characters.length.clamp(4, 64),
              child: _Segment<T>(
                segment: segment,
                selected: segment.value == value,
                onTap: () => onChanged(segment.value),
              ),
            ),
        ],
      ),
    );
  }
}

class _Segment<T> extends StatelessWidget {
  const _Segment({
    required this.segment,
    required this.selected,
    required this.onTap,
  });

  final AppSegment<T> segment;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final motion = context.motion;

    final disabled = !segment.enabled;
    final icon = segment.icon;
    final ink = selected ? colors.onAccent : colors.textMuted;

    // No label: the text inside is the same string, and both would be read out.
    return Semantics(
      button: true,
      selected: selected,
      enabled: segment.enabled,
      child: GestureDetector(
        onTap: selected || disabled ? null : onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          alignment: Alignment.center,
          child: AnimatedContainer(
            duration: motion.menu,
            curve: motion.standard,
            padding: EdgeInsets.symmetric(vertical: context.spacing.sm),
            decoration: BoxDecoration(
              color: selected ? colors.accent : Colors.transparent,
              borderRadius: context.radii.smAll,
            ),
            alignment: Alignment.center,
            child: Opacity(
              opacity: disabled ? controlDisabledOpacity : 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: AppIconSize.sm, color: ink),
                    SizedBox(width: context.spacing.sm),
                  ],
                  Flexible(
                    child: Text(
                      segment.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.typography.label.copyWith(color: ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

@immutable
class AppIconSegment<T> {
  const AppIconSegment({
    required this.value,
    required this.icon,
    required this.label,
  });

  final T value;
  final IconData icon;
  final String label;
}

/// Hands over the pressed segment too, for what spreads from it.
typedef AppSegmentSelected<T> = void Function(T value, BuildContext segment);

/// Icons alone, for a value a row already names. The selection flows to the
/// next one: its leading edge sets off first and the trailing one catches up.
class AppIconSegmented<T> extends StatefulWidget {
  const AppIconSegmented({
    required this.segments,
    required this.value,
    required this.onSelected,
    super.key,
  });

  final List<AppIconSegment<T>> segments;
  final T value;
  final AppSegmentSelected<T> onSelected;

  @override
  State<AppIconSegmented<T>> createState() => _AppIconSegmentedState<T>();
}

class _AppIconSegmentedState<T> extends State<AppIconSegmented<T>>
    with SingleTickerProviderStateMixin {
  static const double _cell = kMinInteractiveDimension;

  late final AnimationController _flow = AnimationController(vsync: this);

  /// In cells from the start. The indicator spans `start..end`.
  late double _fromStart = _index.toDouble();
  late double _fromEnd = _fromStart + 1;

  int get _index => math.max(
    0,
    widget.segments.indexWhere((segment) => segment.value == widget.value),
  );

  @override
  void didUpdateWidget(AppIconSegmented<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.segments.indexWhere(
      (segment) => segment.value == oldWidget.value,
    );
    if (before == _index) return;
    final (start, end) = _edges(_flow.value);
    _fromStart = start;
    _fromEnd = end;
    _flow
      ..duration = context.motion.screen
      ..forward(from: 0);
  }

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }

  (double, double) _edges(double t) {
    final target = _index.toDouble();
    final forward = target >= _fromStart;
    final curve = context.motion.standard;
    final lead = Interval(0, 0.65, curve: curve).transform(t);
    final lag = Interval(0.35, 1, curve: curve).transform(t);
    return (
      lerpDouble(_fromStart, target, forward ? lag : lead) ?? target,
      lerpDouble(_fromEnd, target + 1, forward ? lead : lag) ?? target + 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final segments = widget.segments;

    return Container(
      padding: EdgeInsets.symmetric(horizontal: spacing.xs),
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        borderRadius: context.radii.mdAll,
      ),
      child: SizedBox(
        width: _cell * segments.length,
        height: _cell,
        child: AnimatedBuilder(
          animation: _flow,
          builder: (context, _) {
            final (start, end) = _edges(_flow.value);
            return Stack(
              children: [
                PositionedDirectional(
                  start: start * _cell,
                  width: (end - start) * _cell,
                  top: spacing.xs,
                  bottom: spacing.xs,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.accent,
                      borderRadius: context.radii.smAll,
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var index = 0; index < segments.length; index++)
                      Semantics(
                        selected: index == _index,
                        child: Builder(
                          builder: (cell) => AppGlyphButton(
                            icon: segments[index].icon,
                            tooltip: segments[index].label,
                            semanticLabel: segments[index].label,
                            color:
                                Color.lerp(
                                  colors.textMuted,
                                  colors.onAccent,
                                  (math.min(end, index + 1.0) -
                                          math.max(start, index.toDouble()))
                                      .clamp(0.0, 1.0),
                                ) ??
                                colors.textMuted,
                            onPressed: () {
                              if (index == _index) return;
                              widget.onSelected(segments[index].value, cell);
                            },
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
