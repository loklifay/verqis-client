import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/server/subscription.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_dialog.dart';

import 'dart:async';

import 'premium_actions.dart';
import 'premium_providers.dart';
import 'server_group_tile.dart';
import '../icons/icon_picker.dart';
import 'server_menu.dart';
import 'servers_providers.dart';
import 'server_removal_providers.dart';
import 'subscription_actions.dart';
import '../settings/settings_profile_sheet.dart';
import '../settings/settings_profiles_providers.dart';

List<AppMenuEntry> buildGroupMenu({
  required BuildContext context,
  required WidgetRef ref,
  required ServerGroup group,
  ServerMoves? moves,
}) {
  final l10n = AppLocalizations.of(context);
  final controller = ref.read(serversControllerProvider.notifier);
  final subscription = group.subscription != null;
  return [
    AppMenuItem(
      label: l10n.serverMenuRename,
      icon: AppIcons.rename,
      onSelected: () => renameGroup(context, ref, group),
    ),
    AppMenuItem(
      label: l10n.serverMenuIcon,
      icon: AppIcons.appearance,
      onSelected: () => showIconPicker(
        context: context,
        title: l10n.serverGroupIconTitle,
        selected: group.icon,
        pictures: true,
        onPicked: (icon) => controller.setGroupIcon(group.id, icon),
      ),
    ),
    if (ref.read(profilesEnabledControllerProvider))
      AppMenuItem(
        label: l10n.settingsProfileMenu,
        icon: AppIcons.protocolSettings,
        onSelected: () => unawaited(chooseGroupProfile(context, ref, group)),
      ),
    if (moves?.up case final VoidCallback up)
      AppMenuItem(
        label: l10n.serverMenuMoveUp,
        icon: AppIcons.moveUp,
        onSelected: up,
      ),
    if (moves?.down case final VoidCallback down)
      AppMenuItem(
        label: l10n.serverMenuMoveDown,
        icon: AppIcons.moveDown,
        onSelected: down,
      ),
    const AppMenuDivider(),
    AppMenuItem(
      label: group.hidden ? l10n.serverMenuUnhide : l10n.serverMenuHide,
      icon: group.hidden ? AppIcons.reveal : AppIcons.hide,
      onSelected: () =>
          unawaited(controller.setGroupHidden(group.id, hidden: !group.hidden)),
    ),
    const AppMenuDivider(),
    if (group.source is PremiumSource) ...[
      AppMenuItem(
        label: l10n.subscriptionUpdate,
        icon: AppIcons.refresh,
        enabled: !ref.read(premiumControllerProvider).contains(group.id),
        onSelected: () => unawaited(refreshPremium(context, ref, group.id)),
      ),
      const AppMenuDivider(),
      AppMenuItem(
        label: l10n.subscriptionDelete,
        icon: AppIcons.delete,
        danger: true,
        onSelected: () => unawaited(removePremium(context, ref, group)),
      ),
    ] else if (subscription) ...[
      AppMenuItem(
        label: l10n.subscriptionUpdate,
        icon: AppIcons.refresh,
        onSelected: () => refreshSubscription(context, ref, group.id),
      ),
      const AppMenuDivider(),
      AppMenuItem(
        label: l10n.subscriptionDelete,
        icon: AppIcons.delete,
        danger: true,
        onSelected: () => deleteSubscription(context, ref, group),
      ),
    ] else
      AppMenuItem(
        label: l10n.serverGroupDelete,
        icon: AppIcons.delete,
        danger: true,
        onSelected: () => deleteGroup(context, ref, group, withServers: false),
      ),
    if (!group.isManaged && group.serverIds.isNotEmpty)
      AppMenuItem(
        label: l10n.serverGroupDeleteWithServers,
        icon: AppIcons.delete,
        danger: true,
        onSelected: () => deleteGroup(context, ref, group, withServers: true),
      ),
  ];
}

Future<void> renameGroup(
  BuildContext context,
  WidgetRef ref,
  ServerGroup group,
) async {
  final l10n = AppLocalizations.of(context);
  final controller = ref.read(serversControllerProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  final name = await showTextDialog(
    context,
    title: l10n.serverGroupRenameTitle,
    header: l10n.serverRenameLabel,
    current: group.name,
    privacy: groupNamePrivacy(group),
  );
  if (name == null || name.isEmpty) return;
  if (await controller.renameGroup(group.id, name) case Failure(
    :final failure,
  )) {
    toasts.failure(failure, l10n);
  }
}

/// The new group's id, with [serverId] in it. Null when called off.
Future<String?> createGroup(
  BuildContext context,
  WidgetRef ref, {
  String? serverId,
}) async {
  final l10n = AppLocalizations.of(context);
  final controller = ref.read(serversControllerProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  final name = await showTextDialog(
    context,
    title: l10n.serverGroupNew,
    header: l10n.serverRenameLabel,
    privacy: PrivacyCategory.groupNames,
  );
  if (name == null || name.isEmpty) return null;
  switch (await controller.createGroup(name, serverId: serverId)) {
    case Success(:final value):
      return value;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return null;
  }
}

/// Goes at once, its servers with it when asked. The undo puts both back.
Future<void> deleteGroup(
  BuildContext context,
  WidgetRef ref,
  ServerGroup group, {
  required bool withServers,
}) async {
  final l10n = AppLocalizations.of(context);
  await deleteGroupWithUndo(
    ref,
    l10n,
    group,
    withServers: withServers,
    deleted: l10n.serverGroupDeleted,
  );
}

/// Deletes [group] and offers it back in a toast that says [deleted].
Future<void> deleteGroupWithUndo(
  WidgetRef ref,
  AppLocalizations l10n,
  ServerGroup group, {
  required bool withServers,
  required String deleted,
}) => deleteGroupsWithUndo(
  ref,
  l10n,
  [group.id],
  withServers: withServers,
  deleted: (_) => deleted,
  description: group.name,
  descriptionPrivacy: groupNamePrivacy(group),
);

/// One undo for all of [groupIds]. The toast says what [deleted] makes of the
/// groups that went, and none appears when they were gone already.
Future<void> deleteGroupsWithUndo(
  WidgetRef ref,
  AppLocalizations l10n,
  List<String> groupIds, {
  required bool withServers,
  required String Function(RemovedGroup taken) deleted,
  String? description,
  PrivacyCategory? descriptionPrivacy,
}) async {
  final removal = ref.read(serverRemovalProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  switch (await removal.deleteGroups(groupIds, withServers: withServers)) {
    case Success(value: (:final RemovedGroup taken, :final ruleSets)):
      toasts.undoable(
        deleted(taken),
        description: description,
        descriptionPrivacy: descriptionPrivacy,
        undoLabel: l10n.commonUndo,
        onUndo: () async {
          if (await removal.putGroupBack((taken: taken, ruleSets: ruleSets))
              case Failure(:final failure)) {
            toasts.failure(failure, l10n);
          }
        },
      );
    case Success():
      return;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
  }
}

/// Every group, the top level when the server is in one, and a new group.
Future<void> showMoveToGroupSheet(
  BuildContext context,
  WidgetRef ref,
  Server server,
) => showMoveServersSheet(context, ref, [server.id]);

/// [showMoveToGroupSheet] for several servers at once. [onMoved] runs once
/// they are moved.
Future<void> showMoveServersSheet(
  BuildContext context,
  WidgetRef ref,
  List<String> serverIds, {
  VoidCallback? onMoved,
}) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).serverMenuMoveToGroup,
  builder: (context) => _MoveToGroup(serverIds: serverIds, onMoved: onMoved),
);

/// The id of a new group holding [serverIds], placed where the first of them
/// stood. Null when called off.
Future<String?> groupServers(
  BuildContext context,
  WidgetRef ref,
  List<String> serverIds,
) async {
  final l10n = AppLocalizations.of(context);
  final controller = ref.read(serversControllerProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  final name = await showTextDialog(
    context,
    title: l10n.serverGroupNew,
    header: l10n.serverRenameLabel,
    privacy: PrivacyCategory.groupNames,
  );
  if (name == null || name.isEmpty) return null;
  switch (await controller.groupServers(name, serverIds)) {
    case Success(:final value):
      return value;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return null;
  }
}

/// Where servers taken out of their groups stand: just after the first of
/// those groups, read with the moving ones already out.
int _outOfGroupsIndex(ServerCatalog catalog, Set<String> moving) {
  final kept = [
    for (final entry in catalog.entries)
      if (!(entry is ServerEntry && moving.contains(entry.serverId))) entry,
  ];
  final first = kept.indexWhere(
    (entry) =>
        entry is GroupEntry && entry.group.serverIds.any(moving.contains),
  );
  return first < 0 ? kept.length : first + 1;
}

class _MoveToGroup extends ConsumerWidget {
  const _MoveToGroup({required this.serverIds, this.onMoved});

  final List<String> serverIds;
  final VoidCallback? onMoved;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(serversControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final catalog =
        ref.watch(serversControllerProvider).value?.catalog ??
        ServerCatalog.empty;
    final moving = serverIds.toSet();
    final groups = {for (final id in serverIds) catalog.groupOf(id)?.id};
    final currentId = groups.length == 1 ? groups.single : null;
    final current = currentId == null ? null : catalog.groupWithId(currentId);
    final inGroups = groups.any((id) => id != null);

    Future<void> settle(Future<Result<void>> move) async {
      final navigator = Navigator.of(context);
      if (await move case Failure(:final failure)) {
        toasts.failure(failure, l10n);
        return;
      }
      onMoved?.call();
      if (navigator.canPop()) navigator.pop();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (inGroups)
          AppListTile(
            flush: true,
            title: l10n.serverGroupNone,
            icon: AppIcons.server,
            onTap: () => settle(
              controller.moveServers(serverIds, (
                groupId: null,
                index: _outOfGroupsIndex(catalog, moving),
              )),
            ),
          ),
        for (final group in catalog.groups)
          if (!group.isManaged)
            AppListTile(
              flush: true,
              title: group.name,
              titlePrivacy: PrivacyCategory.groupNames,
              leading: GroupMark(group: group),
              selected: group.id == current?.id,
              onTap: group.id == current?.id
                  ? null
                  : () => settle(
                      controller.moveServers(serverIds, (
                        groupId: group.id,
                        index: group.serverIds
                            .where((id) => !moving.contains(id))
                            .length,
                      )),
                    ),
            ),
        AppListTile(
          flush: true,
          title: l10n.serverGroupNew,
          icon: AppIcons.addGroup,
          onTap: () async {
            final navigator = Navigator.of(context);
            final created = await groupServers(context, ref, serverIds);
            if (created == null) return;
            onMoved?.call();
            if (navigator.canPop()) navigator.pop();
          },
        ),
      ],
    );
  }
}
