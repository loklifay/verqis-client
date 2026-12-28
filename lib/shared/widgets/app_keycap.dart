import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';

/// A key to press, drawn as one. Null is a key still to come.
class AppKeycap extends StatelessWidget {
  const AppKeycap({required this.label, this.outlined = false, super.key});

  final String? label;

  /// A quiet hint beside a row's own label.
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final text = label;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: spacing.sm,
        vertical: outlined ? 0 : spacing.xs,
      ),
      decoration: outlined
          ? BoxDecoration(
              border: Border.all(
                color: colors.textMuted.withValues(alpha: 0.4),
              ),
              borderRadius: context.radii.smAll,
            )
          : BoxDecoration(
              color: colors.surfaceRaised,
              borderRadius: context.radii.smAll,
            ),
      child: Text(
        text ?? '···',
        style: context.typography.label.copyWith(
          color: text == null || outlined
              ? colors.textMuted
              : colors.textPrimary,
        ),
      ),
    );
  }
}
