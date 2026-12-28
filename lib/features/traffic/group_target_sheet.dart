import 'package:material_ui/material_ui.dart';

import '../../domain/icons/chosen_icon.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_dialog.dart';
import 'category_icon.dart';

/// Where a selection goes: a category, out of every one, or one made for it.
sealed class GroupTarget<G> {
  const GroupTarget();
}

final class IntoGroup<G> extends GroupTarget<G> {
  const IntoGroup(this.group);

  final G group;
}

final class OutOfGroups<G> extends GroupTarget<G> {
  const OutOfGroups();
}

final class IntoNewGroup<G> extends GroupTarget<G> {
  const IntoNewGroup();
}

typedef GroupChoice<G> = ({G group, String name, ChosenIcon? icon});

/// The name of a category, made or renamed. Null is «dismissed» or left empty.
Future<String?> askForGroupName(BuildContext context, {String? current}) async {
  final l10n = AppLocalizations.of(context);
  final name = await showTextDialog(
    context,
    title: current == null ? l10n.splitGroupTitle : l10n.splitGroupRenameTitle,
    header: l10n.splitGroupName,
    current: current,
    privacy: PrivacyCategory.rules,
  );
  return name == null || name.isEmpty ? null : name;
}

/// Null is «dismissed». [offersOut] adds the way out of every category.
Future<GroupTarget<G>?> askForGroupTarget<G>(
  BuildContext context, {
  required List<GroupChoice<G>> groups,
  bool offersOut = true,
}) => showAppSheet<GroupTarget<G>>(
  context: context,
  title: AppLocalizations.of(context).splitMoveTo,
  builder: (context) => _GroupTargets<G>(groups: groups, offersOut: offersOut),
);

class _GroupTargets<G> extends StatelessWidget {
  const _GroupTargets({required this.groups, required this.offersOut});

  final List<GroupChoice<G>> groups;
  final bool offersOut;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    void pick(GroupTarget<G> target) => Navigator.of(context).pop(target);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (:group, :name, :icon) in groups)
          AppListTile(
            title: name,
            titlePrivacy: PrivacyCategory.rules,
            leading: CategoryIcon(icon: icon),
            onTap: () => pick(IntoGroup(group)),
            flush: true,
          ),
        if (offersOut)
          AppListTile(
            title: l10n.splitUngrouped,
            icon: AppIcons.close,
            onTap: () => pick(const OutOfGroups()),
            flush: true,
          ),
        AppListTile(
          title: l10n.splitMoveNewGroup,
          icon: AppIcons.addServer,
          onTap: () => pick(const IntoNewGroup()),
          flush: true,
        ),
      ],
    );
  }
}
