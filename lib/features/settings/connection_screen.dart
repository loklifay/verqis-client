import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/traffic/local_network_set.dart';
import '../../domain/connection/connection_state.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/freeze_probe_host.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/connection/mtu.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/byte_rate.dart';
import '../../shared/format/session_duration.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_chip_field.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../home/connection_providers.dart';
import '../home/reconnect_banner.dart';
import '../networks/local_network_access.dart';
import '../traffic/traffic_providers.dart';
import 'experimental_confirm.dart';
import 'ipv6_in_effect_caption.dart';
import 'local_network_routes_providers.dart';
import 'settings_profiles_providers.dart';
import 'settings_providers.dart';
import 'subnet_clash_banner.dart';
import 'profile_section_gate.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../servers/servers_providers.dart';
import 'proxy_providers.dart';

class ConnectionScreen extends ConsumerWidget {
  const ConnectionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final dualPath = ref.watch(dualPathSupportedProvider);

    return AppScreen(
      title: l10n.screenConnection,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          AppSectionSpan(child: _Stage(dualPath: dualPath)),
          const _Connecting(),
          const _LocalNetwork(),
          if (ref.watch(editedSettingsProfileProvider) != null)
            const AppSectionSpan(
              child: ProfileSectionSwitch(section: ProfileSection.network),
            ),
          const SettingAnchor(
            link: SettingLink.connectionIpv6,
            child: ProfileSectionLock(
              section: ProfileSection.network,
              child: _Ipv6(),
            ),
          ),
          if (dualPath)
            const SettingAnchor(
              link: SettingLink.connectionDualPath,
              child: _DualPath(),
            ),
          const SettingAnchor(
            link: SettingLink.connectionMtu,
            child: ProfileSectionLock(
              section: ProfileSection.network,
              child: _Mtu(),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the session holds while the tunnel is up, and what the next connection
/// takes while it is down. Each well leads to its group.
class _Stage extends ConsumerWidget {
  const _Stage({required this.dualPath});

  final bool dualPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final up =
        ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected;

    return AppStage(
      title: l10n.connectionStageTitle,
      status: up ? l10n.connectionStageUp : l10n.connectionStageDown,
      tone: up ? AppStatusTone.good : AppStatusTone.neutral,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppEvenRow(children: [_LocalNetworkWell(), _Ipv6Well()]),
          SizedBox(height: context.spacing.sm),
          if (dualPath)
            const AppEvenRow(children: [_DualPathWell(), _MtuWell()])
          else
            const _MtuWell(),
        ],
      ),
    );
  }
}

class _LocalNetworkWell extends ConsumerWidget {
  const _LocalNetworkWell();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final bypass = ref.watch(localNetworkControllerProvider);
    final denied =
        bypass && ref.watch(localNetworkGrantedProvider).value == false;
    final (detail, tone) = switch ((bypass, denied)) {
      (_, true) => (l10n.connectionLocalNetworkDenied, AppStatusTone.warning),
      (true, false) => (l10n.connectionLocalNetworkPast, AppStatusTone.good),
      (false, _) => (
        l10n.connectionLocalNetworkInTunnel,
        AppStatusTone.neutral,
      ),
    };
    return AppStageWell(
      icon: AppIcons.transportOther,
      title: l10n.connectionLocalNetworkGroup,
      detail: detail,
      tone: tone,
      onTap: () => SettingAnchor.reveal(SettingLink.connectionLocalNetwork),
    );
  }
}

class _Ipv6Well extends ConsumerWidget {
  const _Ipv6Well();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final inEffect = ref.watch(ipv6InEffectProvider);
    return AppStageWell(
      icon: AppIcons.dns,
      title: l10n.connectionIpv6Title,
      detail: inEffect.unread
          ? l10n.connectionIpv6Undetermined
          : ipv6StateLabel(l10n, inEffect.mode),
      tone: switch (inEffect.mode) {
        _ when inEffect.unread => AppStatusTone.neutral,
        Ipv6Mode.tunnel => AppStatusTone.good,
        Ipv6Mode.bypass => AppStatusTone.warning,
        Ipv6Mode.block => AppStatusTone.neutral,
      },
      onTap: () => SettingAnchor.reveal(SettingLink.connectionIpv6),
    );
  }
}

/// Its own leaf: the number of links arrives with every statistics sample.
class _DualPathWell extends ConsumerWidget {
  const _DualPathWell();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final twoLinks =
        ref.watch(
          tunnelStatisticsControllerProvider.select(
            (statistics) => statistics.channels,
          ),
        ) >
        1;
    return AppStageWell(
      icon: AppIcons.transportMobile,
      title: l10n.connectionDualPathTitle,
      detail: twoLinks
          ? l10n.connectionDualPathInUse
          : _takesSecondChannel(ref)
          ? _dualPathLabel(l10n, ref.watch(dualPathControllerProvider))
          : l10n.commonOff,
      tone: twoLinks ? AppStatusTone.good : AppStatusTone.neutral,
      onTap: () => SettingAnchor.reveal(SettingLink.connectionDualPath),
    );
  }
}

/// Its own leaf: the interface size arrives with every statistics sample.
class _MtuWell extends ConsumerWidget {
  const _MtuWell();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final up =
        ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    final (size, ipv4, ipv6) = ref.watch(
      tunnelStatisticsControllerProvider.select(
        (statistics) => (
          statistics.interfaceMtu,
          statistics.interfaceMtuIpv4,
          statistics.interfaceMtuIpv6,
        ),
      ),
    );
    final manual = ref.watch(activeSessionNetworkProvider).mtu;
    final onXray = ref.watch(
      ipv6InEffectProvider.select((inEffect) => inEffect.onXray),
    );
    final live = up && size > 0;
    return AppStageWell(
      icon: AppIcons.measure,
      title: l10n.connectionMtuHeader,
      detail: switch (manual) {
        _ when live && ipv4 > 0 && ipv6 > 0 && ipv4 != ipv6 => '$ipv4 / $ipv6',
        _ when live => '$size',
        final int value when !onXray => '$value',
        _ => l10n.mtuAutomatic,
      },
      tone: live ? AppStatusTone.good : AppStatusTone.neutral,
      onTap: () => SettingAnchor.reveal(SettingLink.connectionMtu),
    );
  }
}

class _Connecting extends ConsumerWidget {
  const _Connecting();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final fallback = ref.watch(connectionFallbackEnabledControllerProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSection(
          label: l10n.connectionGroupConnecting,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                SettingAnchor(
                  link: SettingLink.connectionReconnect,
                  child: AppSwitchTile(
                    title: l10n.connectionReconnectTitle,
                    icon: AppIcons.reconnect,
                    value: ref.watch(reconnectControllerProvider),
                    onChanged: (enabled) => ref
                        .read(reconnectControllerProvider.notifier)
                        .set(enabled: enabled),
                  ),
                ),
                if (ref.watch(waitForNetworkSupportedProvider))
                  SettingAnchor(
                    link: SettingLink.connectionWaitForNetwork,
                    child: AppSwitchTile(
                      title: l10n.connectionWaitForNetworkTitle,
                      icon: AppIcons.waitForNetwork,
                      subtitle: l10n.connectionWaitForNetworkMessage,
                      value: ref.watch(waitForNetworkControllerProvider),
                      onChanged: (enabled) => ref
                          .read(waitForNetworkControllerProvider.notifier)
                          .set(enabled: enabled),
                    ),
                  ),
                SettingAnchor(
                  link: SettingLink.connectionFallback,
                  child: AppSwitchTile(
                    title: l10n.connectionFallbackTitle,
                    icon: AppIcons.fallback,
                    subtitle: l10n.connectionFallbackMessage,
                    value: fallback,
                    onChanged: (enabled) => ref
                        .read(
                          connectionFallbackEnabledControllerProvider.notifier,
                        )
                        .set(enabled: enabled),
                  ),
                ),
              ],
            ),
          ),
        ),
        AppReveal(
          child: fallback
              ? Padding(
                  padding: EdgeInsets.only(top: context.spacing.lg),
                  child: const SettingAnchor(
                    link: SettingLink.connectionFreezeProbe,
                    child: _FreezeProbe(),
                  ),
                )
              : null,
        ),
      ],
    );
  }
}

/// Only the walk asks it, so it is offered only while the walk is on.
class _FreezeProbe extends ConsumerWidget {
  const _FreezeProbe();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.connectionFreezeProbeTitle,
      footnote: AppHint(
        title: l10n.connectionFreezeProbeHint,
        text: l10n.connectionFreezeProbeMessage,
        rememberAs: 'connection-freeze-probe',
      ),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppChoiceList<FreezeProbeHost>(
          value: ref.watch(freezeProbeHostControllerProvider),
          onChanged: (host) =>
              ref.read(freezeProbeHostControllerProvider.notifier).select(host),
          choices: [
            AppChoice(
              value: FreezeProbeHost.gstatic,
              title: FreezeProbeHost.gstatic.host,
              caption: l10n.connectionFreezeProbeGstaticMessage,
            ),
            AppChoice(
              value: FreezeProbeHost.cloudflare,
              title: FreezeProbeHost.cloudflare.host,
              caption: l10n.connectionFreezeProbeCloudflareMessage,
            ),
          ],
        ),
      ),
    );
  }
}

/// The bypass and, while it is on, what it takes beyond the private ranges,
/// what it leaves to the VPN and, on a desktop, the networks behind a gateway.
class _LocalNetwork extends ConsumerWidget {
  const _LocalNetwork();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final bypass = ref.watch(localNetworkControllerProvider);
    final connectedOnly = ref.watch(
      activeTrafficPolicyProvider.select(
        (policy) => policy.localNetworksConnectedOnly,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingAnchor(
          link: SettingLink.connectionLocalNetwork,
          child: AppSection(
            label: l10n.connectionLocalNetworkGroup,
            footnote: bypass && connectedOnly
                ? AppHint(title: l10n.connectionLocalConnectedOnlyHint)
                : null,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  AppSwitchTile(
                    title: l10n.connectionLocalNetworkTitle,
                    icon: AppIcons.transportOther,
                    subtitle: l10n.connectionLocalNetworkMessage,
                    value: bypass,
                    onChanged: (enabled) => unawaited(
                      _setLocalNetwork(context, ref, l10n, enabled),
                    ),
                  ),
                  AppReveal(
                    child: bypass
                        ? AppSwitchTile(
                            title: l10n.connectionLocalConnectedOnlyTitle,
                            icon: AppIcons.subnets,
                            subtitle: l10n.connectionLocalConnectedOnlyMessage,
                            value: connectedOnly,
                            onChanged: (only) => unawaited(
                              ref
                                  .read(
                                    trafficPolicyControllerProvider.notifier,
                                  )
                                  .setLocalNetworksConnectedOnly(only: only),
                            ),
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (bypass) ...[
          LocalNetworkAccessBanner(
            message: l10n.localNetworkBypassDenied,
            padding: EdgeInsets.only(top: spacing.md),
          ),
          const SubnetClashBanner(),
          if (ref.watch(localNetworksBehindControllerProvider)) ...[
            SizedBox(height: spacing.md),
            ReconnectBanner(message: l10n.connectionLocalNetworksBehind),
          ],
          SizedBox(height: spacing.lg),
          const _OwnLocalNetworks(),
          if (ref.watch(onDesktopHostProvider)) ...[
            SizedBox(height: spacing.lg),
            const _LocalNetworkRoutes(),
          ] else
            const _LocalNetworkRoutesNoGateway(),
        ],
      ],
    );
  }

  /// Under the strict kill switch no session could have named a local network,
  /// so turning the bypass on asks first.
  Future<void> _setLocalNetwork(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    bool enabled,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final policies = ref.read(trafficPolicyControllerProvider.notifier);
    final bypass = ref.read(localNetworkControllerProvider.notifier);
    final Result<void> result;
    if (enabled &&
        ref.read(activeTrafficPolicyProvider).killSwitch ==
            KillSwitchMode.strict) {
      final confirmed = await showAppConfirm(
        context: context,
        title: l10n.trustedNetworksSoftensKillSwitchTitle,
        message: l10n.connectionLocalNetworkSoftensKillSwitchMessage,
        icon: AppIcons.killSwitch,
        confirmLabel: l10n.commonApply,
      );
      if (!confirmed) return;
      result = await policies.setKillSwitchAndLocalNetwork(
        KillSwitchMode.soft,
        localNetwork: true,
      );
    } else {
      result = await bypass.set(enabled: enabled);
    }
    if (result case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

/// Removes [entry] at once and offers it back, into the place it held. The
/// container, not the widget's ref, as the toast outlives the screen.
Future<void> _removeUndoably<T>(
  BuildContext context,
  AppLocalizations l10n, {
  required T entry,
  required String name,
  required Future<Result<void>> Function(
    TrafficPolicyController policies,
    List<T> Function(List<T> entries) change,
  )
  edit,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final toasts = container.read(toastQueueProvider.notifier);
  final policies = container.read(trafficPolicyControllerProvider.notifier);
  var place = -1;
  final removed = await edit(policies, (entries) {
    place = entries.indexOf(entry);
    return [
      for (final kept in entries)
        if (kept != entry) kept,
    ];
  });
  if (removed case Failure(:final failure)) {
    toasts.failure(failure, l10n);
    return;
  }
  if (place < 0) return;
  toasts.undoable(
    l10n.connectionLocalNetworkRemoved,
    description: name,
    descriptionPrivacy: PrivacyCategory.addresses,
    undoLabel: l10n.commonUndo,
    onUndo: () async {
      final restored = await edit(
        policies,
        (entries) => entries.contains(entry)
            ? entries
            : ([...entries]..insert(math.min(place, entries.length), entry)),
      );
      if (restored case Failure(:final failure)) {
        toasts.failure(failure, l10n);
      }
    },
  );
}

/// Networks the bypass does not take on its own, and parts of the ones it
/// takes that go through the VPN all the same.
class _OwnLocalNetworks extends StatelessWidget {
  const _OwnLocalNetworks();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppSection(
      label: l10n.connectionLocalOwnTitle,
      footnote: AppHint(title: l10n.connectionLocalOwnMessage),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _LocalNetworkPart(inTunnel: false),
            SizedBox(height: context.spacing.lg),
            const _LocalNetworkPart(inTunnel: true),
          ],
        ),
      ),
    );
  }
}

/// The networks named local by hand, or with [inTunnel] the parts of the local
/// networks sent through the VPN all the same.
class _LocalNetworkPart extends ConsumerStatefulWidget {
  const _LocalNetworkPart({required this.inTunnel});

  final bool inTunnel;

  @override
  ConsumerState<_LocalNetworkPart> createState() => _LocalNetworkPartState();
}

class _LocalNetworkPartState extends ConsumerState<_LocalNetworkPart> {
  final TextEditingController _network = TextEditingController();

  String? _error;

  /// What is being stored, so a second press adds nothing.
  String? _storing;

  @override
  void dispose() {
    _network.dispose();
    super.dispose();
  }

  List<String> _listOf(TrafficPolicy policy) => widget.inTunnel
      ? policy.localNetworksInTunnel
      : policy.extraLocalNetworks;

  Future<Result<void>> _edit(
    TrafficPolicyController policies,
    List<String> Function(List<String> networks) change,
  ) => policies.editLocalNetworks(change, inTunnel: widget.inTunnel);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final inTunnel = widget.inTunnel;
    final networks = ref.watch(activeTrafficPolicyProvider.select(_listOf));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              inTunnel ? AppIcons.protocol : AppIcons.transportOther,
              size: AppIconSize.sm,
              color: inTunnel ? colors.accentText : colors.success,
            ),
            SizedBox(width: spacing.sm),
            Expanded(
              child: Text(
                inTunnel
                    ? l10n.connectionLocalTunnelTitle
                    : l10n.connectionLocalExtraTitle,
                style: context.typography.label.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: spacing.sm),
        AppChipField(
          chips: networks,
          controller: _network,
          hint: inTunnel
              ? l10n.connectionLocalTunnelHint
              : l10n.connectionLocalExtraHint,
          errorText: _error,
          monospace: true,
          privacy: PrivacyCategory.addresses,
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (typed) => unawaited(_add(l10n, typed)),
          onRemove: (network) => unawaited(
            _removeUndoably(
              context,
              l10n,
              entry: network,
              name: network,
              edit: _edit,
            ),
          ),
        ),
      ],
    );
  }

  /// What is typed meanwhile stays, and a refusal is then said by a toast.
  Future<void> _add(AppLocalizations l10n, String typed) async {
    if (typed == _storing) return;
    _storing = typed;
    final toasts = ref.read(toastQueueProvider.notifier);
    final stored = await ref
        .read(trafficPolicyControllerProvider.notifier)
        .addLocalNetworks(typed, inTunnel: widget.inTunnel);
    if (_storing == typed) _storing = null;
    switch (stored) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(value: TypedLocalNetworks(:final rest, :final refusal)):
        final error = refusal == null ? null : _refusalText(l10n, refusal);
        if (mounted && _network.text == typed) {
          _network.text = rest;
          setState(() => _error = error);
        } else if (error != null) {
          toasts.error(error);
        }
    }
  }

  static String _refusalText(
    AppLocalizations l10n,
    LocalNetworkRefusal refusal,
  ) => switch (refusal) {
    LocalNetworkRefusal.tooWide => l10n.connectionLocalExtraTooWide,
    LocalNetworkRefusal.alreadyLocal => l10n.connectionLocalExtraCovered,
    LocalNetworkRefusal.notLocal => l10n.connectionLocalTunnelNotLocal,
    LocalNetworkRefusal.alreadyInTunnel => l10n.connectionLocalTunnelCovered,
    LocalNetworkRefusal.notASubnet ||
    LocalNetworkRefusal.notAGateway ||
    LocalNetworkRefusal.gatewayInside ||
    LocalNetworkRefusal.alreadyRouted => l10n.connectionLocalExtraInvalid,
  };
}

class _LocalNetworkRouteTile extends StatelessWidget {
  const _LocalNetworkRouteTile({required this.route, this.subtitle});

  final LocalNetworkRoute route;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final name = l10n.connectionLocalRoutesEntry(route.network, route.gateway);
    return AppListTile(
      title: name,
      titlePrivacy: PrivacyCategory.addresses,
      subtitle: subtitle,
      trailing: AppGlyphButton(
        icon: AppIcons.delete,
        color: context.colors.danger,
        tooltip: l10n.commonDelete,
        onPressed: () => unawaited(
          _removeUndoably<LocalNetworkRoute>(
            context,
            l10n,
            entry: route,
            name: name,
            edit: (policies, change) => policies.editLocalNetworkRoutes(change),
          ),
        ),
      ),
    );
  }
}

/// The networks behind a gateway a backup brought to a phone, which takes them
/// past the tunnel all the same.
class _LocalNetworkRoutesNoGateway extends ConsumerWidget {
  const _LocalNetworkRoutesNoGateway();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final routes = localNetworkRoutesPastVpn(
      ref.watch(activeTrafficPolicyProvider),
    );
    if (routes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.lg),
      child: AppSection(
        label: l10n.connectionLocalRoutesTitle,
        footnote: AppHint(title: l10n.connectionLocalRoutesNoGateway),
        child: AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final route in routes) _LocalNetworkRouteTile(route: route),
            ],
          ),
        ),
      ),
    );
  }
}

/// Only the desktop service lays a route through a chosen gateway. A phone's
/// VPN has no say in which network a route leaves by.
class _LocalNetworkRoutes extends ConsumerStatefulWidget {
  const _LocalNetworkRoutes();

  @override
  ConsumerState<_LocalNetworkRoutes> createState() =>
      _LocalNetworkRoutesState();
}

class _LocalNetworkRoutesState extends ConsumerState<_LocalNetworkRoutes> {
  final TextEditingController _network = TextEditingController();
  final TextEditingController _gateway = TextEditingController();

  String? _networkError;
  String? _gatewayError;

  /// What is being stored, so a second press adds nothing.
  ({String network, String gateway})? _storing;

  @override
  void dispose() {
    _network.dispose();
    _gateway.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final policy = ref.watch(activeTrafficPolicyProvider);
    final routes = policy.localNetworkRoutes;
    final unreachable = unreachableLocalNetworkParts(
      policy,
      ref.watch(unreachableGatewaysControllerProvider),
    );
    final noSpaces = [FilteringTextInputFormatter.deny(RegExp(r'\s'))];

    return AppSection(
      label: l10n.connectionLocalRoutesTitle,
      footnote: AppHint(
        title: l10n.connectionLocalRoutesMessage,
        text: l10n.connectionLocalRoutesDetail,
        rememberAs: 'connection-local-routes',
      ),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final route in routes)
              _LocalNetworkRouteTile(
                route: route,
                subtitle: switch (unreachable[route]) {
                  null => null,
                  _ when gatewayWithoutAdapter(route.gateway) =>
                    l10n.connectionLocalRoutesLinkLocalUnplaced,
                  [final whole] when whole == normalizeCidr(route.network) =>
                    l10n.connectionLocalRoutesUnreachable,
                  final parts => l10n.connectionLocalRoutesUnreachablePart(
                    PrivateText.textOf(
                      ref,
                      parts.join(', '),
                      PrivacyCategory.addresses,
                    ),
                  ),
                },
              ),
            Padding(
              padding: EdgeInsets.all(spacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppTextField(
                    controller: _network,
                    hint: l10n.connectionLocalExtraHint,
                    errorText: _networkError,
                    monospace: true,
                    privacy: PrivacyCategory.addresses,
                    inputFormatters: noSpaces,
                    onChanged: (_) => setState(() => _networkError = null),
                  ),
                  SizedBox(height: spacing.sm),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: AppTextField(
                          controller: _gateway,
                          hint: l10n.connectionLocalRoutesGatewayHint,
                          errorText: _gatewayError,
                          monospace: true,
                          privacy: PrivacyCategory.addresses,
                          onChanged: (_) =>
                              setState(() => _gatewayError = null),
                          onSubmitted: (_) => unawaited(_add(l10n)),
                        ),
                      ),
                      SizedBox(width: spacing.sm),
                      AppButton(
                        label: l10n.commonAdd,
                        variant: AppButtonVariant.tonal,
                        onPressed: () => unawaited(_add(l10n)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// What is typed meanwhile stays, and a refusal is then said by a toast.
  Future<void> _add(AppLocalizations l10n) async {
    final typed = (network: _network.text, gateway: _gateway.text);
    if (typed == _storing) return;
    _storing = typed;
    final toasts = ref.read(toastQueueProvider.notifier);
    final stored = await ref
        .read(trafficPolicyControllerProvider.notifier)
        .addLocalNetworkRoute(typed.network, typed.gateway);
    if (_storing == typed) _storing = null;
    switch (stored) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(value: final refusal):
        final (:network, :gateway) = _refusalTexts(l10n, refusal);
        if (mounted &&
            typed == (network: _network.text, gateway: _gateway.text)) {
          if (refusal == null) {
            _network.clear();
            _gateway.clear();
          }
          setState(() {
            _networkError = network;
            _gatewayError = gateway;
          });
        } else if (network ?? gateway case final error?) {
          toasts.error(error);
        }
    }
  }

  static ({String? network, String? gateway}) _refusalTexts(
    AppLocalizations l10n,
    LocalNetworkRefusal? refusal,
  ) => switch (refusal) {
    null => (network: null, gateway: null),
    LocalNetworkRefusal.notAGateway => (
      network: null,
      gateway: l10n.connectionLocalRoutesNotAGateway,
    ),
    LocalNetworkRefusal.gatewayInside => (
      network: null,
      gateway: l10n.connectionLocalRoutesGatewayInside,
    ),
    LocalNetworkRefusal.tooWide => (
      network: l10n.connectionLocalExtraTooWide,
      gateway: null,
    ),
    LocalNetworkRefusal.alreadyRouted => (
      network: l10n.connectionLocalRoutesDuplicate,
      gateway: null,
    ),
    _ => (network: l10n.connectionLocalExtraInvalid, gateway: null),
  };
}

class _Ipv6 extends ConsumerWidget {
  const _Ipv6();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final issued = ref.watch(ipv6AddressIssuedProvider);
    final explains = !issued && ref.watch(activeServerProvider) != null;
    final onXray = ref.watch(activeServerOnXrayProvider);
    final mode = ref.watch(editedSessionNetworkProvider).ipv6;
    final note = ipv6InEffectNote(l10n, mode, ref.watch(ipv6InEffectProvider));

    return AppSection(
      label: l10n.connectionIpv6Title,
      footnote: note == null && !explains
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (note != null)
                  Padding(
                    padding: EdgeInsets.all(spacing.xs),
                    child: AppStatusLine(text: note),
                  ),
                if (explains)
                  AppHint(
                    title: onXray
                        ? l10n.connectionIpv6TunnelXray
                        : l10n.connectionIpv6TunnelUnavailable,
                  ),
              ],
            ),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppChoiceTiles<Ipv6Mode>(
          value: mode,
          onChanged: (mode) async {
            final toasts = ref.read(toastQueueProvider.notifier);
            final chosen = await ref
                .read(editedSessionNetworkProvider.notifier)
                .setIpv6(mode);
            if (chosen case Failure(:final failure)) {
              toasts.failure(failure, l10n);
            }
          },
          // Most through least, not the enum order of the settings' age.
          choices: [
            AppChoice(
              value: Ipv6Mode.tunnel,
              title: l10n.connectionIpv6Tunnel,
              icon: AppIcons.protocol,
              enabled: issued,
            ),
            AppChoice(
              value: Ipv6Mode.bypass,
              title: l10n.connectionIpv6Bypass,
              icon: AppIcons.splitTunneling,
              description: l10n.connectionIpv6BypassMessage,
            ),
            AppChoice(
              value: Ipv6Mode.block,
              title: l10n.connectionIpv6Block,
              icon: AppIcons.stop,
              description: l10n.connectionIpv6BlockMessage,
            ),
          ],
        ),
      ),
    );
  }
}

class _DualPath extends ConsumerStatefulWidget {
  const _DualPath();

  @override
  ConsumerState<_DualPath> createState() => _DualPathState();
}

class _DualPathState extends ConsumerState<_DualPath> {
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.connectionDualPathTitle,
      footnote: _takesSecondChannel(ref)
          ? const _DualPathVolume()
          : AppHint(title: l10n.connectionDualPathNotHere),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppChoiceTiles<DualPathMode>(
          value: ref.watch(dualPathControllerProvider),
          onChanged: (mode) => unawaited(_select(mode)),
          choices: [
            AppChoice(
              value: DualPathMode.handover,
              title: l10n.connectionDualPathHandover,
              icon: AppIcons.reconnect,
              description: l10n.connectionDualPathHandoverMessage,
            ),
            AppChoice(
              value: DualPathMode.always,
              title: l10n.connectionDualPathAlways,
              icon: AppIcons.transport,
              description: l10n.connectionDualPathAlwaysMessage,
            ),
            AppChoice(
              value: DualPathMode.off,
              title: l10n.connectionDualPathOff,
              icon: AppIcons.stop,
              description: l10n.connectionDualPathOffMessage,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _select(DualPathMode mode) async {
    if (mode == DualPathMode.always) {
      final accepted = await confirmExperimental(
        context,
        ref,
        ExperimentalFeature.dualPathAlways,
      );
      if (!accepted || !mounted) return;
    }
    await ref.read(dualPathControllerProvider.notifier).select(mode);
  }
}

/// Only the WireGuard family's engine takes a second channel, and not as a
/// proxy. With no server chosen nothing is ruled out.
bool _takesSecondChannel(WidgetRef ref) =>
    !ref.watch(activeProxyProfileProvider).enabled &&
    switch (ref.watch(activeProtocolProvider)) {
      VpnProtocol.awg || VpnProtocol.wireGuard || null => true,
      _ => false,
    };

/// Its own leaf: it changes at the rate the counters do.
class _DualPathVolume extends ConsumerWidget {
  const _DualPathVolume();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final (channels, metered, second, held, traffic, mtu, sole, state) = ref
        .watch(
          tunnelStatisticsControllerProvider.select(
            (statistics) => (
              statistics.channels,
              statistics.secondChannelMetered,
              statistics.secondChannelSentBytes,
              statistics.secondChannelHeld,
              statistics.secondChannelTrafficAt(DateTime.now()),
              statistics.interfaceMtu,
              statistics.soleInterfaceMtu,
              statistics.secondChannel,
            ),
          ),
        );
    final narrowed = mtu > 0 && sole > mtu;
    final reason = switch (state) {
      SecondChannelState.off => null,
      SecondChannelState.using => switch (traffic) {
        SecondChannelTraffic.attached => l10n.connectionDualPathAttached,
        SecondChannelTraffic.sending => l10n.connectionDualPathSending,
        SecondChannelTraffic.answered => l10n.connectionDualPathAnswered,
      },
      SecondChannelState.waiting => l10n.connectionDualPathWaiting,
      SecondChannelState.blocked => l10n.connectionDualPathBlocked,
      SecondChannelState.tooSmall => l10n.connectionDualPathTooSmall,
      SecondChannelState.noRoom => l10n.connectionDualPathNoRoom,
      SecondChannelState.refused => l10n.connectionDualPathRefused,
      SecondChannelState.budget => l10n.connectionDualPathBudget,
      SecondChannelState.noPathIpv4 => l10n.connectionDualPathNoPath('IPv4'),
      SecondChannelState.noPathIpv6 => l10n.connectionDualPathNoPath('IPv6'),
    };
    if (second == 0 && held == Duration.zero && !narrowed && reason == null) {
      return const SizedBox.shrink();
    }

    final spacing = context.spacing;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: spacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: spacing.xs,
        children: [
          if (reason != null)
            AppStatusLine(
              text: reason,
              tone: switch (state) {
                SecondChannelState.using => AppStatusTone.good,
                SecondChannelState.waiting => AppStatusTone.neutral,
                _ => AppStatusTone.warning,
              },
            ),
          if (state == SecondChannelState.refused)
            AppButton(
              label: l10n.commonRetry,
              variant: AppButtonVariant.tonal,
              onPressed: () => unawaited(
                ref
                    .read(connectionStateControllerProvider.notifier)
                    .retrySecondChannel(),
              ),
            ),
          if (narrowed) AppStatusLine(text: l10n.connectionDualPathPacketSize),
          if (held > Duration.zero || second > 0)
            AppStatusLine(
              text: l10n.connectionDualPathCost(
                formatSessionDuration(held),
                formatByteAmount(second, l10n),
              ),
            ),
          if (channels > 1 && metered)
            AppStatusLine(
              text: l10n.connectionDualPathMetered,
              tone: AppStatusTone.warning,
            ),
        ],
      ),
    );
  }
}

String _dualPathLabel(AppLocalizations l10n, DualPathMode mode) =>
    switch (mode) {
      DualPathMode.handover => l10n.connectionDualPathHandover,
      DualPathMode.always => l10n.connectionDualPathAlways,
      DualPathMode.off => l10n.connectionDualPathOff,
    };

/// Its own leaf: the interface size arrives with every statistics sample.
class _MtuInEffect extends ConsumerWidget {
  const _MtuInEffect();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final (size, ipv4, ipv6) = ref.watch(
      tunnelStatisticsControllerProvider.select(
        (statistics) => (
          statistics.interfaceMtu,
          statistics.interfaceMtuIpv4,
          statistics.interfaceMtuIpv6,
        ),
      ),
    );
    final manual = ref.watch(editedSessionNetworkProvider).mtu;
    final inEffect = ref.watch(ipv6InEffectProvider);
    final inUse = ipv4 > 0 && ipv6 > 0 && ipv4 != ipv6
        ? l10n.connectionMtuInUseByFamily(ipv4, ipv6)
        : size > 0
        ? l10n.connectionMtuInUse(size)
        : null;
    final notes = [
      if (manual != null && inEffect.onXray) l10n.connectionMtuXray,
      if (manual != null &&
          manual < minimumMtuIpv6 &&
          !inEffect.onXray &&
          inEffect.mode == Ipv6Mode.tunnel)
        l10n.connectionMtuRaised(minimumMtuIpv6),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (inUse != null)
          Padding(
            padding: EdgeInsets.all(context.spacing.xs),
            child: AppStatusLine(text: inUse, tone: AppStatusTone.good),
          ),
        for (final note in notes) AppHint(title: note),
      ],
    );
  }
}

class _Mtu extends ConsumerStatefulWidget {
  const _Mtu();

  @override
  ConsumerState<_Mtu> createState() => _MtuState();
}

class _MtuState extends ConsumerState<_Mtu> {
  late final TextEditingController _value = TextEditingController(
    text: ref.read(editedSessionNetworkProvider).mtu?.toString() ?? '',
  );

  String? _error;

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final unused =
        ref.watch(editedSessionNetworkProvider).mtu != null &&
        ref.watch(ipv6InEffectProvider.select((inEffect) => inEffect.onXray));

    return AppSection(
      label: l10n.connectionMtuTitle,
      footnote: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _MtuInEffect(),
          AppHint(title: l10n.connectionMtuMessage),
        ],
      ),
      child: AppTextField(
        controller: _value,
        hint: l10n.mtuAutomatic,
        monospace: true,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        errorText: _error,
        onCommit: (_) => _save(l10n),
        suffix: unused
            ? AppIconButton(
                icon: AppIcons.undo,
                tooltip: l10n.commonReset,
                compact: true,
                onPressed: () {
                  _value.clear();
                  unawaited(_save(l10n));
                },
              )
            : null,
      ),
    );
  }

  Future<bool> _save(AppLocalizations l10n) async {
    final text = _value.text.trim();
    final parsed = int.tryParse(text);
    if (text.isNotEmpty && (parsed == null || !isMtuSetting(parsed))) {
      setState(
        () => _error = l10n.connectionMtuInvalid(minimumMtuIpv4, maximumMtu),
      );
      return false;
    }
    setState(() => _error = null);
    final toasts = ref.read(toastQueueProvider.notifier);
    final saved = await ref
        .read(editedSessionNetworkProvider.notifier)
        .setMtu(parsed);
    if (saved case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return false;
    }
    return true;
  }
}
