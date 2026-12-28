import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/install/patches/outbound_address_patch.dart';
import '../../data/install/patches/warp_exit_patch.dart';
import '../../data/traffic/service_availability.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import 'missing_server_screen.dart';
import 'patch_labels.dart';
import 'server_labels.dart';
import 'server_patch_write.dart';
import 'server_patches_providers.dart';
import 'service_availability_providers.dart';
import 'service_mark_view.dart';
import 'servers_providers.dart';

/// The chosen services are the patch: choosing none removes it.
class WarpExitScreen extends ConsumerStatefulWidget {
  const WarpExitScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  ConsumerState<WarpExitScreen> createState() => _WarpExitScreenState();
}

class _WarpExitScreenState extends ConsumerState<WarpExitScreen> {
  /// What the availability check refused from this container's exit, when a
  /// check is still at hand. None otherwise, since asking would log in.
  late final Set<CheckedService> _refused = _refusedByCheck();

  late Set<CheckedService> _chosen = switch (WarpExitPatch.servicesOf(
    _container()?.settingsOfPatch(ServerPatchId.warpExit) ?? const {},
  )) {
    final stored when stored.isNotEmpty => stored,
    _ => _refused,
  };

  /// The services being written. Empty while the patch is being removed.
  Set<CheckedService>? _writing;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final opened = ref.watch(
      tunnelContainerProvider(widget.serverId, widget.containerName),
    );
    if (opened == null) {
      return MissingServerScreen(
        title: l10n.patchWarpExitTitle,
        icon: AppIcons.iconNetwork,
      );
    }
    final applied = opened.container.hasPatch(ServerPatchId.warpExit);
    final xray = opened.container.container == DockerContainer.xray;
    final patches = ref.watch(serverPatchesControllerProvider(widget.serverId));
    final writing = _writing;
    final busy = patches.isLoading || writing != null;
    final live = patches.value
        ?.where((view) => view.container.containerName == widget.containerName)
        .firstOrNull
        ?.live[ServerPatchId.warpExit];
    final removeMessage = xray
        ? l10n.warpExitRemoveMessage
        : l10n.warpExitRemoveMessageTunnel;

    return AppScreen(
      title: l10n.patchWarpExitTitle,
      subtitle: entranceSubtitle(opened.server, opened.container, l10n),
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _WarpStage(
                services: applied
                    ? WarpExitPatch.servicesOf(
                        opened.container.settingsOfPatch(
                          ServerPatchId.warpExit,
                        ),
                      )
                    : const {},
                live: live,
                reading: patches.isLoading,
              ),
              SizedBox(height: context.spacing.sm),
              AppHint(title: l10n.warpExitHintTitle, text: l10n.warpExitHint),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSection(
                label: l10n.warpExitServices,
                footnote: AppHint(
                  title: xray ? l10n.warpExitLimits : l10n.warpExitLimitsTunnel,
                ),
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final service in CheckedService.values)
                        AppCheckboxTile(
                          title: serviceName(l10n, service),
                          subtitle: _refused.contains(service)
                              ? l10n.warpExitRefused
                              : null,
                          value: _chosen.contains(service),
                          onChanged: busy
                              ? null
                              : (checked) => setState(
                                  () => _chosen = checked
                                      ? {..._chosen, service}
                                      : (Set.of(_chosen)..remove(service)),
                                ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: context.spacing.lg),
              AppButton(
                label: l10n.commonApply,
                icon: AppIcons.check,
                expand: true,
                loading: writing != null && writing.isNotEmpty,
                onPressed: busy || _chosen.isEmpty
                    ? null
                    : () =>
                          unawaited(_apply(l10n, applied: applied, xray: xray)),
              ),
              if (applied) ...[
                SizedBox(height: context.spacing.sm),
                AppHoldButton(
                  label: l10n.warpExitRemove,
                  icon: AppIcons.delete,
                  confirmMessage: removeMessage,
                  loading: writing != null && writing.isEmpty,
                  onConfirmed: busy
                      ? null
                      : () => unawaited(_write(l10n, const {})),
                ),
                SizedBox(height: context.spacing.sm),
                AppHint(title: removeMessage),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// The first write registers an account with Cloudflare on the server, so it
  /// needs consent.
  Future<void> _apply(
    AppLocalizations l10n, {
    required bool applied,
    required bool xray,
  }) async {
    if (!applied) {
      final confirmed = await showAppConfirm(
        context: context,
        title: l10n.patchWarpExitTitle,
        message: xray
            ? l10n.patchWarpExitWarning
            : l10n.patchWarpExitWarningTunnel,
        icon: AppIcons.warpExit,
        confirmLabel: l10n.commonApply,
      );
      if (!confirmed || !mounted) return;
    }
    await _write(l10n, _chosen);
  }

  Future<void> _write(
    AppLocalizations l10n,
    Set<CheckedService> services,
  ) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    setState(() => _writing = services);
    final written = await writeServerPatches(
      scope,
      l10n,
      widget.serverId,
      working: services.isEmpty ? l10n.warpExitRemoving : l10n.warpExitApplying,
      write: (patches) =>
          patches.setWarpServices(widget.containerName, services),
    );
    if (mounted) setState(() => _writing = null);
    if (!written) return;
    scope
        .read(toastQueueProvider.notifier)
        .success(
          services.isEmpty ? l10n.serverPatchRemoved : l10n.warpExitSaved,
        );
  }

  Set<CheckedService> _refusedByCheck() {
    final check = serviceAvailabilityProvider(widget.serverId);
    if (!ref.read(check.exists)) return const {};
    final exits = switch (ref.read(check).value) {
      ServicesAnswered(:final exits) => exits,
      _ => const <ExitAnswers>[],
    };
    final pinned = OutboundAddressPatch.addressOf(
      _container()?.settingsOfPatch(ServerPatchId.outboundAddress) ?? const {},
    );
    final exit =
        exits
            .where((exit) => pinned != null && exit.source == pinned)
            .firstOrNull ??
        exits.where((exit) => exit.route == ExitRoute.machine).firstOrNull;
    return {
      for (final answer in exit?.answers ?? const <ServiceAnswer>[])
        if (answer.reach == ServiceReach.unsupported) answer.service,
    };
  }

  ContainerConfig? _container() => ref
      .read(tunnelContainerProvider(widget.serverId, widget.containerName))
      ?.container;
}

/// What leaves through WARP now and whether the exit answered when the server
/// was last asked. The screen asks nothing of its own.
class _WarpStage extends StatelessWidget {
  const _WarpStage({
    required this.services,
    required this.live,
    required this.reading,
  });

  /// Empty while the patch is off.
  final Set<CheckedService> services;
  final PatchLiveStatus? live;
  final bool reading;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final on = services.isNotEmpty;
    final (status, tone) = switch ((on, live)) {
      (false, _) => (l10n.warpExitOff, AppStatusTone.neutral),
      (true, _) when reading => (l10n.warpExitOn, AppStatusTone.neutral),
      (true, final WarpTrace trace) => (
        patchLiveStatusText(trace, l10n),
        trace.answered ? AppStatusTone.good : AppStatusTone.warning,
      ),
      (true, _) => (l10n.warpExitOn, AppStatusTone.neutral),
    };

    return AppStage(
      title: l10n.warpExitStageTitle,
      status: status,
      tone: tone,
      child: on
          ? AppStageWell(
              icon: AppIcons.iconNetwork,
              title: [
                for (final service in CheckedService.values)
                  if (services.contains(service)) serviceName(l10n, service),
              ].join(', '),
              detail: l10n.serviceAvailabilityWarpExit,
            )
          : null,
    );
  }
}
