import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/platform/system_channel.dart';
import '../../data/traffic/app_way.dart';
import '../../data/traffic/program_path.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../icons/chosen_icon_view.dart';
import '../settings/settings_profiles_providers.dart';
import 'apps_providers.dart';
import 'installed_app_icon.dart';
import 'split_driver_providers.dart';
import 'traffic_providers.dart';

/// The apps picked out for [AppWayScreen].
typedef AppWayPick = ({Set<String> apps});

/// One way for the picked apps in several profiles: each says what its own
/// list would become, and nothing is written until it is applied. Pops with
/// true once it is.
class AppWayScreen extends ConsumerStatefulWidget {
  const AppWayScreen({required this.apps, super.key});

  final Set<String> apps;

  @override
  ConsumerState<AppWayScreen> createState() => _AppWayScreenState();
}

/// The standard settings or a profile as a row. A null [change] means the
/// profile takes its apps from the standard settings. [name] is covered
/// already where profile names are.
typedef _Row = ({
  SettingsTarget target,
  String name,
  ChosenIcon? icon,
  AppWayChange? change,
  String? subtitle,
});

class _AppWayScreenState extends ConsumerState<AppWayScreen> {
  AppWay _way = AppWay.tunnel;
  final Set<SettingsTarget> _picked = {};

  /// What was shown when the edit began: the rows would otherwise turn to
  /// «already so» under the finger while it is stored.
  List<_Row>? _applied;

  Future<void> _apply(AppWayEdit edit, List<_Row> rows) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final chosen = _chosen(rows);
    final emptied = [
      for (final row in chosen)
        if (row.change?.reverses ?? false) row,
    ];
    if (emptied.isNotEmpty) {
      final agreed = await showAppConfirm(
        context: context,
        title: l10n.appWayEmptyTitle,
        message: l10n.appWayEmptyMessage,
        subject: emptied.map((row) => row.name).join(', '),
        confirmLabel: l10n.commonApply,
        icon: AppIcons.warning,
      );
      if (!agreed || !mounted) return;
    }
    setState(() => _applied = rows);
    final names = {for (final row in rows) row.target: row.name};
    final sent = await controller.sendApps(
      edit,
      targets: {for (final row in chosen) row.target},
      mayEmpty: {for (final row in emptied) row.target},
    );
    switch (sent) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(value: final outcome) when outcome.made.isEmpty:
        toasts.show(
          AppMessageKind.warning,
          l10n.appWayNothing,
          description: _shortfall(outcome, names, l10n),
        );
      case Success(value: final outcome):
        toasts.undoable(
          l10n.appWayDone(outcome.made.length),
          description: _shortfall(outcome, names, l10n),
          undoLabel: l10n.commonUndo,
          onUndo: () async {
            final undone = await controller.takeBackApps(
              outcome.made,
              onDesktop: edit.onDesktop,
            );
            switch (undone) {
              case Failure(:final failure):
                toasts.failure(failure, l10n);
              case Success(:final value):
                if (_shortfall(value, names, l10n) case final String told) {
                  toasts.show(AppMessageKind.warning, told);
                }
            }
          },
        );
        if (mounted) context.pop(true);
        return;
    }
    if (mounted) setState(() => _applied = null);
  }

  /// The ticked rows the way in hand would change. A tick outlives a turn of
  /// the direction under which its profile has nothing to do.
  List<_Row> _chosen(List<_Row> rows) => [
    for (final row in rows)
      if (_picked.contains(row.target) && (row.change?.changes ?? false)) row,
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final policy = ref.watch(trafficPolicyControllerProvider).value;
    final profiles = ref.watch(settingsProfilesControllerProvider).value;
    if (policy == null || profiles == null) {
      return AppScreen(
        title: l10n.appWayTitle,
        child: const Center(child: AppProgress()),
      );
    }

    final spacing = context.spacing;
    final onDesktop = ref.watch(onDesktopHostProvider);
    final installed = ref.watch(installedAppsProvider).value ?? const [];
    final companions = {
      for (final MapEntry(:key, :value) in sharedUidGroups(installed).entries)
        key: {
          for (final app in value)
            if (app.packageName != key) app.packageName,
        },
    };
    final edit = (
      apps: widget.apps,
      way: _way,
      onDesktop: onDesktop,
      companions: companions,
    );
    final movable = movableApps(
      widget.apps,
      policy.device,
      onDesktop: onDesktop,
    );
    final appNames = ref.watch(installedNamesProvider);
    String named(Iterable<String> apps) => _listed([
      for (final app in apps)
        PrivateText.textOf(
          ref,
          appNames[programKey(app)] ?? programFolderName(app),
          PrivacyCategory.rules,
        ),
    ], l10n);

    final busy = _applied != null;
    final rows =
        _applied ?? _rowsOf(policy, profiles, edit, movable, named, l10n);
    final count = _chosen(rows).length;
    final along = {for (final app in movable.free) ...?companions[app]}
        .difference(widget.apps);
    final driver = onDesktop
        ? ref.watch(splitDriverControllerProvider).value
        : null;
    final limit = driver?.programLimit;
    final browsers = ref.watch(browsersProvider).value;

    return AppScreen(
      title: l10n.appWayTitle,
      bottom: Padding(
        padding: EdgeInsets.all(spacing.lg),
        child: Row(
          children: [
            Expanded(
              child: AppButton(
                label: l10n.appWayBack,
                variant: AppButtonVariant.tonal,
                expand: true,
                onPressed: busy ? null : () => Navigator.of(context).maybePop(),
              ),
            ),
            SizedBox(width: spacing.sm),
            Expanded(
              child: AppButton(
                label: l10n.appWayApply(count),
                expand: true,
                loading: busy,
                onPressed: busy || count == 0
                    ? null
                    : () => unawaited(_apply(edit, rows)),
              ),
            ),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PickedApps(
            apps: widget.apps,
            installed: {for (final app in installed) app.packageName: app},
            names: named(widget.apps),
            onDesktop: onDesktop,
            notes: [
              if (movable.blocked.isNotEmpty)
                (
                  icon: AppIcons.appBlock,
                  text: l10n.appWayBlocked(named(movable.blocked)),
                ),
              if (movable.groupOff.isNotEmpty)
                (
                  icon: AppIcons.group,
                  text: l10n.appWayGroupOff(named(movable.groupOff)),
                ),
              if (along.isNotEmpty)
                (
                  icon: AppIcons.shareConnection,
                  text: l10n.appWayCompanions(named(along)),
                ),
              if (limit != null &&
                  (driver?.folders ?? const []).any(
                    (folder) =>
                        folder.truncated && widget.apps.contains(folder.path),
                  ))
                (
                  icon: AppIcons.programFolder,
                  text: l10n.appSplitFolderTruncated(limit),
                ),
            ],
          ),
          SizedBox(height: spacing.md),
          IgnorePointer(
            ignoring: busy,
            child: AppSegmented<AppWay>(
              value: _way,
              onChanged: (way) => setState(() => _way = way),
              segments: [
                AppSegment(
                  value: AppWay.tunnel,
                  label: l10n.ruleDirectionTunnel,
                  icon: AppIcons.security,
                ),
                AppSegment(
                  value: AppWay.past,
                  label: l10n.ruleDirectionBypass,
                  icon: AppIcons.transport,
                ),
              ],
            ),
          ),
          if (_way == AppWay.past &&
              browsers != null &&
              movable.free.any(browsers.contains))
            Padding(
              padding: EdgeInsets.all(spacing.xs),
              child: AppStatusLine(
                text: l10n.appSplitTickAllBrowsersMessage,
                tone: AppStatusTone.warning,
              ),
            ),
          if (_way == AppWay.tunnel &&
              !onDesktop &&
              (policy.rulesEnabled ||
                  profiles.profiles.any(
                    (profile) => profile.rules?.rulesEnabled ?? false,
                  )))
            AppHint(title: l10n.appWaySiteRules),
          SizedBox(height: spacing.md),
          AppSection(
            label: l10n.appWayProfiles,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (final row in rows)
                    _ProfileTile(
                      key: ValueKey(row.target),
                      row: row,
                      picked: _picked.contains(row.target),
                      onPicked: busy
                          ? null
                          : (picked) => setState(
                              () => picked
                                  ? _picked.add(row.target)
                                  : _picked.remove(row.target),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The lists shown are the stored ones, so an open draft is told of beside
  /// them: it does not act yet and is not written here.
  String? _withDraft(String id, String? told, AppLocalizations l10n) {
    final draft = ref.watch(profileDraftProvider(id))?.draft;
    return draft == null || draft.isEmpty
        ? told
        : [
            ?told,
            '${l10n.profileDraftTitle} · '
                '${l10n.profileDraftChanged(draft.touched.length)}',
          ].join('\n');
  }

  /// The standard settings, the profiles with apps of their own, then those
  /// that take the standard ones.
  List<_Row> _rowsOf(
    TrafficPolicy policy,
    SettingsProfiles profiles,
    AppWayEdit edit,
    MovableApps movable,
    String Function(Iterable<String> apps) named,
    AppLocalizations l10n,
  ) {
    String nameOf(SettingsProfile profile) =>
        PrivateText.textOf(ref, profile.name, settingsProfileNamePrivacy);
    String? told(AppWayChange change) =>
        movable.free.isEmpty ? null : _effectOf(change, named, l10n);

    final inheriting = [
      for (final profile in profiles.profiles)
        if (profile.apps == null) profile,
    ];
    final standard = appWayChange(policy.session.apps, policy.device, edit);
    final standardLines = [
      ?told(standard),
      if (standard.changes && inheriting.isNotEmpty)
        l10n.appWayInheritors(_listed([...inheriting.map(nameOf)], l10n)),
    ];
    return [
      (
        target: (profileId: null),
        name: l10n.settingsProfileStandard,
        icon: const SymbolIcon(IconSymbol.globe),
        change: standard,
        subtitle: standardLines.isEmpty ? null : standardLines.join('\n'),
      ),
      for (final profile in profiles.profiles)
        if (profile.apps case final apps?)
          if (appWayChange(apps, policy.device, edit) case final change)
            (
              target: (profileId: profile.id),
              name: nameOf(profile),
              icon: profile.icon,
              change: change,
              subtitle: _withDraft(profile.id, told(change), l10n),
            ),
      for (final profile in inheriting)
        (
          target: (profileId: profile.id),
          name: nameOf(profile),
          icon: profile.icon,
          change: null,
          subtitle: l10n.appWayInherited,
        ),
    ];
  }
}

String _effectOf(
  AppWayChange change,
  String Function(Iterable<String> apps) named,
  AppLocalizations l10n,
) {
  final mode = change.onlyListed
      ? l10n.appSplitOnlyListed
      : l10n.appSplitAllExcept;
  final idle = change.onlyListed && !change.actsAfter;
  return [
    if (change.added.isNotEmpty) l10n.appWayAdd(mode, change.added.length),
    if (change.removed.isNotEmpty)
      l10n.appWayRemove(mode, change.removed.length),
    if (!change.changes && change.held.isEmpty && change.inForce && !idle)
      l10n.appWayAlready,
    if (change.held.isNotEmpty) l10n.appWayHeld(named(change.held)),
    if (!change.inForce)
      l10n.appWayOff
    else if (idle)
      l10n.appWayEmptyOnly
    else if (change.empties)
      l10n.appWayEmptied
    else if (change.narrows)
      l10n.appWayNarrows,
  ].join('\n');
}

/// Null where every target was written.
String? _shortfall(
  AppWayOutcome outcome,
  Map<SettingsTarget, String> names,
  AppLocalizations l10n,
) {
  String? told(AppWaySkip reason, String Function(String names) tell) {
    final skipped = [
      for (final MapEntry(key: target, :value) in outcome.skipped.entries)
        if (value == reason) ?names[target],
    ];
    return skipped.isEmpty ? null : tell(skipped.join(', '));
  }

  final lines = [
    ?told(AppWaySkip.gone, l10n.appWaySkippedGone),
    ?told(AppWaySkip.inherits, l10n.appWaySkippedInherits),
    ?told(AppWaySkip.wouldEmpty, l10n.appWaySkippedEmpty),
    if (outcome.standardFailure case final AppFailure failure)
      l10n.appWayStandardFailed(failure.localized(l10n)),
  ];
  return lines.isEmpty ? null : lines.join('\n');
}

/// Three names and the number of the rest: a system uid holds a hundred.
String _listed(List<String> names, AppLocalizations l10n) {
  const shown = 3;
  final first = names.take(shown).join(', ');
  return names.length > shown
      ? '$first ${l10n.appWayMore(names.length - shown)}'
      : first;
}

class _PickedApps extends StatelessWidget {
  const _PickedApps({
    required this.apps,
    required this.installed,
    required this.names,
    required this.onDesktop,
    required this.notes,
  });

  static const int _icons = 6;
  static const double _iconSize = 32;

  final Set<String> apps;
  final Map<String, InstalledApp> installed;
  final String names;
  final bool onDesktop;
  final List<({IconData icon, String text})> notes;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final style = context.typography.label.copyWith(
      color: colors.textSecondary,
    );
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: spacing.sm,
        children: [
          Text(
            AppLocalizations.of(context).appGroupSelectedCount(apps.length),
            style: context.typography.subtitle,
          ),
          Wrap(
            spacing: spacing.sm,
            runSpacing: spacing.sm,
            children: [
              for (final app in apps.take(_icons))
                if (isProgramFolder(app))
                  SizedBox.square(
                    dimension: _iconSize,
                    child: Icon(
                      AppIcons.programFolder,
                      size: AppIconSize.md,
                      color: colors.textMuted,
                    ),
                  )
                else
                  InstalledAppIcon(
                    packageName: app,
                    hasIcon: onDesktop || (installed[app]?.hasIcon ?? false),
                    size: _iconSize,
                  ),
            ],
          ),
          Text(names, style: style),
          for (final (:icon, :text) in notes)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: AppIconSize.sm, color: colors.warning),
                SizedBox(width: spacing.sm),
                Expanded(child: Text(text, style: style)),
              ],
            ),
        ],
      ),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.row,
    required this.picked,
    required this.onPicked,
    super.key,
  });

  static const double _inheritedOpacity = 0.5;

  final _Row row;
  final bool picked;

  /// Null while an edit is being stored.
  final ValueChanged<bool>? onPicked;

  @override
  Widget build(BuildContext context) {
    final changes = row.change?.changes ?? false;
    return Opacity(
      opacity: row.change == null ? _inheritedOpacity : 1,
      child: AppCheckboxTile(
        leading: ChosenIconView(
          icon: row.icon,
          fallback: const SymbolIcon(IconSymbol.server),
          size: AppIconSize.md,
          color: context.colors.textSecondary,
        ),
        title: row.name,
        subtitle: row.subtitle,
        value: changes && picked,
        onChanged: changes ? onPicked : null,
      ),
    );
  }
}
