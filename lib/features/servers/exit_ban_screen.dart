import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/install/exit_ban.dart';
import '../../data/install/server_patch.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/exit_ban.dart';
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
import 'servers_providers.dart';

/// The chosen bans are the patch: choosing none removes it.
class ExitBanScreen extends ConsumerStatefulWidget {
  const ExitBanScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  ConsumerState<ExitBanScreen> createState() => _ExitBanScreenState();
}

class _ExitBanScreenState extends ConsumerState<ExitBanScreen> {
  late Set<ExitBan> _chosen = decodeExitBans(
    ref
            .read(
              tunnelContainerProvider(widget.serverId, widget.containerName),
            )
            ?.container
            .settingsOfPatch(ServerPatchId.exitBan) ??
        const {},
  );

  /// The bans being written. Empty while the patch is being removed.
  Set<ExitBan>? _writing;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final opened = ref.watch(
      tunnelContainerProvider(widget.serverId, widget.containerName),
    );
    if (opened == null) {
      return MissingServerScreen(
        title: l10n.patchExitBanTitle,
        icon: AppIcons.exitBan,
      );
    }
    final applied = opened.container.hasPatch(ServerPatchId.exitBan);
    final xray = opened.container.container == DockerContainer.xray;
    final writing = _writing;
    final busy =
        ref.watch(serverPatchesControllerProvider(widget.serverId)).isLoading ||
        writing != null;

    return AppScreen(
      title: l10n.patchExitBanTitle,
      subtitle: entranceSubtitle(opened.server, opened.container, l10n),
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppStage(
                title: l10n.patchExitBanTitle,
                status: patchStateLabel(
                  applied ? ServerPatchState.applied : ServerPatchState.absent,
                  l10n,
                ),
                tone: applied ? AppStatusTone.good : AppStatusTone.neutral,
              ),
              SizedBox(height: context.spacing.sm),
              AppHint(title: l10n.exitBanHintTitle, text: l10n.exitBanHint),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSection(
                label: l10n.exitBanWhat,
                footnote: xray ? null : AppHint(title: l10n.exitBanQuic),
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final ban in ExitBan.values)
                        AppCheckboxTile(
                          title: exitBanLabel(ban, l10n),
                          subtitle: _messageOf(ban, l10n),
                          value: _chosen.contains(ban),
                          onChanged: busy
                              ? null
                              : (checked) => setState(
                                  () => _chosen = checked
                                      ? {..._chosen, ban}
                                      : (Set.of(_chosen)..remove(ban)),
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
                    : () => unawaited(_apply(l10n, xray: xray)),
              ),
              if (applied) ...[
                SizedBox(height: context.spacing.sm),
                AppHoldButton(
                  label: l10n.exitBanRemove,
                  icon: AppIcons.delete,
                  confirmMessage: l10n.exitBanRemoveMessage,
                  loading: writing != null && writing.isEmpty,
                  onConfirmed: busy
                      ? null
                      : () => unawaited(_write(l10n, const {})),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// XRay restarts to read its config, which drops every session on it.
  Future<void> _apply(AppLocalizations l10n, {required bool xray}) async {
    if (xray) {
      final confirmed = await showAppConfirm(
        context: context,
        title: l10n.patchExitBanTitle,
        message: patchNoticeText(PatchNotice.containerRestart, '', l10n),
        icon: AppIcons.exitBan,
        confirmLabel: l10n.commonApply,
      );
      if (!confirmed || !mounted) return;
    }
    await _write(l10n, _chosen);
  }

  Future<void> _write(AppLocalizations l10n, Set<ExitBan> bans) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    setState(() => _writing = bans);
    final written = await writeServerPatches(
      scope,
      l10n,
      widget.serverId,
      working: bans.isEmpty
          ? l10n.serverPatchRemoving
          : l10n.serverPatchApplying,
      write: (patches) => patches.setExitBans(widget.containerName, bans),
    );
    if (mounted) setState(() => _writing = null);
    if (!written) return;
    scope
        .read(toastQueueProvider.notifier)
        .success(
          bans.isEmpty ? l10n.serverPatchRemoved : l10n.serverPatchApplied,
        );
  }
}

String _messageOf(ExitBan ban, AppLocalizations l10n) => switch (ban) {
  ExitBan.mail => l10n.exitBanMailMessage,
  ExitBan.vk => l10n.exitBanVkMessage,
  ExitBan.russia => l10n.exitBanRussiaMessage,
};
