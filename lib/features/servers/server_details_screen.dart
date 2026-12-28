import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/config/awg_generator.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/managed_rules_codec.dart';
import '../../data/config/multihop_codec.dart';
import '../../data/config/json_read.dart';
import '../../data/config/protocol_codec.dart';
import '../../data/config/tunnel_subnets.dart';
import '../../app/router.dart';
import '../../data/install/dns_configurator.dart';
import '../../data/install/install_step.dart';
import '../../data/install/managed_rules_dns.dart';
import '../../data/ssh/access_key.dart';
import '../../data/install/protocol_dependents.dart';
import '../../data/install/second_entrance.dart';
import '../../shared/toast/failure_toast.dart';
import '../setup/install_labels.dart';
import '../setup/install_steps_view.dart';
import 'protocol_choice.dart';
import '../../data/ssh/closed_keys.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/server/traffic_cover.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/l10n/limit_text.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../data/install/patches/outbound_address_patch.dart';
import 'multihop_providers.dart';
import '../../shared/widgets/message_kind.dart';
import '../../core/result.dart';
import '../home/connection_providers.dart';
import '../protection/protection_providers.dart';
import '../settings/privacy_providers.dart';
import 'missing_server_screen.dart';
import 'names_on_device_banner.dart';
import 'provider_rules_providers.dart';
import 'server_maintenance_actions.dart';
import 'server_maintenance_providers.dart';
import '../setup/passphrase_dialog.dart';
import '../setup/setup_providers.dart';
import 'server_icon_picker.dart';
import '../icons/chosen_icon_view.dart';
import 'server_labels.dart';
import 'server_menu.dart';
import 'client_entry_section.dart';
import 'connection_endpoint_edit.dart';
import 'entrance_port_edit.dart';
import '../../data/config/connection_endpoint.dart';
import 'fallback_scope_section.dart';
import 'servers_providers.dart';
import '../settings/settings_profile_sheet.dart';
import '../settings/settings_profiles_providers.dart';

class ServerDetailsScreen extends ConsumerStatefulWidget {
  const ServerDetailsScreen({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<ServerDetailsScreen> createState() =>
      _ServerDetailsScreenState();
}

class _ServerDetailsScreenState extends ConsumerState<ServerDetailsScreen> {
  @override
  void initState() {
    super.initState();
    // Otherwise a container installed from another device stays invisible.
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  void _scan() {
    final server = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(widget.serverId);
    if (server == null || server.credentials == null) return;
    ref
        .read(serverScanControllerProvider.notifier)
        .rescan(server, force: false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final server = ref.watch(
      serversControllerProvider.select(
        (state) => state.value?.servers.withId(widget.serverId),
      ),
    );

    if (server == null) {
      return MissingServerScreen(
        title: l10n.screenServerDetails,
        icon: AppIcons.server,
      );
    }

    final container = server.defaultContainer;
    final client = switch (container?.protocolConfig) {
      AwgProtocolConfig(:final clientConfig) ||
      WireGuardProtocolConfig(:final clientConfig) => clientConfig,
      _ => null,
    };

    return AppScreen(
      title: server.name,
      titlePrivacy: ref.serverNamePrivacyOf(server),
      wide: true,
      actions: [
        AppScreenAction(
          icon: AppIcons.share,
          tooltip: l10n.serverMenuShare,
          onPressed: () => context.push(AppRoutes.share),
        ),
        AppScreenAction(
          icon: AppIcons.rename,
          tooltip: l10n.serverMenuRename,
          onPressed: () => renameServer(context, ref, server),
        ),
        AppScreenAction(
          icon: AppIcons.copy,
          tooltip: l10n.serverMenuCopyLink,
          onPressed: () => copyServerLink(context, ref, server),
        ),
      ],
      menu: [
        const AppMenuDivider(),
        AppMenuItem(
          label: l10n.serverMenuDelete,
          icon: AppIcons.delete,
          danger: true,
          onSelected: () => deleteServer(context, ref, server),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (server.credentials case final credentials?
              when closedKeysOf(credentials) != noClosedKeys) ...[
            _ClosedKey(server: server),
            SizedBox(height: context.spacing.lg),
          ],
          if (_installable(server, container)
              case final DockerContainer target) ...[
            _CompleteInstall(server: server, container: target),
            SizedBox(height: context.spacing.lg),
          ],
          NamesOnDeviceBanner(serverId: server.id),
          AppSectionColumns(
            blocks: [
              _Stage(server: server, container: container, client: client),
              for (final entrance in awgEntrancesOf(server))
                _Entrance(
                  server: server,
                  container: entrance,
                  named: awgEntrancesOf(server).length > 1,
                ),
              for (final other in _otherProtocolsOf(server))
                _OtherProtocol(server: server, container: other),
              _Route(server: server, container: container),
              FallbackScopeSection(server: server),
              if (server.credentials != null ||
                  server.serviceContainers.isNotEmpty)
                _Machine(server: server),
              if (server.credentials != null) _Caution(server: server),
            ],
          ),
        ],
      ),
    );
  }

  /// Every tunnel but AmneziaWG, whose entrances stand apart. One with no
  /// settings here is shown only to be removed.
  static List<ContainerConfig> _otherProtocolsOf(Server server) => [
    for (final container in server.tunnelContainers)
      if (container.container?.protocol != VpnProtocol.awg &&
          (server.credentials != null || _hasSettings(container)))
        container,
  ];

  static DockerContainer? _installable(
    Server server,
    ContainerConfig? container,
  ) {
    if (container?.readiness != ContainerReadiness.needsInstall) return null;
    if (server.credentials == null) return null;
    return container?.container;
  }
}

bool _hasSettings(ContainerConfig container) =>
    container.container?.protocol == VpnProtocol.wireGuard ||
    container.container?.protocol == VpnProtocol.xray;

/// A tap on the icon at its corner changes the icon.
class _Stage extends ConsumerWidget {
  const _Stage({
    required this.server,
    required this.container,
    required this.client,
  });

  final Server server;
  final ContainerConfig? container;
  final WireGuardClientConfig? client;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final carried = ref.watch(tunnelCarriesProvider(server.id));
    final scanning =
        server.credentials != null &&
        ref.watch(serverScanControllerProvider).isLoading;
    final fingerprint = ref
        .watch(hostFingerprintProvider(server.hostName))
        .value;
    final port = client?.port;
    final endpoint = switch (port) {
      null => server.hostName,
      _ when server.hostName.contains(':') => '[${server.hostName}]:$port',
      _ => '${server.hostName}:$port',
    };
    final (status, tone) = switch (container?.readiness) {
      _ when carried => (l10n.serverDetailsStageCarried, AppStatusTone.good),
      ContainerReadiness.needsInstall => (
        l10n.serverStateNeedsInstall,
        AppStatusTone.warning,
      ),
      ContainerReadiness.unsupportedProtocol => (
        l10n.serverStateUnsupported,
        AppStatusTone.warning,
      ),
      null => (l10n.serverStateNoProtocol, AppStatusTone.warning),
      _ when scanning => (
        l10n.serverDetailsStageScanning,
        AppStatusTone.neutral,
      ),
      ContainerReadiness.ready || ContainerReadiness.service => (
        l10n.serverDetailsStageReady,
        AppStatusTone.neutral,
      ),
    };
    final explained = switch (container?.readiness) {
      ContainerReadiness.needsInstall => l10n.serverDetailsNeedsInstall,
      ContainerReadiness.unsupportedProtocol =>
        l10n.serverDetailsNotConnectable,
      _ => null,
    };
    final limit = container?.keyLimit;
    final choosable = defaultContainerChoices(server).length > 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppStage(
          title: l10n.serverDetailsStage,
          status: status,
          tone: tone,
          onStatusTap: server.credentials == null || scanning
              ? null
              : () => unawaited(_rescan(ref, l10n)),
          statusTapHint: l10n.serverRescan,
          trailing: _IconButton(server: server),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AppStageWell(
                title: endpoint,
                detail: port == null
                    ? l10n.serverDetailsHost
                    : l10n.serverDetailsEndpoint,
                monospace: true,
                titlePrivacy: PrivacyCategory.addresses,
                onTap: () => unawaited(copyText(ref, l10n, endpoint)),
                action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
              ),
              SizedBox(height: spacing.sm),
              AppStageWell(
                icon: AppIcons.protocol,
                title: protocolLabel(container, l10n, full: true),
                detail: l10n.serverDetailsProtocol,
                onTap: choosable
                    ? () => unawaited(pickProtocol(context, ref, server))
                    : null,
              ),
              if (limit != null) ...[
                SizedBox(height: spacing.sm),
                AppStageWell(
                  icon: AppIcons.textKey,
                  title: describeAccessLimit(l10n, limit),
                  detail: l10n.keyLimitTitle,
                ),
              ],
              if (fingerprint != null) ...[
                SizedBox(height: spacing.sm),
                AppStageWell(
                  title: fingerprint,
                  detail: l10n.serverDetailsHostKey,
                  monospace: true,
                  titlePrivacy: PrivacyCategory.secrets,
                  onTap: () => unawaited(copyText(ref, l10n, fingerprint)),
                  action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
                ),
              ],
            ],
          ),
        ),
        if (explained != null) ...[
          SizedBox(height: spacing.sm),
          AppHint(title: explained),
        ],
        if (limit != null) ...[
          SizedBox(height: spacing.sm),
          AppHint(title: l10n.keyLimitMessage),
        ],
      ],
    );
  }

  Future<void> _rescan(WidgetRef ref, AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(serverScanControllerProvider.notifier)
        .rescan(server);
    switch (result) {
      case Success():
        toasts.success(l10n.serverRescanDone);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

class _IconButton extends ConsumerWidget {
  const _IconButton({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppSquareButton.child(
    label: AppLocalizations.of(context).serverIconTitle,
    onPressed: () => showServerIconPicker(context, ref, server),
    child: ChosenIconView(icon: server.icon),
  );
}

WireGuardClientConfig? _clientOf(ContainerConfig container) =>
    switch (container.protocolConfig) {
      AwgProtocolConfig(:final clientConfig) ||
      WireGuardProtocolConfig(:final clientConfig) => clientConfig,
      _ => null,
    };

/// This entrance's own keys, folded under its tunnel address. A tap copies,
/// the eye uncovers.
class _EntranceKeys extends ConsumerStatefulWidget {
  const _EntranceKeys({required this.client});

  final WireGuardClientConfig client;

  @override
  ConsumerState<_EntranceKeys> createState() => _EntranceKeysState();
}

class _EntranceKeysState extends ConsumerState<_EntranceKeys> {
  bool _unfolded = false;

  Future<void> _toggle(String reason) async {
    if (!_unfolded &&
        ref.read(protectionControllerProvider).secrets &&
        !await ref.read(userCheckControllerProvider.notifier).confirm(reason)) {
      return;
    }
    if (mounted) setState(() => _unfolded = !_unfolded);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final client = widget.client;
    final wells = [
      (
        l10n.serverDetailsClientIp,
        client.clientIp,
        PrivacyCategory.addresses,
        false,
      ),
      (
        l10n.serverDetailsServerKey,
        client.serverPublicKey,
        PrivacyCategory.secrets,
        false,
      ),
      (
        l10n.serverDetailsClientKey,
        client.clientPrivateKey,
        PrivacyCategory.secrets,
        true,
      ),
      if (client.presharedKey case final String key)
        (l10n.serverDetailsPresharedKey, key, PrivacyCategory.secrets, true),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppListTile(
          icon: AppIcons.textKey,
          title: l10n.serverDetailsKeys,
          subtitle: client.clientIp,
          subtitlePrivacy: PrivacyCategory.addresses,
          trailing: Icon(
            _unfolded ? AppIcons.collapse : AppIcons.expand,
            size: AppIconSize.md,
            color: context.colors.textMuted,
          ),
          onTap: () => unawaited(_toggle(l10n.protectionReason)),
        ),
        AppReveal(
          child: _unfolded
              ? Padding(
                  padding: EdgeInsets.fromLTRB(
                    spacing.lg,
                    0,
                    spacing.lg,
                    spacing.lg,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, (label, value, category, sealed))
                          in wells.indexed) ...[
                        if (index > 0) SizedBox(height: spacing.sm),
                        AppStageWell(
                          title: value,
                          detail: label,
                          monospace: true,
                          titlePrivacy: category,
                          sealed: sealed,
                          onTap: () => unawaited(copyText(ref, l10n, value)),
                          action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
                        ),
                      ],
                    ],
                  ),
                )
              : null,
        ),
      ],
    );
  }
}

/// The set itself and its change stand on the obfuscation screen.
class _ObfuscationRow extends StatelessWidget {
  const _ObfuscationRow({required this.server, required this.container});

  final Server server;
  final ContainerConfig container;

  @override
  Widget build(BuildContext context) {
    final summary = _obfuscationSummaryOf(
      container,
      AppLocalizations.of(context),
    );
    if (summary.isEmpty) return const SizedBox.shrink();
    return AppNavigationTile(
      title: AppLocalizations.of(context).screenObfuscation,
      subtitle: summary,
      subtitlePrivacy: PrivacyCategory.secrets,
      icon: AppIcons.invisible,
      onTap: () => context.push(
        '${AppRoutes.obfuscation}?id=${server.id}'
        '&container=${container.containerName}',
      ),
    );
  }
}

/// The generation and which groups the set carries, by the protocol's own
/// parameter names. Empty for a container without obfuscation.
String _obfuscationSummaryOf(ContainerConfig container, AppLocalizations l10n) {
  final client = container.protocolConfig.client;
  final present = {
    for (final key in ConfigKeys.awgProtocolKeys)
      if (readString(client, key) != null) key,
  };
  if (present.isEmpty) return '';
  String? range(String letter, List<String> keys) {
    final carried = [
      for (final (index, key) in keys.indexed)
        if (present.contains(key)) index + 1,
    ];
    if (carried.isEmpty) return null;
    return carried.length == 1
        ? '$letter${carried.single}'
        : '$letter${carried.first}–$letter${carried.last}';
  }

  return [
    if (awgVersionOf(client) case final version?)
      l10n.obfuscationVersionIs(version.wireName),
    if (readString(client, ConfigKeys.junkPacketCount) case final count?)
      'Jc $count',
    ?range('S', const [
      ConfigKeys.initPacketJunkSize,
      ConfigKeys.responsePacketJunkSize,
      ConfigKeys.cookieReplyPacketJunkSize,
      ConfigKeys.transportPacketJunkSize,
    ]),
    ?range('H', const [
      ConfigKeys.initPacketMagicHeader,
      ConfigKeys.responsePacketMagicHeader,
      ConfigKeys.underloadPacketMagicHeader,
      ConfigKeys.transportPacketMagicHeader,
    ]),
    ?range('I', const [
      ConfigKeys.specialJunk1,
      ConfigKeys.specialJunk2,
      ConfigKeys.specialJunk3,
      ConfigKeys.specialJunk4,
      ConfigKeys.specialJunk5,
    ]),
  ].join(' · ');
}

/// Two entrances are labelled by role: nothing else tells them apart.
class _Entrance extends ConsumerWidget {
  const _Entrance({
    required this.server,
    required this.container,
    required this.named,
  });

  final Server server;
  final ContainerConfig container;

  final bool named;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final managed = server.credentials != null;
    final client = _clientOf(container);

    return AppSection(
      label: named
          ? entranceLabel(server, container, l10n)
          : protocolName(container.container?.protocol, l10n),
      // Cover touches no server, so an imported config can carry it too.
      child: _Rows(
        children: [
          _ObfuscationRow(server: server, container: container),
          if (client != null) _EntranceKeys(client: client),
          _ProtocolSettingsTile(server: server, container: container),
          if (canMoveEntrancePort(server, container))
            EntrancePortTile(server: server, container: container),
          AppNavigationTile(
            title: l10n.screenTrafficCover,
            subtitle: switch (container.cover) {
              TrafficCover(isEnabled: false) => l10n.serverDetailsCoverMessage,
              TrafficCover(mode: CoverMode.quiet, :final bytesPerHour) =>
                l10n.trafficCoverCostQuiet(formatVolume(l10n, bytesPerHour)),
              TrafficCover(:final bytesPerHour) => l10n.trafficCoverCost(
                formatVolume(l10n, bytesPerHour),
              ),
            },
            icon: AppIcons.trafficCover,
            onTap: () => context.push(
              '${AppRoutes.trafficCover}?id=${server.id}'
              '&container=${container.containerName}',
            ),
          ),
          _TunnelSubnet(server: server, container: container),
          if (container.managedRules != null) _ServerRules(server: server),
          // With AmneziaDNS the set is the whole server's, on its card.
          if (managed &&
              DockerContainer.wireGuardFamily.contains(container.container) &&
              !hasAmneziaDns(server))
            _DeviceRules(server: server, record: container),
          if (managed && _canChainOut(container))
            AppNavigationTile(
              title: l10n.patchMultihopTitle,
              subtitle: _chainSubtitle(container, l10n, ref),
              icon: AppIcons.chainExit,
              onTap: () => context.push(
                '${AppRoutes.multihop}?id=${server.id}'
                '&container=${container.containerName}',
              ),
            ),
          if (managed) _RemoveProtocol(server: server, container: container),
        ],
      ),
    );
  }
}

/// A protocol's settings and, where the machine is reachable, its removal.
/// An XRay chain changes no server, so its row stands here rather than among
/// the patches.
class _OtherProtocol extends ConsumerWidget {
  const _OtherProtocol({required this.server, required this.container});

  final Server server;
  final ContainerConfig container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final client = _clientOf(container);
    final chains =
        server.credentials != null &&
        container.container == DockerContainer.xray &&
        chainEntrancesOf(
          server,
        ).any((entrance) => entrance.containerName == container.containerName);
    return AppSection(
      label: protocolName(container.container?.protocol, l10n),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _Rows(
            children: [
              if (client != null) _EntranceKeys(client: client),
              if (_hasSettings(container))
                _ProtocolSettingsTile(server: server, container: container),
              if (canMoveEntrancePort(server, container))
                EntrancePortTile(server: server, container: container),
              if (container.container?.protocol == VpnProtocol.wireGuard)
                _TunnelSubnet(server: server, container: container),
              if (container.managedRules != null) _ServerRules(server: server),
              if (chains)
                AppNavigationTile(
                  title: l10n.patchMultihopTitle,
                  subtitle: _chainSubtitle(container, l10n, ref),
                  icon: AppIcons.chainExit,
                  onTap: () => context.push(
                    '${AppRoutes.multihop}?id=${server.id}'
                    '&container=${container.containerName}',
                  ),
                ),
              if (server.credentials != null)
                _RemoveProtocol(server: server, container: container),
            ],
          ),
          if (container.container == DockerContainer.xray) ...[
            _XrayDeadSite(server: server, container: container),
            _XrayOwnSiteEnding(server: server),
            _XrayDnsBlocked(server: server),
          ],
        ],
      ),
    );
  }
}

class _Rows extends StatelessWidget {
  const _Rows({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AppCard(
    padding: EdgeInsets.zero,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    ),
  );
}

bool _canChainOut(ContainerConfig container) =>
    container.container == DockerContainer.awg2 ||
    container.container == DockerContainer.awgAlt;

String _chainSubtitle(
  ContainerConfig container,
  AppLocalizations l10n,
  WidgetRef ref,
) {
  final exit = chainExitOf(container);
  if (exit == null) return l10n.patchMultihopSummary;
  final name = ref
      .watch(serversControllerProvider)
      .value
      ?.servers
      .withId(exit.serverId)
      ?.name;
  return l10n.multihopChainedTo(name ?? l10n.multihopExitMissing);
}

/// Where the server is reached and what a session goes through before it.
class _Route extends ConsumerWidget {
  const _Route({required this.server, required this.container});

  final Server server;
  final ContainerConfig? container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A subscription's next update would take an edited endpoint back.
    final subscribed = ref.watch(
      serversControllerProvider.select(
        (state) => state.value?.catalog.groupOf(server.id)?.isManaged ?? false,
      ),
    );
    final endpoint = subscribed ? null : connectionEndpointOf(server);
    final entries = clientEntryContainersOf(server);
    final managed = server.credentials != null;
    if (endpoint == null &&
        entries.isEmpty &&
        server.knock.isEmpty &&
        !managed &&
        server.isLocalSession) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    return AppSection(
      label: l10n.serverDetailsRoute,
      footnote: server.knock.isEmpty
          ? null
          : AppHint(title: l10n.serverKnockSubtitle),
      child: _Rows(
        children: [
          if (endpoint != null)
            AppNavigationTile(
              title: l10n.serverEndpointTitle,
              subtitle: endpoint.host,
              subtitlePrivacy: PrivacyCategory.addresses,
              icon: AppIcons.serverAddress,
              onTap: () =>
                  unawaited(editConnectionEndpoint(context, ref, server)),
            ),
          if (managed) _PublicHost(server: server, container: container),
          ClientEntrySection(server: server),
          if (!server.knock.isEmpty) _Knock(server: server),
          if (!server.isLocalSession)
            AppNavigationTile(
              title: l10n.screenServiceAvailability,
              icon: AppIcons.serviceReach,
              onTap: () => context.push(
                '${AppRoutes.serviceAvailability}?id=${server.id}',
              ),
            ),
        ],
      ),
    );
  }
}

/// The machine itself: what can be looked at and changed over SSH.
class _Machine extends ConsumerWidget {
  const _Machine({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final managed = server.credentials != null;

    return AppSection(
      label: l10n.serverDetailsManage,
      child: _Rows(
        children: [
          if (managed) ...[
            AppNavigationTile(
              title: l10n.screenServerAccess,
              subtitle: accessStateLabel(accessKeyStateOf(server), l10n),
              icon: AppIcons.sshClient,
              onTap: () =>
                  context.push('${AppRoutes.serverAccess}?id=${server.id}'),
            ),
            AppNavigationTile(
              title: l10n.screenHostStatus,
              icon: AppIcons.server,
              onTap: () =>
                  context.push('${AppRoutes.hostStatus}?id=${server.id}'),
            ),
            AppNavigationTile(
              title: l10n.serverDetailsPatches,
              subtitle: l10n.serverDetailsPatchesMessage,
              icon: AppIcons.serverPatches,
              onTap: () => context.push('${AppRoutes.patches}?id=${server.id}'),
            ),
            if (amneziaDnsRecordOf(server) case final ContainerConfig dns)
              _DeviceRules(server: server, record: dns),
          ],
          if (ref.watch(profilesEnabledControllerProvider))
            if (serverProfileLabel(ref, server, l10n) case (
              :final text,
              :final privacy,
            ))
              AppNavigationTile(
                title: l10n.settingsProfileMenu,
                subtitle: text,
                subtitlePrivacy: privacy,
                icon: AppIcons.protocolSettings,
                onTap: () =>
                    unawaited(chooseServerProfile(context, ref, server)),
              ),
          // Without SSH nothing can be installed, services only show what is there.
          AppNavigationTile(
            title: l10n.screenServices,
            icon: AppIcons.serverServices,
            onTap: () => context.push('${AppRoutes.services}?id=${server.id}'),
          ),
          if (managed) ...[
            AppNavigationTile(
              title: l10n.serverDetailsMove,
              subtitle: l10n.serverDetailsMoveMessage,
              icon: AppIcons.serverMove,
              onTap: () =>
                  context.push('${AppRoutes.serverMove}?id=${server.id}'),
            ),
            if (canAddSecondEntrance(server))
              _AddSecondEntrance(server: server),
            if (_canAddProtocol(server)) _AddProtocol(server: server),
          ],
        ],
      ),
    );
  }

  static bool _canAddProtocol(Server server) {
    final installed = {
      for (final container in server.containers) container.containerName,
    };
    return installableContainers.any(
      (container) => !installed.contains(container.wireName),
    );
  }
}

/// An operation on this machine, not a pick in the protocol list: it adds a
/// door of a protocol the machine already has.
class _AddSecondEntrance extends ConsumerWidget {
  const _AddSecondEntrance({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    ref.watch(setupControllerProvider);

    return AppNavigationTile(
      title: l10n.serverAddSecondEntrance,
      subtitle: l10n.serverAddSecondEntranceMessage,
      icon: AppIcons.secondEntrance,
      onTap: () => unawaited(_start(context, ref)),
    );
  }

  Future<void> _start(BuildContext context, WidgetRef ref) async {
    final router = GoRouter.of(context);
    final setup = ref.read(setupControllerProvider.notifier);

    await setup.startSecondEntrance(server);
    await router.push(AppRoutes.setupProtocolSettings);
  }
}

/// The draft is watched, not merely written: it disposes as soon as nothing
/// listens, and nothing else does before the wizard's first screen.
class _AddProtocol extends ConsumerWidget {
  const _AddProtocol({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(setupControllerProvider);

    return AppNavigationTile(
      title: AppLocalizations.of(context).serverAddProtocol,
      icon: AppIcons.addServer,
      onTap: () => unawaited(_start(context, ref)),
    );
  }

  Future<void> _start(BuildContext context, WidgetRef ref) async {
    final router = GoRouter.of(context);
    ref.read(setupControllerProvider.notifier).startForServer(server);
    await router.push(AppRoutes.setupProtocols);
  }
}

/// Found by the scan. Another site changes what issued keys name, so choosing
/// it is left to the owner.
class _XrayDeadSite extends ConsumerWidget {
  const _XrayDeadSite({required this.server, required this.container});

  final Server server;
  final ContainerConfig container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final site = ref.watch(
      xrayDeadSiteControllerProvider.select((sites) => sites[server.id]),
    );
    if (site == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: AppBanner(
        kind: AppMessageKind.warning,
        message: l10n.serverXrayDeadSite,
        detail: site,
        detailPrivacy: PrivacyCategory.addresses,
        action: AppButton(
          label: l10n.serverXrayDeadSiteAction,
          variant: AppButtonVariant.text,
          onPressed: () => context.push(
            '${AppRoutes.protocolXray}?id=${server.id}'
            '&container=${container.containerName}',
          ),
        ),
      ),
    );
  }
}

/// REALITY does not mind an expired certificate, a stranger's browser does.
class _XrayOwnSiteEnding extends ConsumerWidget {
  const _XrayOwnSiteEnding({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final site = ref.watch(
      xrayOwnSiteControllerProvider.select((sites) => sites[server.id]),
    );
    if (site == null || !site.endsUnrenewed(DateTime.now())) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: AppBanner(
        kind: AppMessageKind.warning,
        message: AppLocalizations.of(context).serverXrayOwnSiteEnding,
      ),
    );
  }
}

/// Found by the scan. Fixing restarts the container, so it needs a tap.
class _XrayDnsBlocked extends ConsumerStatefulWidget {
  const _XrayDnsBlocked({required this.server});

  final Server server;

  @override
  ConsumerState<_XrayDnsBlocked> createState() => _XrayDnsBlockedState();
}

class _XrayDnsBlockedState extends ConsumerState<_XrayDnsBlocked> {
  bool _fixing = false;

  @override
  Widget build(BuildContext context) {
    final blocked = ref.watch(
      xrayDnsBlockControllerProvider.select(
        (servers) => servers.contains(widget.server.id),
      ),
    );
    if (!blocked) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: AppBanner(
        kind: AppMessageKind.warning,
        message: l10n.serverXrayDnsBlocked,
        action: AppButton(
          label: l10n.serverXrayDnsFix,
          variant: AppButtonVariant.text,
          loading: _fixing,
          onPressed: _fixing ? null : () => unawaited(_fix()),
        ),
      ),
    );
  }

  Future<void> _fix() async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showAppConfirm(
      context: context,
      title: l10n.serverXrayDnsFixTitle,
      message: l10n.serverXrayDnsFixMessage,
      icon: AppIcons.dns,
      confirmLabel: l10n.serverXrayDnsFix,
    );
    if (!confirmed || !mounted) return;

    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _fixing = true);
    final result = await ref
        .read(xrayDnsBlockControllerProvider.notifier)
        .fix(widget.server);
    if (mounted) setState(() => _fixing = false);
    switch (result) {
      case Success():
        toasts.success(l10n.serverXrayDnsFixed);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

/// A full-access config has no client half, it is generated on the server.
class _CompleteInstall extends ConsumerWidget {
  const _CompleteInstall({required this.server, required this.container});

  final Server server;
  final DockerContainer container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final activity = ref.watch(installControllerProvider);
    final ours =
        activity.job?.route == '${AppRoutes.serverDetails}?id=${server.id}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppButton(
          label: l10n.serverCompleteAction,
          icon: AppIcons.install,
          expand: true,
          loading: ours && activity.isRunning,
          onPressed: activity.isRunning ? null : () => _start(context, ref),
        ),
        if (activity.progress case InstallFailed(:final step, :final failure)
            when ours) ...[
          SizedBox(height: context.spacing.md),
          AppBanner(
            kind: AppMessageKind.error,
            title: l10n.installFailedTitle,
            message:
                '${installStepLabel(step, l10n)} — ${failure.localized(l10n)}',
            action: AppButton(
              label: l10n.commonClose,
              variant: AppButtonVariant.text,
              onPressed: ref.read(installControllerProvider.notifier).dismiss,
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _start(BuildContext context, WidgetRef ref) => ref
      .read(installControllerProvider.notifier)
      .completeServer(
        server,
        container,
        installNoticeFor(
          ProtocolInstall(container),
          AppLocalizations.of(context),
        ),
      );
}

/// A key stored encrypted: its passphrase is asked once and the key is stored
/// open.
class _ClosedKey extends ConsumerStatefulWidget {
  const _ClosedKey({required this.server});

  final Server server;

  @override
  ConsumerState<_ClosedKey> createState() => _ClosedKeyState();
}

class _ClosedKeyState extends ConsumerState<_ClosedKey> {
  bool _opening = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppBanner(
      kind: AppMessageKind.warning,
      title: l10n.serverKeyClosedTitle,
      message: l10n.serverKeyClosedMessage,
      action: AppButton(
        label: l10n.serverKeyClosedOpen,
        variant: AppButtonVariant.text,
        loading: _opening,
        onPressed: _opening ? null : _open,
      ),
    );
  }

  Future<void> _open() async {
    final server = widget.server;
    final credentials = server.credentials;
    if (credentials == null) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);

    final passphrases = await askKeyPassphrases(context, credentials);
    if (passphrases == null || !mounted) return;

    setState(() => _opening = true);
    final servers = ref.read(serversControllerProvider.notifier);
    final scan = ref.read(serverScanControllerProvider.notifier);
    try {
      final opened = server.copyWith(
        credentials: await openCredentials(credentials, passphrases),
      );
      switch (await servers.replace(opened)) {
        case Success():
          toasts.success(l10n.serverKeyOpenedToast);
          unawaited(scan.rescan(opened));
        case Failure(:final failure):
          toasts.failure(failure, l10n);
      }
    } on AppFailure catch (failure) {
      toasts.failure(failure, l10n);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }
}

/// The last row of a protocol's group, unfolding the hold that removes it.
/// Refused, and the row says why, while another record names the protocol or
/// the tunnel runs through it.
class _RemoveProtocol extends ConsumerStatefulWidget {
  const _RemoveProtocol({required this.server, required this.container});

  final Server server;
  final ContainerConfig container;

  @override
  ConsumerState<_RemoveProtocol> createState() => _RemoveProtocolState();
}

class _RemoveProtocolState extends ConsumerState<_RemoveProtocol> {
  bool _unfolded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final server = widget.server;
    final name = widget.container.containerName;
    final dependents = ref.watch(protocolDependentsProvider(server.id, name));
    final carried = ref.watch(tunnelCarriesContainerProvider(server.id, name));
    final removing = ref.watch(protocolRemovalControllerProvider).isLoading;
    final refusal = dependents.isNotEmpty
        ? l10n.serverRemoveProtocolInUse(
            {for (final dependent in dependents) _placeOf(dependent, l10n)}
                .join('; '),
          )
        : carried
        ? l10n.serverProtocolCarriesTunnel
        : null;
    final open = _unfolded && refusal == null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppListTile(
          icon: AppIcons.delete,
          title: l10n.serverRemoveProtocol,
          subtitle: refusal,
          danger: true,
          onTap: removing || refusal != null
              ? null
              : () => setState(() => _unfolded = !_unfolded),
        ),
        AppReveal(
          child: open
              ? Padding(
                  padding: EdgeInsets.fromLTRB(
                    spacing.lg,
                    0,
                    spacing.lg,
                    spacing.lg,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppHint(title: l10n.serverRemoveProtocolMessage),
                      SizedBox(height: spacing.sm),
                      AppHoldButton(
                        label: l10n.serverRemoveProtocol,
                        icon: AppIcons.delete,
                        confirmTitle: l10n.serverRemoveProtocolTitle(
                          entranceLabel(server, widget.container, l10n),
                        ),
                        confirmMessage: l10n.serverRemoveProtocolMessage,
                        loading: removing,
                        onConfirmed: removing
                            ? null
                            : () => unawaited(_remove(l10n)),
                      ),
                    ],
                  ),
                )
              : null,
        ),
      ],
    );
  }

  static String _placeOf(ProtocolDependent dependent, AppLocalizations l10n) =>
      switch (dependent) {
        ChainExitDependent(:final entry) => l10n.serverProtocolUsedAsChainExit(
          entry.name,
        ),
        ClientEntryDependent(:final server) =>
          l10n.serverProtocolUsedAsClientEntry(server.name),
        ChainOutDependent(:final exit) => l10n.serverProtocolChainsTo(
          exit.name,
        ),
        NetworkRuleDependent() => l10n.serverProtocolUsedByNetworks,
      };

  Future<void> _remove(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(protocolRemovalControllerProvider.notifier)
        .remove(widget.server, widget.container);
    switch (result) {
      case Success():
        toasts.success(l10n.serverProtocolRemoved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

class _ProtocolSettingsTile extends StatelessWidget {
  const _ProtocolSettingsTile({required this.server, required this.container});

  final Server server;
  final ContainerConfig container;

  @override
  Widget build(BuildContext context) {
    final route = switch (container.container?.protocol) {
      VpnProtocol.awg => AppRoutes.protocolAwg,
      VpnProtocol.wireGuard => AppRoutes.protocolWireGuard,
      VpnProtocol.xray => AppRoutes.protocolXray,
      VpnProtocol.ikev2 => AppRoutes.protocolIkev2,
      _ => null,
    };
    if (route == null) return const SizedBox.shrink();
    return AppNavigationTile(
      title: AppLocalizations.of(context).serverDetailsProtocolSettings,
      icon: AppIcons.protocolSettings,
      onTap: () => context.push(
        '$route?id=${server.id}&container=${container.containerName}',
      ),
    );
  }
}

/// Touches no server: it corrects what this device assumes about one.
class _TunnelSubnet extends ConsumerWidget {
  const _TunnelSubnet({required this.server, required this.container});

  final Server server;
  final ContainerConfig container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final declared = container.tunnelSubnets;
    return AppNavigationTile(
      title: l10n.protocolTunnelSubnet,
      subtitle: declared.isEmpty
          ? _derived(l10n) ?? l10n.protocolTunnelSubnetNone
          : declared.join(', '),
      subtitlePrivacy: PrivacyCategory.addresses,
      icon: AppIcons.subnets,
      onTap: () => unawaited(_edit(context, ref, l10n)),
    );
  }

  String? _derived(AppLocalizations l10n) {
    final derived = tunnelSubnetSources(container.protocolConfig);
    if (derived.isEmpty) return null;
    final subnets = derived.map((subnet) => subnet.network).join(', ');
    return derived.any((subnet) => subnet.origin == TunnelSubnetOrigin.guessed)
        ? l10n.protocolTunnelSubnetGuessed(subnets)
        : l10n.protocolTunnelSubnetKnown(subnets);
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final servers = ref.read(serversControllerProvider.notifier);
    final typed = await showTextDialog(
      context,
      title: l10n.protocolTunnelSubnet,
      message: l10n.protocolTunnelSubnetMessage,
      hint: l10n.protocolTunnelSubnetHint,
      current: container.tunnelSubnets.join(', '),
      privacy: PrivacyCategory.addresses,
    );
    if (typed == null) return;

    final List<String> subnets;
    switch (parseTunnelSubnets(typed, container.protocolConfig)) {
      case TunnelSubnetsParsed(:final value):
        subnets = value;
      case TunnelSubnetNotParsed(:final entry):
        toasts.warning(l10n.protocolTunnelSubnetInvalid(entry));
        return;
      case TunnelAddressOutside(:final address):
        toasts.warning(l10n.protocolTunnelSubnetMissesAddress(address));
        return;
    }
    final result = await servers.replace(
      server.withContainer(container.copyWith(tunnelSubnets: subnets)),
    );
    if (result case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

enum _Work { reboot, clear }

/// What cannot be taken back, each by holding. Open even while the tunnel
/// runs into this server: cutting it is the user's call.
class _Caution extends ConsumerStatefulWidget {
  const _Caution({required this.server});

  final Server server;

  @override
  ConsumerState<_Caution> createState() => _CautionState();
}

class _CautionState extends ConsumerState<_Caution> {
  _Work? _work;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final server = widget.server;
    final working = ref.watch(serverMaintenanceControllerProvider).isLoading;

    return AppSection(
      label: l10n.serverDanger,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            rebootAction(
              l10n: l10n,
              loading: working && _work == _Work.reboot,
              onConfirmed: working
                  ? null
                  : () => unawaited(_run(_Work.reboot, l10n)),
            ),
            SizedBox(height: context.spacing.md),
            ServerHeldAction(
              loading: working && _work == _Work.clear,
              onConfirmed: working
                  ? null
                  : () => unawaited(_run(_Work.clear, l10n)),
              label: l10n.serverClear,
              icon: AppIcons.delete,
              confirmTitle: l10n.serverClearTitle,
              consequence: [
                l10n.serverClearMessage,
                if (server.accessKey != null) l10n.serverClearKeyWarning,
              ].join('. '),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _run(_Work work, AppLocalizations l10n) async {
    setState(() => _work = work);
    try {
      switch (work) {
        case _Work.reboot:
          await rebootServer(ref, l10n, widget.server);
        case _Work.clear:
          await _clear(l10n);
      }
    } finally {
      if (mounted) setState(() => _work = null);
    }
  }

  Future<void> _clear(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(serverMaintenanceControllerProvider.notifier)
        .clear(widget.server);
    switch (result) {
      case Success():
        toasts.success(l10n.serverCleared);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

/// Only for servers this installation issues from.
class _PublicHost extends ConsumerWidget {
  const _PublicHost({required this.server, required this.container});

  final Server server;
  final ContainerConfig? container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final issued =
        server.publicHost ??
        cascadeOf(container?.protocolConfig.server ?? const {}).host;

    return AppNavigationTile(
      title: l10n.serverPublicHostTitle,
      subtitle: issued ?? l10n.serverPublicHostNone,
      // The placeholder is plain description and stays uncovered.
      subtitlePrivacy: issued == null ? null : PrivacyCategory.addresses,
      icon: AppIcons.issuedHost,
      onTap: () => unawaited(_edit(context, ref, l10n)),
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final servers = ref.read(serversControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final pinned = _pinnedAddress();

    final typed = await showTextDialog(
      context,
      title: l10n.serverPublicHostTitle,
      message: pinned == null
          ? l10n.serverPublicHostMessage
          : '${l10n.serverPublicHostMessage}\n\n'
                '${l10n.serverPublicHostPinned(pinned)}',
      hint: l10n.serverPublicHostHint,
      current: server.publicHost,
    );
    if (typed == null) return;

    // Empty means the install address, unlike a dismissed dialog.
    if (typed.trim().isEmpty) {
      await servers.replace(server.copyWith(clearPublicHost: true));
      return;
    }

    final host = normalizePublicHost(typed);
    if (host == null) {
      toasts.error(l10n.serverPublicHostInvalid);
      return;
    }
    await servers.replace(server.copyWith(publicHost: host));
  }

  /// Can disagree with the public host, the dialog says so.
  String? _pinnedAddress() {
    final entrance = container;
    if (entrance == null) return null;
    return OutboundAddressPatch.addressOf(
      entrance.settingsOfPatch(ServerPatchId.outboundAddress),
    );
  }
}

/// Its subtitle names addresses, which the row covers.
class _Knock extends ConsumerWidget {
  const _Knock({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final allowed = server.knock.allowed;
    void set(bool value) => unawaited(
      ref
          .read(serversControllerProvider.notifier)
          .replace(
            server.copyWith(knock: server.knock.copyWith(allowed: value)),
          ),
    );

    return AppSwitchTile(
      icon: AppIcons.knock,
      title: l10n.serverKnockTitle,
      subtitle: server.knock.endpoints.join('\n'),
      subtitlePrivacy: PrivacyCategory.addresses,
      value: allowed,
      onChanged: set,
    );
  }
}

/// The set this key's server offers: what is waiting, else what acts.
class _ServerRules extends ConsumerWidget {
  const _ServerRules({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final key = ServerRuleSet(server.id).key;
    final rules = ref.watch(
      providerRulesControllerProvider.select((state) => state.value?[key]),
    );
    final subtitle = switch (rules) {
      ProviderRulesState(waiting: _?) => l10n.managedRulesWaiting,
      ProviderRulesState(:final ProviderRuleSet accepted) =>
        l10n.providerRulesCount(accepted.rules.length),
      ProviderRulesState(refusal: _?) => l10n.managedRulesRefused,
      _ => null,
    };
    if (subtitle == null) return const SizedBox.shrink();
    return AppNavigationTile(
      title: l10n.managedRulesFromServer,
      subtitle: subtitle,
      icon: AppIcons.rulesFromServer,
      onTap: () =>
          context.push('${AppRoutes.subscriptionRules}?server=${server.id}'),
    );
  }
}

/// The owner's set for devices: of the whole server on AmneziaDNS's [record],
/// else of one entrance.
class _DeviceRules extends StatelessWidget {
  const _DeviceRules({required this.server, required this.record});

  final Server server;
  final ContainerConfig record;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings = record.settingsOfPatch(ServerPatchId.managedRules);
    final container = record.service == null ? record.containerName : '';
    return AppNavigationTile(
      title: l10n.managedRulesTitle,
      subtitle: record.hasPatch(ServerPatchId.managedRules)
          ? l10n.providerRulesCount(decodeManagedRules(settings).length)
          : l10n.managedRulesNone,
      icon: AppIcons.deviceRules,
      onTap: () => context.push(
        '${AppRoutes.managedRules}?id=${server.id}&container=$container',
      ),
    );
  }
}
