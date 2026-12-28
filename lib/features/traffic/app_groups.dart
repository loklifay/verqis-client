import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/traffic/app_group_reach.dart';
import '../../data/traffic/program_path.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/toast/move_undo.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_drag.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_paired_lists.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_selection_keys.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/share/text_handoff.dart';
import '../commands/command_shortcuts.dart';
import '../icons/icon_picker.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_profiles_providers.dart';
import 'apps_providers.dart';
import 'category_icon.dart';
import 'group_target_sheet.dart';
import 'traffic_providers.dart';

/// What a row offers, the same to a held finger, a right click and the menu
/// key: the menu is how a keyboard or a remote moves an app between groups.
List<AppMenuEntry> appRowMenu(
  BuildContext context,
  WidgetRef ref,
  String app, {
  required bool onDesktop,
  VoidCallback? onReplace,
  VoidCallback? onRemove,
}) {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final name = appNameOf(ref, app);

  Future<void> show() async {
    if (!await ref.read(appShowerProvider).show(app)) {
      toasts.error(l10n.appMonitorShowFailed);
    }
  }

  return tidyMenuEntries([
    AppMenuItem(
      label: onDesktop ? l10n.appMonitorShowInFolder : l10n.appMonitorAppInfo,
      icon: onDesktop ? AppIcons.showInFolder : AppIcons.info,
      onSelected: () => unawaited(show()),
    ),
    AppMenuItem(
      label: l10n.appMonitorCopyName,
      icon: AppIcons.copy,
      onSelected: () => unawaited(copyText(ref, l10n, name)),
    ),
    AppMenuItem(
      label: onDesktop ? l10n.appMonitorCopyPath : l10n.appMonitorCopyPackage,
      icon: AppIcons.copy,
      onSelected: () => unawaited(copyText(ref, l10n, app)),
    ),
    if (onReplace != null)
      AppMenuItem(
        label: l10n.appSplitProgramReplace,
        icon: AppIcons.file,
        onSelected: onReplace,
      ),
    if (!onDesktop && commandShortcutsSupported)
      AppMenuItem(
        label: l10n.appShortcutConnectOpen,
        icon: AppIcons.homeScreen,
        onSelected: () => unawaited(
          pinOpenAppShortcut(ref, l10n, packageName: app, label: name),
        ),
      ),
    if (appTrafficSupported)
      AppMenuItem(
        label: l10n.appMonitorTitle,
        icon: AppIcons.appMonitor,
        onSelected: () => unawaited(context.push(AppRoutes.appMonitor)),
      ),
    const AppMenuDivider(),
    AppMenuItem(
      label: l10n.splitMoveTo,
      icon: AppIcons.group,
      onSelected: () => unawaited(
        fileAppsUnderGroup(context, ref, {app}, onDesktop: onDesktop),
      ),
    ),
    if (_appIsFiled(ref, app))
      AppMenuItem(
        label: l10n.splitTakeOut,
        icon: AppIcons.close,
        onSelected: () => unawaited(() async {
          final told = _wakesElsewhere(
            ref,
            l10n,
            {app},
            into: null,
            onDesktop: onDesktop,
          );
          if (told != null && !await _askToWake(context, l10n, told)) return;
          if (!context.mounted) return;
          await ref
              .read(trafficPolicyControllerProvider.notifier)
              .fileApps({app}, null, onDesktop: onDesktop);
        }()),
      ),
    const AppMenuDivider(),
    if (onRemove != null)
      AppMenuItem(
        label: l10n.commonDelete,
        icon: AppIcons.delete,
        danger: true,
        onSelected: onRemove,
      ),
  ]);
}

/// The system's label, or the file's name for a program it does not know.
String appNameOf(WidgetRef ref, String app) {
  final separator = app.lastIndexOf(RegExp(r'[\\/]'));
  return ref.read(installedNamesProvider)[programKey(app)] ??
      (separator < 0 ? app : app.substring(separator + 1));
}

bool _appIsFiled(WidgetRef ref, String app) =>
    ref.read(editedTrafficPolicyProvider)?.appGroupOf.containsKey(app) ?? false;

/// The settings as stored and every draft over them.
Iterable<SettingsProfile> _everyProfile(WidgetRef ref) => [
  ...?ref.read(settingsProfilesControllerProvider).value?.profiles,
  for (final draft in ref.read(profileDraftsProvider).values) draft.edited,
];

/// The lists by the names the screens give them. The standard one goes by its
/// screen's while there is no profile to tell it from.
String _listNames(WidgetRef ref, AppLocalizations l10n, AppListsNamed named) {
  final profiles =
      ref.read(settingsProfilesControllerProvider).value?.profiles ?? const [];
  final hidden = ref.read(privacyHidesProvider(settingsProfileNamePrivacy));
  return [
    if (named.lists.contains(null))
      profiles.isEmpty ? l10n.screenAppSplit : l10n.settingsProfileStandard,
    for (final profile in profiles)
      if (named.lists.contains(profile.id))
        hidden ? PrivateText.dotsFor(profile.name) : profile.name,
    if (named.blocked) l10n.screenAppBlock,
  ].join(', ');
}

/// What a bypass did past the list it was made in, null where nothing.
String? leftOffGroupText(
  WidgetRef ref,
  AppLocalizations l10n,
  AppListsNamed left,
) => left.lists.isEmpty && !left.blocked
    ? null
    : l10n.appLeftOffGroup(_listNames(ref, l10n, left));

/// What to ask before [apps] go [into] another group or out of any: out of one
/// switched off, every list acts on them again. Null where that is only the
/// list on the screen, or none.
String? _wakesElsewhere(
  WidgetRef ref,
  AppLocalizations l10n,
  Iterable<String> apps, {
  required AppGroup? into,
  required bool onDesktop,
}) {
  final policy = ref.read(trafficPolicyControllerProvider).value;
  if (policy == null || !(into?.enabled ?? true)) return null;
  final waking = {
    for (final app in apps)
      if (!policy.isAppGroupEnabled(policy.appGroupOf[app])) app,
  };
  if (waking.isEmpty) return null;
  final woken = listsHolding(
    waking,
    policy: policy,
    profiles: _everyProfile(ref),
    onDesktop: onDesktop,
  );
  final edited = ref.read(editedSettingsProfileProvider);
  final shown = edited?.apps == null ? null : edited?.id;
  return woken.blocked || woken.lists.difference({shown}).isNotEmpty
      ? l10n.appGroupWakeActs(_listNames(ref, l10n, woken))
      : null;
}

Future<bool> _askToWake(
  BuildContext context,
  AppLocalizations l10n,
  String told,
) => showAppConfirm(
  context: context,
  title: l10n.appGroupWakeTitle,
  message: told,
  confirmLabel: l10n.splitTakeOut,
  icon: AppIcons.warning,
);

/// [move]s dropped [apps] [into] a group, or out of any, with the way back. A
/// question lets the dragged row go home first.
FutureOr<void> dropApps(
  BuildContext context,
  WidgetRef ref,
  List<String> apps, {
  required AppGroup? into,
  required bool onDesktop,
  required Future<Result<MovedPlaces>> Function(
    TrafficPolicyController controller,
  )
  move,
}) {
  final l10n = AppLocalizations.of(context);
  Future<void> moved() {
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    return offerMoveBack(
      ref,
      l10n,
      count: apps.length,
      move: move(controller),
      back: controller.putPlacesBack,
    );
  }

  final told = _wakesElsewhere(
    ref,
    l10n,
    apps,
    into: into,
    onDesktop: onDesktop,
  );
  if (told == null) return moved();
  unawaited(() async {
    if (await _askToWake(context, l10n, told) && context.mounted) {
      await moved();
    }
  }());
}

/// An empty category, shared by the chosen and the blocked apps, to file
/// apps into later.
AppMenuItem appGroupAddItem(BuildContext context, WidgetRef ref) {
  final l10n = AppLocalizations.of(context);
  return AppMenuItem(
    label: l10n.splitAddGroup,
    icon: AppIcons.group,
    onSelected: () => unawaited(() async {
      final name = await askForGroupName(context);
      if (name == null || !context.mounted) return;
      if (await ref
              .read(trafficPolicyControllerProvider.notifier)
              .addAppGroup(name)
          case Failure(:final failure)) {
        ref.read(toastQueueProvider.notifier).failure(failure, l10n);
      }
    }()),
  );
}

/// False when nothing moved: the sheet was dismissed or the store refused.
Future<bool> fileAppsUnderGroup(
  BuildContext context,
  WidgetRef ref,
  Set<String> apps, {
  required bool onDesktop,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final policy = ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
  final current = {for (final app in apps) policy.appGroupOf[app]};
  final shared = current.length == 1 ? current.single : null;
  final target = await askForGroupTarget<AppGroup>(
    context,
    groups: [
      for (final group in policy.appGroups)
        if (group.id != shared)
          (group: group, name: group.name, icon: group.icon),
    ],
    offersOut: current.any((group) => group != null),
  );
  if (target == null || !context.mounted) return false;

  final AppGroup? into;
  switch (target) {
    case IntoGroup(:final group):
      into = group;
    case OutOfGroups():
      into = null;
    case IntoNewGroup():
      final name = await askForGroupName(context);
      if (name == null || !context.mounted) return false;
      into = AppGroup.named(name);
  }

  final told = _wakesElsewhere(
    ref,
    l10n,
    apps,
    into: into,
    onDesktop: onDesktop,
  );
  if (told != null && !await _askToWake(context, l10n, told)) return false;
  if (!context.mounted) return false;
  final controller = ref.read(trafficPolicyControllerProvider.notifier);
  switch (await controller.fileApps(apps, into, onDesktop: onDesktop)) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return false;
    case Success():
      return true;
  }
}

/// A group: its apps stand here and nowhere else, folded away until asked
/// for. An app let go over the card is filed into it.
class AppGroupCard extends ConsumerStatefulWidget {
  const AppGroupCard({
    required this.group,
    required this.count,
    required this.rows,
    required this.onDesktop,
    this.unfolded = false,
    super.key,
  });

  final AppGroup group;

  /// Every app in the group, whatever a search leaves of [rows].
  final int count;
  final List<Widget> rows;
  final bool onDesktop;

  /// A search opens the group: a match folded away is a match not found.
  final bool unfolded;

  @override
  ConsumerState<AppGroupCard> createState() => _AppGroupCardState();
}

class _AppGroupCardState extends ConsumerState<AppGroupCard> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final group = widget.group;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final open = _open || widget.unfolded;
    final covered = ref.watch(privacyHidesProvider(PrivacyCategory.rules));

    return AppDropSlot<AppGroup>(
      accepts: (other) => other.id != group.id,
      onDrop: (others, {required after}) => offerMoveBack(
        ref,
        AppLocalizations.of(context),
        count: others.length,
        move: controller.placeAppGroup(others.first.id, group.id, after: after),
        back: controller.putPlacesBack,
      ),
      child: AppDropZone<String>(
        accepts: (app) =>
            ref.read(editedTrafficPolicyProvider)?.appGroupOf[app] != group.id,
        onDrop: (apps) => dropApps(
          context,
          ref,
          apps,
          into: group,
          onDesktop: widget.onDesktop,
          move: (controller) => controller.fileApps(
            apps.toSet(),
            group,
            onDesktop: widget.onDesktop,
          ),
        ),
        onLinger: open ? null : () => setState(() => _open = true),
        child: AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppDragRow<AppGroup>(
                data: group,
                entries: _menu(l10n),
                onTap: () => setState(() => _open = !_open),
                builder: (context, grip) => Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    grip == null ? spacing.lg : 0,
                    spacing.md,
                    spacing.lg,
                    spacing.md,
                  ),
                  child: Row(
                    children: [
                      ?grip,
                      Icon(
                        open ? AppIcons.collapse : AppIcons.expand,
                        size: AppIconSize.sm,
                        color: colors.textMuted,
                      ),
                      SizedBox(width: spacing.sm),
                      CategoryIcon(
                        icon: group.icon,
                        color: group.enabled
                            ? colors.textSecondary
                            : colors.textMuted,
                      ),
                      SizedBox(width: spacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            PrivateText(
                              group.name,
                              category: PrivacyCategory.rules,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.typography.body,
                            ),
                            Text(
                              group.enabled
                                  ? l10n.appGroupCount(widget.count)
                                  : l10n.splitGroupOff,
                              style: context.typography.label.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      AppSwitch(
                        value: group.enabled,
                        label: covered ? l10n.ruleGroup : group.name,
                        onChanged: (enabled) => unawaited(
                          controller.toggleAppGroup(group, enabled: enabled),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              AppReveal(
                child: open
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.count == 0)
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                spacing.lg,
                                spacing.sm,
                                spacing.lg,
                                spacing.lg,
                              ),
                              child: Text(
                                l10n.appGroupEmpty,
                                style: context.typography.label.copyWith(
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          Opacity(
                            opacity: group.enabled ? 1 : 0.5,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: widget.rows,
                            ),
                          ),
                        ],
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<AppMenuEntry> _menu(AppLocalizations l10n) {
    return [
      AppMenuItem(
        label: l10n.splitGroupRenameTitle,
        icon: AppIcons.rename,
        onSelected: () => unawaited(_rename()),
      ),
      AppMenuItem(
        label: l10n.splitGroupIconTitle,
        icon: AppIcons.appearance,
        onSelected: () => unawaited(_pickIcon(l10n)),
      ),
      AppMenuItem(
        label: l10n.appGroupDissolve,
        icon: AppIcons.close,
        onSelected: () => unawaited(_remove(l10n, withApps: false)),
      ),
      AppMenuItem(
        label: l10n.appGroupDeleteWithApps,
        icon: AppIcons.delete,
        danger: true,
        onSelected: () => unawaited(_remove(l10n, withApps: true)),
      ),
    ];
  }

  /// What removing the category does past the list its card stands in, null
  /// where nothing. Dissolving one switched off puts its apps back to work.
  Future<String?> _elsewhere(
    AppLocalizations l10n, {
    required bool withApps,
  }) async {
    if (!withApps && widget.group.enabled) return null;
    final policy = await ref.read(trafficPolicyControllerProvider.future);
    await ref.read(settingsProfilesControllerProvider.future);
    if (!mounted) return null;
    final reach = appGroupReach(
      widget.group.id,
      policy: policy,
      profiles: _everyProfile(ref),
      onDesktop: widget.onDesktop,
    );
    final everywhere = _listNames(ref, l10n, reach.holding);

    if (!withApps) {
      return reach.count == 0 ? null : l10n.appGroupDissolveActs(everywhere);
    }
    final shown = widget.count > 0 ? 1 : 0;
    if (reach.count <= shown && reach.emptied.isEmpty) return null;
    return [
      l10n.appGroupDeleteLists(everywhere),
      if (reach.emptied.isNotEmpty)
        l10n.appGroupDeleteEmptied(
          _listNames(ref, l10n, (lists: reach.emptied, blocked: false)),
        ),
    ].join('\n');
  }

  Future<void> _rename() async {
    final name = await askForGroupName(context, current: widget.group.name);
    if (name == null || !mounted) return;
    await ref
        .read(trafficPolicyControllerProvider.notifier)
        .renameAppGroup(widget.group, name);
  }

  Future<void> _pickIcon(AppLocalizations l10n) {
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    return showIconPicker(
      context: context,
      title: l10n.splitGroupIconTitle,
      selected: widget.group.icon,
      pictures: true,
      onPicked: (icon) => controller.setAppGroupIcon(widget.group.id, icon),
    );
  }

  /// Gone at once, unless lists not on the screen change with it. The way back
  /// restores the category and its apps in all of them.
  Future<void> _remove(AppLocalizations l10n, {required bool withApps}) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final group = widget.group;
    final told = await _elsewhere(l10n, withApps: withApps);
    if (!mounted) return;
    if (told != null) {
      final agreed = await showAppConfirm(
        context: context,
        title: withApps ? l10n.appGroupDeleteTitle : l10n.appGroupDissolveTitle,
        message: told,
        subject: group.name,
        subjectPrivacy: PrivacyCategory.rules,
        confirmLabel: withApps ? l10n.commonDelete : l10n.appGroupDissolve,
        icon: AppIcons.warning,
      );
      if (!agreed || !mounted) return;
    }
    switch (await controller.removeAppGroup(group, withApps: withApps)) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(value: final removed):
        toasts.undoable(
          withApps ? l10n.appGroupDeleted : l10n.appGroupDissolved,
          description: group.name,
          descriptionPrivacy: PrivacyCategory.rules,
          undoLabel: l10n.commonUndo,
          onUndo: () async {
            if (await controller.putBackAppGroup(removed) case Failure(
              :final failure,
            )) {
              toasts.failure(failure, l10n);
            }
          },
        );
    }
  }
}

/// Where an app let go leaves its group, for a list with no row of its own
/// to drop it on. The list's rows take it too.
class _AppGroupDropOut extends ConsumerWidget {
  const _AppGroupDropOut({required this.onDesktop});

  final bool onDesktop;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppDropZone<String>(
    accepts: (app) => _appIsFiled(ref, app),
    onDrop: (apps) => dropApps(
      context,
      ref,
      apps,
      into: null,
      onDesktop: onDesktop,
      move: (controller) =>
          controller.fileApps(apps.toSet(), null, onDesktop: onDesktop),
    ),
    child: AppCard(
      child: Text(
        AppLocalizations.of(context).appGroupDropOut,
        style: context.typography.label.copyWith(
          color: context.colors.textMuted,
        ),
      ),
    ),
  );
}

/// A desktop list of programs: [header], a card per group, then the programs
/// in none, built as they scroll into view.
class AppGroupedPrograms extends StatelessWidget {
  const AppGroupedPrograms({
    required this.header,
    required this.column,
    required this.end,
    required this.policy,
    required this.paths,
    required this.emptyIcon,
    required this.row,
    this.emptyGroups = false,
    this.extra = const <String>[],
    super.key,
  });

  final Widget header;
  final EdgeInsets column;
  final EdgeInsets end;
  final TrafficPolicy policy;
  final List<String> paths;
  final IconData emptyIcon;
  final Widget Function(String path) row;

  /// A group none of [paths] is in still shows, to be dropped into.
  final bool emptyGroups;

  /// Programs of no list, ahead of those in no group.
  final List<String> extra;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final filed = policy.appGroupOf.keys.toSet();
    final loose = [
      ...extra,
      for (final path in paths)
        if (!filed.contains(path)) path,
    ];
    final sides = EdgeInsets.only(left: column.left, right: column.right);
    final grouped = policy.appsByGroup(paths);
    final held = policy.appGroupOf.values.toSet();
    final groups = [
      for (final group in policy.appGroups)
        if (grouped[group.id] ??
                (emptyGroups || !held.contains(group.id)
                    ? const <String>{}
                    : null)
            case final members?)
          (group: group, members: members),
    ];

    List<Widget> cards(EdgeInsets sides) => [
      for (final (:group, :members) in groups)
        SliverPadding(
          padding: sides.copyWith(bottom: spacing.sm),
          sliver: SliverToBoxAdapter(
            child: AppGroupCard(
              key: ValueKey(group.id),
              group: group,
              count: members.length,
              rows: [for (final path in members) row(path)],
              onDesktop: true,
            ),
          ),
        ),
    ];
    Widget rest(EdgeInsets padding) => SliverPadding(
      padding: padding,
      sliver: paths.isEmpty && extra.isEmpty
          ? SliverToBoxAdapter(
              child: AppEmptyState(
                icon: emptyIcon,
                title: l10n.appSplitNoProgramsTitle,
                message: l10n.appSplitNoProgramsMessage,
              ),
            )
          : loose.isEmpty
          ? const SliverToBoxAdapter(child: _AppGroupDropOut(onDesktop: true))
          : SliverList.builder(
              itemCount: loose.length,
              itemBuilder: (context, index) => row(loose[index]),
            ),
    );
    final top = SliverPadding(
      padding: EdgeInsets.only(bottom: spacing.md),
      sliver: SliverToBoxAdapter(child: header),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (groups.isNotEmpty &&
            AppPairedLists.fits(context, constraints.maxWidth, sides)) {
          return AppPairedLists(
            column: sides,
            bottom: end,
            top: Padding(
              padding: EdgeInsets.only(bottom: spacing.md),
              child: header,
            ),
            start: [
              SliverToBoxAdapter(
                child: AppSectionHeader(title: l10n.splitUngrouped),
              ),
              rest(EdgeInsets.zero),
            ],
            end: [
              SliverToBoxAdapter(
                child: AppSectionHeader(title: l10n.splitCategories),
              ),
              ...cards(EdgeInsets.zero),
            ],
          );
        }
        return CustomScrollView(
          slivers: [
            SliverPadding(padding: sides, sliver: top),
            ...cards(sides),
            rest(column + end),
          ],
        );
      },
    );
  }
}

class AppGroupSelectionBar extends StatelessWidget {
  const AppGroupSelectionBar({
    required this.count,
    required this.onSelectAll,
    this.onExtend,
    required this.onMove,
    required this.onClose,
    this.onSeveral,
    this.unlisted = 0,
    super.key,
  });

  final int count;

  /// Of [count], the apps no category takes. Told of, or the button that moves
  /// the rest would leave them without a word.
  final int unlisted;

  /// Null where no app is listed.
  final VoidCallback? onSelectAll;

  /// Shift+Up or Shift+Down, where picking out keeps a range.
  final ValueChanged<int>? onExtend;
  final VoidCallback? onMove;
  final VoidCallback onClose;

  /// Sends the apps one way in several profiles. Null where there are none.
  final VoidCallback? onSeveral;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return AppSelectionKeys(
      onSelectAll: onSelectAll ?? () {},
      onExtend: onExtend,
      onClose: onClose,
      child: AppCard(
        raised: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.appGroupSelectedCount(count),
                    style: context.typography.body,
                  ),
                ),
                AppIconButton(
                  icon: AppIcons.close,
                  tooltip: l10n.commonCancel,
                  onPressed: onClose,
                ),
              ],
            ),
            SizedBox(height: spacing.sm),
            AppButton(
              label: l10n.appGroupSelectAll,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: onSelectAll,
            ),
            SizedBox(height: spacing.sm),
            AppButton(
              label: l10n.splitMoveTo,
              icon: AppIcons.group,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: onMove,
            ),
            if (unlisted > 0)
              Padding(
                padding: EdgeInsets.only(top: spacing.xs),
                child: Text(
                  l10n.appGroupMoveListedOnly(unlisted),
                  style: context.typography.label.copyWith(
                    color: context.colors.textMuted,
                  ),
                ),
              ),
            if (onSeveral case final several?) ...[
              SizedBox(height: spacing.sm),
              AppButton(
                label: l10n.appWaySeveral,
                icon: AppIcons.protocolSettings,
                variant: AppButtonVariant.tonal,
                expand: true,
                onPressed: count == 0 ? null : several,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
