import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/switch_style.dart';
import '../../features/settings/privacy_providers.dart';
import '../icons/app_icons.dart';
import 'app_list_tile.dart';

/// An unselected control is outlined: its fill sits within 1.2:1 of `surface`
/// and disappears.
const double _controlOutlineWidth = 1.5;

/// One value, so an unreachable switch and an unreachable row read the same.
const double controlDisabledOpacity = 0.4;

/// Two physical pixels at 1x. 1.8 and 2.5 straddle a pixel column and blur.
const double _markStroke = 2;

Paint _markPen(Color color) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = _markStroke
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..color = color;

class AppSwitch extends StatelessWidget {
  const AppSwitch({
    required this.value,
    required this.onChanged,
    required this.label,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// Required but nullable: null where the surrounding row is the control, which
  /// drops this one out of the semantic tree.
  final String? label;

  static const double _height = 28;
  static const double _gap = 3;

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    final look = context.switchLook.drawn;

    return _Toggle(
      value: value,
      onChanged: onChanged,
      label: label,
      role: _ToggleRole.toggled,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: value ? 1 : 0),
        duration: motion.sheet,
        curve: motion.standard,
        builder: (context, progress, _) => switch (look.track) {
          SwitchTrack.regular => _RegularSwitch(look: look, progress: progress),
          SwitchTrack.thin => _ThinSwitch(look: look, progress: progress),
        },
      ),
    );
  }
}

/// The accent's light around what is on, in [progress] of its strength.
List<BoxShadow>? _glow(BuildContext context, SwitchLook look, double progress) {
  if (!look.glow || context.glass == null || progress == 0) return null;
  final accent = context.colors.accent;
  return [
    BoxShadow(
      color: accent.withValues(alpha: 0.55 * progress),
      blurRadius: 10,
      spreadRadius: 1,
    ),
  ];
}

bool _onThumb(SwitchMarks marks) =>
    marks == SwitchMarks.ringBar || marks == SwitchMarks.crossCheck;

/// The thumb rides inside the track, which takes the accent or, unfilled,
/// only outlines itself in it.
class _RegularSwitch extends StatelessWidget {
  const _RegularSwitch({required this.look, required this.progress});

  final SwitchLook look;

  /// 0 is off, 1 is on, in between while the thumb travels.
  final double progress;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final rect = look.shape == SwitchShape.rect;
    final half = look.thumb == SwitchThumb.half;
    final thumbMarks = _onThumb(look.marks);
    // A light plate needs the sunken track, a round thumb the raised one.
    final plate = rect || half;
    final width = half
        ? 60.0
        : rect
        ? 54.0
        : 46.0;
    final radius = rect ? context.radii.sm : AppSwitch._height / 2;
    final inset = plate
        ? const EdgeInsets.all(AppSwitch._gap - _controlOutlineWidth)
        : const EdgeInsets.symmetric(horizontal: AppSwitch._gap);
    final inner = width - 2 * _controlOutlineWidth - inset.horizontal;
    final ground = plate ? colors.surfaceSunken : colors.surfaceRaised;
    final offThumb = plate ? colors.surfaceRaised : colors.textMuted;
    final onThumb = look.filled ? colors.onAccent : colors.accent;
    final offMark = plate ? colors.textMuted : colors.surfaceRaised;
    final onMark = look.filled ? colors.accent : colors.onAccent;
    final thumbSize = half
        ? Size(inner / 2, 22)
        : rect
        ? const Size(24, 22)
        // Unfilled and unmarked, the thumb grows to say on.
        : Size.square(look.filled || thumbMarks ? 20 : 14 + 6 * progress);

    final thumb = Container(
      width: thumbSize.width,
      height: thumbSize.height,
      decoration: BoxDecoration(
        color: Color.lerp(offThumb, onThumb, progress),
        border: plate
            ? Border.all(
                color: colors.textMuted.withValues(alpha: 0.4 * (1 - progress)),
              )
            : null,
        borderRadius: BorderRadius.circular(
          rect ? radius - AppSwitch._gap : thumbSize.height / 2,
        ),
      ),
      child: thumbMarks
          ? CustomPaint(
              painter: _SwapMark(
                marks: look.marks,
                progress: progress,
                offColor: offMark,
                onColor: onMark,
              ),
            )
          : null,
    );

    final freeOn = look.filled ? colors.onAccent : colors.accentText;
    final Widget? trackMarks = look.marks != SwitchMarks.track
        ? null
        : half
        // Both cells keep their mark, the one under the thumb takes its tone.
        ? _Cells(
            start: _GlyphMark(
              _Glyph.ring,
              Color.lerp(
                    colors.textPrimary,
                    look.filled ? colors.onAccent : colors.textMuted,
                    progress,
                  ) ??
                  colors.textMuted,
            ),
            end: _GlyphMark(
              _Glyph.bar,
              Color.lerp(colors.textMuted, onMark, progress) ?? onMark,
            ),
          )
        // Only the side the thumb left shows its mark.
        : _Cells(
            start: _GlyphMark(
              _Glyph.bar,
              freeOn.withValues(
                alpha: freeOn.a * (progress * 2 - 1).clamp(0.0, 1.0),
              ),
            ),
            end: _GlyphMark(
              _Glyph.ring,
              colors.textMuted.withValues(
                alpha: colors.textMuted.a * (1 - progress * 2).clamp(0.0, 1.0),
              ),
            ),
          );

    // The outline turns into the fill, so the thumb's inset stays put.
    return Container(
      width: width,
      height: AppSwitch._height,
      padding: inset,
      decoration: BoxDecoration(
        color: look.filled
            ? Color.lerp(ground, colors.accent, progress)
            : ground,
        border: Border.all(
          color:
              Color.lerp(colors.textMuted, colors.accent, progress) ??
              colors.accent,
          width: _controlOutlineWidth,
        ),
        borderRadius: BorderRadius.circular(radius),
        boxShadow: _glow(context, look, progress),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (trackMarks != null && !half) Positioned.fill(child: trackMarks),
          Align(
            alignment: AlignmentDirectional(progress * 2 - 1, 0),
            child: thumb,
          ),
          if (trackMarks != null && half) Positioned.fill(child: trackMarks),
        ],
      ),
    );
  }
}

/// A thin track the larger thumb overhangs, with no room for a mark or a fill.
class _ThinSwitch extends StatelessWidget {
  const _ThinSwitch({required this.look, required this.progress});

  final SwitchLook look;
  final double progress;

  static const double _thumb = 22;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final rect = look.shape == SwitchShape.rect;
    return SizedBox(
      width: 44,
      height: AppSwitch._height,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 36,
            height: 12,
            decoration: BoxDecoration(
              color: Color.lerp(
                colors.textMuted.withValues(alpha: 0.35),
                colors.accent.withValues(alpha: 0.5),
                progress,
              ),
              borderRadius: BorderRadius.circular(rect ? 3 : 6),
            ),
          ),
          Align(
            alignment: AlignmentDirectional(progress * 2 - 1, 0),
            child: Container(
              width: _thumb,
              height: _thumb,
              decoration: BoxDecoration(
                color: Color.lerp(colors.textMuted, colors.accent, progress),
                borderRadius: BorderRadius.circular(
                  rect ? context.radii.sm - AppSwitch._gap : _thumb / 2,
                ),
                boxShadow: _glow(context, look, progress),
              ),
              child: _onThumb(look.marks)
                  ? CustomPaint(
                      painter: _SwapMark(
                        marks: look.marks,
                        progress: progress,
                        offColor: colors.surfaceRaised,
                        onColor: colors.onAccent,
                      ),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// The track split in two, a mark centred in each half.
class _Cells extends StatelessWidget {
  const _Cells({required this.start, required this.end});

  final _GlyphMark start;
  final _GlyphMark end;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final mark in [start, end])
          Expanded(child: CustomPaint(painter: mark)),
      ],
    );
  }
}

enum _Glyph { ring, bar, cross, check }

void _drawGlyph(Canvas canvas, Offset center, _Glyph glyph, Color color) {
  final pen = _markPen(color);
  switch (glyph) {
    case _Glyph.ring:
      canvas.drawCircle(center, 3.6, pen);
    case _Glyph.bar:
      canvas.drawLine(center.translate(0, -4.5), center.translate(0, 4.5), pen);
    case _Glyph.cross:
      const arm = 3.5;
      canvas
        ..drawLine(
          center.translate(-arm, -arm),
          center.translate(arm, arm),
          pen,
        )
        ..drawLine(
          center.translate(arm, -arm),
          center.translate(-arm, arm),
          pen,
        );
    case _Glyph.check:
      canvas.drawPath(_lucideCheck(center, 11), pen);
  }
}

/// Lucide's check, drawn with the switch's stroke instead of the icon font's.
Path _lucideCheck(Offset center, double span) {
  final scale = span / 24;
  final origin = center - const Offset(12, 12) * scale;
  Offset at(double x, double y) => origin + Offset(x, y) * scale;
  return Path()..addPolygon([at(20, 6), at(9, 17), at(4, 12)], false);
}

class _GlyphMark extends CustomPainter {
  const _GlyphMark(this.glyph, this.color);

  final _Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a == 0) return;
    _drawGlyph(canvas, size.center(Offset.zero), glyph, color);
  }

  @override
  bool shouldRepaint(_GlyphMark oldDelegate) =>
      oldDelegate.glyph != glyph || oldDelegate.color != color;
}

/// The off mark fades out over the first half of the travel and the on mark
/// fades in over the second, so the two never overlap.
class _SwapMark extends CustomPainter {
  const _SwapMark({
    required this.marks,
    required this.progress,
    required this.offColor,
    required this.onColor,
  });

  final SwitchMarks marks;
  final double progress;
  final Color offColor;
  final Color onColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final (off, on) = marks == SwitchMarks.crossCheck
        ? (_Glyph.cross, _Glyph.check)
        : (_Glyph.ring, _Glyph.bar);
    final fadeOut = (1 - progress * 2).clamp(0.0, 1.0);
    final fadeIn = (progress * 2 - 1).clamp(0.0, 1.0);
    if (fadeOut > 0) {
      _drawGlyph(
        canvas,
        center,
        off,
        offColor.withValues(alpha: offColor.a * fadeOut),
      );
    }
    if (fadeIn > 0) {
      _drawGlyph(
        canvas,
        center,
        on,
        onColor.withValues(alpha: onColor.a * fadeIn),
      );
    }
  }

  @override
  bool shouldRepaint(_SwapMark oldDelegate) =>
      oldDelegate.marks != marks ||
      oldDelegate.progress != progress ||
      oldDelegate.offColor != offColor ||
      oldDelegate.onColor != onColor;
}

class AppSwitchTile extends StatelessWidget {
  const AppSwitchTile({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.icon,
    this.titlePrivacy,
    this.subtitlePrivacy,
    this.flush = false,
    super.key,
  });

  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? subtitle;
  final IconData? icon;

  /// Null means the text says nothing worth covering.
  final PrivacyCategory? titlePrivacy;
  final PrivacyCategory? subtitlePrivacy;

  /// As [AppListTile.flush].
  final bool flush;

  @override
  Widget build(BuildContext context) {
    final callback = onChanged;
    return Semantics(
      toggled: value,
      child: AppListTile(
        title: title,
        subtitle: subtitle,
        icon: icon,
        titlePrivacy: titlePrivacy,
        subtitlePrivacy: subtitlePrivacy,
        flush: flush,
        onTap: callback == null ? null : () => callback(!value),
        trailing: AppSwitch(value: value, onChanged: onChanged, label: null),
      ),
    );
  }
}

class AppCheckbox extends StatelessWidget {
  const AppCheckbox({
    required this.value,
    required this.onChanged,
    required this.label,
    super.key,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// On the same terms as [AppSwitch.label].
  final String? label;

  /// What is drawn. The pressed area is [kMinInteractiveDimension] around it.
  static const double _size = 22;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final motion = context.motion;
    final look = context.switchLook.drawn;
    final round = look.shape == SwitchShape.round;
    // Unfilled switches bring an outlined box, its check in the accent.
    final mark = look.filled ? colors.onAccent : colors.accentText;

    return _Toggle(
      value: value,
      onChanged: onChanged,
      label: label,
      role: _ToggleRole.checked,
      child: AnimatedContainer(
        duration: motion.listItem,
        curve: motion.standard,
        width: _size,
        height: _size,
        decoration: BoxDecoration(
          color: value && look.filled
              ? colors.accent
              : round
              ? colors.surfaceRaised
              : colors.surfaceSunken,
          border: Border.all(
            color: value ? colors.accent : colors.textMuted,
            width: _controlOutlineWidth,
          ),
          borderRadius: BorderRadius.circular(6),
          boxShadow: _glow(context, look, value ? 1 : 0),
        ),
        child: !value
            ? null
            : round
            ? Icon(AppIcons.check, size: 15, color: mark)
            : CustomPaint(painter: _CheckMark(mark)),
      ),
    );
  }
}

class AppCheckboxTile extends StatelessWidget {
  const AppCheckboxTile({
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.leading,
    this.titlePrivacy,
    this.subtitlePrivacy,
    this.flush = false,
    super.key,
  });

  final String title;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? subtitle;

  final Widget? leading;

  /// Set where the title is a value, such as a name the device resolved.
  final PrivacyCategory? titlePrivacy;
  final PrivacyCategory? subtitlePrivacy;

  /// As [AppListTile.flush].
  final bool flush;

  @override
  Widget build(BuildContext context) {
    final callback = onChanged;
    return Semantics(
      checked: value,
      child: AppListTile(
        title: title,
        titlePrivacy: titlePrivacy,
        subtitle: subtitle,
        subtitlePrivacy: subtitlePrivacy,
        leading: leading,
        flush: flush,
        onTap: callback == null ? null : () => callback(!value),
        trailing: AppCheckbox(value: value, onChanged: onChanged, label: null),
      ),
    );
  }
}

class _CheckMark extends CustomPainter {
  const _CheckMark(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    _lucideCheck(size.center(Offset.zero), 15),
    _markPen(color),
  );

  @override
  bool shouldRepaint(_CheckMark oldDelegate) => oldDelegate.color != color;
}

enum _ToggleRole { toggled, checked }

/// Pressed through a finger-sized box around the smaller drawn [child].
class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.value,
    required this.onChanged,
    required this.label,
    required this.role,
    required this.child,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;
  final _ToggleRole role;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final callback = onChanged;
    final Widget control = Opacity(
      opacity: callback == null ? controlDisabledOpacity : 1,
      child: GestureDetector(
        onTap: callback == null ? null : () => callback(!value),
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(
            minWidth: kMinInteractiveDimension,
            minHeight: kMinInteractiveDimension,
          ),
          alignment: Alignment.center,
          child: child,
        ),
      ),
    );

    final String? name = label;
    return name == null
        ? ExcludeSemantics(child: control)
        : Semantics(
            toggled: role == _ToggleRole.toggled ? value : null,
            checked: role == _ToggleRole.checked ? value : null,
            enabled: callback != null,
            label: name,
            child: control,
          );
  }
}
