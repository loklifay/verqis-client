import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/install/dns_configurator.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/message_kind.dart';
import '../servers/servers_providers.dart';
import 'amnezia_dns_probe_providers.dart';
import 'connection_providers.dart';
import 'names_health_providers.dart';
import 'tunnel_exit_providers.dart';

/// Above the screens: the session outlives the screen it started on, and the
/// answers take seconds.
class SessionChecksNotice extends ConsumerWidget {
  const SessionChecksNotice({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Absent outside a real run: subscribing would start the probes in every widget test.
    if (ref.watch(nameProbeProvider) != null ||
        ref.watch(resolverProbeProvider) != null) {
      // The hub and the snapshot read it, for a session nobody watched too.
      ref.listen(namesHealthProvider, (_, _) {});
      ref.listen<AsyncValue<NamesCheck?>>(namesCheckProvider, (previous, next) {
        final l10n = AppLocalizations.of(context);
        switch (next.value) {
          case NamesCheck.failing:
            _show(
              ref,
              l10n.dnsNamesFailing,
              l10n.dnsNamesOpenSettings,
              SettingLink.dnsInUse,
            );
          case NamesCheck.amneziaDnsSilent:
            _showSilentResolver(ref, l10n);
          case null:
        }
      });
    }
    if (ref.watch(exitProbeProvider) != null) {
      ref.listen<AsyncValue<TunnelExit?>>(tunnelExitProvider, (previous, next) {
        if (next.value != TunnelExit.pastTunnel) return;
        final l10n = AppLocalizations.of(context);
        _show(
          ref,
          l10n.exitPastTunnelNotice,
          l10n.exitPastTunnelOpen,
          SettingLink.splitTunneling,
        );
      });
    }
    return child;
  }

  void _show(WidgetRef ref, String message, String action, SettingLink link) {
    final router = ref.read(routerProvider);
    ref
        .read(toastQueueProvider.notifier)
        .show(
          AppMessageKind.warning,
          message,
          actionLabel: action,
          onAction: () => router.openSetting(link),
          countRepeats: false,
        );
  }

  /// A source's server is warned of alone: its next update would bring the
  /// record back.
  void _showSilentResolver(WidgetRef ref, AppLocalizations l10n) {
    final config = ref.read(runningTunnelConfigProvider);
    final serverId = config == null
        ? null
        : readString(config, ConfigKeys.sessionServerId);
    final servers = ref.read(serversControllerProvider.notifier);
    final VoidCallback? forget = serverId == null || _fromSource(ref, serverId)
        ? null
        : () => unawaited(servers.edit(serverId, withoutAmneziaDns));
    ref
        .read(toastQueueProvider.notifier)
        .show(
          AppMessageKind.warning,
          l10n.dnsAmneziaSilent,
          actionLabel: forget == null ? null : l10n.dnsAmneziaSilentForget,
          onAction: forget,
          countRepeats: false,
        );
  }

  bool _fromSource(WidgetRef ref, String serverId) =>
      ref
          .read(serversControllerProvider)
          .value
          ?.catalog
          .groupOf(serverId)
          ?.isManaged ??
      false;
}
