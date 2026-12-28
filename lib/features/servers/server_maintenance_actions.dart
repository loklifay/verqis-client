import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/install/server_packages.dart';
import '../../data/ssh/container_runtime.dart';
import '../../data/ssh/host_checks.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/message_kind.dart';
import 'packages_update_dialog.dart';
import 'server_maintenance_providers.dart';

/// A hold on the machine. Only one with [details] says under it what it does.
class ServerHeldAction extends StatelessWidget {
  const ServerHeldAction({
    required this.label,
    required this.icon,
    required this.confirmTitle,
    required this.consequence,
    required this.loading,
    required this.onConfirmed,
    this.details,
    this.tone,
    super.key,
  });

  final String label;
  final IconData icon;
  final String confirmTitle;
  final String consequence;
  final String? details;
  final Color? tone;
  final bool loading;
  final VoidCallback? onConfirmed;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      AppHoldButton(
        label: label,
        icon: icon,
        tone: tone,
        confirmTitle: confirmTitle,
        confirmMessage: consequence,
        loading: loading,
        onConfirmed: onConfirmed,
      ),
      if (details case final details?) ...[
        SizedBox(height: context.spacing.xs),
        AppHint(title: consequence, text: details),
      ],
    ],
  );
}

/// True once the machine took the command.
Future<bool> rebootServer(
  WidgetRef ref,
  AppLocalizations l10n,
  Server server,
) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  final result = await ref
      .read(serverMaintenanceControllerProvider.notifier)
      .reboot(server);
  switch (result) {
    case Success():
      toasts.success(l10n.serverRebootStarted);
      return true;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return false;
  }
}

ServerHeldAction rebootAction({
  required AppLocalizations l10n,
  required bool loading,
  required VoidCallback? onConfirmed,
}) => ServerHeldAction(
  label: l10n.serverReboot,
  icon: AppIcons.reconnect,
  confirmTitle: l10n.serverRebootTitle,
  consequence: l10n.serverRebootMessage,
  loading: loading,
  onConfirmed: onConfirmed,
);

enum _Work { tuning, packages, reboot }

/// Kernel tuning and the package update. A reboot the update asks for is
/// offered under them until it is done or the screen is left.
class ServerMaintenanceSection extends ConsumerStatefulWidget {
  const ServerMaintenanceSection({required this.server, super.key});

  final Server server;

  @override
  ConsumerState<ServerMaintenanceSection> createState() =>
      _ServerMaintenanceSectionState();
}

class _ServerMaintenanceSectionState
    extends ConsumerState<ServerMaintenanceSection> {
  _Work? _work;
  RebootNeed? _rebootNeed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final server = widget.server;
    final working = ref.watch(serverMaintenanceControllerProvider).isLoading;
    final host = ref.watch(serverHostControllerProvider)[server.id];

    final reboot = switch (_rebootNeed) {
      RebootNeed.required => l10n.serverPackagesRebootRequired,
      RebootNeed.unknown => l10n.serverPackagesRebootMaybe,
      RebootNeed.notRequired || null => null,
    };

    final actions = <Widget>[
      if (host?.system != HostSystem.freeBsd)
        ServerHeldAction(
          loading: working && _work == _Work.tuning,
          onConfirmed: working ? null : () => unawaited(_run(_Work.tuning)),
          label: l10n.serverHostTuning,
          icon: AppIcons.settings,
          tone: context.colors.warning,
          confirmTitle: l10n.serverHostTuningTitle,
          consequence: l10n.serverHostTuningMessage,
          details: l10n.serverHostTuningConfirm,
        ),
      if (host?.kind != HostKind.nixos)
        ServerHeldAction(
          loading: working && _work == _Work.packages,
          onConfirmed: working ? null : () => unawaited(_run(_Work.packages)),
          label: l10n.serverUpdatePackages,
          icon: AppIcons.update,
          tone: context.colors.warning,
          confirmTitle: l10n.serverUpdatePackagesTitle,
          consequence: l10n.serverUpdatePackagesConfirm,
        ),
    ];
    if (actions.isEmpty) return const SizedBox.shrink();

    return AppSection(
      label: l10n.hostStatusMaintenance,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, action) in actions.indexed) ...[
              if (index > 0) SizedBox(height: spacing.md),
              action,
            ],
            AppReveal(
              child: reboot == null
                  ? null
                  : Padding(
                      padding: EdgeInsets.only(top: spacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppBanner(
                            kind: AppMessageKind.warning,
                            title: l10n.serverPackagesRebootTitle,
                            message: reboot,
                          ),
                          SizedBox(height: spacing.sm),
                          rebootAction(
                            l10n: l10n,
                            loading: working && _work == _Work.reboot,
                            onConfirmed: working
                                ? null
                                : () => unawaited(_run(_Work.reboot)),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _run(_Work work) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _work = work);
    try {
      switch (work) {
        case _Work.tuning:
          await _applyTuning(l10n);
        case _Work.packages:
          await _updatePackages(l10n);
        case _Work.reboot:
          if (await rebootServer(ref, l10n, widget.server) && mounted) {
            setState(() => _rebootNeed = null);
          }
      }
    } finally {
      if (mounted) setState(() => _work = null);
    }
  }

  Future<void> _applyTuning(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(serverMaintenanceControllerProvider.notifier)
        .applyTuning(widget.server);
    switch (result) {
      case Success(value: true):
        toasts.success(l10n.serverHostTuningDone);
      case Success(value: false):
        toasts.warning(l10n.serverHostTuningPartial);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  Future<void> _updatePackages(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final need = await showPackagesUpdate(context, widget.server);
    if (need == null || !mounted) return;
    if (need == RebootNeed.notRequired) {
      toasts.success(l10n.serverPackagesUpdated);
      return;
    }
    setState(() => _rebootNeed = need);
  }
}
