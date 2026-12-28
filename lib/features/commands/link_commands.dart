import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/commands/app_command.dart';
import '../../domain/commands/command_link.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_dialog.dart';
import '../home/connect_readiness.dart';
import '../home/connection_fallback_providers.dart';
import '../servers/server_switch.dart';
import '../servers/servers_providers.dart';
import '../settings/reset_action.dart';
import '../settings/section_reset_providers.dart';
import '../settings/settings_providers.dart';

const AppLogger _logger = AppLogger('commands');

/// What a link asked for, once it is clear what that means right now.
sealed class _Asked {
  const _Asked();
}

final class _Connect extends _Asked {
  const _Connect();
}

final class _Disconnect extends _Asked {
  const _Disconnect();
}

final class _Switch extends _Asked {
  const _Switch(this.server, this.privacy);

  final Server server;
  final PrivacyCategory? privacy;
}

final class _OpenServers extends _Asked {
  const _OpenServers();
}

final class _Reset extends _Asked {
  const _Reset(this.sections);

  final Set<CommandResetSection> sections;
}

/// A `verqis://` command opened from outside runs once the person confirms
/// it, one from the app's own shortcut runs at once. A refusal is a toast.
Future<void> runLinkCommand(
  ProviderContainer container,
  AppLocalizations l10n,
  CommandLinkParse parse, {
  String? source,
  bool trusted = false,
}) async {
  final toasts = container.read(toastQueueProvider.notifier);
  final router = container.read(routerProvider);
  final AppCommand command;
  switch (parse) {
    case NotCommandLink():
      return;
    case BrokenCommandLink(:final kind):
      _logger.warning('A ${kind.word} link did not make a command');
      toasts.error(l10n.linkActionBroken);
      return;
    case CommandLink(command: final parsed):
      command = parsed;
  }
  if (!trusted && !container.read(linkActionsControllerProvider)) {
    _logger.info(
      'A ${command.kind.word} link came while link commands are off',
    );
    toasts.warning(
      l10n.linkActionsOff,
      actionLabel: l10n.linkActionsOffOpen,
      onAction: () => router.openSetting(SettingLink.applicationLinkActions),
    );
    return;
  }

  final asked = _resolve(container, l10n, command);
  if (asked == null) return;
  if (trusted) {
    _logger.info('Running a ${command.kind.word} shortcut');
    await _carryOut(container, l10n, asked);
    return;
  }
  String told(String message) => switch (source) {
    final String source => '$message\n\n${l10n.linkConfirmSource(source)}',
    null => message,
  };
  final navigator = await navigatorOf(router);
  if (navigator == null || !navigator.mounted) return;
  final confirmed = await switch (asked) {
    _Connect() => showAppConfirm(
      context: navigator,
      title: l10n.linkConfirmConnectTitle,
      message: told(l10n.linkConfirmConnectMessage),
      confirmLabel: l10n.homeConnect,
    ),
    _Disconnect() => showAppConfirm(
      context: navigator,
      title: l10n.linkConfirmDisconnectTitle,
      message: told(l10n.linkConfirmDisconnectMessage),
      confirmLabel: l10n.homeDisconnect,
      danger: true,
    ),
    _Switch(:final server, :final privacy) => showAppConfirm(
      context: navigator,
      title: l10n.linkConfirmServerTitle,
      message: told(l10n.linkConfirmServerMessage),
      subject: server.name,
      subjectPrivacy: privacy,
      confirmLabel: l10n.linkConfirmServerAction,
      danger: true,
    ),
    // A screen opened changes nothing, so there is nothing to confirm.
    _OpenServers() => Future.value(true),
    _Reset(:final sections) => showAppConfirm(
      context: navigator,
      title: l10n.linkConfirmResetTitle,
      message: told(
        l10n.linkConfirmResetMessage(
          [for (final section in sections) _resetSectionOf(section).label(l10n)]
              .join(', '),
        ),
      ),
      confirmLabel: l10n.commonReset,
      danger: true,
    ),
  };
  if (!confirmed) return;
  _logger.info('Running a ${command.kind.word} link');
  await _carryOut(container, l10n, asked);
}

/// Null when there is nothing to ask about, with the reason already shown.
_Asked? _resolve(
  ProviderContainer container,
  AppLocalizations l10n,
  AppCommand command,
) {
  final toasts = container.read(toastQueueProvider.notifier);
  final status = container.read(displayedConnectionStatusProvider);
  switch (command) {
    case ToggleCommand():
      return _resolve(
        container,
        l10n,
        status.isDown ? const ConnectCommand() : const DisconnectCommand(),
      );
    case ConnectCommand():
      if (!status.isDown) {
        toasts.info(l10n.linkActionAlreadyConnected);
        return null;
      }
      if (container.read(connectBlockProvider) != null) {
        toasts.error(l10n.linkActionCannotConnect);
        return null;
      }
      return const _Connect();
    case DisconnectCommand():
      if (status.isDown || status == ConnectionStatus.disconnecting) {
        toasts.info(l10n.linkActionAlreadyDisconnected);
        return null;
      }
      return const _Disconnect();
    case SwitchServerCommand(:final serverId):
      final servers = container.read(serversControllerProvider).value;
      final server = servers?.servers.withId(serverId);
      if (servers == null || server == null) {
        toasts.error(l10n.linkActionUnknownServer);
        return null;
      }
      if (container.read(activeServerProvider)?.id == server.id) {
        toasts.info(l10n.linkActionServerActive);
        return null;
      }
      return _Switch(
        server,
        serverNamePrivacy(server, group: servers.catalog.groupOf(server.id)),
      );
    case OpenServersCommand():
      return const _OpenServers();
    case ResetCommand(:final sections):
      return _Reset(sections);
  }
}

Future<void> _carryOut(
  ProviderContainer container,
  AppLocalizations l10n,
  _Asked asked,
) async {
  final connection = container.read(
    connectionFallbackControllerProvider.notifier,
  );
  switch (asked) {
    case _Connect():
      // The state may have moved while the dialog was open.
      if (container.read(connectBlockProvider) != null) {
        container
            .read(toastQueueProvider.notifier)
            .error(l10n.linkActionCannotConnect);
        return;
      }
      unawaited(connection.holdNetworkRules());
      await connection.connect();
    case _Disconnect():
      unawaited(connection.holdNetworkRules());
      await connection.disconnect();
    case _Switch(:final server):
      await switchServerIn(container, l10n, server.id);
    case _OpenServers():
      container.read(routerProvider).go(AppRoutes.servers);
    case _Reset(:final sections):
      final (:reset, :failure) = await container
          .read(sectionResetProvider.notifier)
          .reset({
            for (final section in sections) ?_resetSectionOf(section).backup,
          });
      final toasts = container.read(toastQueueProvider.notifier);
      if (failure != null) {
        toasts.failure(failure, l10n);
      } else if (reset.isNotEmpty) {
        toasts.success(l10n.settingsResetSectionsDone);
      }
  }
}

/// The router's navigator comes with the first frame, and a cold start brings
/// a link or a shared file before it.
Future<BuildContext?> navigatorOf(GoRouter router) async {
  for (var frame = 0; frame < 30; frame++) {
    final context = router.routerDelegate.navigatorKey.currentContext;
    if (context != null) return context;
    await WidgetsBinding.instance.endOfFrame;
  }
  _logger.warning('No navigator came up for a link or a shared file');
  return null;
}

ResetSection _resetSectionOf(CommandResetSection section) => switch (section) {
  CommandResetSection.rules => ResetSection.rules,
  CommandResetSection.apps => ResetSection.apps,
  CommandResetSection.dns => ResetSection.dns,
  CommandResetSection.killSwitch => ResetSection.killSwitch,
  CommandResetSection.profiles => ResetSection.profiles,
  CommandResetSection.trustedNetworks => ResetSection.trustedNetworks,
};
