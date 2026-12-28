import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../icons/app_icons.dart';
import 'app_pressable.dart';
import 'raised_ground.dart';

/// [soft] and [softDanger] are the tone washed over the ground and written in
/// it: an action that does not shout.
enum AppButtonVariant { filled, tonal, text, danger, soft, softDanger }

const double _iconSize = 18;

class AppButton extends StatelessWidget {
  const AppButton({
    required this.label,
    required this.onPressed,
    this.variant = AppButtonVariant.filled,
    this.icon,
    this.loading = false,
    this.expand = false,
    this.focusNode,
    this.autofocus = false,
    this.semanticsLabel,
    super.key,
  });

  final String label;

  /// Read out instead of [label] where several buttons bear the same one.
  final String? semanticsLabel;
  final VoidCallback? onPressed;
  final AppButtonVariant variant;
  final IconData? icon;
  final bool loading;
  final bool expand;
  final FocusNode? focusNode;
  final bool autofocus;

  bool get _enabled => onPressed != null && !loading;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radii = context.radii;
    final spacing = context.spacing;

    final (background, foreground) = switch (variant) {
      AppButtonVariant.filled => (colors.accent, colors.onAccent),
      AppButtonVariant.tonal => (
        RaisedGround.of(context) ? colors.inset : colors.surfaceRaised,
        colors.textPrimary,
      ),
      AppButtonVariant.text => (Colors.transparent, colors.accentText),
      AppButtonVariant.danger => (colors.danger, colors.onAccent),
      AppButtonVariant.soft => (
        Color.alphaBlend(
          colors.accent.withValues(alpha: 0.16),
          colors.surfaceRaised,
        ),
        colors.accentText,
      ),
      AppButtonVariant.softDanger => (
        Color.alphaBlend(
          colors.danger.withValues(alpha: 0.18),
          colors.surfaceRaised,
        ),
        colors.danger,
      ),
    };
    final opacity = _enabled ? 1.0 : 0.4;

    // No label: the text below is the same string, and both would be read out.
    return Semantics(
      button: true,
      enabled: _enabled,
      child: Opacity(
        opacity: opacity,
        child: AppPressable(
          color: background,
          borderRadius: radii.mdAll,
          onTap: _enabled ? onPressed : null,
          focusNode: focusNode,
          autofocus: autofocus,
          // A centring `Container` would grow to the whole offered height.
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: spacing.xl),
              child: Row(
                mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (loading)
                    AppButtonSpinner(color: foreground)
                  else if (icon != null)
                    Icon(icon, size: _iconSize, color: foreground),
                  if (loading || icon != null) SizedBox(width: spacing.sm),
                  Flexible(
                    child: Text(
                      label,
                      semanticsLabel: semanticsLabel,
                      style: context.typography.label.copyWith(
                        color: foreground,
                      ),
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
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

class AppButtonSpinner extends StatelessWidget {
  const AppButtonSpinner({
    required this.color,
    this.size = _iconSize,
    super.key,
  });

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: CircularProgressIndicator(strokeWidth: 2, color: color),
  );
}

/// Square, with the tonal fill and minimum height of an [AppButton], so the
/// two mix in one row.
class AppSquareButton extends StatelessWidget {
  const AppSquareButton({
    required IconData this.icon,
    required this.label,
    required this.onPressed,
    this.danger = false,
    this.loading = false,
    this.compact = false,
    super.key,
  }) : child = null;

  /// A mark of its own, such as a server's icon, in place of the glyph.
  const AppSquareButton.child({
    required Widget this.child,
    required this.label,
    required this.onPressed,
    this.compact = false,
    super.key,
  }) : icon = null,
       danger = false,
       loading = false;

  static const double _size = 48;

  static const double _compactSize = 40;

  final IconData? icon;
  final Widget? child;

  /// Not drawn, but a tooltip and a screen reader need it.
  final String label;

  final VoidCallback? onPressed;
  final bool danger;
  final bool loading;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final foreground = danger ? colors.danger : colors.textPrimary;
    final edge = compact ? _compactSize : _size;

    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: label,
        child: Opacity(
          opacity: onPressed == null ? 0.4 : 1,
          child: AppPressable(
            color: RaisedGround.of(context)
                ? colors.inset
                : colors.surfaceRaised,
            borderRadius: context.radii.mdAll,
            onTap: loading ? null : onPressed,
            child: SizedBox.square(
              dimension: edge,
              child: loading
                  ? Padding(
                      padding: EdgeInsets.all((edge - _iconSize) / 2),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: foreground,
                      ),
                    )
                  : switch ((icon, child)) {
                      (final IconData glyph?, _) => Icon(
                        glyph,
                        size: AppIconSize.md,
                        color: foreground,
                      ),
                      (null, final Widget mark?) => Center(
                        child: IconTheme.merge(
                          data: IconThemeData(color: foreground),
                          child: mark,
                        ),
                      ),
                      (null, null) => const SizedBox.shrink(),
                    },
            ),
          ),
        ),
      ),
    );
  }
}
