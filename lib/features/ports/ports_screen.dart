import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/port_forwarding.dart';
import '../../domain/server/port_lease.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../servers/servers_providers.dart';
import '../settings/privacy_providers.dart';
import 'port_mapper_providers.dart';

/// What a device holding a key sees of the ports it took from the pool of the
/// server it is connected to.
class PortsScreen extends ConsumerWidget {
  const PortsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(portMapperStatusControllerProvider);
    final target = ref.watch(portMapperTargetProvider);
    final host = ref
        .watch(serversControllerProvider)
        .value
        ?.servers
        .withId(target?.serverId)
        ?.hostName;

    return AppScreen(
      title: l10n.screenPortForwarding,
      child: switch (status) {
        AsyncData(value: final PortMapperStatus status) when status.allowed =>
          _Ports(status: status, host: host ?? '', gateway: target?.address),
        AsyncData(value: PortMapperStatus()) => AppBanner(
          kind: AppMessageKind.warning,
          message: l10n.portsNotAllowed,
        ),
        AsyncLoading() => const Center(child: AppProgress()),
        _ => AppEmptyState(
          icon: AppIcons.entrancePort,
          title: l10n.portsRefusedSilent,
        ),
      },
    );
  }
}

class _Ports extends ConsumerWidget {
  const _Ports({required this.status, required this.host, this.gateway});

  final PortMapperStatus status;
  final String host;
  final String? gateway;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final sessionPort = ref.watch(sessionPortProvider);
    final leases = [...status.leases]
      ..sort((a, b) => a.external.compareTo(b.external));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Address(host: host, status: status),
        SizedBox(height: spacing.md),
        AppCard(
          padding: EdgeInsets.zero,
          child: AppSwitchTile(
            title: l10n.portsSessionPort,
            icon: AppIcons.entrancePort,
            subtitle: sessionPort == null
                ? l10n.portsSessionPortHint
                : l10n.portsSessionPortHeld(sessionPort.external),
            value: ref.watch(sessionPortEnabledProvider),
            onChanged: (on) => unawaited(
              ref.read(sessionPortEnabledProvider.notifier).set(enabled: on),
            ),
          ),
        ),
        SizedBox(height: spacing.md),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (final lease in leases) _LeaseRow(lease: lease),
              AppListTile(
                icon: AppIcons.create,
                title: l10n.portsOpen,
                onTap: status.full
                    ? null
                    : () => unawaited(_open(context, ref, l10n)),
              ),
            ],
          ),
        ),
        SizedBox(height: spacing.md),
        AppHint(
          title: l10n.portForwardingHint,
          text: l10n.serverFirewallNotice,
          rememberAs: 'ports-firewall',
        ),
        if (gateway case final String gateway)
          AppHint(title: l10n.portsNatPmpGateway(gateway)),
      ],
    );
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final asked = await showAppDialog<_Request>(
      context: context,
      builder: (context) => _OpenDialog(pool: status.pool),
    );
    if (asked == null) return;
    final refusal = await ref
        .read(portMapperStatusControllerProvider.notifier)
        .open(protocol: asked.protocol, port: asked.port, name: asked.name);
    final toasts = ref.read(toastQueueProvider.notifier);
    if (refusal == null) {
      toasts.success(l10n.portsOpened);
    } else {
      toasts.error(_refusalText(refusal, l10n));
    }
  }
}

String _refusalText(PortMapperRefusal refusal, AppLocalizations l10n) =>
    switch (refusal) {
      PortMapperRefusal.forbidden => l10n.portsNotAllowed,
      PortMapperRefusal.limit => l10n.portsRefusedLimit,
      PortMapperRefusal.outsidePool => l10n.portsRefusedOutsidePool,
      PortMapperRefusal.taken => l10n.portsRefusedTaken,
      PortMapperRefusal.exhausted => l10n.portsRefusedExhausted,
      PortMapperRefusal.notFound ||
      PortMapperRefusal.badRequest ||
      PortMapperRefusal.silent => l10n.portsRefusedSilent,
    };

class _Address extends StatelessWidget {
  const _Address({required this.host, required this.status});

  final String host;
  final PortMapperStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final numbers = {for (final lease in status.leases) lease.external}.toList()
      ..sort();

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.portsSeenAs,
            style: context.typography.label.copyWith(
              color: colors.textSecondary,
            ),
          ),
          SizedBox(height: spacing.xs),
          Row(
            children: [
              Expanded(
                child: PrivateText(
                  host,
                  category: PrivacyCategory.addresses,
                  style: context.typography.title.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
              AppGlyphButton(
                icon: AppIcons.copy,
                color: colors.textSecondary,
                tooltip: l10n.commonCopy,
                onPressed: host.isEmpty
                    ? null
                    : () => unawaited(
                        Clipboard.setData(ClipboardData(text: host)),
                      ),
              ),
            ],
          ),
          if (numbers.isNotEmpty) ...[
            SizedBox(height: spacing.sm),
            Wrap(
              spacing: spacing.xs,
              runSpacing: spacing.xs,
              children: [for (final number in numbers) _PortChip(number)],
            ),
          ],
          SizedBox(height: spacing.sm),
          Text(
            status.limit == unlimitedPorts
                ? l10n.portsUsageUnlimited(status.used)
                : l10n.portsUsage(status.used, status.limit),
            style: context.typography.label.copyWith(color: colors.textMuted),
          ),
        ],
      ),
    );
  }
}

class _PortChip extends StatelessWidget {
  const _PortChip(this.number);

  final int number;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.spacing.sm,
        vertical: context.spacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        borderRadius: context.radii.smAll,
      ),
      child: Text(
        '$number',
        style: context.typography.mono.copyWith(color: colors.textPrimary),
      ),
    );
  }
}

class _LeaseRow extends ConsumerWidget {
  const _LeaseRow({required this.lease});

  final PortLease lease;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppListTile(
      title: '${lease.external}  ${_protocolOf(lease.protocol)}',
      monospace: true,
      subtitle: [
        if (lease.name.isNotEmpty) lease.name,
        if (lease.origin == PortLeaseOrigin.natPmp)
          l10n.portForwardingByNatPmp
        else if (lease.forSession)
          l10n.portsLeaseSession,
      ].join(' · '),
      trailing: AppGlyphButton(
        icon: AppIcons.delete,
        color: context.colors.danger,
        tooltip: l10n.portForwardingRemove,
        onPressed: () => unawaited(_close(ref, l10n)),
      ),
    );
  }

  Future<void> _close(WidgetRef ref, AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final refusal = await ref
        .read(portMapperStatusControllerProvider.notifier)
        .close(lease.protocol, lease.external);
    if (refusal == null) {
      toasts.success(l10n.portsClosed);
    } else {
      toasts.error(_refusalText(refusal, l10n));
    }
  }
}

String _protocolOf(ForwardedProtocol protocol) => switch (protocol) {
  ForwardedProtocol.tcp => 'TCP',
  ForwardedProtocol.udp => 'UDP',
  ForwardedProtocol.both => 'TCP·UDP',
};

typedef _Request = ({ForwardedProtocol protocol, int? port, String name});

enum _Which { any, chosen }

class _OpenDialog extends StatefulWidget {
  const _OpenDialog({required this.pool});

  final List<PortRange> pool;

  @override
  State<_OpenDialog> createState() => _OpenDialogState();
}

class _OpenDialogState extends State<_OpenDialog> {
  final TextEditingController _port = TextEditingController();
  final TextEditingController _name = TextEditingController();
  _Which _which = _Which.any;
  ForwardedProtocol _protocol = ForwardedProtocol.both;
  String? _error;

  @override
  void dispose() {
    _port.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return AppDialog(
      icon: AppIcons.entrancePort,
      title: l10n.portsOpen,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppSegmented<_Which>(
            segments: [
              AppSegment(value: _Which.any, label: l10n.portsOpenAny),
              AppSegment(value: _Which.chosen, label: l10n.portsOpenChosen),
            ],
            value: _which,
            onChanged: (which) => setState(() => _which = which),
          ),
          if (_which == _Which.chosen) ...[
            SizedBox(height: spacing.md),
            AppTextField(
              header: l10n.portForwardingPorts,
              controller: _port,
              errorText: _error,
              monospace: true,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() => _error = null),
            ),
          ],
          SizedBox(height: spacing.md),
          AppChoiceTiles<ForwardedProtocol>(
            flush: true,
            choices: [
              for (final protocol in ForwardedProtocol.values)
                AppChoice(
                  value: protocol,
                  title: switch (protocol) {
                    ForwardedProtocol.tcp => l10n.portForwardingProtocolTcp,
                    ForwardedProtocol.udp => l10n.portForwardingProtocolUdp,
                    ForwardedProtocol.both => l10n.portForwardingProtocolBoth,
                  },
                ),
            ],
            value: _protocol,
            onChanged: (protocol) => setState(() => _protocol = protocol),
          ),
          SizedBox(height: spacing.md),
          AppTextField(
            header: l10n.portForwardingName,
            controller: _name,
            privacy: PrivacyCategory.names,
          ),
          SizedBox(height: spacing.sm),
          AppHint(title: l10n.portsOpenPoolHint(formatPortList(widget.pool))),
        ],
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(label: l10n.portsOpen, onPressed: _submit),
      ],
    );
  }

  void _submit() {
    final l10n = AppLocalizations.of(context);
    int? port;
    if (_which == _Which.chosen) {
      port = int.tryParse(_port.text);
      if (port == null || !widget.pool.any((range) => range.contains(port!))) {
        setState(() => _error = l10n.portsRefusedOutsidePool);
        return;
      }
    }
    Navigator.of(
      context,
    ).pop<_Request>((protocol: _protocol, port: port, name: _name.text.trim()));
  }
}
