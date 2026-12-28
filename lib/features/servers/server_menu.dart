import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/result.dart';
import '../../data/config/server_codec.dart';
import '../../data/config/xray_link_format.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/share/share_export.dart';
import '../../domain/commands/app_command.dart';
import '../../domain/commands/command_link.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/premium_servers.dart';
import '../../domain/server/server.dart';
import '../../domain/server/subscription.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/panes.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../shared/widgets/message_kind.dart';

import 'dart:async';

import '../commands/command_shortcut_labels.dart';
import '../commands/command_shortcuts.dart';
import 'liveness_actions.dart';
import 'liveness_providers.dart';
import 'premium_actions.dart';
import 'premium_providers.dart';
import 'server_access_key_providers.dart';
import 'server_group_actions.dart';
import 'server_icon_picker.dart';
import 'server_removal_providers.dart';
import 'server_labels.dart';
import 'servers_providers.dart';
import '../../shared/widgets/app_modal.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_profile_sheet.dart';
import '../settings/settings_profiles_providers.dart';

/// A step up or down the list, for whoever cannot drag. Null where the row
/// already stands at that end.
typedef ServerMoves = ({VoidCallback? up, VoidCallback? down});

List<AppMenuEntry> buildServerMenu({
  required BuildContext context,
  required WidgetRef ref,
  required Server server,
  ServerMoves? moves,
  VoidCallback? onSelect,
}) {
  final l10n = AppLocalizations.of(context);

  if (server.isLocalSession) return const [];
  final group = ref
      .read(serversControllerProvider)
      .value
      ?.catalog
      .groupOf(server.id);
  final subscribed = group?.isManaged ?? false;
  final premium = switch (group?.source) {
    final PremiumSource source => source,
    _ => null,
  };

  // A Premium country takes its name and flag from the gateway at every read.
  final configured = server.containers.isNotEmpty;
  // Its own config is this installation's two-hour peer, never handed on.
  final premiumCountry = switch ((group, premium?.account)) {
    (final group?, final account?) when ref.read(premiumOfferedProvider) =>
      switch (premiumCountryOf(group.id, server.id)) {
        final code? => account.countryWithCode(code),
        null => null,
      },
    _ => null,
  };

  return [
    if (server.hasSettings) ...[
      AppMenuItem(
        label: l10n.serverMenuSettings,
        icon: AppIcons.settings,
        onSelected: () =>
            context.openFromList('${AppRoutes.serverDetails}?id=${server.id}'),
      ),
      if (configured)
        AppMenuItem(
          label: l10n.serverMeasure,
          icon: AppIcons.measure,
          enabled: !ref.read(serverLivenessControllerProvider).running,
          onSelected: () =>
              unawaited(measureLiveness(context, only: {server.id})),
        ),
      AppMenuItem(
        label: l10n.screenServiceAvailability,
        icon: AppIcons.serviceReach,
        onSelected: () => unawaited(
          context.push('${AppRoutes.serviceAvailability}?id=${server.id}'),
        ),
      ),
      const AppMenuDivider(),
    ],
    if (premium == null) ...[
      AppMenuItem(
        label: l10n.serverMenuRename,
        icon: AppIcons.rename,
        onSelected: () => renameServer(context, ref, server),
      ),
      AppMenuItem(
        label: l10n.serverMenuIcon,
        icon: AppIcons.appearance,
        onSelected: () => showServerIconPicker(context, ref, server),
      ),
    ],
    if (ref.read(profilesEnabledControllerProvider))
      AppMenuItem(
        label: l10n.settingsProfileMenu,
        icon: AppIcons.protocolSettings,
        onSelected: () => unawaited(chooseServerProfile(context, ref, server)),
      ),
    if (group != null && premiumCountry != null)
      AppMenuItem(
        label: l10n.serverMenuShare,
        icon: AppIcons.share,
        onSelected: () => unawaited(
          handOutPremiumAccess(context, ref, group.id, premiumCountry),
        ),
      ),
    if (configured && premium == null) ...[
      AppMenuItem(
        label: l10n.serverMenuCopyLink,
        icon: AppIcons.copy,
        shortcut: 'Ctrl+C',
        onSelected: () => copyServerLink(context, ref, server),
      ),
      if (serverXrayLink(server) case final link?)
        AppMenuItem(
          label: l10n.serverMenuCopyXrayLink,
          icon: AppIcons.copy,
          onSelected: () => _copyXrayLink(context, ref, link),
        ),
      AppMenuItem(
        label: l10n.serverMenuShare,
        icon: AppIcons.share,
        onSelected: () => context.push(AppRoutes.share),
      ),
    ],
    if (linkCommandsSupported)
      AppMenuItem(
        label: l10n.serverMenuCopyCommandLink,
        icon: AppIcons.linkCommands,
        onSelected: () => _copyCommandLink(context, ref, server),
      ),
    if (commandShortcutsSupported)
      AppMenuItem(
        label: l10n.linkShortcutPin,
        icon: AppIcons.homeScreen,
        onSelected: () => unawaited(
          pinCommandShortcut(
            ref,
            l10n,
            SwitchServerCommand(server.id),
            serverShortcutLabel(
              server,
              group: group,
              privacy: ref.read(privacyControllerProvider),
              l10n: l10n,
            ),
          ),
        ),
      ),
    if (onSelect != null)
      AppMenuItem(
        label: l10n.serverMenuSelect,
        icon: AppIcons.check,
        onSelected: onSelect,
      ),
    if (!subscribed)
      AppMenuItem(
        label: l10n.serverMenuMoveToGroup,
        icon: AppIcons.group,
        onSelected: () => showMoveToGroupSheet(context, ref, server),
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
      label: server.hidden ? l10n.serverMenuUnhide : l10n.serverMenuHide,
      icon: server.hidden ? AppIcons.reveal : AppIcons.hide,
      onSelected: () => unawaited(
        ref
            .read(serversControllerProvider.notifier)
            .setHidden(server.id, hidden: !server.hidden),
      ),
    ),
    if (group != null)
      AppMenuItem(
        label: group.pinned.contains(server.id)
            ? l10n.serverFavoriteRemove
            : l10n.serverFavoriteAdd,
        icon: AppIcons.favorite,

        onSelected: () => unawaited(
          ref
              .read(serversControllerProvider.notifier)
              .setPinned(
                group.id,
                server.id,
                pinned: !group.pinned.contains(server.id),
              ),
        ),
      ),
    if (group != null && premium != null && configured) ...[
      const AppMenuDivider(),
      AppMenuItem(
        label: l10n.premiumRemoveDevice,
        icon: AppIcons.delete,
        danger: true,
        onSelected: () =>
            unawaited(removePremium(context, ref, group, device: true)),
      ),
    ],
    if (!subscribed) ...[
      const AppMenuDivider(),
      AppMenuItem(
        label: l10n.serverMenuDelete,
        icon: AppIcons.delete,
        shortcut: 'Delete',
        danger: true,
        onSelected: () => deleteServer(context, ref, server),
      ),
    ],
  ];
}

/// Without the SSH credentials: machine access is not part of a shared link.
Future<void> copyServerLink(
  BuildContext context,
  WidgetRef ref,
  Server server,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  await Clipboard.setData(ClipboardData(text: exportServerLink(server)));
  toasts.success(l10n.serverExportCopied);
}

/// A link that switches to [server] on this device, after asking.
Future<void> _copyCommandLink(
  BuildContext context,
  WidgetRef ref,
  Server server,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  await Clipboard.setData(
    ClipboardData(text: commandLinkOf(SwitchServerCommand(server.id))),
  );
  toasts.success(l10n.commonCopied);
}

/// Says what the link leaves out, as the share screen does.
Future<void> _copyXrayLink(
  BuildContext context,
  WidgetRef ref,
  XrayShareLink link,
) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  await Clipboard.setData(ClipboardData(text: link.link));
  if (link.lost.isEmpty) {
    toasts.success(l10n.serverExportCopied);
  } else {
    toasts.warning(
      l10n.serverExportCopied,
      description: l10n.shareLinkLost(link.lost.join(', ')),
    );
  }
}

Future<void> renameServer(
  BuildContext context,
  WidgetRef ref,
  Server server,
) async {
  final l10n = AppLocalizations.of(context);
  final controller = ref.read(serversControllerProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);

  final name = await _showServerRenameDialog(
    context,
    server.name,
    ref.serverNamePrivacyOf(server),
  );
  if (name == null) return;

  final result = await controller.rename(server.id, name);
  switch (result) {
    case Success():
      toasts.success(l10n.serverRenamed);
    case Failure(:final failure):
      toasts.failure(failure, l10n);
  }
}

/// Goes at once with an undo. A server holding our `authorized_keys` line asks
/// first whether to take it off, as it cannot be done once the record is gone.
/// The deletion goes through even if the machine is silent.
Future<void> deleteServer(
  BuildContext context,
  WidgetRef ref,
  Server server,
) async {
  final l10n = AppLocalizations.of(context);
  final removal = ref.read(serverRemovalProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);

  final privacy = serverNamePrivacy(
    server,
    group: ref
        .read(serversControllerProvider)
        .value
        ?.catalog
        .groupOf(server.id),
  );
  final removeKey = server.accessKey == null
      ? false
      : await _showServerDeleteDialog(
          context,
          subject: server.name,
          subjectPrivacy: privacy,
        );
  if (removeKey == null) return;

  var keyTakenOff = false;
  if (removeKey) {
    // Read after the dialog, a controller read before it is disposed meanwhile.
    final revoked = await ref
        .read(serverAccessKeyControllerProvider.notifier)
        .revokeBeforeDeletion(server);
    switch (revoked) {
      case Success():
        keyTakenOff = server.accessKey != null;
      case Failure(:final failure):
        toasts.warning(
          l10n.serverDeleteKeyLeft,
          description: failure.localized(l10n),
        );
    }
  }

  final result = await removal.remove(server.id);
  switch (result) {
    case Success(value: (:final taken, :final ruleSets)):
      final removed = keyTakenOff ? null : taken;
      if (removed == null) {
        toasts.show(
          AppMessageKind.info,
          l10n.serverRemoved,
          description: server.name,
          descriptionPrivacy: privacy,
        );
        return;
      }
      toasts.undoable(
        l10n.serverRemoved,
        description: server.name,
        descriptionPrivacy: privacy,
        undoLabel: l10n.commonUndo,
        onUndo: () async {
          final putBack = await removal.putBack((
            taken: removed,
            ruleSets: ruleSets,
          ));
          if (putBack case Failure(:final failure)) {
            toasts.failure(failure, l10n);
          }
        },
      );
    case Failure(:final failure):
      toasts.failure(failure, l10n);
  }
}

/// [deleteServer] for several: one question about the keys for all of them
/// and one undo. False when it was called off.
Future<bool> deleteServers(
  BuildContext context,
  WidgetRef ref,
  List<Server> servers,
) async {
  final l10n = AppLocalizations.of(context);
  final removal = ref.read(serverRemovalProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  final keyed = [
    for (final server in servers)
      if (server.accessKey != null) server,
  ];
  final removeKeys = keyed.isEmpty
      ? false
      : await _showServerDeleteDialog(context);
  if (removeKeys == null) return false;

  final keysTakenOff = <String>{};
  if (removeKeys) {
    for (final server in keyed) {
      final revoked = await ref
          .read(serverAccessKeyControllerProvider.notifier)
          .revokeBeforeDeletion(server);
      switch (revoked) {
        case Success():
          keysTakenOff.add(server.id);
        case Failure(:final failure):
          toasts.warning(
            l10n.serverDeleteKeyLeft,
            description: failure.localized(l10n),
          );
      }
    }
  }

  switch (await removal.removeAll([for (final server in servers) server.id])) {
    case Success(value: (:final taken, :final ruleSets)):
      final message = l10n.serversRemovedCount(taken.length);
      final undoable = [
        for (final removed in taken)
          if (!keysTakenOff.contains(removed.server.id)) removed,
      ];
      if (undoable.isEmpty) {
        toasts.show(AppMessageKind.info, message);
      } else {
        toasts.undoable(
          message,
          undoLabel: l10n.commonUndo,
          onUndo: () async {
            if (await removal.putBackAll((taken: undoable, ruleSets: ruleSets))
                case Failure(:final failure)) {
              toasts.failure(failure, l10n);
            }
          },
        );
      }
      return true;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return false;
  }
}

/// Whether the key should come off the machine first. Null when the deletion
/// was called off.
Future<bool?> _showServerDeleteDialog(
  BuildContext context, {
  String? subject,
  PrivacyCategory? subjectPrivacy,
}) => showAppDialog<bool>(
  context: context,
  builder: (context) =>
      _ServerDeleteDialog(subject: subject, subjectPrivacy: subjectPrivacy),
);

class _ServerDeleteDialog extends StatefulWidget {
  const _ServerDeleteDialog({this.subject, this.subjectPrivacy});

  final String? subject;
  final PrivacyCategory? subjectPrivacy;

  @override
  State<_ServerDeleteDialog> createState() => _ServerDeleteDialogState();
}

class _ServerDeleteDialogState extends State<_ServerDeleteDialog> {
  bool _removeKey = true;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppDialog(
      title: l10n.serverDeleteTitle,
      message: l10n.serverDeleteMessage,
      icon: AppIcons.delete,
      subject: widget.subject,
      subjectPrivacy: widget.subjectPrivacy,
      danger: true,
      content: AppCard(
        padding: EdgeInsets.zero,
        child: AppCheckboxTile(
          title: l10n.serverDeleteRemoveKey,
          subtitle: l10n.serverDeleteRemoveKeyHint,
          value: _removeKey,
          onChanged: (wanted) => setState(() => _removeKey = wanted),
        ),
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(
          label: l10n.commonDelete,
          onPressed: () => Navigator.of(context).pop(_removeKey),
        ),
      ],
    );
  }
}

Future<String?> _showServerRenameDialog(
  BuildContext context,
  String current,
  PrivacyCategory? privacy,
) {
  final l10n = AppLocalizations.of(context);

  return showTextDialog(
    context,
    title: l10n.serverRenameTitle,
    header: l10n.serverRenameLabel,
    current: current,
    privacy: privacy,
  ).then((name) => name == null || name.isEmpty ? null : name);
}
