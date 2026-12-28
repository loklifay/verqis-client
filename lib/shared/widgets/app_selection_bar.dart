import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_card.dart';
import 'app_screen.dart';
import 'app_selection_keys.dart';

@immutable
class AppSelectionAction {
  const AppSelectionAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.danger = false,
  });

  final IconData icon;
  final String label;

  /// Null while nothing is selected that it could act on.
  final VoidCallback? onPressed;

  final bool danger;
}

/// What a list in selection mode offers: the count, select all, the [actions]
/// and leaving the mode. One row of glyphs, as labels do not fit by a count.
class AppSelectionBar extends StatelessWidget {
  const AppSelectionBar({
    required this.count,
    required this.onSelectAll,
    this.onExtend,
    required this.actions,
    required this.onClose,
    super.key,
  });

  final int count;
  final VoidCallback onSelectAll;

  /// Shift+Up or Shift+Down, where picking out keeps a range.
  final ValueChanged<int>? onExtend;
  final List<AppSelectionAction> actions;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppSelectionKeys(
      onSelectAll: onSelectAll,
      onExtend: onExtend,
      onClose: onClose,
      child: AppCard(
        raised: true,
        padding: EdgeInsetsDirectional.only(start: context.spacing.lg),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '$count',
                semanticsLabel: l10n.commonSelectedCount(count),
                style: context.typography.body,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            AppIconButton(
              icon: AppIcons.check,
              tooltip: l10n.commonSelectAllShown,
              onPressed: onSelectAll,
            ),
            for (final action in actions)
              AppIconButton(
                icon: action.icon,
                tooltip: action.label,
                danger: action.danger,
                onPressed: action.onPressed,
              ),
            AppIconButton(
              icon: AppIcons.close,
              tooltip: l10n.commonCancel,
              onPressed: onClose,
            ),
          ],
        ),
      ),
    );
  }
}
