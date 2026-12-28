import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/install/second_entrance.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_sheet.dart';
import '../servers/server_labels.dart';
import '../servers/server_picker_sheet.dart';
import '../servers/servers_providers.dart';
import 'network_labels.dart';
import 'trusted_networks_providers.dart';

/// A server for each kind of network and for the one the device is on. A place
/// with none goes to the active server.
class NetworkServersSection extends ConsumerWidget {
  const NetworkServersSection({required this.current, super.key});

  final NetworkFingerprint? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final rules = ref.watch(networkServersControllerProvider).value ?? const [];
    final here = current;
    final places = <NetworkServerRule>[
      for (final transport in const [
        NetworkTransport.cellular,
        NetworkTransport.ethernet,
        NetworkTransport.wifi,
      ])
        NetworkServerRule(transport: transport, serverId: ''),
      if (here != null && here.transport != NetworkTransport.cellular)
        NetworkServerRule(
          transport: here.transport,
          fingerprint: here,
          serverId: '',
        ),
      for (final rule in rules)
        if (rule.fingerprint != null && rule.fingerprint != here) rule,
    ];

    return AppSection(
      label: l10n.networkServersTitle,
      footnote: AppHint(
        title: l10n.networkServersHint,
        text: l10n.networkServersMessage,
      ),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (final place in places)
              _PlaceTile(
                place: place,
                chosen: rules
                    .where((rule) => rule.samePlace(place))
                    .firstOrNull,
                isCurrent:
                    place.fingerprint != null && place.fingerprint == here,
              ),
          ],
        ),
      ),
    );
  }
}

class _PlaceTile extends ConsumerWidget {
  const _PlaceTile({
    required this.place,
    required this.chosen,
    required this.isCurrent,
  });

  final NetworkServerRule place;
  final NetworkServerRule? chosen;
  final bool isCurrent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final servers = ref.watch(serversControllerProvider).value;
    final server = servers?.servers.withId(chosen?.serverId);
    final container = server == null ? null : chosen?.containerOn(server);
    final fingerprint = place.fingerprint;
    final title = switch (fingerprint) {
      null => switch (place.transport) {
        NetworkTransport.cellular => l10n.networkServersCellular,
        NetworkTransport.ethernet => l10n.networkServersEthernet,
        _ => l10n.networkServersWifi,
      },
      final fingerprint when isCurrent => l10n.networkServersThisNetwork(
        transportLabel(l10n, fingerprint.transport),
      ),
      final fingerprint => fingerprintDetails(l10n, fingerprint),
    };

    return AppListTile(
      icon: transportIcon(place.transport),
      title: title,
      titlePrivacy: fingerprint == null || isCurrent
          ? null
          : PrivacyCategory.addresses,
      subtitle: switch (server) {
        null => l10n.networkServersActive,
        final server when container == null => server.name,
        final server =>
          '${server.name} · ${entranceLabel(server, container, l10n)}',
      },
      subtitlePrivacy: server == null
          ? null
          : serverNamePrivacy(
              server,
              group: servers?.catalog.groupOf(server.id),
            ),
      selected: isCurrent,
      onTap: () => unawaited(_pick(context, ref)),
      trailing: server == null
          ? null
          : AppGlyphButton(
              icon: AppIcons.close,
              color: context.colors.textMuted,
              tooltip: l10n.networkServersReset,
              onPressed: () => unawaited(_reset(context, ref, server.name)),
            ),
    );
  }

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final picked = await pickServer(
      context,
      title: l10n.networkServersTitle,
      selectedId: chosen?.serverId ?? '',
    );
    if (picked == null || !context.mounted) return;
    final servers = ref.read(serversControllerProvider).value;
    final server = servers?.servers.withId(picked);
    if (server == null) return;
    String? container;
    if (defaultContainerChoices(server).length > 1) {
      final entered = await _pickContainer(
        context,
        server,
        privacy: serverNamePrivacy(
          server,
          group: servers?.catalog.groupOf(picked),
        ),
      );
      if (entered == null || !context.mounted) return;
      container = entered.isEmpty ? null : entered;
    }
    await _choose(context, ref, picked, container);
  }

  /// Empty for the protocol the server itself has chosen. Null when dismissed,
  /// which leaves the network as it was.
  Future<String?> _pickContainer(
    BuildContext context,
    Server server, {
    required PrivacyCategory? privacy,
  }) {
    final l10n = AppLocalizations.of(context);
    final before = chosen;
    return showAppSheet<String>(
      context: context,
      title: server.name,
      titlePrivacy: privacy,
      builder: (context) => AppChoiceList<String>(
        flush: true,
        choices: [
          AppChoice(
            value: '',
            title: l10n.networkServersAsServer,
            caption: protocolLabel(server.defaultContainer, l10n, full: true),
          ),
          for (final choice in defaultContainerChoices(server))
            AppChoice(
              value: choice.containerName,
              title: protocolLabel(choice, l10n, full: true),
            ),
        ],
        value: before?.serverId == server.id
            ? before?.containerOn(server)?.containerName ?? ''
            : '',
        onChanged: (name) => Navigator.of(context).pop(name),
      ),
    );
  }

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    String serverId,
    String? container,
  ) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final saved = await ref
        .read(networkServersControllerProvider.notifier)
        .choose(
          place.transport,
          fingerprint: place.fingerprint,
          serverId: serverId,
          container: container,
        );
    if (saved case Failure(:final failure)) toasts.failure(failure, l10n);
  }

  /// Hands the place back to the active server and offers [serverName] back.
  Future<void> _reset(
    BuildContext context,
    WidgetRef ref,
    String serverName,
  ) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final controller = ref.read(networkServersControllerProvider.notifier);
    final before = chosen;
    if (await controller.choose(place.transport, fingerprint: place.fingerprint)
        case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return;
    }
    if (before == null) return;

    Future<void> restore() async {
      if (await controller.choose(
            place.transport,
            fingerprint: place.fingerprint,
            serverId: before.serverId,
            container: before.container,
          )
          case Failure(:final failure)) {
        toasts.failure(failure, l10n);
      }
    }

    toasts.undoable(
      l10n.networkServersCleared,
      description: serverName,
      descriptionPrivacy: PrivacyCategory.names,
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(restore()),
    );
  }
}
