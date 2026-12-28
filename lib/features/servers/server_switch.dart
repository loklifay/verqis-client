import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../home/connection_fallback_providers.dart';
import '../home/connection_providers.dart';
import '../home/live_reconfigure_providers.dart';
import 'servers_providers.dart';

/// A live session follows without asking: it moves in place, or comes down and
/// up with the network held closed.
Future<void> switchServer(BuildContext context, Server server) =>
    switchServerIn(
      ProviderScope.containerOf(context, listen: false),
      AppLocalizations.of(context),
      server.id,
    );

/// By the container, since a toast's action or a link outlives any screen.
Future<void> switchServerIn(
  ProviderContainer container,
  AppLocalizations l10n,
  String serverId,
) async {
  if (container.read(activeServerProvider)?.id == serverId) return;

  await container
      .read(connectionFallbackControllerProvider.notifier)
      .holdNetworkRules();
  final result = await container
      .read(serversControllerProvider.notifier)
      .activate(serverId);
  if (result case Failure(:final failure)) {
    container.read(toastQueueProvider.notifier).failure(failure, l10n);
  }
}

/// A live session on the server follows the choice, as it follows a server's.
Future<void> switchProtocolIn(
  ProviderContainer container,
  AppLocalizations l10n,
  String serverId,
  String containerName,
) async {
  final connection = container.read(connectionStateControllerProvider.notifier);
  final active = container.read(activeServerProvider)?.id == serverId;
  if (active) {
    await container
        .read(connectionFallbackControllerProvider.notifier)
        .holdNetworkRules();
  }
  final result = await container
      .read(serversControllerProvider.notifier)
      .setDefaultContainer(serverId, containerName);
  if (result case Failure(:final failure)) {
    container.read(toastQueueProvider.notifier).failure(failure, l10n);
    return;
  }
  if (!active) {
    container
        .read(protocolsChosenAwayProvider.notifier)
        .chose(serverId, containerName);
  }
  await connection.followActiveContainer();
}

/// One a live tunnel kept from being chosen comes with a way onto it. A spare
/// entrance is never chosen, so it is only named.
void announceAddedProtocol(
  BuildContext context,
  WidgetRef ref,
  Server server,
  DockerContainer added, {
  required String title,
  required String name,
}) {
  final l10n = AppLocalizations.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final offered =
      added != DockerContainer.awgAlt &&
      server.defaultContainerName != added.wireName;
  ref
      .read(toastQueueProvider.notifier)
      .success(
        title,
        description: name,
        actionLabel: offered ? l10n.serverAddedSwitch : null,
        onAction: offered
            ? () => unawaited(
                switchProtocolIn(container, l10n, server.id, added.wireName),
              )
            : null,
      );
}

/// One a live tunnel kept from being chosen comes with a way onto it.
void announceAddedServer(
  BuildContext context,
  WidgetRef ref,
  Server server, {
  String? title,
}) {
  final l10n = AppLocalizations.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final chosen = ref.read(activeServerProvider)?.id == server.id;
  ref
      .read(toastQueueProvider.notifier)
      .success(
        title ?? l10n.serverAdded,
        description: server.name,
        descriptionPrivacy: serverNamePrivacy(server, group: null),
        actionLabel: chosen ? null : l10n.serverAddedSwitch,
        onAction: chosen
            ? null
            : () => unawaited(switchServerIn(container, l10n, server.id)),
      );
}
