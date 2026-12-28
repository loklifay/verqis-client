import 'package:material_ui/material_ui.dart';

import '../../domain/icons/chosen_icon.dart';
import '../../shared/icons/app_icons.dart';
import '../icons/chosen_icon_view.dart';

/// A category's own icon, or the mark every category without one shares: the
/// folder, or the subscription mark for a list fetched by link.
class CategoryIcon extends StatelessWidget {
  const CategoryIcon({
    required this.icon,
    this.fetched = false,
    this.size = AppIconSize.md,
    this.color,
    super.key,
  });

  final ChosenIcon? icon;
  final bool fetched;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => switch (icon) {
    final ChosenIcon chosen => ChosenIconView(
      icon: chosen,
      size: size,
      color: color,
    ),
    null => Icon(
      fetched ? AppIcons.subscription : AppIcons.group,
      size: size,
      color: color,
    ),
  };
}
