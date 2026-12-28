import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../data/config/config_keys.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/live_answer.dart';
import '../../domain/server/server.dart';
import '../settings/privacy_providers.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/message_kind.dart';
import 'amnezia_dns_probe_providers.dart';
import 'connection_providers.dart';
import 'exit_names_providers.dart';
import '../networks/network_servers_push.dart';
import 'live_reconfigure_providers.dart';
import 'live_wait_labels.dart';
import 'server_switch_providers.dart';
import '../servers/managed_rules_providers.dart';
import '../servers/obfuscation_handover_providers.dart';
import '../servers/server_labels.dart';
import '../servers/servers_providers.dart';
import 'server_circle_push.dart';

/// Above the screens, since any setting in the config yields the same fact.
/// Says that the live session refused a config, that open flows do not follow
/// new traffic rules, or that a switched-to server did not answer.
class ReconnectNotice extends ConsumerWidget {
  const ReconnectNotice({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(networkServersPushProvider, (_, _) {});
    ref.listen(serverCirclePushProvider, (_, _) {});
    ref.listen(obfuscationArrivalProvider, (_, _) {});
    ref.listen(namesAtExitCheckProvider, (_, _) {});
    ref.listen<LiveRefusal?>(liveReconfigureProvider, (previous, next) {
      if (next == null || next == previous) return;
      _show(context, ref, next.waitsFor);
    });
    ref.listen<String?>(rulesTakenLiveProvider, (previous, next) {
      if (next == null || next == previous) return;
      _showOpenFlows(context, ref);
    });
    ref.listen<AsyncValue<ManagedRulesOffer?>>(managedRulesArrivalProvider, (
      previous,
      next,
    ) {
      final offer = next.value;
      if (offer == null || identical(offer, previous?.value)) return;
      _showRulesOffered(context, ref, offer.serverId);
    });
    ref.listen<SwitchRolledBack?>(serverSwitchWatchProvider, (previous, next) {
      if (next == null || identical(next, previous)) return;
      _showRolledBack(context, ref, next);
    });
    ref.listen<SwitchHeldBack?>(serverSwitchProbeProvider, (previous, next) {
      if (next == null || identical(next, previous)) return;
      _showHeldBack(context, ref, next);
    });
    return child;
  }

  void _showHeldBack(BuildContext context, WidgetRef ref, SwitchHeldBack held) {
    final l10n = AppLocalizations.of(context);
    final (silent, stayed) = _named(ref, held.silent, held.stayed, l10n);
    final probe = ref.read(serverSwitchProbeProvider.notifier);
    final servers = ref.read(serversControllerProvider.notifier);
    ref
        .read(toastQueueProvider.notifier)
        .show(
          AppMessageKind.warning,
          silent == null || stayed == null
              ? l10n.serverSwitchHeldBackUnnamed
              : l10n.serverSwitchHeldBack(silent, stayed),
          actionLabel: l10n.serverSwitchAnyway,
          onAction: () {
            probe.switchAnyway(held.silent);
            unawaited(servers.activate(held.silent));
          },
          countRepeats: false,
        );
  }

  /// Both titles, or neither where a server is gone or its name is hidden.
  (String?, String?) _named(
    WidgetRef ref,
    String first,
    String second,
    AppLocalizations l10n,
  ) {
    final snapshot = ref.read(serversControllerProvider).value;
    final privacy = ref.read(privacyControllerProvider);
    String? title(String id) {
      final server = snapshot?.servers.withId(id);
      if (server == null) return null;
      final hidden = switch (serverNamePrivacy(
        server,
        group: snapshot?.catalog.groupOf(server.id),
      )) {
        final category? => privacy.hides(category),
        null => false,
      };
      return hidden ? null : serverTitle(server, l10n);
    }

    final (a, b) = (title(first), title(second));
    return a == null || b == null ? (null, null) : (a, b);
  }

  void _showRolledBack(
    BuildContext context,
    WidgetRef ref,
    SwitchRolledBack rollback,
  ) {
    final l10n = AppLocalizations.of(context);
    final (silent, back) = _named(ref, rollback.silent, rollback.back, l10n);
    ref
        .read(toastQueueProvider.notifier)
        .warning(
          silent == null || back == null
              ? l10n.serverSwitchRolledBackUnnamed
              : l10n.serverSwitchRolledBack(silent, back),
        );
  }

  void _showRulesOffered(BuildContext context, WidgetRef ref, String serverId) {
    final l10n = AppLocalizations.of(context);
    final router = ref.read(routerProvider);
    final snapshot = ref.read(serversControllerProvider).value;
    final server = snapshot?.servers.withId(serverId);
    final hidden = switch (server == null
        ? null
        : serverNamePrivacy(
            server,
            group: snapshot?.catalog.groupOf(serverId),
          )) {
      final category? => ref.read(privacyControllerProvider).hides(category),
      null => false,
    };
    ref
        .read(toastQueueProvider.notifier)
        .show(
          AppMessageKind.tip,
          server == null || hidden
              ? l10n.managedRulesArrivedUnnamed
              : l10n.managedRulesArrived(serverTitle(server, l10n)),
          actionLabel: l10n.providerRulesReview,
          onAction: () => unawaited(
            router.push('${AppRoutes.subscriptionRules}?server=$serverId'),
          ),
          countRepeats: false,
        );
  }

  void _showOpenFlows(BuildContext context, WidgetRef ref) {
    if (!ref
        .read(sessionNoticesSaidProvider.notifier)
        .first(SessionNotice.openFlowsKeepTheirWay)) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(connectionStateControllerProvider.notifier);
    ref
        .read(toastQueueProvider.notifier)
        .show(
          AppMessageKind.tip,
          l10n.commonRulesKeepOpenFlows,
          actionLabel: l10n.commonReconnect,
          onAction: () => unawaited(controller.reconnect()),
          countRepeats: false,
        );
  }

  void _show(BuildContext context, WidgetRef ref, LiveWait? waitsFor) {
    if (ref.read(connectionStateControllerProvider) !=
        ConnectionStatus.connected) {
      return;
    }
    if (!ref
        .read(sessionNoticesSaidProvider.notifier)
        .first(SessionNotice.refused)) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(connectionStateControllerProvider.notifier);
    final running = ref.read(
      runningTunnelConfigProvider,
    )?[ConfigKeys.sessionConfigDigest];
    final found =
        running != null && ref.read(amneziaDnsFoundProvider) == running;
    ref
        .read(toastQueueProvider.notifier)
        .show(
          AppMessageKind.tip,
          found ? l10n.dnsFoundOnServer : l10n.commonAppliesAfterReconnect,
          description: switch (waitsFor) {
            final wait? when !found => liveWaitLabel(wait, l10n),
            _ => null,
          },
          actionLabel: l10n.commonReconnect,
          onAction: () => unawaited(controller.reconnect()),
          countRepeats: false,
        );
  }
}
