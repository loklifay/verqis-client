import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/routes.dart';
import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/settings/profile_draft.dart';
import '../../data/traffic/control_routes.dart';
import '../../data/traffic/program_path.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_change.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../home/live_wait_labels.dart';
import '../icons/chosen_icon_view.dart';
import '../servers/server_labels.dart';
import '../traffic/apps_providers.dart';
import '../traffic/control_labels.dart';
import '../traffic/rule_labels.dart';
import '../traffic/traffic_providers.dart';
import 'privacy_providers.dart';
import 'profile_draft_changes.dart';
import 'profile_draft_providers.dart';
import 'settings_profiles_providers.dart';
import 'settings_providers.dart';

/// The draft of one profile before it is applied.
class ProfileDraftScreen extends ConsumerWidget {
  const ProfileDraftScreen({required this.profileId, super.key});

  final String profileId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final view = ref.watch(profileDraftProvider(profileId));
    if (view == null) {
      return AppScreen(
        title: l10n.profileDraftTitle,
        child: AppEmptyState(
          icon: AppIcons.rename,
          title: l10n.profileDraftEmpty,
        ),
      );
    }
    final (:stored, :draft) = view;
    final applying = ref.watch(profileDraftApplyingProvider(profileId));
    final conflicts = draft.conflictsWith(stored);
    final spacing = context.spacing;
    final untouched = [
      for (final section in ProfileSection.values)
        if (!draft.touched.contains(section)) section,
    ];
    return AppScreen(
      title: l10n.profileDraftTitle,
      bottom: _Answers(
        profileId: profileId,
        draft: draft,
        applying: applying,
        settled: conflicts.isEmpty,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Stage(stored: stored, draft: draft, applying: applying),
          _Controls(profileId: profileId),
          for (final section in ProfileSection.values)
            if (draft.touched.contains(section)) ...[
              SizedBox(height: spacing.lg),
              _Section(
                section: section,
                stored: stored,
                draft: draft,
                conflict: conflicts.contains(section),
                editable: !applying.busy,
              ),
            ],
          if (untouched.isNotEmpty) ...[
            SizedBox(height: spacing.lg),
            AppSection(
              label: l10n.profileDraftUntouched,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final section in untouched)
                      AppNavigationTile(
                        icon: _iconOf(section),
                        title: _titleOf(section, l10n),
                        onTap: () => _open(context, ref, profileId, section),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

void _open(
  BuildContext context,
  WidgetRef ref,
  String profileId,
  ProfileSection section,
) {
  ref.read(editedProfileIdProvider.notifier).edit(profileId);
  unawaited(context.push<void>(_routeOf(section)));
}

String _routeOf(ProfileSection section) => switch (section) {
  ProfileSection.rules => AppRoutes.siteSplitTunneling,
  ProfileSection.apps => AppRoutes.appSplitTunneling,
  ProfileSection.dns => AppRoutes.dns,
  ProfileSection.network => SettingLink.connectionMtu.location,
};

IconData _iconOf(ProfileSection section) => switch (section) {
  ProfileSection.rules => AppIcons.site,
  ProfileSection.apps => AppIcons.appSplit,
  ProfileSection.dns => AppIcons.dns,
  ProfileSection.network => AppIcons.connection,
};

String _titleOf(ProfileSection section, AppLocalizations l10n) =>
    switch (section) {
      ProfileSection.rules => l10n.screenSiteSplit,
      ProfileSection.apps => l10n.screenAppSplit,
      ProfileSection.dns => l10n.screenDns,
      ProfileSection.network =>
        '${l10n.connectionIpv6Title} · ${l10n.connectionMtuHeader}',
    };

class _Stage extends ConsumerWidget {
  const _Stage({
    required this.stored,
    required this.draft,
    required this.applying,
  });

  static const int _named = 3;

  final SettingsProfile stored;
  final ProfileDraft draft;
  final DraftApplying applying;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final servers = ref.watch(profileServersProvider(stored.id));
    final carries = ref.watch(profileCarriesSessionProvider(stored.id));
    final more = servers.length - _named;
    String nameOf(Server server) {
      final title = serverTitle(server, l10n);
      return switch (ref.serverNamePrivacyOf(server)) {
        final category? => PrivateText.textOf(ref, title, category),
        null => title,
      };
    }

    return AppStage(
      title: PrivateText.textOf(ref, stored.name, settingsProfileNamePrivacy),
      status: draft.isEmpty
          ? l10n.profileDraftEmpty
          : l10n.profileDraftChanged(draft.touched.length),
      tone: draft.isEmpty ? AppStatusTone.neutral : AppStatusTone.warning,
      trailing: ChosenIconView(
        icon: stored.icon,
        fallback: const SymbolIcon(IconSymbol.server),
        size: AppIconSize.lg,
      ),
      child: AppEvenRow(
        children: [
          AppStageWell(
            icon: AppIcons.server,
            title: servers.isEmpty
                ? l10n.profileDraftNoServers
                : [
                    for (final server in servers.take(_named)) nameOf(server),
                    if (more > 0) l10n.profileDraftMore(more),
                  ].join(', '),
            detail: servers.isEmpty ? null : l10n.settingsProfileServers,
          ),
          if (applying.refused)
            AppStageWell(
              icon: AppIcons.reconnect,
              title: l10n.profileDraftNeedsReconnect,
              detail: switch (applying.waitsFor) {
                final wait? => liveWaitLabel(wait, l10n),
                null => null,
              },
              tone: AppStatusTone.warning,
            )
          else if (carries)
            AppStageWell(
              icon: AppIcons.reconnect,
              title: l10n.profileDraftSessionRunning,
              detail: l10n.profileDraftSessionNote,
            )
          else
            AppStageWell(
              icon: AppIcons.check,
              title: l10n.profileDraftSessionApart,
            ),
        ],
      ),
    );
  }
}

class _Section extends ConsumerWidget {
  const _Section({
    required this.section,
    required this.stored,
    required this.draft,
    required this.conflict,
    required this.editable,
  });

  final ProfileSection section;
  final SettingsProfile stored;
  final ProfileDraft draft;

  /// Stored by somebody else since the draft took it.
  final bool conflict;
  final bool editable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final names = section == ProfileSection.apps
        ? ref.watch(installedNamesProvider)
        : const <String, String>{};
    final changes = draftChangesOf(
      section,
      stored: stored,
      edited: draft.edited,
      standard: (
        policy:
            ref.watch(trafficPolicyControllerProvider).value?.session ??
            const SessionPolicy(),
        network: ref.watch(standardSessionNetworkProvider),
      ),
      onDesktop: ref.watch(onDesktopHostProvider),
      appName: (app) => names[programKey(app)] ?? programFolderName(app),
      dpiBypass: ref.watch(dpiBypassEnabledControllerProvider),
      l10n: l10n,
    );
    void settle({required bool keepDraft}) => ref
        .read(profileDraftsProvider.notifier)
        .settle(stored.id, section, keepDraft: keepDraft);

    return AppSection(
      label: _titleOf(section, l10n),
      action: AppButton(
        label: l10n.profileDraftEdit,
        variant: AppButtonVariant.text,
        onPressed: editable
            ? () => _open(context, ref, stored.id, section)
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: spacing.sm,
        children: [
          if (conflict) ...[
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.profileDraftConflict,
            ),
            AppEvenRow(
              children: [
                AppButton(
                  label: l10n.profileDraftKeepStored,
                  variant: AppButtonVariant.tonal,
                  expand: true,
                  onPressed: editable ? () => settle(keepDraft: false) : null,
                ),
                AppButton(
                  label: l10n.profileDraftKeepDraft,
                  variant: AppButtonVariant.tonal,
                  expand: true,
                  onPressed: editable ? () => settle(keepDraft: true) : null,
                ),
              ],
            ),
          ],
          AppCard(
            padding: EdgeInsets.all(spacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: spacing.sm,
              children: [
                for (final (:was, :now, :privacy) in changes)
                  AppChange(was: was, now: now, privacy: privacy),
              ],
            ),
          ),
          if (section == ProfileSection.apps &&
              !ref.watch(onDesktopHostProvider))
            _MovedApps(profileId: stored.id),
        ],
      ),
    );
  }
}

/// Warns of the control names the draft turns. Applying stays free.
class _Controls extends ConsumerWidget {
  const _Controls({required this.profileId});

  final String profileId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final checks = ref.watch(profileDraftControlsProvider(profileId));
    if (checks.hasError) {
      return Padding(
        padding: EdgeInsets.only(top: spacing.lg),
        child: AppBanner(
          kind: AppMessageKind.info,
          message: l10n.profileDraftControlsFailed,
        ),
      );
    }
    final found = checks.value ?? const <ControlCheck>[];
    final policies = ref.watch(profileDraftPoliciesProvider(profileId));
    if (found.isEmpty || policies == null) return const SizedBox.shrink();
    final turned = found.where((check) => check.turned).toList();
    final lost = found.where((check) => check.lost).toList();

    return Padding(
      padding: EdgeInsets.only(top: spacing.lg),
      child: AppSection(
        label: l10n.screenControlNames,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: spacing.sm,
          children: [
            for (final (kind, title, group) in [
              (
                AppMessageKind.warning,
                l10n.profileDraftControls(turned.length),
                turned,
              ),
              (
                AppMessageKind.info,
                l10n.profileDraftControlsUnsettled(lost.length),
                lost,
              ),
            ])
              if (group.isNotEmpty) ...[
                AppBanner(kind: kind, message: title),
                AppCard(
                  padding: EdgeInsets.all(spacing.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: spacing.sm,
                    children: [
                      for (final check in group)
                        AppChange(
                          was: _line(
                            check,
                            check.before,
                            policies.before,
                            l10n,
                          ),
                          now: _line(check, check.after, policies.after, l10n),
                          privacy: PrivacyCategory.rules,
                        ),
                    ],
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }

  static String _line(
    ControlCheck check,
    ControlVerdict verdict,
    TrafficPolicy policy,
    AppLocalizations l10n,
  ) =>
      '${favoriteLabel(check.stray ?? check.name)} · '
      '${controlDecision(verdict, policy, l10n)}';
}

class _MovedApps extends ConsumerWidget {
  const _MovedApps({required this.profileId});

  final String profileId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final moved = ref.watch(profileDraftAppsProvider(profileId));
    if (moved.isEmpty) return const SizedBox.shrink();
    final title = l10n.profileDraftAppsMove(moved.length);
    return AppCard(
      padding: EdgeInsets.zero,
      child: AppNavigationTile(
        icon: AppIcons.appSplit,
        title: title,
        subtitle: l10n.profileDraftAppsForecast,
        onTap: () => unawaited(
          showAppSheet<void>(
            context: context,
            title: title,
            scrolls: false,
            builder: (context) => _MovedAppsList(profileId: profileId),
          ),
        ),
      ),
    );
  }
}

class _MovedAppsList extends ConsumerWidget {
  const _MovedAppsList({required this.profileId});

  final String profileId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final moved = ref.watch(profileDraftAppsProvider(profileId));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
          child: AppHint(title: l10n.profileDraftAppsForecast),
        ),
        Flexible(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: moved.length,
            itemBuilder: (context, index) {
              final (:app, :now) = moved[index];
              return AppListTile(
                title: app.label,
                titlePrivacy: PrivacyCategory.rules,
                subtitle: [
                  ruleDirectionLabel(now, l10n),
                  l10n.providerRulesWas(
                    ruleDirectionLabel(
                      now == RuleDirection.tunnel
                          ? RuleDirection.bypass
                          : RuleDirection.tunnel,
                      l10n,
                    ),
                  ),
                ].join(' · '),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// The two answers at the foot, and after the session's refusal the two ways
/// to keep the edits. Going back keeps the draft.
class _Answers extends ConsumerWidget {
  const _Answers({
    required this.profileId,
    required this.draft,
    required this.applying,
    required this.settled,
  });

  final String profileId;
  final ProfileDraft draft;
  final DraftApplying applying;
  final bool settled;

  Future<void> _discard(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    final drafts = ref.read(profileDraftsProvider.notifier);
    final agreed =
        draft.isEmpty ||
        await showAppConfirm(
          context: context,
          title: l10n.profileDraftDiscardTitle,
          message: l10n.profileDraftDiscardMessage,
          confirmLabel: l10n.commonReset,
          danger: true,
        );
    if (!agreed) return;
    drafts.discard(profileId);
    if (navigator.mounted) await navigator.maybePop();
  }

  /// Read before the wait: these buttons go with the draft. The screen stays
  /// under another one, or while edits made meanwhile are left in the draft.
  Future<void> Function() _closing(BuildContext context) {
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    return () async {
      if (navigator.mounted &&
          (route?.isCurrent ?? false) &&
          container.read(profileDraftProvider(profileId)) == null) {
        await navigator.maybePop();
      }
    };
  }

  Future<void> _apply(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    final close = _closing(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final answer = await ref
        .read(profileDraftApplyingProvider(profileId).notifier)
        .apply();
    switch (answer) {
      case Success(value: DraftOutcome.applied):
        toasts.success(l10n.profileDraftApplied);
        await close();
      case Success(value: DraftOutcome.takenNotStored):
        toasts.warning(l10n.profileDraftNotStored);
      case Success(value: DraftOutcome.refused):
        break;
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  Future<void> _store(
    BuildContext context,
    WidgetRef ref, {
    required bool reconnect,
  }) async {
    final l10n = AppLocalizations.of(context);
    final close = _closing(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final stored = await ref
        .read(profileDraftApplyingProvider(profileId).notifier)
        .store(reconnect: reconnect);
    if (stored case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return;
    }
    await close();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final DraftApplying(:busy, :refused) = applying;
    final ready = !busy && settled && !draft.isEmpty;
    return Padding(
      padding: EdgeInsets.all(context.spacing.lg),
      child: AppEvenRow(
        // The longer pair stacks on a phone rather than being cut short.
        minChildWidth: refused ? 240 : AppEvenRow.defaultMinChildWidth,
        children: refused
            ? [
                AppButton(
                  label: l10n.ruleDraftSaveForReconnect,
                  variant: AppButtonVariant.tonal,
                  expand: true,
                  onPressed: ready
                      ? () => unawaited(_store(context, ref, reconnect: false))
                      : null,
                ),
                AppButton(
                  label: l10n.commonReconnect,
                  expand: true,
                  onPressed: ready
                      ? () => unawaited(_store(context, ref, reconnect: true))
                      : null,
                ),
              ]
            : [
                AppButton(
                  label: l10n.commonReset,
                  variant: AppButtonVariant.tonal,
                  expand: true,
                  onPressed: busy
                      ? null
                      : () => unawaited(_discard(context, ref)),
                ),
                AppButton(
                  label: l10n.commonApply,
                  expand: true,
                  loading: busy,
                  onPressed: ready
                      ? () => unawaited(_apply(context, ref))
                      : null,
                ),
              ],
      ),
    );
  }
}
