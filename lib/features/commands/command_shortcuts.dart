import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/system_channel.dart';
import '../../domain/commands/app_command.dart';
import '../../domain/commands/command_link.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_sheet.dart';
import '../servers/servers_providers.dart';
import '../traffic/apps_providers.dart';
import '../traffic/traffic_providers.dart';
import 'command_shortcut_labels.dart';

const AppLogger _logger = AppLogger('commands');

/// A command on the home screen. The launcher starts it as the app, so it
/// runs without the question a link asks.
Future<void> pinCommandShortcut(
  WidgetRef ref,
  AppLocalizations l10n,
  AppCommand command,
  String label,
) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final id = switch (command) {
    SwitchServerCommand(:final serverId) => serverShortcutId(serverId),
    _ => command.kind.word,
  };
  final bool pinned;
  try {
    pinned = await ref
        .read(systemChannelProvider)
        .pinCommandShortcut(id, commandLinkOf(command), label);
  } on PlatformFailure catch (failure) {
    _logger.failure('The command shortcut was not pinned', failure);
    toasts.warning(l10n.appearanceAppIconPinRefused);
    return;
  }
  if (pinned) {
    toasts.success(
      l10n.appearanceAppIconPinnedTitle,
      description: l10n.appearanceAppIconPinnedMessage,
    );
  } else {
    toasts.warning(l10n.appearanceAppIconPinRefused);
  }
}

/// An application on the home screen that raises the chosen server, waits for
/// the session and opens the application. The server is the one chosen now, and
/// a shortcut for an application outside the tunnel is pinned with a warning.
Future<void> pinOpenAppShortcut(
  WidgetRef ref,
  AppLocalizations l10n, {
  required String packageName,
  required String label,
}) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final server = ref.read(activeServerProvider);
  if (server == null) {
    toasts.error(l10n.appShortcutNoServer);
    return;
  }
  final group = ref.read(uidGroupsProvider)[packageName];
  final inTunnel = ref
      .read(activeTrafficPolicyProvider)
      .appRouting(onDesktop: false)
      .sendsGroupThroughTunnel([
        packageName,
        for (final app in group ?? const <InstalledApp>[]) app.packageName,
      ]);
  final bool pinned;
  try {
    pinned = await ref
        .read(systemChannelProvider)
        .pinOpenAppShortcut(
          openAppShortcutId(server.id, packageName),
          server.id,
          packageName,
          label,
        );
  } on PlatformFailure catch (failure) {
    _logger.failure('The application shortcut was not pinned', failure);
    toasts.warning(l10n.appearanceAppIconPinRefused);
    return;
  }
  if (!pinned) {
    toasts.warning(l10n.appearanceAppIconPinRefused);
  } else if (!inTunnel) {
    toasts.warning(
      l10n.appearanceAppIconPinnedTitle,
      description: l10n.appShortcutOutsideTunnel,
    );
  } else {
    toasts.success(
      l10n.appearanceAppIconPinnedTitle,
      description: l10n.appearanceAppIconPinnedMessage,
    );
  }
}

/// One shortcut for an application and a server, so pinning it again updates
/// the one on the screen.
String openAppShortcutId(String serverId, String packageName) =>
    '$serverId.$packageName';

Future<void> chooseCommandShortcut(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final chosen = await showAppSheet<(AppCommand, String)>(
    context: context,
    title: l10n.linkShortcutPin,
    icon: AppIcons.homeScreen,
    scrolls: false,
    builder: (context) => const _CommandChoice(),
  );
  if (chosen == null || !context.mounted) return;
  final (command, label) = chosen;
  await pinCommandShortcut(ref, l10n, command, label);
}

class _CommandChoice extends StatelessWidget {
  const _CommandChoice();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final choices = <(AppCommand, String)>[
      (const ConnectCommand(), l10n.linkShortcutConnect),
      (const DisconnectCommand(), l10n.linkShortcutDisconnect),
      (const ToggleCommand(), l10n.linkShortcutToggle),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final choice in choices)
          AppNavigationTile(
            title: choice.$2,
            icon: AppIcons.connect,
            onTap: () => Navigator.of(context).pop(choice),
          ),
      ],
    );
  }
}
