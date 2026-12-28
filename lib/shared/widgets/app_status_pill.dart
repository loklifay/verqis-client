import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import 'app_stage.dart';

/// How something stands, as a tinted pill beside a heading: the
/// [AppStatusLine] for a header with room at its end.
class AppStatusPill extends StatelessWidget {
  const AppStatusPill({required this.text, required this.tone, super.key});

  final String text;
  final AppStatusTone tone;

  static const double _dot = 6;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final tint = tone.color(context.colors);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tint.withValues(alpha: AppColors.washShare * 2),
        borderRadius: context.radii.pillAll,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: spacing.sm + spacing.xs / 2,
          vertical: spacing.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: Container(
                width: _dot,
                height: _dot,
                decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
              ),
            ),
            SizedBox(width: spacing.xs + spacing.xs / 2),
            Flexible(
              child: Text(
                text,
                style: context.typography.label.copyWith(color: tint),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
