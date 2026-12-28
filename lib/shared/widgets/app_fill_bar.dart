import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';

/// A pill filled from the reading edge, with no semantics of its own.
class AppFillBar extends StatelessWidget {
  const AppFillBar({
    required this.share,
    required this.tint,
    required this.thickness,
    super.key,
  });

  /// From 0 to 1.
  final double share;
  final Color tint;
  final double thickness;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(thickness / 2),
    child: SizedBox(
      height: thickness,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tint.withValues(alpha: AppColors.washShare * 2),
        ),
        child: FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: share,
          child: ColoredBox(color: tint),
        ),
      ),
    ),
  );
}
