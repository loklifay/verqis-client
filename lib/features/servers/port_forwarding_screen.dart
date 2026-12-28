import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/ids.dart';
import '../../data/config/port_forwarding_codec.dart';
import '../../data/install/port_reachability.dart';
import '../../data/platform/host_capabilities.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/port_forwarding.dart';
import '../../domain/server/port_lease.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_chip_field.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/install/clients_table.dart';
import '../home/connection_providers.dart';
import '../icons/chosen_icon_view.dart';
import '../share/clients_providers.dart';
import '../settings/privacy_providers.dart';
import 'missing_server_screen.dart';
import 'port_labels.dart';
import 'server_labels.dart';
import 'server_patch_write.dart';
import 'server_patches_providers.dart';
import 'servers_providers.dart';
import '../../shared/widgets/app_modal.dart';

/// The owner's rules and the ports the devices took from the pool, grouped by
/// the device they lead to. The first rule or pool applies the patch and
/// taking the last away removes it.
class PortForwardingScreen extends ConsumerWidget {
  const PortForwardingScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final opened = ref.watch(tunnelContainerProvider(serverId, containerName));
    if (opened == null) {
      return MissingServerScreen(
        title: l10n.screenPortForwarding,
        icon: AppIcons.transport,
      );
    }
    final (:server, :container) = opened;

    final forwarding = decodePortForwarding(
      container.settingsOfPatch(ServerPatchId.portForwarding),
    );
    final rules = forwarding.rules;
    final here = _tunnelAddressOf(container);
    final leases =
        ref.watch(mapperLeasesProvider(serverId, containerName)).value ??
        const <PortLease>[];
    // The accesses are read over SSH, so only once something names them.
    final namesOthers =
        forwarding.pool.isNotEmpty ||
        leases.isNotEmpty ||
        rules.any((rule) => rule.targetAddress != here);
    final clients = namesOthers
        ? ref
                  .watch(clientsControllerProvider(serverId, containerName))
                  .value
                  ?.clients ??
              const <ServerClient>[]
        : const <ServerClient>[];
    final targets = _targetsOf(l10n, here, clients);
    final busy = ref.watch(serverPatchesControllerProvider(serverId)).isLoading;
    final sshPort = server.credentials?.port;
    final canAdd = !busy && targets.isNotEmpty;
    void add() => unawaited(_add(context, l10n, rules, targets, here, sshPort));

    final addresses = <String>{
      if (here.isNotEmpty) here,
      for (final rule in rules) rule.targetAddress,
      for (final lease in leases) lease.address,
    };
    final groups = [
      for (final address in addresses)
        if (rules.any((rule) => rule.targetAddress == address) ||
            leases.any((lease) => lease.address == address))
          address,
    ];

    return AppScreen(
      title: l10n.screenPortForwarding,
      subtitle: entranceSubtitle(opened.server, opened.container, l10n),
      wide: true,
      create: [
        AppMenuItem(
          label: l10n.portForwardingAdd,
          icon: AppIcons.create,
          enabled: canAdd,
          onSelected: add,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (here.isEmpty) ...[
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.portForwardingNoAddress,
            ),
            SizedBox(height: context.spacing.lg),
          ],
          _PoolCard(
            forwarding: forwarding,
            taken: {for (final lease in leases) lease.external}.length,
            enabled: !busy,
            onTap: () =>
                unawaited(_editPool(context, l10n, forwarding, sshPort)),
          ),
          SizedBox(height: context.spacing.lg),
          AppSectionColumns(
            blocks: [
              if (groups.isEmpty)
                AppEmptyState(
                  icon: AppIcons.transport,
                  title: l10n.portForwardingEmpty,
                  actionLabel: canAdd ? l10n.portForwardingAdd : null,
                  onAction: canAdd ? add : null,
                ),
              for (final address in groups)
                AppSection(
                  label:
                      '${_targetOf(targets, address)?.name ?? address} · $address',
                  child: AppCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final rule in rules)
                          if (rule.targetAddress == address)
                            _RuleTile(
                              rule: rule,
                              target: _targetOf(targets, address),
                              hostName: server.hostName,
                              here: here,
                              busy: busy,
                              onRemove: () => unawaited(
                                _remove(context, l10n, rules, rule),
                              ),
                              onRetarget: () => unawaited(
                                _retarget(context, l10n, rules, rule, here),
                              ),
                            ),
                        for (final lease in leases)
                          if (lease.address == address)
                            _LeaseTile(
                              lease: lease,
                              target: _targetOf(targets, address),
                              onRemove: () =>
                                  unawaited(_release(context, l10n, lease)),
                            ),
                      ],
                    ),
                  ),
                ),
              _RuleNotes(rules: rules, here: here),
              _ForeignRules(serverId: serverId),
            ],
          ),
          if (groups.isNotEmpty && canAdd) ...[
            SizedBox(height: context.spacing.lg),
            AppButton(
              label: l10n.portForwardingAdd,
              icon: AppIcons.create,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: add,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _add(
    BuildContext context,
    AppLocalizations l10n,
    List<ForwardingRule> rules,
    List<_Target> targets,
    String here,
    int? sshPort,
  ) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    final forwarding = _forwardingIn(scope);
    final everyone = await _everyTarget(scope, l10n, here);
    if (!context.mounted) return;
    final rule = await showAppDialog<ForwardingRule>(
      context: context,
      builder: (context) => _RuleDialog(
        existing: rules,
        pool: forwarding.pool,
        targets: everyone.isEmpty ? targets : everyone,
        initial: here,
        sshPort: sshPort,
      ),
    );
    if (rule == null) return;
    if (await _write(scope, l10n, [...rules, rule])) {
      scope.read(toastQueueProvider.notifier).success(l10n.portForwardingSaved);
    }
  }

  /// Every access may be a target. Without an answer, the ones known so far.
  Future<List<_Target>> _everyTarget(
    ProviderContainer scope,
    AppLocalizations l10n,
    String here,
  ) async {
    final held = scope.listen(
      clientsControllerProvider(serverId, containerName),
      (_, _) {},
    );
    try {
      final view = await scope.read(
        clientsControllerProvider(serverId, containerName).future,
      );
      return _targetsOf(l10n, here, view.clients);
    } on Object catch (error, stackTrace) {
      _logger.warning('The accesses were not read', error, stackTrace);
      return const [];
    } finally {
      held.close();
    }
  }

  Future<void> _editPool(
    BuildContext context,
    AppLocalizations l10n,
    PortForwarding forwarding,
    int? sshPort,
  ) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    final pool = await showAppDialog<List<PortRange>>(
      context: context,
      builder: (context) =>
          _PoolDialog(forwarding: forwarding, sshPort: sshPort),
    );
    if (pool == null) return;
    if (await _store(scope, l10n, _forwardingIn(scope).copyWith(pool: pool))) {
      scope.read(toastQueueProvider.notifier).success(l10n.portForwardingSaved);
    }
  }

  Future<void> _release(
    BuildContext context,
    AppLocalizations l10n,
    PortLease lease,
  ) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    final toasts = scope.read(toastQueueProvider.notifier);
    final held = scope.listen(
      mapperLeasesProvider(serverId, containerName),
      (_, _) {},
    );
    try {
      await scope
          .read(mapperLeasesProvider(serverId, containerName).notifier)
          .drop(lease);
      toasts.success(l10n.portForwardingLeaseRemoved);
    } on AppFailure catch (failure) {
      toasts.failure(failure, l10n);
    } finally {
      held.close();
    }
  }

  /// Taken off at once. The undo writes the rule back where it stood.
  Future<void> _remove(
    BuildContext context,
    AppLocalizations l10n,
    List<ForwardingRule> rules,
    ForwardingRule rule,
  ) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    final place = rules.indexOf(rule);
    final removed = await _write(scope, l10n, [
      for (final existing in rules)
        if (existing.id != rule.id) existing,
    ]);
    if (!removed) return;

    scope
        .read(toastQueueProvider.notifier)
        .undoable(
          l10n.portForwardingRemoved,
          description: _titleOf(rule),
          descriptionPrivacy: rule.name.isEmpty ? null : PrivacyCategory.names,
          undoLabel: l10n.commonUndo,
          onUndo: () {
            final now = _forwardingIn(scope).rules;
            if (now.any((existing) => existing.id == rule.id)) return;
            unawaited(
              _write(
                scope,
                l10n,
                [...now]..insert(math.min(place, now.length), rule),
              ),
            );
          },
        );
  }

  Future<void> _retarget(
    BuildContext context,
    AppLocalizations l10n,
    List<ForwardingRule> rules,
    ForwardingRule rule,
    String here,
  ) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    if (await _write(scope, l10n, [
      for (final existing in rules)
        if (existing.id == rule.id)
          existing.copyWith(targetAddress: here)
        else
          existing,
    ])) {
      scope.read(toastQueueProvider.notifier).success(l10n.portForwardingSaved);
    }
  }

  PortForwarding _forwardingIn(ProviderContainer scope) => decodePortForwarding(
    scope
            .read(tunnelContainerProvider(serverId, containerName))
            ?.container
            .settingsOfPatch(ServerPatchId.portForwarding) ??
        const {},
  );

  Future<bool> _write(
    ProviderContainer scope,
    AppLocalizations l10n,
    List<ForwardingRule> rules,
  ) => _store(scope, l10n, _forwardingIn(scope).copyWith(rules: rules));

  Future<bool> _store(
    ProviderContainer scope,
    AppLocalizations l10n,
    PortForwarding forwarding,
  ) async {
    final stored = await writeServerPatches(
      scope,
      l10n,
      serverId,
      working: l10n.portForwardingWriting,
      write: (patches) => patches.setPortForwarding(containerName, forwarding),
    );
    if (stored) {
      scope.invalidate(mapperLeasesProvider(serverId, containerName));
    }
    return stored;
  }
}

const AppLogger _logger = AppLogger('ports');

/// A device a rule can lead to: this one, or an access issued on the server.
typedef _Target = ({String address, String name, ChosenIcon? icon});

List<_Target> _targetsOf(
  AppLocalizations l10n,
  String here,
  List<ServerClient> clients,
) => [
  if (here.isNotEmpty)
    (address: here, name: l10n.portForwardingThisDevice, icon: null),
  for (final client in clients)
    for (final address in client.addresses)
      if (address != here && !address.contains(':'))
        (address: address, name: client.name, icon: client.icon),
];

_Target? _targetOf(List<_Target> targets, String address) {
  for (final target in targets) {
    if (target.address == address) return target;
  }
  return null;
}

class _PoolCard extends StatelessWidget {
  const _PoolCard({
    required this.forwarding,
    required this.taken,
    required this.enabled,
    required this.onTap,
  });

  final PortForwarding forwarding;
  final int taken;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pool = forwarding.pool;
    return AppCard(
      padding: EdgeInsets.zero,
      child: AppNavigationTile(
        icon: AppIcons.entrancePort,
        title: pool.isEmpty
            ? l10n.portForwardingPool
            : l10n.portForwardingPoolSummary(formatPortList(pool)),
        subtitle: pool.isEmpty
            ? l10n.portForwardingPoolNone
            : l10n.portForwardingPoolUsage(taken, forwarding.grants.length),
        onTap: enabled ? onTap : () {},
      ),
    );
  }
}

class _LeaseTile extends StatelessWidget {
  const _LeaseTile({
    required this.lease,
    required this.target,
    required this.onRemove,
  });

  final PortLease lease;
  final _Target? target;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppListTile(
      leading: _TargetIcon(target: target),
      title: '${lease.external}  ${_protocolLabel(lease.protocol, l10n)}',
      monospace: true,
      subtitle: [
        if (lease.name.isNotEmpty) lease.name,
        switch (lease.origin) {
          PortLeaseOrigin.app => l10n.portForwardingByApp,
          PortLeaseOrigin.natPmp => l10n.portForwardingByNatPmp,
        },
      ].join(' · '),
      trailing: AppGlyphButton(
        icon: AppIcons.delete,
        color: context.colors.danger,
        tooltip: l10n.portForwardingRemove,
        onPressed: onRemove,
      ),
    );
  }
}

class _TargetIcon extends StatelessWidget {
  const _TargetIcon({required this.target});

  final _Target? target;

  @override
  Widget build(BuildContext context) => switch (target?.icon) {
    final ChosenIcon icon => ChosenIconView(icon: icon, size: AppIconSize.md),
    null => Icon(
      AppIcons.deviceComputer,
      size: AppIconSize.md,
      color: context.colors.textSecondary,
    ),
  };
}

String _titleOf(ForwardingRule rule) =>
    rule.name.isEmpty ? formatPortList(rule.ports) : rule.name;

/// `client_ip` is the whole `Address` line, so it can carry a prefix and an
/// IPv6 address. A rule takes the first IPv4 one.
String _tunnelAddressOf(ContainerConfig container) {
  final client = switch (container.protocolConfig) {
    AwgProtocolConfig(:final clientConfig) ||
    WireGuardProtocolConfig(:final clientConfig) => clientConfig,
    _ => null,
  };
  for (final entry in (client?.clientIp ?? '').split(',')) {
    final address = InternetAddress.tryParse(entry.trim().split('/').first);
    if (address != null && address.type == InternetAddressType.IPv4) {
      return address.address;
    }
  }
  return '';
}

class _RuleNotes extends ConsumerWidget {
  const _RuleNotes({required this.rules, required this.here});

  final List<ForwardingRule> rules;
  final String here;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    // A knock from the target device arrives on the tunnel interface, which the rule does not match.
    final knocksFromHere =
        here.isNotEmpty &&
        !ref.watch(connectionStateControllerProvider).isDown &&
        rules.any((rule) => rule.targetAddress == here);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppHint(
          title: l10n.portForwardingHint,
          text: l10n.serverFirewallNotice,
          rememberAs: 'port-forwarding-firewall',
        ),
        if (rules.any((rule) => rule.protocol == ForwardedProtocol.udp))
          AppHint(title: l10n.portForwardingCheckUdpOnly),
        if (knocksFromHere) AppHint(title: l10n.portForwardingCheckHereHint),
        if (!repliesKeepToTheTunnel)
          AppHint(title: l10n.portForwardingAsymmetricHint),
      ],
    );
  }
}

/// Listed and never touched: they can quietly contend with a rule made here.
class _ForeignRules extends ConsumerWidget {
  const _ForeignRules({required this.serverId});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final foreign = ref.watch(foreignForwardsProvider(serverId)).value;
    if (foreign == null || foreign.isEmpty) return const SizedBox.shrink();

    return AppSection(
      label: l10n.portForwardingForeign,
      footnote: AppHint(title: l10n.portForwardingForeignHint),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (final rule in foreign)
              AppListTile(
                title: [
                  if (rule.ports.isNotEmpty) rule.ports,
                  if (rule.transport.isNotEmpty) rule.transport,
                ].join(' · '),
                monospace: true,
                subtitle: rule.target,
                subtitlePrivacy: PrivacyCategory.addresses,
              ),
          ],
        ),
      ),
    );
  }
}

class _RuleTile extends ConsumerStatefulWidget {
  const _RuleTile({
    required this.rule,
    required this.target,
    required this.hostName,
    required this.here,
    required this.busy,
    required this.onRemove,
    required this.onRetarget,
  });

  final ForwardingRule rule;
  final _Target? target;
  final String hostName;
  final String here;
  final bool busy;
  final VoidCallback onRemove;
  final VoidCallback onRetarget;

  @override
  ConsumerState<_RuleTile> createState() => _RuleTileState();
}

class _RuleTileState extends ConsumerState<_RuleTile> {
  bool _checking = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final rule = widget.rule;
    final elsewhere =
        widget.here.isNotEmpty && rule.targetAddress != widget.here;
    final busy = widget.busy || _checking;

    return AppListTile(
      leading: _TargetIcon(target: widget.target),
      title: _titleOf(rule),
      titlePrivacy: rule.name.isEmpty ? null : PrivacyCategory.names,
      monospace: rule.name.isEmpty,
      subtitle: [
        if (rule.name.isNotEmpty) formatPortList(rule.ports),
        _protocolLabel(rule.protocol, l10n),
        l10n.portForwardingByOwner,
        if (elsewhere && widget.target == null)
          l10n.portForwardingTargetMismatch,
      ].join(' · '),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (rule.protocol != ForwardedProtocol.udp)
            AppGlyphButton(
              icon: AppIcons.search,
              color: colors.textSecondary,
              tooltip: l10n.portForwardingCheck,
              onPressed: busy ? null : _check,
            ),
          if (elsewhere && widget.target == null)
            AppGlyphButton(
              icon: AppIcons.reconnect,
              color: colors.textSecondary,
              tooltip: l10n.portForwardingRetarget,
              onPressed: busy ? null : widget.onRetarget,
            ),
          AppGlyphButton(
            icon: AppIcons.delete,
            color: colors.danger,
            tooltip: l10n.portForwardingRemove,
            onPressed: busy ? null : widget.onRemove,
          ),
        ],
      ),
    );
  }

  Future<void> _check() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final probe = ref.read(portProbeProvider);
    final port = widget.rule.ports.first.from;

    setState(() => _checking = true);
    final PortReachability reachability;
    try {
      reachability = await probe(widget.hostName, port);
    } finally {
      if (mounted) setState(() => _checking = false);
    }

    switch (reachability) {
      case PortReachability.open:
        toasts.success(l10n.portForwardingCheckOpen(port));
      case PortReachability.refused:
        toasts.success(l10n.portForwardingCheckRefused(port));
      case PortReachability.unreachable:
        toasts.error(l10n.portForwardingCheckUnreachable(port));
      case PortReachability.answeredByNetwork:
        toasts.error(l10n.portForwardingCheckAnsweredByNetwork);
    }
  }
}

/// Uses the server side's parser, so an accepted list is one the patch applies.
/// Adding is the consent: the first rule opens the server to the internet, and
/// the dialog says so beside the button.
class _RuleDialog extends StatefulWidget {
  const _RuleDialog({
    required this.existing,
    required this.pool,
    required this.targets,
    required this.initial,
    required this.sshPort,
  });

  final List<ForwardingRule> existing;
  final List<PortRange> pool;
  final List<_Target> targets;
  final String initial;
  final int? sshPort;

  @override
  State<_RuleDialog> createState() => _RuleDialogState();
}

class _RuleDialogState extends State<_RuleDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _ports = TextEditingController();
  ForwardedProtocol _protocol = ForwardedProtocol.both;
  late String _target =
      widget.targets.any((target) => target.address == widget.initial)
      ? widget.initial
      : widget.targets.first.address;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _ports.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return AppDialog(
      icon: AppIcons.portRange,
      title: l10n.portForwardingAdd,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppTextField(
            header: l10n.portForwardingName,
            controller: _name,
            privacy: PrivacyCategory.names,
          ),
          SizedBox(height: spacing.md),
          AppTextField(
            header: l10n.portForwardingPorts,
            hint: l10n.portForwardingPortsHint,
            controller: _ports,
            errorText: _error,
            monospace: true,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[\d,\s-]')),
            ],
            onChanged: (_) => setState(() => _error = null),
          ),
          SizedBox(height: spacing.md),
          AppChoiceTiles<ForwardedProtocol>(
            flush: true,
            choices: [
              for (final protocol in ForwardedProtocol.values)
                AppChoice(
                  value: protocol,
                  title: _protocolLabel(protocol, l10n),
                ),
            ],
            value: _protocol,
            onChanged: (protocol) => setState(() => _protocol = protocol),
          ),
          SizedBox(height: spacing.md),
          AppSection(
            label: l10n.portForwardingTargetLabel,
            child: AppChoiceList<String>(
              choices: [
                for (final target in widget.targets)
                  AppChoice(
                    value: target.address,
                    title: target.name,
                    caption: target.address,
                    leading: _TargetIcon(target: target),
                  ),
              ],
              value: _target,
              onChanged: (address) => setState(() => _target = address),
            ),
          ),
          if (widget.existing.isEmpty && widget.pool.isEmpty) ...[
            SizedBox(height: spacing.sm),
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.patchPortForwardingWarning,
            ),
          ],
        ],
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(label: l10n.commonAdd, onPressed: _submit),
      ],
    );
  }

  void _submit() {
    final l10n = AppLocalizations.of(context);
    final parsed = parsePortList(_ports.text);
    if (parsed.problem case final PortListProblem problem) {
      setState(
        () => _error = portListProblemText(problem, parsed.detail, l10n),
      );
      return;
    }
    if (widget.sshPort case final int port
        when claimingSshPort(parsed.ranges, port) != null) {
      setState(() => _error = l10n.portForwardingSshPort(port));
      return;
    }

    final rule = ForwardingRule(
      id: newLocalId(),
      name: _name.text.trim(),
      ports: parsed.ranges,
      protocol: _protocol,
      targetAddress: _target,
      createdAt: DateTime.now(),
    );
    final taken = [
      for (final existing in widget.existing) ...existing.ports,
      ...widget.pool,
    ];
    for (final range in taken) {
      if (rule.ports.any(range.overlaps)) {
        setState(
          () => _error = portListProblemText(
            PortListProblem.overlapping,
            '$range',
            l10n,
          ),
        );
        return;
      }
    }

    Navigator.of(context).pop(rule);
  }
}

/// Ports and ranges as chips. An empty pool takes the grants away with it.
class _PoolDialog extends StatefulWidget {
  const _PoolDialog({required this.forwarding, required this.sshPort});

  final PortForwarding forwarding;
  final int? sshPort;

  @override
  State<_PoolDialog> createState() => _PoolDialogState();
}

class _PoolDialogState extends State<_PoolDialog> {
  final TextEditingController _typed = TextEditingController();
  late final List<PortRange> _pool = [...widget.forwarding.pool];
  String? _error;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return AppDialog(
      icon: AppIcons.entrancePort,
      title: l10n.portForwardingPool,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppChipField(
            chips: [for (final range in _pool) '$range'],
            hint: l10n.portForwardingPoolChipHint,
            monospace: true,
            controller: _typed,
            errorText: _error,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[\d,\s-]')),
            ],
            onChanged: (_) => setState(() => _error = null),
            onRemove: (chip) =>
                setState(() => _pool.removeWhere((range) => '$range' == chip)),
            onSubmitted: _take,
          ),
          SizedBox(height: spacing.sm),
          AppHint(title: l10n.portForwardingPoolHint),
          if (widget.forwarding.pool.isEmpty &&
              widget.forwarding.rules.isEmpty) ...[
            SizedBox(height: spacing.sm),
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.patchPortForwardingWarning,
            ),
          ],
        ],
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(
          label: l10n.commonSave,
          onPressed: () {
            if (_typed.text.trim().isNotEmpty && !_take(_typed.text)) return;
            Navigator.of(context).pop(_pool);
          },
        ),
      ],
    );
  }

  /// False where the typed text was refused, with the reason under the field.
  bool _take(String typed) {
    final l10n = AppLocalizations.of(context);
    final parsed = parsePortList(typed);
    if (parsed.problem case final PortListProblem problem) {
      setState(
        () => _error = portListProblemText(problem, parsed.detail, l10n),
      );
      return false;
    }
    if (widget.sshPort case final int port
        when claimingSshPort(parsed.ranges, port) != null) {
      setState(() => _error = l10n.portForwardingSshPort(port));
      return false;
    }
    final taken = [
      ..._pool,
      for (final rule in widget.forwarding.rules) ...rule.ports,
    ];
    for (final range in parsed.ranges) {
      if (taken.any(range.overlaps)) {
        setState(
          () => _error = portListProblemText(
            PortListProblem.overlapping,
            '$range',
            l10n,
          ),
        );
        return false;
      }
    }
    setState(() {
      _pool.addAll(parsed.ranges);
      _typed.clear();
      _error = null;
    });
    return true;
  }
}

String _protocolLabel(ForwardedProtocol protocol, AppLocalizations l10n) =>
    switch (protocol) {
      ForwardedProtocol.tcp => l10n.portForwardingProtocolTcp,
      ForwardedProtocol.udp => l10n.portForwardingProtocolUdp,
      ForwardedProtocol.both => l10n.portForwardingProtocolBoth,
    };
