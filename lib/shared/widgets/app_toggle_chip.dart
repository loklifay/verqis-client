import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';

/// A pill that narrows a list while it is pressed in.
class AppToggleChip extends StatelessWidget {
  const AppToggleChip({
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    // The pill is drawn smaller than its row, the whole height takes the tap.
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: Center(
            child: AnimatedContainer(
              duration: context.motion.menu,
              curve: context.motion.standard,
              padding: EdgeInsets.symmetric(
                horizontal: spacing.md,
                vertical: spacing.xs,
              ),
              decoration: BoxDecoration(
                color: selected ? colors.accent : colors.surfaceSunken,
                borderRadius: context.radii.pillAll,
              ),
              child: Text(
                label,
                maxLines: 1,
                style: context.typography.label.copyWith(
                  color: selected ? colors.onAccent : colors.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
