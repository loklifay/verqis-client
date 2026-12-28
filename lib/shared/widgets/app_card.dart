import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import 'app_pressable.dart';
import 'app_surface.dart';
import 'raised_ground.dart';

class AppCard extends StatelessWidget {
  const AppCard({
    required this.child,
    this.padding,
    this.onTap,
    this.onLongPress,
    this.raised = false,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool raised;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final radii = context.radii;
    final content = Padding(
      padding: padding ?? EdgeInsets.all(context.spacing.lg),
      child: raised ? child : CardGround(child: child),
    );

    return AppSurface(
      color: raised ? colors.surfaceRaised : colors.surface,
      borderRadius: radii.lgAll,
      child: Material(
        type: MaterialType.transparency,
        child: onTap == null && onLongPress == null
            ? content
            : AppPressable(
                borderRadius: radii.lgAll,
                onTap: onTap,
                onLongPress: onLongPress,
                child: content,
              ),
      ),
    );
  }
}
