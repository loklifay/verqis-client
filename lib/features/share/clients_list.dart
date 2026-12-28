import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/install/clients_table.dart';
import '../../data/install/device_directory.dart';
import '../../data/install/dns_configurator.dart';
import '../../data/install/patches/access_limits_patch.dart';
import '../../data/config/multihop_codec.dart';
import '../../data/install/multihop_chain.dart';
import '../../data/install/patches/isolation_patch.dart';
import '../../data/install/patches/key_expiry_patch.dart';
import '../../data/share/issued_configs.dart';
import '../../data/share/share_export.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/access_limit.dart';
import '../../domain/server/device_names.dart';
import '../../domain/server/server.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../domain/server/port_lease.dart';
import '../../domain/server/port_forwarding.dart';
import '../../data/config/port_forwarding_codec.dart';
import '../../domain/server/server_patch.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/format/ago_label.dart';
import '../../shared/l10n/limit_text.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_fold_strip.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../../domain/icons/chosen_icon.dart';
import '../icons/icon_picker.dart';
import '../icons/chosen_icon_view.dart';
import '../servers/server_maintenance_providers.dart';
import '../servers/server_patch_write.dart';
import '../servers/server_patches_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/dns_providers.dart';
import '../settings/privacy_providers.dart';
import '../traffic/traffic_providers.dart';
import 'clients_providers.dart';
import 'expiry_picker.dart';
import 'limit_picker.dart';
import 'share_providers.dart';
import 'share_result_view.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/widgets/app_toggle_chip.dart';

class ClientsList extends ConsumerStatefulWidget {
  const ClientsList({required this.server, required this.container, super.key});

  final Server server;
  final ContainerConfig container;

  @override
  ConsumerState<ClientsList> createState() => _ClientsListState();
}

class _ClientsListState extends ConsumerState<ClientsList> {
  /// Kept here, as the list below is another widget while it is read again.
  bool _onlyAttention = false;

  static bool _replaced(Object error) =>
      error == const ServerFailure(ServerFailureReason.containerReplaced);

  /// The scan only adds the container it finds. Choosing it stays with the
  /// person.
  Future<void> _rescan(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(serverScanControllerProvider.notifier)
        .rescan(widget.server);
    switch (result) {
      case Success():
        toasts.success(l10n.serverRescanDone);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ClientsList(:server, :container) = widget;

    if (server.credentials == null) {
      return AppEmptyState(
        icon: AppIcons.info,
        title: l10n.clientsNoAccessTitle,
        message: l10n.clientsNoAccessMessage,
      );
    }

    final clients = ref.watch(
      clientsControllerProvider(server.id, container.containerName),
    );
    final last = ref.watch(
      lastClientsViewsProvider.select(
        (views) => views[(server.id, container.containerName)],
      ),
    );
    _Clients listOf(ClientsView view) => _Clients(
      server: server,
      container: container,
      view: view,
      onlyAttention: _onlyAttention,
      onOnlyAttention: (only) => setState(() => _onlyAttention = only),
    );

    return switch (clients) {
      AsyncError(:final error) => AppEmptyState(
        icon: AppIcons.error,
        title: l10n.clientsFailedTitle,
        message: error is AppFailure
            ? error.localized(l10n)
            : l10n.clientsFailedMessage,
        actionLabel: _replaced(error) ? l10n.serverRescan : l10n.commonRetry,
        onAction: _replaced(error)
            ? () => unawaited(_rescan(l10n))
            : () => ref
                  .read(
                    clientsControllerProvider(
                      server.id,
                      container.containerName,
                    ).notifier,
                  )
                  .refresh(),
      ),
      AsyncData(:final value) when value.clients.isEmpty => AppEmptyState(
        icon: AppIcons.share,
        title: l10n.clientsEmptyTitle,
        message: l10n.clientsEmptyMessage,
      ),
      AsyncData(:final value) => listOf(value),
      _ when last != null && last.clients.isNotEmpty => _Rereading(
        list: listOf(last),
      ),
      _ => const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: AppProgress()),
      ),
    };
  }
}

/// The list as it was read last, to look at while the server is asked again.
/// Nothing on it acts until the answer comes.
class _Rereading extends StatelessWidget {
  const _Rereading({required this.list});

  final _Clients list;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const AppProgress(),
      SizedBox(height: context.spacing.lg),
      ExcludeFocus(
        child: AbsorbPointer(
          child: Opacity(opacity: _rereadOpacity, child: list),
        ),
      ),
    ],
  );
}

const double _rereadOpacity = 0.6;

class _Clients extends ConsumerWidget {
  const _Clients({
    required this.server,
    required this.container,
    required this.view,
    required this.onlyAttention,
    required this.onOnlyAttention,
  });

  final Server server;
  final ContainerConfig container;
  final ClientsView view;

  /// Narrows the list to [ClientsView.needingAttention] while there are any.
  final bool onlyAttention;
  final ValueChanged<bool> onOnlyAttention;

  /// Said once above the list rather than repeated on every card.
  bool get _boundless => container.container == DockerContainer.ssXray;

  bool get _bounded =>
      server.credentials != null &&
      switch (container.container) {
        final DockerContainer docker =>
          const AccessLimitsPatch().containers.contains(docker),
        null => false,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final onSubnet = sharesDeviceSubnet(container);
    final attention = view.needingAttention;
    final narrowed = onlyAttention && attention.isNotEmpty;
    final clients = narrowed ? attention : view.clients;
    final notes = [
      if (onSubnet && !view.hasResolver)
        AppHint(
          title: l10n.clientsNamesNoResolverTitle,
          text: l10n.clientsNamesNoResolverMessage,
          rememberAs: 'clients-no-resolver',
        ),
      if (_boundless) AppHint(title: l10n.clientsLimitsNotForShadowsocks),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onSubnet &&
            view.hasResolver &&
            !usesAmneziaDns(
              server,
              ref.watch(serverTrafficPolicyProvider(server.id)),
            )) ...[
          _UnusedResolverBanner(serverId: server.id),
          SizedBox(height: spacing.lg),
        ],
        _RenewAllKeys(server: server, container: container, view: view),
        if (_bounded) ...[
          _ContainerCeiling(server: server, container: container, view: view),
          SizedBox(height: spacing.lg),
        ],
        AppSection(
          label: l10n.clientsIssued,
          action: onSubnet ? _OnlineCount(clients: view.clients) : null,
          footnote: notes.isEmpty
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: notes,
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (attention.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SizedBox(
                    height: kMinInteractiveDimension,
                    child: AppToggleChip(
                      label: l10n.clientsAttention(attention.length),
                      selected: narrowed,
                      onTap: () => onOnlyAttention(!narrowed),
                    ),
                  ),
                ),
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: clients.length,
                separatorBuilder: (context, index) =>
                    SizedBox(height: spacing.sm),
                itemBuilder: (context, index) => _ClientCard(
                  key: ValueKey(clients[index].clientId),
                  server: server,
                  container: container,
                  client: clients[index],
                  view: view,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Only the WireGuard family says who is there: XRay keeps no handshake.
class _OnlineCount extends StatelessWidget {
  const _OnlineCount({required this.clients});

  final List<ServerClient> clients;

  @override
  Widget build(BuildContext context) {
    final online = clients.where((client) {
      final age = client.handshakeAge;
      return age != null && age <= _online;
    }).length;
    return Text(
      AppLocalizations.of(context).clientsOnlineCount(online, clients.length),
      style: context.typography.label.copyWith(
        color: online > 0
            ? context.colors.accentText
            : context.colors.textMuted,
      ),
    );
  }
}

/// Shown from two on: one access has the button on its own card.
class _RenewAllKeys extends ConsumerStatefulWidget {
  const _RenewAllKeys({
    required this.server,
    required this.container,
    required this.view,
  });

  final Server server;
  final ContainerConfig container;
  final ClientsView view;

  @override
  ConsumerState<_RenewAllKeys> createState() => _RenewAllKeysState();
}

class _RenewAllKeysState extends ConsumerState<_RenewAllKeys> {
  bool _renewing = false;

  List<String> _renewable(IssuedConfigs? issued) {
    final ownId = _clientIdOf(widget.container);
    return [
      for (final client in widget.view.clients)
        if (canRenewKey(
          client,
          isOwn: client.clientId == ownId,
          stored:
              issued?.holds(
                IssuedAccess(
                  serverId: widget.server.id,
                  containerName: widget.container.containerName,
                  clientId: client.clientId,
                ),
              ) ??
              false,
        ))
          client.clientId,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final renewable = _renewable(
      ref.watch(issuedConfigsControllerProvider).value,
    );
    if (renewable.length < 2) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return Padding(
      padding: EdgeInsetsDirectional.only(bottom: spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppBanner(
            kind: AppMessageKind.warning,
            title: l10n.clientsSharedKeyCount(renewable.length),
            message: l10n.clientsRenewAllKeysMessage,
          ),
          SizedBox(height: spacing.sm),
          AppHoldButton(
            label: l10n.clientsRenewAllKeys,
            icon: AppIcons.textKey,
            tone: context.colors.warning,
            confirmTitle: l10n.clientsRenewAllKeysTitle,
            confirmMessage: l10n.clientsRenewAllKeysMessage,
            loading: _renewing,
            onConfirmed: _renewing
                ? null
                : () => unawaited(_renew(l10n, renewable)),
          ),
        ],
      ),
    );
  }

  Future<void> _renew(AppLocalizations l10n, List<String> clientIds) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final clients = ref.read(
      clientsControllerProvider(
        widget.server.id,
        widget.container.containerName,
      ).notifier,
    );
    setState(() => _renewing = true);
    final working = toasts.working(l10n.clientsRenewingKey);
    try {
      final result = await clients.renewPresharedKeys(clientIds);
      if (result.renewed > 0) {
        toasts.success(l10n.clientsRenewedKeys(result.renewed));
      }
      if (result.failure case final AppFailure failure) {
        toasts.failure(failure, l10n);
      }
    } finally {
      toasts.dismiss(working);
      if (mounted) setState(() => _renewing = false);
    }
  }
}

class _ClientCard extends ConsumerStatefulWidget {
  const _ClientCard({
    required this.server,
    super.key,
    required this.container,
    required this.client,
    required this.view,
  });

  final Server server;
  final ContainerConfig container;
  final ServerClient client;
  final ClientsView view;

  @override
  ConsumerState<_ClientCard> createState() => _ClientCardState();
}

/// What the card has unfolded under its buttons to be held.
enum _Unfolded { revoke, pause }

class _ClientCardState extends ConsumerState<_ClientCard> {
  bool _statistics = false;
  bool _sharing = false;

  /// A hold of this card is being written to the server.
  bool _busy = false;

  _Unfolded? _unfolded;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final client = widget.client;
    final isOwn = _isOwnAccess;
    final onSubnet = sharesDeviceSubnet(widget.container);
    final pauseWarnings = _pauseWarnings(l10n, isOwn: isOwn);
    final revokeWarnings = _revokeWarnings(l10n, isOwn: isOwn);
    final revoking = widget.view.revoking.contains(client.clientId);
    final lines = <Widget>[
      if (revoking)
        AppStatusLine(text: l10n.clientsRevoking, tone: AppStatusTone.warning),
      if (_isStale)
        AppStatusLine(
          text: l10n.clientsNeedsNewFile,
          tone: AppStatusTone.warning,
        ),
      if (client.sharesPresharedKey)
        _SharedKey(
          chained: _isChainLink,
          renewable: canRenewKey(client, isOwn: isOwn, stored: _isStored),
          isOwn: isOwn,
          busy: _busy,
          onRenew: () => unawaited(_renewKey(l10n)),
        ),
      if (canAddIpv6(
        client,
        container: widget.container,
        isOwn: isOwn,
        stored: _isStored,
      ))
        _AddIpv6(
          isOwn: isOwn,
          busy: _busy,
          onAdd: () => unawaited(_addIpv6(l10n)),
        ),
      if (client.paused)
        AppStatusLine(text: l10n.clientsPaused, tone: AppStatusTone.warning),
      if (client.expiresAt case final DateTime deadline) ...[
        _DeadlineLine(
          deadline: deadline,
          // A held access is out too, but not because of its deadline.
          sweptOff: client.sweptOff && !client.paused,
          scheduled: widget.view.isScheduled(client),
          onTap: client.sweptOff
              ? () => unawaited(
                  _editDeadline(
                    context,
                    ref,
                    server: widget.server,
                    container: widget.container,
                    client: client,
                  ),
                )
              : null,
        ),
        if (widget.view.serverClockDrift case final Duration drift)
          _ServerClockLine(drift: drift),
        if (!widget.view.isScheduled(client))
          _Unenforced(
            server: widget.server,
            container: widget.container,
            reason: widget.view.expiryRefused,
            apply: (clients) => clients.reapplyExpiry(),
          ),
      ],
      if (client.limit case final AccessLimit limit when _limitAlarm) ...[
        _LimitLine(
          limit: limit,
          usage: widget.view.usageOf(client),
          known: widget.view.isLimited(client),
          onTap: () => unawaited(
            (_limitLeadsToQuota ? _editQuota : _editRate)(
              context,
              ref,
              server: widget.server,
              container: widget.container,
              client: client,
            ),
          ),
        ),
        if (!widget.view.isLimited(client))
          _Unenforced(
            server: widget.server,
            container: widget.container,
            reason: widget.view.limitsRefused,
            apply: (clients) => clients.reapplyLimits(),
          ),
      ],
    ];
    final wells = <Widget>[
      if (onSubnet) ...[
        for (final address in client.addresses)
          _CopyWell(
            label: l10n.clientsAddress,
            value: address,
            category: PrivacyCategory.addresses,
          ),
        if (widget.view.hasResolver) _networkName(l10n),
      ],
    ];

    final card = AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(spacing.lg, spacing.lg, spacing.lg, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _IconButton(
                      icon: client.icon,
                      onPressed: () => unawaited(_pickIcon(l10n)),
                    ),
                    SizedBox(width: spacing.md),
                    Expanded(
                      child: PrivateText(
                        client.name,
                        category: PrivacyCategory.accessNames,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.typography.subtitle,
                      ),
                    ),
                    if (isOwn)
                      Padding(
                        padding: EdgeInsetsDirectional.only(start: spacing.sm),
                        child: Text(
                          l10n.clientsThisDevice,
                          style: context.typography.label.copyWith(
                            color: colors.accentText,
                          ),
                        ),
                      ),
                  ],
                ),
                for (final line in lines) ...[
                  SizedBox(height: spacing.sm),
                  line,
                ],
                if (wells.isNotEmpty) ...[
                  SizedBox(height: spacing.md),
                  AppEvenRow(minChildWidth: _wellWidth, children: wells),
                ],
                SizedBox(height: spacing.md),
                _Actions(
                  reshareable: canReshare(
                    widget.container,
                    isOwn: isOwn,
                    stored: _isStored,
                  ),
                  pausable: _pausable,
                  paused: client.paused,
                  sharing: _sharing,
                  onCopyLink: () => unawaited(_share(l10n, asLink: true)),
                  onShare: () => unawaited(_share(l10n, asLink: false)),
                  onRename: () => unawaited(_rename(onSubnet: onSubnet)),
                  onPause: client.paused || pauseWarnings.isEmpty
                      ? () =>
                            unawaited(_setPaused(l10n, paused: !client.paused))
                      : () => _unfold(_Unfolded.pause),
                  onRevoke: () => _unfold(_Unfolded.revoke),
                ),
                AppReveal(
                  child: switch (_unfolded) {
                    _Unfolded.revoke => _Held(
                      notes: revokeWarnings,
                      button: AppHoldButton(
                        label: l10n.clientsRevoke,
                        icon: AppIcons.delete,
                        confirmMessage: [
                          if (!isOwn) l10n.clientsRevokeMessage,
                          ...revokeWarnings,
                        ].join('\n\n'),
                        loading: _busy,
                        onConfirmed: _busy
                            ? null
                            : () => unawaited(_revoke(l10n)),
                      ),
                    ),
                    _Unfolded.pause when !client.paused => _Held(
                      notes: pauseWarnings,
                      button: AppHoldButton(
                        label: l10n.clientsPause,
                        icon: AppIcons.pause,
                        tone: colors.warning,
                        confirmMessage: pauseWarnings.join('\n\n'),
                        loading: _busy,
                        onConfirmed: _busy
                            ? null
                            : () => unawaited(_setPaused(l10n, paused: true)),
                      ),
                    ),
                    _ => null,
                  },
                ),
              ],
            ),
          ),
          AppFoldStrip(
            label: l10n.clientsStatistics,
            expanded: _statistics,
            onToggle: () => setState(() => _statistics = !_statistics),
            child: Padding(
              padding: EdgeInsets.only(bottom: spacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      spacing.lg,
                      spacing.sm,
                      spacing.lg,
                      0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Statistics(client: client, onSubnet: onSubnet),
                        _Chained(
                          container: widget.container,
                          client: client,
                          addresses: client.addresses,
                        ),
                      ],
                    ),
                  ),
                  if (onSubnet && client.addresses.isNotEmpty) ...[
                    SizedBox(height: spacing.sm),
                    _Isolation(
                      server: widget.server,
                      container: widget.container,
                      client: client,
                    ),
                  ],
                  if (onSubnet &&
                      client.addresses.isNotEmpty &&
                      DockerContainer.wireGuardFamily.contains(
                        widget.container.container,
                      )) ...[
                    SizedBox(height: spacing.sm),
                    _PortGrant(
                      server: widget.server,
                      container: widget.container,
                      addresses: client.addresses,
                    ),
                  ],
                  if (_expires) ...[
                    SizedBox(height: spacing.sm),
                    _Expiry(
                      server: widget.server,
                      container: widget.container,
                      client: client,
                      view: widget.view,
                    ),
                  ],
                  if (_bounded) ...[
                    SizedBox(height: spacing.sm),
                    _Limits(
                      server: widget.server,
                      container: widget.container,
                      client: client,
                      view: widget.view,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
    if (!revoking) return card;
    return ExcludeFocus(
      child: AbsorbPointer(
        child: Opacity(opacity: _rereadOpacity, child: card),
      ),
    );
  }

  void _unfold(_Unfolded what) =>
      setState(() => _unfolded = _unfolded == what ? null : what);

  /// Said only where the cost is off screen: this device's own connection, or
  /// a restart everybody feels.
  List<String> _pauseWarnings(AppLocalizations l10n, {required bool isOwn}) => [
    if (isOwn) l10n.clientsPauseOwnMessage,
    if (_restartsOnPause) l10n.xrayRestartMessage,
  ];

  List<String> _revokeWarnings(AppLocalizations l10n, {required bool isOwn}) {
    final addresses = widget.client.addresses;
    final forwarding = decodePortForwarding(
      widget.container.settingsOfPatch(ServerPatchId.portForwarding),
    );
    final rules = forwarding.rulesTo(addresses);
    return [
      if (isOwn) l10n.clientsRevokeOwnMessage,
      if (rules.isNotEmpty)
        l10n.clientsRevokePorts(
          formatPortList([for (final rule in rules) ...rule.ports]),
        ),
      if (addresses.any(forwarding.grants.containsKey))
        l10n.clientsRevokePortGrant,
    ];
  }

  Widget _networkName(AppLocalizations l10n) =>
      switch (widget.view.names[widget.client.clientId]) {
        NamedDevice(:final name, :final alias) => _CopyWell(
          label: l10n.clientsNetworkName,
          value: displayDeviceName(name),
          secondary: alias,
          copied: alias ?? name,
          category: PrivacyCategory.deviceNames,
        ),
        UnnamedDevice(issue: DeviceNameIssue.ambiguous) => AppStageWell(
          title: l10n.clientsNameAmbiguous,
          detail: l10n.clientsNetworkName,
        ),
        UnnamedDevice() => AppStageWell(
          title: l10n.clientsNameUnnameable,
          detail: l10n.clientsNetworkName,
        ),
      };

  bool get _isStored =>
      ref.watch(issuedConfigsControllerProvider).value?.holds(_access) ?? false;

  /// Not reissued since the obfuscation rollover: its config describes a
  /// handshake the server has forgotten.
  bool get _isStale =>
      ref.watch(staleAccessesControllerProvider).value?.holds(_access) ?? false;

  /// A deadline or a ceiling on a chain link would bind everybody on the chain,
  /// so neither is offered.
  bool get _isChainLink => widget.client.raw.containsKey(multihopEntryKey);

  bool get _expires =>
      !_isChainLink &&
      widget.server.credentials != null &&
      switch (widget.container.container) {
        final DockerContainer docker =>
          const KeyExpiryPatch().containers.contains(docker),
        null => false,
      };

  bool get _pausable =>
      widget.server.credentials != null &&
      switch (widget.container.container) {
        final DockerContainer docker => canPauseAccess(docker),
        null => false,
      };

  /// XRay reads its clients once, at startup, so a pause restarts everybody.
  bool get _restartsOnPause => switch (widget.container.container?.protocol) {
    VpnProtocol.xray || VpnProtocol.ssXray => true,
    _ => false,
  };

  bool get _bounded =>
      !_isChainLink &&
      widget.server.credentials != null &&
      switch (widget.container.container) {
        final DockerContainer docker =>
          const AccessLimitsPatch().containers.contains(docker),
        null => false,
      };

  /// Only an exhausted or unenforced limit shows on the front of the card.
  bool get _limitAlarm {
    if (widget.client.limit == null) return false;
    if (!widget.view.isLimited(widget.client)) return true;
    return widget.view.isExhausted(widget.client);
  }

  /// An access bounded only by its speed has no quota to open.
  bool get _limitLeadsToQuota =>
      widget.client.limit?.quotaBytes != null ||
      widget.view.usageOf(widget.client)?.exhaustedAt != null;

  IssuedAccess get _access => IssuedAccess(
    serverId: widget.server.id,
    containerName: widget.container.containerName,
    clientId: widget.client.clientId,
  );

  bool get _isOwnAccess {
    final ownId = _clientIdOf(widget.container);
    return ownId != null && ownId == widget.client.clientId;
  }

  Future<void> _share(AppLocalizations l10n, {required bool asLink}) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    // Nothing on this tab watches the controller, so it would be disposed at the first `await`.
    final held = ref.listenManual(shareControllerProvider, (_, _) {});
    final controller = ref.read(shareControllerProvider.notifier);
    setState(() => _sharing = true);
    try {
      await _handOver(
        l10n,
        asLink: asLink,
        controller: controller,
        toasts: toasts,
      );
    } finally {
      held.close();
    }
  }

  Future<void> _handOver(
    AppLocalizations l10n, {
    required bool asLink,
    required ShareController controller,
    required ToastQueue toasts,
  }) async {
    await controller.shareExisting(
      server: widget.server,
      resent: [
        (
          container: widget.container,
          client: widget.client,
          isOwn: _isOwnAccess,
        ),
      ],
      accessName: widget.client.name,
    );
    if (!mounted) return;
    setState(() => _sharing = false);

    if (!asLink) {
      await showShareResult(context, ref, l10n);
      return;
    }
    final state = ref.read(shareControllerProvider);
    if (state case AsyncError(:final error)) {
      toasts.error(
        error is AppFailure
            ? error.localized(l10n)
            : l10n.failureConfigMalformed,
      );
      return;
    }
    if (state.value case final SharePayload payload) {
      await Clipboard.setData(ClipboardData(text: payload.text));
      toasts.success(l10n.commonCopied);
      controller.clear();
    }
  }

  ClientsController get _clients => ref.read(
    clientsControllerProvider(
      widget.server.id,
      widget.container.containerName,
    ).notifier,
  );

  /// A refusal is said in a toast. The list stays as the server has it.
  Future<Result<void>> _working(
    String label,
    Future<Result<void>> Function() write,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final l10n = AppLocalizations.of(context);
    final id = toasts.working(label);
    try {
      final written = await write();
      if (written case Failure(:final failure)) toasts.failure(failure, l10n);
      return written;
    } finally {
      toasts.dismiss(id);
    }
  }

  Future<void> _pickIcon(AppLocalizations l10n) => showIconPicker(
    context: context,
    title: l10n.clientsIconTitle,
    selected: widget.client.icon,
    flags: false,
    onPicked: (icon) async {
      await _working(
        l10n.clientsSaving,
        () => _clients.setIcon(widget.client.clientId, icon),
      );
      return const Result.success(null);
    },
  );

  Future<void> _rename({required bool onSubnet}) async {
    final renamed = await showAppDialog<({String name, String? deviceName})>(
      context: context,
      builder: (context) => _RenameDialog(
        client: widget.client,
        names: widget.view.names,
        onSubnet: onSubnet,
      ),
    );
    if (renamed == null || !mounted) return;
    await _working(
      AppLocalizations.of(context).clientsSaving,
      () => _clients.rename(
        widget.client.clientId,
        renamed.name,
        deviceName: renamed.deviceName,
      ),
    );
  }

  /// A pause comes back with one tap, so it goes at once and the toast offers
  /// the way back. Where its cost is off screen it is held first.
  Future<void> _setPaused(AppLocalizations l10n, {required bool paused}) async {
    final client = widget.client;
    final toasts = ref.read(toastQueueProvider.notifier);
    final scope = ProviderScope.containerOf(context, listen: false);
    final provider = clientsControllerProvider(
      widget.server.id,
      widget.container.containerName,
    );
    setState(() => _busy = true);
    final written = await _working(
      paused ? l10n.clientsPausing : l10n.clientsResuming,
      () => _clients.setPaused(client.clientId, paused: paused),
    );
    if (mounted) {
      setState(() {
        _busy = false;
        _unfolded = null;
      });
    }
    if (!paused || written is Failure) return;
    toasts.undoable(
      l10n.clientsPaused,
      undoLabel: l10n.commonUndo,
      description: client.name,
      descriptionPrivacy: PrivacyCategory.accessNames,
      onUndo: () => unawaited(
        _resume(scope, toasts, l10n, provider: provider, client: client),
      ),
    );
  }

  /// Through the container rather than this card, which may be gone by then.
  static Future<void> _resume(
    ProviderContainer scope,
    ToastQueue toasts,
    AppLocalizations l10n, {
    required ClientsControllerProvider provider,
    required ServerClient client,
  }) async {
    final id = toasts.working(l10n.clientsResuming);
    try {
      final written = await scope
          .read(provider.notifier)
          .setPaused(client.clientId, paused: false);
      if (written case Failure(:final failure)) toasts.failure(failure, l10n);
    } finally {
      toasts.dismiss(id);
    }
  }

  Future<void> _renewKey(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final renewed = await _working(
      l10n.clientsRenewingKey,
      () => _clients.renewPresharedKey(widget.client.clientId),
    );
    if (mounted) setState(() => _busy = false);
    if (renewed is Success) toasts.success(l10n.clientsRenewedKey);
  }

  Future<void> _addIpv6(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _busy = true);
    final added = await _working(
      l10n.clientsAddingIpv6,
      () => _clients.addIpv6(widget.client.clientId),
    );
    if (mounted) setState(() => _busy = false);
    if (added is Success) toasts.success(l10n.clientsAddedIpv6);
  }

  /// The card says it is going, so several can be asked for at once without a
  /// toast each. A refusal brings the card back.
  Future<void> _revoke(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _unfolded = null);
    final written = await _clients.revoke(widget.client.clientId);
    if (written case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

/// What a hold costs, said above the button that confirms it.
class _Held extends StatelessWidget {
  const _Held({required this.notes, required this.button});

  final List<String> notes;
  final Widget button;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final note in notes)
            AppStatusLine(text: note, tone: AppStatusTone.warning),
          if (notes.isNotEmpty) SizedBox(height: context.spacing.sm),
          button,
        ],
      ),
    );
  }
}

/// Without a mark of its own an access draws a device, not the server.
class _IconButton extends StatelessWidget {
  const _IconButton({required this.icon, required this.onPressed});

  final ChosenIcon? icon;
  final VoidCallback onPressed;

  static const ChosenIcon _device = SymbolIcon(IconSymbol.mobile);

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Semantics(
      button: true,
      label: AppLocalizations.of(context).clientsIconTitle,
      child: Material(
        color: colors.surfaceRaised,
        borderRadius: context.radii.mdAll,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox.square(
            dimension: 40,
            child: ChosenIconView(
              icon: icon,
              fallback: _device,
              size: AppIconSize.md,
              color: icon == null ? colors.textMuted : colors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.reshareable,
    required this.pausable,
    required this.paused,
    required this.sharing,
    required this.onCopyLink,
    required this.onShare,
    required this.onRename,
    required this.onPause,
    required this.onRevoke,
  });

  /// False for a WireGuard peer somebody else holds.
  final bool reshareable;

  final bool pausable;
  final bool paused;
  final bool sharing;
  final VoidCallback onCopyLink;
  final VoidCallback onShare;
  final VoidCallback onRename;
  final VoidCallback onPause;
  final VoidCallback onRevoke;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return Row(
      children: [
        if (reshareable) ...[
          AppSquareButton(
            icon: AppIcons.copy,
            label: l10n.clientsCopyLink,
            compact: true,
            loading: sharing,
            onPressed: sharing ? null : onCopyLink,
          ),
          SizedBox(width: spacing.sm),
          AppSquareButton(
            icon: AppIcons.share,
            label: l10n.commonShare,
            compact: true,
            onPressed: sharing ? null : onShare,
          ),
          SizedBox(width: spacing.sm),
        ],
        AppSquareButton(
          icon: AppIcons.rename,
          label: l10n.clientsRename,
          compact: true,
          onPressed: onRename,
        ),
        SizedBox(width: spacing.sm),
        if (pausable) ...[
          AppSquareButton(
            icon: paused ? AppIcons.resume : AppIcons.pause,
            label: paused ? l10n.clientsResume : l10n.clientsPause,
            compact: true,
            onPressed: onPause,
          ),
          SizedBox(width: spacing.sm),
        ],
        AppSquareButton(
          icon: AppIcons.delete,
          label: l10n.clientsRevoke,
          compact: true,
          danger: true,
          onPressed: onRevoke,
        ),
      ],
    );
  }
}

class _Statistics extends StatelessWidget {
  const _Statistics({required this.client, required this.onSubnet});

  final ServerClient client;
  final bool onSubnet;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Detail(label: l10n.clientsId, value: client.clientId, mono: true),
        if (client.creationDate case final String created)
          _Detail(label: l10n.clientsCreated, value: created),
        if (onSubnet)
          _Detail(
            label: l10n.clientsPresence,
            value: _presence(l10n, client.handshakeAge),
          ),
        if (client.dataReceived case final String received)
          _Detail(label: l10n.clientsReceived, value: received),
        if (client.dataSent case final String sent)
          _Detail(label: l10n.clientsSent, value: sent),
      ],
    );
  }
}

/// The second name, left empty, defaults to what the first reduces to. A name
/// another access already answers to is refused.
class _RenameDialog extends StatefulWidget {
  const _RenameDialog({
    required this.client,
    required this.names,
    required this.onSubnet,
  });

  final ServerClient client;
  final DeviceNames names;

  /// XRay accesses have no subnet and no names, so they get one field.
  final bool onSubnet;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.client.name,
  )..addListener(() => setState(() {}));

  late final TextEditingController _device = TextEditingController(
    text: widget.client.deviceName ?? '',
  );

  String? _nameError;
  String? _deviceError;

  @override
  void dispose() {
    _name.dispose();
    _device.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppDialog(
      icon: AppIcons.rename,
      title: l10n.clientsRename,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            controller: _name,
            header: l10n.shareClientName,
            errorText: _nameError,
            autofocus: true,
            onSubmitted: (_) => _apply(l10n),
          ),
          if (widget.onSubnet) ...[
            SizedBox(height: context.spacing.md),
            AppTextField(
              controller: _device,
              header: l10n.clientsNetworkName,
              hint: derivedDeviceName(_name.text),
              errorText: _deviceError,
              monospace: true,
              onSubmitted: (_) => _apply(l10n),
            ),
          ],
        ],
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(label: l10n.commonApply, onPressed: () => _apply(l10n)),
      ],
    );
  }

  void _apply(AppLocalizations l10n) {
    final name = _name.text.trim();
    if (name.isEmpty) return;

    final device = withoutDeviceZone(_device.text.trim());
    final clientId = widget.client.clientId;

    if (device.isNotEmpty) {
      if (deviceLabel(device) == null) {
        setState(() => _deviceError = l10n.clientsNameUnnameable);
        return;
      }
      if (widget.names.isTaken(device, clientId: clientId, chosen: true)) {
        setState(() => _deviceError = l10n.clientsRenameTaken);
        return;
      }
    } else if (widget.names.isTaken(name, clientId: clientId)) {
      setState(() => _nameError = l10n.clientsRenameTaken);
      return;
    }

    Navigator.of(context)
        .pop((name: name, deviceName: device.isEmpty ? null : device));
  }
}

/// Read only: a chain is built and taken down on its own screen. On an exit,
/// this access is the chain, and revoking it takes the chain down.
class _Chained extends ConsumerWidget {
  const _Chained({
    required this.container,
    required this.client,
    required this.addresses,
  });

  final ContainerConfig container;
  final ServerClient client;
  final List<String> addresses;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final link = decodeMultihop(
      container.settingsOfPatch(ServerPatchId.multihop),
    );
    final lines = <String>[
      if (link != null && addresses.any(link.addresses.contains))
        l10n.multihopChainedTo(
          ref
                  .watch(serversControllerProvider)
                  .value
                  ?.servers
                  .withId(link.exitServerId)
                  ?.name ??
              l10n.multihopExitMissing,
        ),
      if (client.raw.containsKey(multihopEntryKey))
        l10n.multihopExitRevokeWarning,
    ];
    if (lines.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: Text(
        lines.join('\n'),
        style: context.typography.label.copyWith(
          color: context.colors.textMuted,
        ),
      ),
    );
  }
}

class _Isolation extends ConsumerWidget {
  const _Isolation({
    required this.server,
    required this.container,
    required this.client,
  });

  final Server server;
  final ContainerConfig container;
  final ServerClient client;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final isolated = decodeIsolatedAddresses(
      container.settingsOfPatch(ServerPatchId.isolation),
    );
    final patches = ref.watch(serverPatchesControllerProvider(server.id));
    final on = client.addresses.any(isolated.contains);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSwitchTile(
          title: l10n.clientsIsolate,
          icon: AppIcons.isolation,
          subtitle: l10n.clientsIsolateHint,
          value: on,
          onChanged: patches.isLoading
              ? null
              : (wanted) => unawaited(_write(ref, l10n, isolated, wanted)),
        ),
        if (on && !_holds(isolated, patches.value))
          Padding(
            padding: EdgeInsets.symmetric(horizontal: spacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppStatusLine(
                  text: l10n.clientsIsolationUnheld,
                  tone: AppStatusTone.warning,
                ),
                _Unenforced(
                  server: server,
                  container: container,
                  reason: null,
                  apply: (clients) => clients.reapplyIsolation(client),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// False only on evidence: an address the record leaves out, or a rule the
  /// server answered it does not have.
  bool _holds(List<String> isolated, List<ContainerPatchesView>? patches) =>
      client.addresses.every(isolated.contains) &&
      !(patches ?? const <ContainerPatchesView>[]).any(
        (view) =>
            view.container.containerName == container.containerName &&
            view.stateOf(ServerPatchId.isolation) == ServerPatchState.absent,
      );

  Future<void> _write(
    WidgetRef ref,
    AppLocalizations l10n,
    List<String> isolated,
    bool wanted,
  ) async {
    final scope = ProviderScope.containerOf(ref.context, listen: false);
    final addresses = client.addresses;
    final written = await writeServerPatches(
      scope,
      l10n,
      server.id,
      write: (patches) =>
          patches.setIsolatedAddresses(container.containerName, <String>{
            for (final address in isolated)
              if (wanted || !addresses.contains(address)) address,
            if (wanted) ...addresses,
          }),
    );
    if (!written) return;
    scope.read(toastQueueProvider.notifier).success(l10n.clientsIsolationSaved);
  }
}

/// Lets the device take ports of the pool for itself. The limit counts port
/// numbers, and zero is none.
class _PortGrant extends ConsumerWidget {
  const _PortGrant({
    required this.server,
    required this.container,
    required this.addresses,
  });

  final Server server;
  final ContainerConfig container;
  final List<String> addresses;

  /// What turning it on grants before the owner picks.
  static const int _firstLimit = 3;
  static const int _other = -1;
  static const List<int> _offered = [1, 3, 5];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final forwarding = decodePortForwarding(
      container.settingsOfPatch(ServerPatchId.portForwarding),
    );
    final limit = [for (final address in addresses) ?forwarding.grants[address]]
        .firstOrNull;
    final busy = ref
        .watch(serverPatchesControllerProvider(server.id))
        .isLoading;
    final held = forwarding.pool.isEmpty
        ? const <int>{}
        : {
            for (final lease
                in ref
                        .watch(
                          mapperLeasesProvider(
                            server.id,
                            container.containerName,
                          ),
                        )
                        .value ??
                    const <PortLease>[])
              if (addresses.contains(lease.address)) lease.external,
          };
    final noPool = forwarding.pool.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSwitchTile(
          title: l10n.screenPortForwarding,
          icon: AppIcons.entrancePort,
          subtitle: noPool
              ? l10n.clientsPortForwardingNoPool
              : held.isNotEmpty
              ? l10n.clientsPortForwardingHeld(
                  (held.toList()..sort()).join(', '),
                )
              : l10n.clientsPortForwardingHint,
          value: limit != null,
          onChanged: noPool || busy
              ? null
              : (on) => unawaited(_grant(ref, l10n, on ? _firstLimit : null)),
        ),
        if (limit != null && !noPool)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: context.spacing.lg,
              end: context.spacing.lg,
              bottom: context.spacing.sm,
            ),
            child: AppSegmented<int>(
              segments: [
                for (final offered in _offered)
                  AppSegment(value: offered, label: '$offered', enabled: !busy),
                AppSegment(
                  value: _other,
                  label: _isOther(limit)
                      ? '$limit'
                      : l10n.clientsPortForwardingOther,
                  enabled: !busy,
                ),
                AppSegment(value: unlimitedPorts, label: '∞', enabled: !busy),
              ],
              value: _isOther(limit) ? _other : limit,
              onChanged: (picked) => unawaited(
                picked == _other
                    ? _askLimit(context, ref, l10n, limit)
                    : _grant(ref, l10n, picked),
              ),
            ),
          ),
      ],
    );
  }

  static bool _isOther(int limit) =>
      limit != unlimitedPorts && !_offered.contains(limit);

  Future<void> _askLimit(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    int current,
  ) async {
    final typed = await showTextDialog(
      context,
      title: l10n.clientsPortForwardingLimitTitle,
      icon: AppIcons.entrancePort,
      current: _isOther(current) ? '$current' : '',
    );
    final limit = int.tryParse(typed ?? '');
    if (limit == null || limit <= 0 || !context.mounted) return;
    await _grant(ref, l10n, limit);
  }

  Future<void> _grant(WidgetRef ref, AppLocalizations l10n, int? limit) async {
    final scope = ProviderScope.containerOf(ref.context, listen: false);
    final written = await writeServerPatches(
      scope,
      l10n,
      server.id,
      write: (patches) =>
          patches.grantPorts(container.containerName, addresses, limit),
    );
    if (!written) return;
    scope.read(toastQueueProvider.notifier).success(l10n.portForwardingSaved);
  }
}

/// A function because both the fold and the expired line on the card open it.
Future<void> _editDeadline(
  BuildContext context,
  WidgetRef ref, {
  required Server server,
  required ContainerConfig container,
  required ServerClient client,
}) async {
  final l10n = AppLocalizations.of(context);
  final chosen = await showDeadlineSheet(context, client.expiresAt);
  if (chosen == null) return;

  final toasts = ref.read(toastQueueProvider.notifier);
  final result = await ref
      .read(
        clientsControllerProvider(server.id, container.containerName).notifier,
      )
      .setExpiry(client.clientId, chosen.at);
  switch (result) {
    case Success():
      toasts.success(l10n.clientsExpirySaved);
    case Failure(:final failure):
      toasts.failure(failure, l10n);
  }
}

/// A passed day the server did not act on is never folded away.
class _DeadlineLine extends StatelessWidget {
  const _DeadlineLine({
    required this.deadline,
    required this.sweptOff,
    required this.scheduled,
    this.onTap,
  });

  final DateTime deadline;

  final bool sweptOff;

  final bool scheduled;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final left = deadline.difference(DateTime.now().toUtc());
    final overdue = sweptOff || left.isNegative;

    return AppStatusLine(
      text: [
        if (sweptOff)
          l10n.clientsExpired
        else if (left.isNegative)
          l10n.clientsExpiredWaiting
        else if (left.inDays >= 1)
          l10n.clientsExpiresIn(left.inDays)
        else
          l10n.clientsExpiresInHours(left.inHours < 1 ? 1 : left.inHours),
        if (!scheduled) l10n.clientsExpiryUnknown,
      ].join(' · '),
      tone: overdue || !scheduled
          ? AppStatusTone.warning
          : AppStatusTone.neutral,
      onTap: onTap,
    );
  }
}

/// The sweep goes by the server's clock, so a deadline is only as true as it.
class _ServerClockLine extends StatelessWidget {
  const _ServerClockLine({required this.drift});

  final Duration drift;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toString();
    final onServer = DateTime.now().add(drift).toLocal();

    return AppStatusLine(
      text: AppLocalizations.of(
        context,
      ).clientsServerClock(DateFormat.yMMMd(locale).add_Hm().format(onServer)),
      tone: AppStatusTone.warning,
    );
  }
}

/// The last sweep is shown under it: a deadline nothing acts on looks exactly
/// like one that works.
class _Expiry extends ConsumerWidget {
  const _Expiry({
    required this.server,
    required this.container,
    required this.client,
    required this.view,
  });

  final Server server;
  final ContainerConfig container;
  final ServerClient client;
  final ClientsView view;

  /// Removing an XRay access restarts the container, so XRay sweeps once a day.
  bool get _daily => container.container?.protocol == VpnProtocol.xray;

  int get _hour =>
      decodeKeyExpiryHour(container.settingsOfPatch(ServerPatchId.keyExpiry));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final deadline = client.expiresAt;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppNavigationTile(
          title: l10n.clientsExpiry,
          icon: AppIcons.deadline,
          subtitle: deadline == null
              ? l10n.clientsExpiryNever
              : formatDeadline(context, deadline),
          onTap: () => unawaited(
            _editDeadline(
              context,
              ref,
              server: server,
              container: container,
              client: client,
            ),
          ),
        ),
        if (_daily && _sweeps)
          AppNavigationTile(
            title: l10n.clientsSweepHour,
            icon: AppIcons.sweepHour,
            subtitle: '$_hourLabel:00',
            onTap: () => unawaited(_pickHour(context, ref)),
          ),
        _FoldNotes(
          hint: _daily ? l10n.clientsExpiryHintDaily(_hourLabel) : null,
          text: _daily ? l10n.clientsExpiryHintDailyText : null,
          detail: _sweeps
              ? _Detail(
                  label: l10n.clientsSwept,
                  value: _sweptLabel(l10n, view.expiry.sweptAt),
                )
              : null,
        ),
      ],
    );
  }

  /// Otherwise the last-sweep row would say «never» about nothing.
  bool get _sweeps =>
      container.hasPatch(ServerPatchId.keyExpiry) ||
      view.clients.any((entry) => entry.expiresAt != null);

  String get _hourLabel => _hour.toString().padLeft(2, '0');

  Future<void> _pickHour(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showAppSheet<int>(
      context: context,
      title: l10n.clientsSweepHour,
      builder: (context) => _HourSheet(hour: _hour),
    );
    if (picked == null || picked == _hour || !context.mounted) return;

    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(
          clientsControllerProvider(
            server.id,
            container.containerName,
          ).notifier,
        )
        .reapplyExpiry(hour: picked);
    switch (result) {
      case Success():
        toasts.success(l10n.clientsExpirySaved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

/// Twenty-four rows outgrow a phone's sheet, so they scroll, opened at the
/// hour in force.
class _HourSheet extends StatefulWidget {
  const _HourSheet({required this.hour});

  final int hour;

  @override
  State<_HourSheet> createState() => _HourSheetState();
}

class _HourSheetState extends State<_HourSheet> {
  final GlobalKey _current = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _current.currentContext;
      if (row == null || !row.mounted) return;
      unawaited(Scrollable.ensureVisible(row, alignment: 0.5));
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var hour = 0; hour < 24; hour++)
          AppChoiceRow<int>(
            key: hour == widget.hour ? _current : null,
            flush: true,
            choice: AppChoice(
              value: hour,
              title: '${hour.toString().padLeft(2, '0')}:00',
            ),
            selected: hour == widget.hour,
            onTap: () => Navigator.of(context).pop(hour),
          ),
      ],
    );
  }
}

/// The explanation and the last check under a fold's rows, on the line of
/// their text.
class _FoldNotes extends StatelessWidget {
  const _FoldNotes({this.hint, this.text, this.detail});

  final String? hint;
  final String? text;
  final Widget? detail;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final title = hint;
    final last = detail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The hint carries an inset of its own on top of this one.
        if (title != null)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: spacing.md),
            child: AppHint(title: title, text: text),
          ),
        if (last != null)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: spacing.lg),
            child: last,
          ),
      ],
    );
  }
}

/// Functions because both the fold and the exhausted line on the card open them.
Future<void> _editQuota(
  BuildContext context,
  WidgetRef ref, {
  required Server server,
  required ContainerConfig container,
  required ServerClient client,
}) async {
  final chosen = await showQuotaSheet(context, client.limit?.quotaBytes);
  if (chosen == null || !context.mounted) return;

  await _writeLimit(
    context,
    ref,
    server: server,
    container: container,
    client: client,
    change: (held) => held.copyWith(
      quotaBytes: chosen.bytes,
      clearQuota: chosen.bytes == null,
    ),
  );
}

Future<void> _editRate(
  BuildContext context,
  WidgetRef ref, {
  required Server server,
  required ContainerConfig container,
  required ServerClient client,
}) async {
  final chosen = await showRateSheet(context, client.limit?.rateKbits);
  if (chosen == null || !context.mounted) return;

  await _writeLimit(
    context,
    ref,
    server: server,
    container: container,
    client: client,
    change: (held) =>
        held.copyWith(rateKbits: chosen.kbits, clearRate: chosen.kbits == null),
  );
}

Future<void> _editPeriod(
  BuildContext context,
  WidgetRef ref, {
  required Server server,
  required ContainerConfig container,
  required ServerClient client,
}) async {
  final current = (client.limit ?? const AccessLimit()).period;
  final chosen = await showPeriodSheet(context, current);
  if (chosen == null || chosen == current || !context.mounted) return;

  await _writeLimit(
    context,
    ref,
    server: server,
    container: container,
    client: client,
    change: (held) => held.copyWith(period: chosen),
  );
}

/// Only the first limit on an XRay container whose accesses do not yet ride
/// their marks restarts it for everybody. [limited] is whether anything stays
/// bounded after the write.
Future<bool> _confirmRestart(
  BuildContext context,
  WidgetRef ref, {
  required Server server,
  required ContainerConfig container,
  required bool limited,
}) async {
  if (container.container != DockerContainer.xray ||
      !limited ||
      container.hasPatch(ServerPatchId.accessLimits)) {
    return true;
  }
  final restarts = await ref
      .read(
        clientsControllerProvider(server.id, container.containerName).notifier,
      )
      .firstLimitRestarts();
  if (!restarts) return true;
  if (!context.mounted) return false;
  final l10n = AppLocalizations.of(context);
  return showAppConfirm(
    context: context,
    title: l10n.clientsMarkRestartTitle,
    message: l10n.clientsMarkRestartMessage,
    icon: AppIcons.restart,
    confirmLabel: l10n.commonApply,
  );
}

Future<void> _writeLimit(
  BuildContext context,
  WidgetRef ref, {
  required Server server,
  required ContainerConfig container,
  required ServerClient client,
  required AccessLimit Function(AccessLimit held) change,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final provider = clientsControllerProvider(
    server.id,
    container.containerName,
  );
  final view = ref.read(provider).value;
  final limited =
      !change(client.limit ?? const AccessLimit()).isEmpty ||
      view?.ceiling != null ||
      (view?.clients.any(
            (other) =>
                other.clientId != client.clientId &&
                !(other.limit?.isEmpty ?? true),
          ) ??
          false);
  if (!await _confirmRestart(
        context,
        ref,
        server: server,
        container: container,
        limited: limited,
      ) ||
      !context.mounted) {
    return;
  }

  final result = await ref
      .read(provider.notifier)
      .changeLimit(client.clientId, change);
  switch (result) {
    case Success():
      toasts.success(l10n.clientsLimitSaved);
    case Failure(:final failure):
      toasts.failure(failure, l10n);
  }
}

/// Shared by every access of the container, so it is not a second personal
/// limit: what one access does not take, another may.
class _ContainerCeiling extends ConsumerWidget {
  const _ContainerCeiling({
    required this.server,
    required this.container,
    required this.view,
  });

  final Server server;
  final ContainerConfig container;
  final ClientsView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final ceiling = view.ceiling;

    return AppSection(
      label: l10n.clientsForAll,
      footnote: view.isCeilingHeld
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppStatusLine(
                  text: l10n.clientsLimitUnknown,
                  tone: AppStatusTone.warning,
                ),
                _Unenforced(
                  server: server,
                  container: container,
                  reason: view.limitsRefused,
                  apply: (clients) => clients.reapplyLimits(),
                ),
              ],
            ),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppNavigationTile(
          title: l10n.clientsContainerRate,
          icon: AppIcons.sharedRateLimit,
          subtitle: switch (ceiling) {
            final int rate => formatRate(l10n, rate),
            null => l10n.clientsRateNone,
          },
          onTap: () => unawaited(_edit(context, ref, ceiling)),
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref, int? current) async {
    final l10n = AppLocalizations.of(context);
    final chosen = await showRateSheet(context, current);
    if (chosen == null || !context.mounted) return;

    final limited =
        chosen.kbits != null ||
        view.clients.any((client) => !(client.limit?.isEmpty ?? true));
    if (!await _confirmRestart(
          context,
          ref,
          server: server,
          container: container,
          limited: limited,
        ) ||
        !context.mounted) {
      return;
    }

    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(
          clientsControllerProvider(
            server.id,
            container.containerName,
          ).notifier,
        )
        .setContainerCeiling(chosen.kbits);
    switch (result) {
      case Success():
        toasts.success(l10n.clientsLimitSaved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

/// One press rewrites the whole patch, so every unheld condition of the
/// container goes back at once, and `tc` is fetched for an image without it.
/// A chain link and an access whose file this device does not keep are left out.
class _SharedKey extends StatelessWidget {
  const _SharedKey({
    required this.chained,
    required this.renewable,
    required this.isOwn,
    required this.busy,
    required this.onRenew,
  });

  final bool chained;
  final bool renewable;
  final bool isOwn;
  final bool busy;
  final VoidCallback onRenew;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cost = isOwn
        ? l10n.clientsRenewKeyOwnMessage
        : l10n.clientsRenewKeyMessage;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppStatusLine(text: l10n.clientsSharedKey, tone: AppStatusTone.warning),
        if (chained || !renewable)
          AppHint(
            title: chained
                ? l10n.clientsSharedKeyChain
                : l10n.clientsSharedKeyElsewhere,
          )
        else ...[
          AppHint(title: cost),
          SizedBox(height: context.spacing.sm),
          AppHoldButton(
            label: l10n.clientsRenewKey,
            icon: AppIcons.textKey,
            tone: context.colors.warning,
            confirmTitle: l10n.clientsRenewKeyTitle,
            confirmMessage: cost,
            loading: busy,
            onConfirmed: busy ? null : onRenew,
          ),
        ],
      ],
    );
  }
}

/// The way to IPv6 for an access issued before the server had any.
class _AddIpv6 extends StatelessWidget {
  const _AddIpv6({
    required this.isOwn,
    required this.busy,
    required this.onAdd,
  });

  final bool isOwn;
  final bool busy;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppButton(
            label: l10n.clientsAddIpv6,
            icon: AppIcons.protocol,
            variant: AppButtonVariant.text,
            loading: busy,
            onPressed: busy ? null : onAdd,
          ),
        ),
        AppHint(
          title: isOwn
              ? l10n.clientsAddIpv6OwnMessage
              : l10n.clientsAddIpv6Message,
        ),
      ],
    );
  }
}

class _Unenforced extends ConsumerWidget {
  const _Unenforced({
    required this.server,
    required this.container,
    required this.reason,
    required this.apply,
  });

  final Server server;
  final ContainerConfig container;
  final PatchFailureReason? reason;
  final Future<Result<void>> Function(ClientsController clients) apply;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final busy = ref
        .watch(serverPatchesControllerProvider(server.id))
        .isLoading;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (reason case final PatchFailureReason blocked)
          AppHint(title: PatchFailure(blocked).localized(l10n)),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppButton(
            label: l10n.clientsApplyOnServer,
            variant: AppButtonVariant.text,
            loading: busy,
            onPressed: busy ? null : () => unawaited(_apply(context, ref)),
          ),
        ),
      ],
    );
  }

  Future<void> _apply(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await apply(
      ref.read(
        clientsControllerProvider(server.id, container.containerName).notifier,
      ),
    );
    switch (result) {
      case Success():
        toasts.success(l10n.clientsConditionsApplied);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

/// Only the exhausted quota and the unenforced limit: both must be seen without
/// opening anything.
class _LimitLine extends StatelessWidget {
  const _LimitLine({
    required this.limit,
    required this.usage,
    required this.known,
    this.onTap,
  });

  final AccessLimit limit;

  /// Null while the server has counted nothing.
  final AccessUsage? usage;

  final bool known;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppStatusLine(
      text: [
        if (usage?.exhaustedAt != null) ...[
          l10n.clientsQuotaExhausted,
          if (limit.quotaBytes case final int quota) formatVolume(l10n, quota),
        ],
        if (!known) l10n.clientsLimitUnknown,
      ].join(' · '),
      tone: AppStatusTone.warning,
      onTap: onTap,
    );
  }
}

/// The last count is shown under it: a quota nothing adds up looks exactly
/// like one that works.
class _Limits extends ConsumerWidget {
  const _Limits({
    required this.server,
    required this.container,
    required this.client,
    required this.view,
  });

  final Server server;
  final ContainerConfig container;
  final ServerClient client;
  final ClientsView view;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final limit = client.limit;
    final quota = limit?.quotaBytes;
    final usage = view.usageOf(client);

    void open(
      Future<void> Function(
        BuildContext context,
        WidgetRef ref, {
        required Server server,
        required ContainerConfig container,
        required ServerClient client,
      })
      edit,
    ) => unawaited(
      edit(context, ref, server: server, container: container, client: client),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppNavigationTile(
          title: l10n.clientsQuota,
          icon: AppIcons.quota,
          subtitle: quota == null
              ? l10n.clientsQuotaNone
              : formatVolume(l10n, quota),
          onTap: () => open(_editQuota),
        ),
        if (limit != null && quota != null)
          AppNavigationTile(
            title: l10n.clientsQuotaPeriod,
            icon: AppIcons.quotaPeriod,
            subtitle: switch (limit.period) {
              QuotaPeriod.month => l10n.clientsQuotaPeriodMonth,
              QuotaPeriod.day => l10n.clientsQuotaPeriodDay,
            },
            onTap: () => open(_editPeriod),
          ),
        if (usage case final AccessUsage counted)
          Padding(
            padding: EdgeInsets.fromLTRB(spacing.lg, 0, spacing.lg, spacing.sm),
            child: AppStageWell(
              icon: AppIcons.quota,
              title: quota == null
                  ? formatVolume(l10n, counted.usedBytes)
                  : l10n.clientsUsedOf(
                      formatVolume(l10n, counted.usedBytes),
                      formatVolume(l10n, quota),
                    ),
              detail: l10n.clientsUsed,
              tone: counted.exhaustedAt == null
                  ? AppStatusTone.neutral
                  : AppStatusTone.warning,
              fill: quota == null || quota <= 0
                  ? null
                  : (counted.usedBytes / quota).clamp(0, 1).toDouble(),
            ),
          ),
        AppNavigationTile(
          title: l10n.clientsRate,
          icon: AppIcons.rateLimit,
          subtitle: switch (limit?.rateKbits) {
            final int rate => formatRate(l10n, rate),
            null => l10n.clientsRateNone,
          },
          onTap: () => open(_editRate),
        ),
        if (_counts)
          _FoldNotes(
            detail: _Detail(
              label: l10n.clientsCounted,
              value: _sweptLabel(l10n, view.limits.sweptAt),
            ),
          ),
      ],
    );
  }

  /// Otherwise the last-count row would say «never» about nothing.
  bool get _counts =>
      container.hasPatch(ServerPatchId.accessLimits) ||
      view.clients.any((entry) => entry.limit != null);
}

String _sweptLabel(AppLocalizations l10n, DateTime? sweptAt) => sweptAt == null
    ? l10n.clientsSweptNever
    : agoLabel(l10n, DateTime.now().toUtc().difference(sweptAt));

const int _detailLabelFlex = 2;
const int _detailValueFlex = 3;

/// Narrower than this, the addresses and the name of a card stack: a name in
/// the tunnel would wrap a few letters a line.
const double _wellWidth = 240;

class _Detail extends StatelessWidget {
  const _Detail({required this.label, required this.value, this.mono = false});

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typography = context.typography;

    return Padding(
      padding: EdgeInsets.only(top: context.spacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: _detailLabelFlex,
            child: Text(
              label,
              style: typography.label.copyWith(color: colors.textMuted),
            ),
          ),
          SizedBox(width: context.spacing.sm),
          Expanded(
            flex: _detailValueFlex,
            child: Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: (mono ? typography.mono : typography.label).copyWith(
                color: colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A value the card is there to hand out: a tap copies it.
class _CopyWell extends ConsumerWidget {
  const _CopyWell({
    required this.label,
    required this.value,
    required this.category,
    this.secondary,
    this.copied,
  });

  final String label;
  final String value;
  final PrivacyCategory category;

  /// The latin name of a device whose own name is not in latin letters.
  final String? secondary;

  final String? copied;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final latin = secondary;

    return AppStageWell(
      title: value,
      detail: latin == null ? label : '$label · $latin',
      monospace: category == PrivacyCategory.addresses,
      titlePrivacy: category,
      detailPrivacy: latin == null ? null : category,
      onTap: () => unawaited(_copy(ref, l10n)),
      action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
    );
  }

  Future<void> _copy(WidgetRef ref, AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    await Clipboard.setData(ClipboardData(text: copied ?? value));
    toasts.success(l10n.commonCopied);
  }
}

/// Keys older than `REJECT_AFTER_TIME` are renegotiated on any send, so a
/// younger handshake means real traffic within the window.
const Duration _online = Duration(minutes: 3);

/// Handshakes are counted from the start of the container, so none is not never.
String _presence(AppLocalizations l10n, Duration? age) => switch (age) {
  null => l10n.clientsPresenceNever,
  final value when value <= _online => l10n.clientsPresenceOnline,
  final value => agoLabel(l10n, value),
};

/// The peer public key for the WireGuard family, the uuid for XRay.
String? _clientIdOf(ContainerConfig container) {
  final client = container.protocolConfig.client;
  final value = client['clientId'] ?? client['client_pub_key'];
  return value is String && value.isNotEmpty ? value : null;
}

/// The names live in AmneziaDNS, and the server's configs ask another resolver.
class _UnusedResolverBanner extends ConsumerStatefulWidget {
  const _UnusedResolverBanner({required this.serverId});

  final String serverId;

  @override
  ConsumerState<_UnusedResolverBanner> createState() =>
      _UnusedResolverBannerState();
}

class _UnusedResolverBannerState extends ConsumerState<_UnusedResolverBanner> {
  bool _busy = false;

  Future<void> _use(AppLocalizations l10n) async {
    setState(() => _busy = true);
    final result = await ref
        .read(dnsControllerProvider.notifier)
        .useAmneziaDnsOf(widget.serverId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (result case Failure(:final failure)) {
      ref.read(toastQueueProvider.notifier).failure(failure, l10n);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.warning,
      title: l10n.clientsNamesUnusedTitle,
      message: l10n.clientsNamesUnusedMessage,
      action: AppButton(
        label: l10n.clientsNamesUseResolver,
        variant: AppButtonVariant.tonal,
        loading: _busy,
        onPressed: _busy ? null : () => unawaited(_use(l10n)),
      ),
    );
  }
}
