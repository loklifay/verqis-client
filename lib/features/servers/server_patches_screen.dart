import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/install/server_patch.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/privacy_providers.dart';
import 'missing_server_screen.dart';
import 'patch_labels.dart';
import 'server_labels.dart';
import 'server_patch_write.dart';
import 'server_patches_providers.dart';
import 'servers_providers.dart';

class ServerPatchesScreen extends ConsumerWidget {
  const ServerPatchesScreen({required this.serverId, super.key});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final server = ref.watch(
      serversControllerProvider.select(
        (state) => state.value?.servers.withId(serverId),
      ),
    );

    if (server == null) {
      return MissingServerScreen(
        title: l10n.screenServerPatches,
        icon: AppIcons.install,
      );
    }

    if (server.credentials == null) {
      return AppScreen(
        title: l10n.screenServerPatches,
        child: AppBanner(
          kind: AppMessageKind.info,
          message: l10n.serverPatchesNeedAccess,
        ),
      );
    }

    final views = ref.watch(serverPatchesControllerProvider(serverId));

    return AppScreen(
      title: l10n.screenServerPatches,
      wide: true,
      child: switch (views) {
        AsyncData(:final value) when value.isEmpty => AppBanner(
          kind: AppMessageKind.info,
          message: l10n.serverPatchesNone,
        ),
        AsyncData(:final value) => AppSectionColumns(
          blocks: [
            _Stage(serverId: serverId, views: value),
            for (final view in value)
              _ContainerSection(
                server: server,
                view: view,
                busy: views.isLoading,
              ),
          ],
        ),
        // A retrying provider is `AsyncLoading` carrying the error.
        AsyncValue(hasError: true, :final error) => AppBanner(
          kind: AppMessageKind.error,
          message: error is AppFailure
              ? error.localized(l10n)
              : l10n.serverPatchStateUnknown,
          action: AppButton(
            label: l10n.commonRetry,
            variant: AppButtonVariant.text,
            onPressed: views.isLoading
                ? null
                : () =>
                      ref.invalidate(serverPatchesControllerProvider(serverId)),
          ),
        ),
        _ => const _Probing(),
      },
    );
  }
}

/// What the machine carries now, read across every container's probe.
class _Stage extends StatelessWidget {
  const _Stage({required this.serverId, required this.views});

  final String serverId;
  final List<ContainerPatchesView> views;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final rows = [
      for (final view in views)
        for (final patch in view.patches) (view: view, patch: patch),
    ];
    final applied = [
      for (final row in rows)
        if (row.view.stateOf(row.patch.id) == ServerPatchState.applied) row,
    ];
    final unread = rows.every(
      (row) => row.view.stateOf(row.patch.id) == ServerPatchState.unknown,
    );
    final unsure = rows.any(
      (row) => row.view.stateOf(row.patch.id) == ServerPatchState.unknown,
    );
    final mismatch = rows.any((row) => row.view.disagreesAbout(row.patch.id));
    final count = l10n.serverPatchesApplied(applied.length, rows.length);
    final (status, tone) = switch ((unread, unsure, mismatch)) {
      (true, _, _) => (l10n.serverPatchStateUnknown, AppStatusTone.warning),
      (false, _, true) => (
        '$count · ${l10n.serverPatchMismatch}',
        AppStatusTone.warning,
      ),
      (false, true, false) => (
        '$count · ${l10n.serverPatchesSomeUnread}',
        AppStatusTone.warning,
      ),
      _ => (
        count,
        applied.isEmpty ? AppStatusTone.neutral : AppStatusTone.good,
      ),
    };
    final wells = [
      for (final (:view, :patch) in applied)
        AppStageWell(
          icon: patchIcon(patch.id),
          title: patchTitle(patch.id, l10n),
          detail: switch (view.live[patch.id]) {
            final PatchLiveStatus status => patchLiveStatusText(status, l10n),
            null => patchDetail(patch.id, view.container, l10n),
          },
          detailPrivacy: patch.id == ServerPatchId.outboundAddress
              ? PrivacyCategory.addresses
              : null,
          tone: view.disagreesAbout(patch.id)
              ? AppStatusTone.warning
              : AppStatusTone.good,
          onTap: patch.control == PatchControl.withScreen
              ? () => context.push(_routeOf(serverId, view, patch.id))
              : null,
        ),
    ];

    return AppStage(
      title: l10n.serverPatchesStage,
      status: status,
      tone: tone,
      child: wells.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var index = 0; index < wells.length; index += 2) ...[
                  if (index > 0) SizedBox(height: spacing.sm),
                  AppEvenRow(children: wells.skip(index).take(2).toList()),
                ],
              ],
            ),
    );
  }
}

class _ContainerSection extends StatelessWidget {
  const _ContainerSection({
    required this.server,
    required this.view,
    required this.busy,
  });

  final Server server;
  final ContainerPatchesView view;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: entranceHeading(server, view.container, l10n),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (final patch in view.patches)
              _PatchRow(
                serverId: server.id,
                view: view,
                patch: patch,
                busy: busy,
              ),
          ],
        ),
      ),
    );
  }
}

String _routeOf(String serverId, ContainerPatchesView view, ServerPatchId id) {
  final route = switch (id) {
    ServerPatchId.portForwarding => AppRoutes.portForwarding,
    ServerPatchId.portRange => AppRoutes.portRange,
    ServerPatchId.outboundAddress => AppRoutes.outboundAddress,
    ServerPatchId.multihop => AppRoutes.multihop,
    ServerPatchId.managedRules => AppRoutes.managedRules,
    ServerPatchId.warpExit => AppRoutes.warpExit,
    ServerPatchId.exitBan => AppRoutes.exitBan,
    ServerPatchId.ipv6 ||
    ServerPatchId.isolation ||
    ServerPatchId.keyExpiry ||
    ServerPatchId.accessLimits ||
    ServerPatchId.pingQuiet ||
    ServerPatchId.antiscan ||
    ServerPatchId.innerNetwork ||
    ServerPatchId.journalCap ||
    ServerPatchId.connectionRate ||
    ServerPatchId.pqPsk ||
    ServerPatchId.probeResponder ||
    ServerPatchId.torOnion ||
    ServerPatchId.tunnelResponder ||
    ServerPatchId.bbr => AppRoutes.patches,
  };
  return '$route?id=$serverId&container=${view.container.containerName}';
}

class _PatchRow extends ConsumerWidget {
  const _PatchRow({
    required this.serverId,
    required this.view,
    required this.patch,
    required this.busy,
  });

  final String serverId;
  final ContainerPatchesView view;
  final ServerPatch patch;
  final bool busy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = view.stateOf(patch.id);
    final precheck = view.prechecks[patch.id];
    final blocked = precheck?.blocked;
    final applied = state == ServerPatchState.applied;
    final unusable = blocked != null && !applied;

    final subtitle = <String>[
      patchStateLabel(state, l10n),
      if (patchDetail(patch.id, view.container, l10n) case final String detail)
        detail,
      if (view.live[patch.id] case final PatchLiveStatus status)
        patchLiveStatusText(status, l10n),
      if (view.disagreesAbout(patch.id)) l10n.serverPatchMismatch,
      if (unusable) l10n.serverPatchUnavailable,
    ].join(' · ');
    final subtitlePrivacy = patch.id == ServerPatchId.outboundAddress
        ? PrivacyCategory.addresses
        : null;
    final reason = unusable
        ? PatchFailure(blocked, detail: precheck?.detail ?? '').localized(l10n)
        : null;
    Widget explained(String message, {Widget? trailing}) => _ExplainedRow(
      icon: patchIcon(patch.id),
      title: patchTitle(patch.id, l10n),
      subtitle: subtitle,
      subtitlePrivacy: subtitlePrivacy,
      reason: message,
      trailing: trailing,
    );

    return switch (patch.control) {
      PatchControl.elsewhere => explained(
        [?reason, l10n.serverPatchElsewhere].join('\n\n'),
      ),
      PatchControl.withContainer => explained(
        [?reason, l10n.serverPatchWithContainer].join('\n\n'),
      ),
      _ when reason != null => explained(
        reason,
        trailing: patch.control == PatchControl.toggle
            ? AppSwitch(value: applied, onChanged: null, label: null)
            : null,
      ),
      PatchControl.withScreen => AppNavigationTile(
        title: patchTitle(patch.id, l10n),
        subtitle: subtitle,
        subtitlePrivacy: subtitlePrivacy,
        icon: patchIcon(patch.id),
        onTap: () => context.push(_routeOf(serverId, view, patch.id)),
      ),
      PatchControl.toggle => AppSwitchTile(
        icon: patchIcon(patch.id),
        title: patchTitle(patch.id, l10n),
        subtitle: subtitle,
        value: applied,
        onChanged: busy
            ? null
            : (wanted) => _toggle(context, l10n, wanted: wanted),
      ),
    };
  }

  /// The switch is its own way back, so only the warnings a patch carries ask
  /// for consent first.
  Future<void> _toggle(
    BuildContext context,
    AppLocalizations l10n, {
    required bool wanted,
  }) async {
    final scope = ProviderScope.containerOf(context, listen: false);
    final container = view.container.containerName;

    if (wanted && !await _confirm(context, l10n)) return;

    final written = await writeServerPatches(
      scope,
      l10n,
      serverId,
      working: wanted ? l10n.serverPatchApplying : l10n.serverPatchRemoving,
      write: (patches) => wanted
          ? patches.apply(container, patch)
          : patches.remove(container, patch),
    );
    if (!written) return;
    scope
        .read(toastQueueProvider.notifier)
        .success(wanted ? l10n.serverPatchApplied : l10n.serverPatchRemoved);
  }

  Future<bool> _confirm(BuildContext context, AppLocalizations l10n) async {
    final precheck = view.prechecks[patch.id];
    // A server whose access table this build never touched has a count, no names.
    final named = [
      for (final name in precheck?.affected ?? const <String>[])
        if (name.isNotEmpty) name,
    ];
    final lines = <String>[
      if (patchWarning(patch.id, l10n) case final String warning) warning,
      for (final notice in precheck?.notices ?? const <PatchNotice>{})
        patchNoticeText(notice, precheck?.detail ?? '', l10n),
      if (named.isNotEmpty) l10n.serverPatchAffectedAccesses(named.join(', ')),
    ];
    if (lines.isEmpty) return true;

    final confirmed = await showAppConfirm(
      context: context,
      title: patchTitle(patch.id, l10n),
      message: lines.join('\n\n'),
      icon: AppIcons.serverPatches,
      confirmLabel: l10n.serverPatchApply,
    );
    return confirmed;
  }
}

/// A row that offers nothing here: a tap unfolds why, or where it is
/// switched, under it, and a screen reader hears it with the row.
class _ExplainedRow extends StatefulWidget {
  const _ExplainedRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.subtitlePrivacy,
    required this.reason,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final PrivacyCategory? subtitlePrivacy;
  final String reason;
  final Widget? trailing;

  @override
  State<_ExplainedRow> createState() => _ExplainedRowState();
}

class _ExplainedRowState extends State<_ExplainedRow> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            expanded: _open,
            child: AppListTile(
              icon: widget.icon,
              title: widget.title,
              subtitle: widget.subtitle,
              subtitlePrivacy: widget.subtitlePrivacy,
              trailing: widget.trailing,
              onTap: () => setState(() => _open = !_open),
            ),
          ),
          AppReveal(
            child: _open
                ? Padding(
                    padding: EdgeInsetsDirectional.only(
                      start: spacing.md,
                      end: spacing.md,
                      bottom: spacing.sm,
                    ),
                    child: AppHint(title: widget.reason),
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

class _Probing extends StatelessWidget {
  const _Probing();

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(vertical: context.spacing.xl),
    child: AppBusy(
      label: AppLocalizations.of(context).serverPatchStateChecking,
    ),
  );
}
