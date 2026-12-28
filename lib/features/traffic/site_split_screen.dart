import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/platform_providers.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/traffic/held_update.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../data/traffic/rule_translation.dart';
import '../../data/traffic/route_estimate.dart';
import '../../data/traffic/rule_list_index.dart' show RuleListEntry;
import '../../data/geo/geo_providers.dart';
import '../../data/geo/geo_sets.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../core/result.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/ago_label.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/move_undo.dart';
import '../../shared/widgets/app_drag.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_paired_lists.dart';
import '../../shared/widgets/app_pick.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_selection_bar.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/private_text.dart';
import '../home/connection_providers.dart';
import '../home/live_reconfigure_providers.dart';
import '../icons/icon_picker.dart';
import '../servers/servers_providers.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_profiles_providers.dart';
import '../settings/settings_providers.dart';
import 'category_icon.dart';
import 'group_target_sheet.dart';
import 'held_update_screen.dart';
import 'key_bound_card.dart';
import 'list_checks_providers.dart';
import 'geo_category_sheet.dart';
import 'geo_tables_sheet.dart';
import 'rule_direction_field.dart';
import 'rule_labels.dart';
import 'rule_list_providers.dart';
import 'rule_list_summary.dart';
import 'recent_names_sheet.dart';
import 'rule_sheet.dart';
import 'rule_source_sheet.dart';
import 'site_list_actions.dart';
import 'sites_providers.dart';
import 'split_driver_providers.dart';
import 'traffic_providers.dart';
import '../settings/profile_section_gate.dart';
import '../../domain/settings/settings_profile.dart';

/// How many rules the policy carries, for the row that leads to them.
String sitesSubtitle(TrafficPolicy policy, AppLocalizations l10n) =>
    policy.rulesEnabled
    ? l10n.splitRuleCount(policy.rules.length)
    : l10n.splitOff;

/// Lists are filtered once per frame, not in an item builder, or the filter
/// runs per scrolled pixel. An empty category is dropped only while filtering.
class SiteSplitScreen extends ConsumerStatefulWidget {
  const SiteSplitScreen({super.key});

  @override
  ConsumerState<SiteSplitScreen> createState() => _SiteSplitScreenState();
}

class _SiteSplitScreenState extends ConsumerState<SiteSplitScreen> {
  final TextEditingController _search = TextEditingController();
  final ValueNotifier<RuleListReveal?> _reveal = ValueNotifier(null);

  /// Starts over on every visit, unlike the remembered order.
  String _query = '';
  Set<RuleDirection> _directions = const {};
  Set<RuleKind> _kinds = const {};
  Set<RuleIdle> _idle = const {};

  /// Null outside the selection mode, where the rows show switches instead.
  Set<TrafficRule>? _selected;

  bool get _narrowed =>
      _query.trim().isNotEmpty ||
      _directions.isNotEmpty ||
      _kinds.isNotEmpty ||
      _idle.isNotEmpty;

  @override
  void dispose() {
    _search.dispose();
    _reveal.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _directions = const {};
      _kinds = const {};
      _idle = const {};
    });
  }

  /// The filters go, since a list's rule is never among what they leave.
  void _showInList(TrafficRule list, RuleListEntry entry) {
    _clearFilters();
    _reveal.value = RuleListReveal(list: list, entry: entry);
  }

  Future<void> _addGroup() async {
    final name = await askForGroupName(context);
    if (name == null || !mounted) return;
    await ref.read(trafficPolicyControllerProvider.notifier).addGroup(name);
  }

  /// The rules the filters leave that can go: a fetched category's would be
  /// back with its next fetch.
  Set<TrafficRule> _deletableShown() {
    final arranged = _arrange(ref.read);
    return {
      for (final (:group, :rules) in arranged.groups)
        if (!group.isFetched) ...rules,
      ...arranged.ungrouped,
    };
  }

  final RulesArranger _arranger = RulesArranger();

  ArrangedRules _arrange(T Function<T>(ProviderListenable<T>) read) =>
      _arranger.arrange(
        read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty,
        keyRules: read(activeKeyBoundRulesProvider).rules,
        query: _query,
        directions: _directions,
        kinds: _kinds,
        idle: _idle,
        circumstances: read(ruleCircumstancesProvider),
        order: read(rulesOrderControllerProvider),
        bypass: read(dpiBypassEnabledControllerProvider),
      );

  /// What does not act under this session may act under another, so a removal
  /// picked by the reason is asked about.
  Future<void> _deleteShown() async {
    final shown = _deletableShown();
    if (_idle.isNotEmpty) {
      final l10n = AppLocalizations.of(context);
      final confirmed = await showAppConfirm(
        context: context,
        title: l10n.splitDeleteShown(shown.length),
        message: l10n.splitDeleteIdleMessage(
          [
            for (final reason in RuleIdle.values)
              if (_idle.contains(reason)) '• ${ruleIdleLabel(reason, l10n)}',
          ].join('\n'),
        ),
        confirmLabel: l10n.commonDelete,
        danger: true,
      );
      if (!confirmed || !mounted) return;
    }
    await _delete(shown);
  }

  final AppPickAnchor<TrafficRule> _anchor = AppPickAnchor();

  /// [order] is the list the press happened in, which a Shift range follows.
  void _pick(
    TrafficRule rule,
    AppPickGesture gesture,
    List<TrafficRule> order,
  ) =>
      setState(() => _selected = _anchor.pick(_selected, rule, gesture, order));

  Future<void> _move(Set<TrafficRule> rules) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final policy = ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final target = await askForGroupTarget<RuleGroup>(
      context,
      groups: [
        // The next fetch of a fetched category decides what it holds.
        for (final group in policy.groups)
          if (!group.isFetched)
            (group: group, name: group.name, icon: group.icon),
      ],
    );
    if (target == null || !mounted) return;

    final RuleGroup? into;
    switch (target) {
      case IntoGroup(:final group):
        into = group;
      case OutOfGroups():
        into = null;
      case IntoNewGroup():
        final name = await askForGroupName(context);
        if (name == null || !mounted) return;
        into = RuleGroup.named(name);
    }

    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    switch (await controller.moveRules(rules, into)) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success():
        if (mounted) setState(() => _selected = null);
        toasts.success(l10n.commonMoved(rules.length));
    }
  }

  Future<void> _redirect(Set<TrafficRule> rules) async {
    final direction = await askForDirection(
      context,
      initial: rules.first.direction,
    );
    if (direction == null || !mounted) return;
    final applied = await context.push<bool>(
      AppRoutes.ruleDraft,
      extra: (
        edit: RuleRedirect(rules, direction),
        target: (profileId: ref.read(editedProfileIdProvider)),
      ),
    );
    if ((applied ?? false) && mounted) setState(() => _selected = null);
  }

  Future<void> _delete(Set<TrafficRule> rules) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    switch (await controller.removeRules(rules)) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(value: final removed):
        if (mounted && _selected != null) setState(() => _selected = null);
        toasts.undoable(
          l10n.splitDeleted(removed.taken.length),
          description: removed.taken.length == 1
              ? removed.taken.single.rule.displayValue
              : null,
          descriptionPrivacy: PrivacyCategory.rules,
          undoLabel: l10n.commonUndo,
          onUndo: () async {
            if (await controller.putBackRules(removed) case Failure(
              :final failure,
            )) {
              toasts.failure(failure, l10n);
            }
          },
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Edits come one after another here: a notice about them is said once.
    ref.listen(sessionNoticesSaidProvider, (_, _) {});
    final l10n = AppLocalizations.of(context);
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final circumstances = ref.watch(ruleCircumstancesProvider);
    final keyRules = ref.watch(activeKeyBoundRulesProvider);
    final flowConditions = ref.watch(ruleFlowConditionsControllerProvider);

    final (:groups, :ungrouped, fromKey: keyShown, idle: _) = _arrange(
      ref.watch,
    );
    final visible = _narrowed
        ? [
            for (final entry in groups)
              if (entry.rules.isNotEmpty) entry,
          ]
        : groups;

    final empty =
        policy.rules.isEmpty && policy.groups.isEmpty && keyRules.rules.isEmpty;
    final nothingFound =
        !empty &&
        _narrowed &&
        visible.isEmpty &&
        ungrouped.isEmpty &&
        keyShown.isEmpty;
    // Also the drop target for dragging a rule out, so it stays while empty.
    final showsUngrouped = !empty && (!_narrowed || ungrouped.isNotEmpty);

    return AppScreen(
      title: l10n.screenSiteSplit,
      wide: true,
      actions: [
        AppScreenAction(
          icon: AppIcons.geoTables,
          tooltip: l10n.geoTablesTitle,
          onPressed: () => unawaited(showGeoTablesSheet(context)),
        ),
      ],
      menu: [
        AppMenuItem(
          label: l10n.splitRulesExport,
          icon: AppIcons.exportConfig,
          onSelected: () => unawaited(exportSiteList(context, ref)),
        ),
        AppMenuItem(
          label: l10n.commonShare,
          icon: AppIcons.share,
          onSelected: () =>
              unawaited(exportSiteList(context, ref, share: true)),
        ),
        const AppMenuDivider(),
        AppMenuItem(
          label: l10n.screenControlNames,
          icon: AppIcons.activeCard,
          onSelected: () =>
              unawaited(context.push<void>(AppRoutes.controlNames)),
        ),
        AppMenuItem(
          label: l10n.splitFlowConditions,
          checked: flowConditions,
          onSelected: () => unawaited(
            ref
                .read(ruleFlowConditionsControllerProvider.notifier)
                .set(enabled: !flowConditions),
          ),
        ),
      ],
      // Nothing is added while rules are being picked out.
      create: _selected != null
          ? const <AppMenuEntry>[]
          : [
              AppMenuItem(
                label: l10n.splitAddRule,
                icon: AppIcons.splitTunneling,
                onSelected: () => showRuleSheet(context, ref),
              ),
              AppMenuItem(
                label: l10n.splitAddGroup,
                icon: AppIcons.group,
                onSelected: () => unawaited(_addGroup()),
              ),
              const AppMenuDivider(),
              // The engine sees names only where it classifies flows.
              if (ref.watch(classifyingSessionProvider))
                AppMenuItem(
                  label: l10n.splitRecentTitle,
                  icon: AppIcons.waitForNetwork,
                  onSelected: () => unawaited(showRecentNamesSheet(context)),
                ),
              AppMenuItem(
                label: l10n.splitAddSource,
                icon: AppIcons.site,
                onSelected: () => unawaited(showRuleSourceSheet(context, ref)),
              ),
              if (ref.watch(deviceTraitsControllerProvider).opensDocuments)
                AppMenuItem(
                  label: l10n.splitRulesImport,
                  icon: AppIcons.file,
                  onSelected: () => unawaited(importSiteList(context, ref)),
                ),
            ],
      bottom: switch (_selected) {
        final selected? => AppSelectionBar(
          count: selected.length,
          onSelectAll: () => setState(() => _selected = _deletableShown()),
          actions: [
            AppSelectionAction(
              icon: AppIcons.group,
              label: l10n.splitMoveTo,
              onPressed: selected.isEmpty
                  ? null
                  : () => unawaited(_move(selected)),
            ),
            AppSelectionAction(
              icon: AppIcons.splitTunneling,
              label: l10n.splitRedirect,
              onPressed: selected.isEmpty
                  ? null
                  : () => unawaited(_redirect(selected)),
            ),
            AppSelectionAction(
              icon: AppIcons.delete,
              label: l10n.commonDelete,
              danger: true,
              onPressed: selected.isEmpty
                  ? null
                  : () => unawaited(_delete(selected)),
            ),
          ],
          onClose: () => setState(() => _selected = null),
          onExtend: (step) => setState(
            () => _selected = _anchor.extend(_selected, step) ?? _selected,
          ),
        ),
        null => null,
      },
      edgeToEdge: (context, column, end) => ProfileSectionFrame(
        section: ProfileSection.rules,
        padding: column,
        fills: true,
        child: _Selecting(
          selected: _selected,
          pick: _pick,
          move: (rules) => unawaited(_move(rules)),
          delete: (rules) => unawaited(_delete(rules)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (policy.rules.isNotEmpty ||
                  keyRules.rules.isNotEmpty ||
                  _narrowed) ...[
                Padding(
                  padding: column,
                  child: Row(
                    children: [
                      Expanded(
                        child: AppTextField(
                          controller: _search,
                          hint: l10n.splitSearch,
                          onChanged: (value) => setState(() => _query = value),
                        ),
                      ),
                      _FilterButton(
                        directions: _directions,
                        kinds: _kinds,
                        onDirections: (value) =>
                            setState(() => _directions = value),
                        onKinds: (value) => setState(() => _kinds = value),
                        idle: _idle,
                        idleCounts: () => _arrange(ref.read).idle,
                        onIdle: (value) => setState(() => _idle = value),
                        deletable: () => _deletableShown().length,
                        onDeleteShown: () => unawaited(_deleteShown()),
                      ),
                      AppIconButton(
                        icon: AppIcons.check,
                        tooltip: l10n.splitSelect,
                        onPressed: () => setState(
                          () => _selected = _selected == null ? {} : null,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: context.spacing.md),
              ],
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final notices = Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (policy.rulesEnabled)
                          _NameAnswer(
                            query: _query,
                            policy:
                                ref.watch(decidingTrafficPolicyProvider) ??
                                policy,
                            onShowInList: _showInList,
                          ),
                        const _AppIncludeNotice(),
                        const _RouteCount(),
                      ],
                    );
                    // Above the categories, since a key rule overrides them.
                    final keyCard = keyShown.isEmpty
                        ? null
                        : SliverPadding(
                            padding: EdgeInsets.only(
                              bottom: context.spacing.md,
                            ),
                            sliver: KeyBoundRulesSliver(
                              rules: keyRules.copyWith(rules: keyShown),
                              protocol: circumstances.protocol,
                              routesNames: circumstances.routesNames,
                              systemDns: circumstances.systemDns,
                            ),
                          );
                    final categories = [
                      for (final entry in visible)
                        _GroupCard(
                          key: ValueKey(entry.group.id),
                          group: entry.group,
                          rules: entry.rules,
                          narrowed: _narrowed,
                          keyRules: keyRules,
                          reveal: _reveal,
                        ),
                    ];
                    final outside = [
                      SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (empty)
                              AppEmptyState(
                                icon: AppIcons.splitTunneling,
                                title: l10n.splitEmptyTitle,
                                message: l10n.splitEmptyMessage,
                              )
                            else if (nothingFound)
                              AppEmptyState(
                                icon: AppIcons.search,
                                title: l10n.commonNothingFound,
                                actionLabel: l10n.splitFiltersClear,
                                onAction: _clearFilters,
                              )
                            else if (policy.groups.isNotEmpty)
                              AppSectionHeader(title: l10n.splitUngrouped),
                          ],
                        ),
                      ),
                      if (showsUngrouped)
                        _UngroupedRules(rules: ungrouped, keyRules: keyRules),
                    ];
                    // Decided on the lists, not on the filtered rows, so typing keeps the layout.
                    if ((policy.groups.isNotEmpty ||
                            keyRules.rules.isNotEmpty) &&
                        AppPairedLists.fits(
                          context,
                          constraints.maxWidth,
                          column,
                        )) {
                      return AppPairedLists(
                        column: column,
                        bottom: end,
                        top: notices,
                        start: outside,
                        end: [
                          SliverToBoxAdapter(
                            child: AppSectionHeader(
                              title: l10n.splitCategories,
                            ),
                          ),
                          ?keyCard,
                          ...categories,
                        ],
                      );
                    }
                    return CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: column + end,
                          sliver: SliverMainAxisGroup(
                            slivers: [
                              SliverToBoxAdapter(child: notices),
                              ?keyCard,
                              ...categories,
                              ...outside,
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

typedef _Pick = void Function(
  TrafficRule rule,
  AppPickGesture gesture,
  List<TrafficRule> order,
);

/// The selection, for the rows deep in categories and slivers. Null outside
/// the selection mode.
class _Selecting extends InheritedWidget {
  const _Selecting({
    required this.selected,
    required this.pick,
    required this.move,
    required this.delete,
    required super.child,
  });

  final Set<TrafficRule>? selected;
  final _Pick pick;

  /// The screen's «move to a category», for a row's own menu.
  final ValueChanged<Set<TrafficRule>> move;

  /// The screen's removal, which the toast undoes, for a row's own bin.
  final ValueChanged<Set<TrafficRule>> delete;

  static ValueChanged<Set<TrafficRule>>? moverOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_Selecting>()?.move;

  static ValueChanged<Set<TrafficRule>>? deleterOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_Selecting>()?.delete;

  /// Also outside the selection mode, which a Ctrl or Shift click starts.
  static _Pick? pickerOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_Selecting>()?.pick;

  static ({Set<TrafficRule> selected, _Pick pick})? maybeOf(
    BuildContext context,
  ) {
    final scope = context.dependOnInheritedWidgetOfExactType<_Selecting>();
    final selected = scope?.selected;
    if (scope == null || selected == null) return null;
    return (selected: selected, pick: scope.pick);
  }

  @override
  bool updateShouldNotify(_Selecting oldWidget) =>
      selected != oldWidget.selected;
}

/// Where a typed name would go now, from the rules on this screen, and the
/// rule that turns it the other way in one press.
class _NameAnswer extends ConsumerWidget {
  const _NameAnswer({
    required this.query,
    required this.policy,
    required this.onShowInList,
  });

  final String query;
  final TrafficPolicy policy;
  final void Function(TrafficRule list, RuleListEntry entry) onShowInList;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final typed = query.trim();
    final site = typed.contains(' ')
        ? null
        : siteRule(host: typed, direction: RuleDirection.tunnel);
    if (site == null || site.kind != RuleKind.zone) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final lists = ref.watch(ruleListLookupProvider);
    final deciding = ruleOfName(policy, site.value, lists: lists);
    // The entry rather than the name: a zone is found by its own value only.
    final listed = switch (deciding) {
      TrafficRule(kind: RuleKind.list, :final value) => lists(
        value,
      )?.entryOf(site.value),
      _ => null,
    };
    final direction = deciding?.direction ?? policy.defaultDirection;
    final connected =
        ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected;
    final other = direction.leavesTunnel
        ? RuleDirection.tunnel
        : RuleDirection.bypass;

    return Padding(
      padding: EdgeInsets.only(bottom: spacing.md),
      child: AppCard(
        raised: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: spacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PrivateText(
                  site.value,
                  category: PrivacyCategory.rules,
                  style: context.typography.mono,
                ),
                Icon(
                  AppIcons.forwardOf(Directionality.of(context)),
                  size: AppIconSize.sm,
                  color: colors.textMuted,
                ),
                Text(
                  ruleDirectionLabel(direction, l10n),
                  style: context.typography.body.copyWith(
                    color: direction.leavesTunnel
                        ? colors.warning
                        : colors.accentText,
                  ),
                ),
              ],
            ),
            SizedBox(height: spacing.xs),
            PrivateText(
              category: deciding == null ? null : PrivacyCategory.rules,
              switch (deciding) {
                null => l10n.splitAnswerDefault,
                TrafficRule(kind: RuleKind.list, :final groupId) =>
                  l10n.splitAnswerRule(
                    policy.groupOf(groupId)?.name ?? l10n.ruleKindList,
                  ),
                // A zone written as people read one: the name and below.
                TrafficRule(kind: RuleKind.zone, :final displayValue) =>
                  l10n.splitAnswerRule('*.$displayValue'),
                TrafficRule(:final displayValue) => l10n.splitAnswerRule(
                  displayValue,
                ),
              },
              style: context.typography.label.copyWith(color: colors.textMuted),
            ),
            SizedBox(height: spacing.sm),
            Wrap(
              spacing: spacing.sm,
              runSpacing: spacing.sm,
              children: [
                AppButton(
                  label: other.leavesTunnel
                      ? l10n.splitAnswerToBypass
                      : l10n.splitAnswerToTunnel,
                  variant: AppButtonVariant.tonal,
                  onPressed: () async {
                    final toasts = ref.read(toastQueueProvider.notifier);
                    final rule = parseRule(
                      kind: RuleKind.zone,
                      value: site.value,
                      direction: other,
                    );
                    if (rule == null) return;
                    final added = await ref
                        .read(trafficPolicyControllerProvider.notifier)
                        .addRule(rule);
                    switch (added) {
                      case Failure(:final failure):
                        toasts.failure(failure, l10n);
                      case Success():
                        toasts.success(l10n.splitRuleAdded);
                    }
                  },
                ),
                if ((deciding, listed) case (final list?, final entry?))
                  AppButton(
                    label: l10n.splitAnswerShowInList,
                    variant: AppButtonVariant.text,
                    onPressed: () => onShowInList(list, entry),
                  ),
                if (connected)
                  AppButton(
                    label: l10n.splitAnswerCheckLive,
                    variant: AppButtonVariant.text,
                    onPressed: () => unawaited(
                      context.push(
                        Uri(
                          path: AppRoutes.routeCheck,
                          queryParameters: {'target': site.value},
                        ).toString(),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A sheet, since several boxes are ticked at once.
class _FilterButton extends ConsumerWidget {
  const _FilterButton({
    required this.directions,
    required this.kinds,
    required this.onDirections,
    required this.onKinds,
    required this.idle,
    required this.idleCounts,
    required this.onIdle,
    required this.deletable,
    required this.onDeleteShown,
  });

  final Set<RuleDirection> directions;
  final Set<RuleKind> kinds;
  final ValueChanged<Set<RuleDirection>> onDirections;
  final ValueChanged<Set<RuleKind>> onKinds;
  final Set<RuleIdle> idle;

  /// Of the rules the other filters leave, how many each reason stops.
  final Map<RuleIdle, int> Function() idleCounts;
  final ValueChanged<Set<RuleIdle>> onIdle;

  /// How many of the rules the filters leave could go.
  final int Function() deletable;
  final VoidCallback onDeleteShown;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppIconButton(
    icon: AppIcons.filter,
    tooltip: AppLocalizations.of(context).splitFilters,
    onPressed: () => unawaited(
      showAppSheet<void>(
        context: context,
        title: AppLocalizations.of(context).splitFilters,
        builder: (context) => _FilterSheet(
          directions: directions,
          kinds: kinds,
          onDirections: onDirections,
          onKinds: onKinds,
          idle: idle,
          idleCounts: idleCounts,
          onIdle: onIdle,
          deletable: deletable,
          onDeleteShown: () {
            Navigator.of(context).pop();
            onDeleteShown();
          },
        ),
      ),
    ),
  );
}

/// Answers land on the list at once, so a filter is never picked blind.
class _FilterSheet extends ConsumerStatefulWidget {
  const _FilterSheet({
    required this.directions,
    required this.kinds,
    required this.onDirections,
    required this.onKinds,
    required this.idle,
    required this.idleCounts,
    required this.onIdle,
    required this.deletable,
    required this.onDeleteShown,
  });

  final Set<RuleDirection> directions;
  final Set<RuleKind> kinds;
  final ValueChanged<Set<RuleDirection>> onDirections;
  final ValueChanged<Set<RuleKind>> onKinds;
  final Set<RuleIdle> idle;

  /// Of the rules the other filters leave, how many each reason stops.
  final Map<RuleIdle, int> Function() idleCounts;
  final ValueChanged<Set<RuleIdle>> onIdle;

  /// Counted by the screen as the boxes change, so the button below says
  /// what it would take.
  final int Function() deletable;
  final VoidCallback onDeleteShown;

  @override
  ConsumerState<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends ConsumerState<_FilterSheet> {
  late Set<RuleDirection> _directions = {...widget.directions};
  late Set<RuleKind> _kinds = {...widget.kinds};
  late Set<RuleIdle> _idle = {...widget.idle};

  void _toggleDirection(RuleDirection direction, {required bool checked}) {
    setState(() {
      _directions = {
        for (final entry in RuleDirection.values)
          if (entry == direction ? checked : _directions.contains(entry)) entry,
      };
    });
    widget.onDirections(_directions);
  }

  void _toggleKind(RuleKind kind, {required bool checked}) {
    setState(() {
      _kinds = {
        for (final entry in RuleKind.values)
          if (entry == kind ? checked : _kinds.contains(entry)) entry,
      };
    });
    widget.onKinds(_kinds);
  }

  void _toggleIdle(RuleIdle reason, {required bool checked}) {
    setState(() {
      _idle = {
        for (final entry in RuleIdle.values)
          if (entry == reason ? checked : _idle.contains(entry)) entry,
      };
    });
    widget.onIdle(_idle);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final order = ref.watch(rulesOrderControllerProvider);
    // The counts follow the session while the sheet is open.
    ref.watch(ruleCircumstancesProvider);
    final idle = widget.idleCounts();

    Widget idleTile(RuleIdle reason) => AppCheckboxTile(
      flush: true,
      title: ruleIdleLabel(reason, l10n),
      subtitle: l10n.splitRuleCount(idle[reason] ?? 0),
      value: _idle.contains(reason),
      onChanged: (checked) => _toggleIdle(reason, checked: checked),
    );
    bool offered(RuleIdle reason) =>
        idle.containsKey(reason) || _idle.contains(reason);
    final stopped = [
      for (final reason in RuleIdle.values)
        if (reason != RuleIdle.switchedOff && offered(reason)) reason,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l10n.splitOrder, style: context.typography.label),
        SizedBox(height: spacing.sm),
        AppChoiceList<RulesOrder>(
          flush: true,
          choices: [
            AppChoice(value: RulesOrder.added, title: l10n.splitOrderAdded),
            AppChoice(value: RulesOrder.value, title: l10n.splitOrderValue),
            AppChoice(value: RulesOrder.kind, title: l10n.splitOrderKind),
          ],
          value: order,
          onChanged: (value) => unawaited(
            ref.read(rulesOrderControllerProvider.notifier).select(value),
          ),
        ),
        SizedBox(height: spacing.lg),
        Text(l10n.ruleDirection, style: context.typography.label),
        SizedBox(height: spacing.sm),
        // The fourth direction only where the bypass exists.
        for (final direction in RuleDirection.values)
          if (direction != RuleDirection.bypassDpi ||
              ref.watch(dpiBypassEnabledControllerProvider))
            AppCheckboxTile(
              flush: true,
              title: ruleDirectionLabel(direction, l10n),
              value: _directions.contains(direction),
              onChanged: (checked) =>
                  _toggleDirection(direction, checked: checked),
            ),
        SizedBox(height: spacing.lg),
        Text(l10n.ruleKind, style: context.typography.label),
        SizedBox(height: spacing.sm),
        for (final kind in RuleKind.values)
          AppCheckboxTile(
            flush: true,
            title: ruleKindLabel(kind, l10n),
            value: _kinds.contains(kind),
            onChanged: (checked) => _toggleKind(kind, checked: checked),
          ),
        if (stopped.isNotEmpty) ...[
          SizedBox(height: spacing.lg),
          Text(l10n.splitIdle, style: context.typography.label),
          SizedBox(height: spacing.sm),
          for (final reason in stopped) idleTile(reason),
        ],
        if (offered(RuleIdle.switchedOff)) ...[
          SizedBox(height: spacing.lg),
          idleTile(RuleIdle.switchedOff),
        ],
        if (widget.deletable() case final count when count > 0) ...[
          SizedBox(height: spacing.lg),
          AppButton(
            label: l10n.splitDeleteShown(count),
            icon: AppIcons.delete,
            variant: AppButtonVariant.danger,
            expand: true,
            onPressed: widget.onDeleteShown,
          ),
        ],
      ],
    );
  }
}

/// A [DecoratedSliver] with a drop target on each row, so the list is never
/// built in full.
class _UngroupedRules extends ConsumerWidget {
  const _UngroupedRules({required this.rules, required this.keyRules});

  final List<TrafficRule> rules;
  final KeyBoundRules keyRules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final circumstances = ref.watch(ruleCircumstancesProvider);

    if (rules.isEmpty) {
      return SliverToBoxAdapter(
        child: _OutOfCategories(
          child: AppCard(
            child: Text(
              l10n.splitDropOut,
              style: context.typography.label.copyWith(color: colors.textMuted),
            ),
          ),
        ),
      );
    }

    return DecoratedSliver(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: context.radii.lgAll,
      ),
      sliver: SliverList.builder(
        itemCount: rules.length,
        itemBuilder: (context, index) {
          final rule = rules[index];
          final tile = _RuleTile(
            rule: rule,
            reason: circumstances.unsupported(rule),
            overriddenBy: _overridingKey(rule, keyRules),
            order: rules,
          );
          // Sorted any other way, a place beside a row would not hold.
          if (ref.watch(rulesOrderControllerProvider) != RulesOrder.added) {
            return _OutOfCategories(
              borderRadius: context.radii.mdAll,
              child: tile,
            );
          }
          return AppDropSlot<TrafficRule>(
            accepts: (dragged) => dragged != rule,
            onDrop: (dragged, {required after}) {
              final controller = ref.read(
                trafficPolicyControllerProvider.notifier,
              );
              return offerMoveBack(
                ref,
                AppLocalizations.of(context),
                count: dragged.length,
                move: controller.placeRules(dragged, rule, after: after),
                back: controller.putPlacesBack,
              );
            },
            child: tile,
          );
        },
      ),
    );
  }
}

/// A category: one switch and one bin for everything inside it. Rules are built
/// as slivers only when opened, since a fetched list may hold tens of thousands.
class _GroupCard extends ConsumerStatefulWidget {
  const _GroupCard({
    super.key,
    required this.group,
    required this.rules,
    required this.keyRules,
    required this.narrowed,
    required this.reveal,
  });

  final RuleGroup group;

  /// A search or a filter opens the category: a match folded away is a match
  /// not found.
  final bool narrowed;

  /// Also what the count under the name says.
  final List<TrafficRule> rules;

  final KeyBoundRules keyRules;

  /// Opens the category whose list is asked for.
  final ValueNotifier<RuleListReveal?> reveal;

  @override
  ConsumerState<_GroupCard> createState() => _GroupCardState();
}

class _GroupCardState extends ConsumerState<_GroupCard> {
  bool _expanded = false;
  bool _fetching = false;

  @override
  void initState() {
    super.initState();
    widget.reveal.addListener(_revealAsked);
    _expanded = _asked;
  }

  @override
  void didUpdateWidget(_GroupCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reveal == widget.reveal) return;
    oldWidget.reveal.removeListener(_revealAsked);
    widget.reveal.addListener(_revealAsked);
  }

  @override
  void dispose() {
    widget.reveal.removeListener(_revealAsked);
    super.dispose();
  }

  bool get _asked => widget.reveal.value?.list.groupId == widget.group.id;

  void _revealAsked() {
    if (_asked && !_expanded) setState(() => _expanded = true);
  }

  Future<void> _rename() async {
    final name = await askForGroupName(context, current: widget.group.name);
    if (name == null || !mounted) return;
    await ref
        .read(trafficPolicyControllerProvider.notifier)
        .renameGroup(widget.group, name);
  }

  Future<void> _pickIcon() {
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    return showIconPicker(
      context: context,
      title: AppLocalizations.of(context).splitGroupIconTitle,
      selected: widget.group.icon,
      pictures: true,
      onPicked: (icon) => controller.setGroupIcon(widget.group.id, icon),
    );
  }

  /// The draft is the question: it says what goes with the category.
  Future<void> _delete() => context.push<void>(
    AppRoutes.ruleDraft,
    extra: (
      edit: GroupRemoval(widget.group.id),
      target: (profileId: ref.read(editedProfileIdProvider)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final group = widget.group;
    final open = _expanded || widget.narrowed;
    final covered = ref.watch(privacyHidesProvider(PrivacyCategory.rules));
    final circumstances = ref.watch(ruleCircumstancesProvider);
    final held = group.source == null
        ? null
        : ref.watch(
            listChecksControllerProvider.select(
              (checks) => checks.value?[group.id]?.held,
            ),
          );
    final lists = [
      for (final rule in widget.rules)
        if (rule.kind == RuleKind.list) rule,
    ];
    final rows = [
      for (final rule in widget.rules)
        if (rule.kind != RuleKind.list) rule,
    ];

    final radius = Radius.circular(context.radii.lg);
    final listed = open && widget.rules.isNotEmpty;
    final topCorners = listed
        ? BorderRadius.vertical(top: radius)
        : BorderRadius.all(radius);

    return SliverPadding(
      padding: EdgeInsets.only(bottom: spacing.md),
      sliver: DecoratedSliver(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.all(radius),
        ),
        sliver: SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: AppDropZone<TrafficRule>(
                accepts: (rule) => rule.groupId != group.id && !group.isFetched,
                onDrop: (rules) => offerMoveBack(
                  ref,
                  l10n,
                  count: rules.length,
                  move: controller.moveRules(rules.toSet(), group),
                  back: controller.putPlacesBack,
                ),
                onLinger: open ? null : () => setState(() => _expanded = true),
                borderRadius: topCorners,
                child: ClipRRect(
                  borderRadius: topCorners,
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppDropSlot<RuleGroup>(
                          accepts: (other) => other.id != group.id,
                          onDrop: (others, {required after}) => offerMoveBack(
                            ref,
                            l10n,
                            count: others.length,
                            move: controller.placeGroup(
                              others.first.id,
                              group.id,
                              after: after,
                            ),
                            back: controller.putPlacesBack,
                          ),
                          child: AppDragRow<RuleGroup>(
                            data: group,
                            entries: [
                              AppMenuItem(
                                label: l10n.splitGroupRenameTitle,
                                icon: AppIcons.rename,
                                onSelected: () => unawaited(_rename()),
                              ),
                              AppMenuItem(
                                label: l10n.splitGroupIconTitle,
                                icon: AppIcons.appearance,
                                onSelected: () => unawaited(_pickIcon()),
                              ),
                              if (group.source != null)
                                AppMenuItem(
                                  label: l10n.splitSourceRefresh,
                                  icon: AppIcons.reconnect,
                                  onSelected: () => unawaited(_refresh()),
                                ),
                              const AppMenuDivider(),
                              AppMenuItem(
                                label: l10n.commonDelete,
                                icon: AppIcons.delete,
                                danger: true,
                                onSelected: () => unawaited(_delete()),
                              ),
                            ],
                            builder: (context, grip) => Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () =>
                                    setState(() => _expanded = !_expanded),
                                child: Padding(
                                  padding: EdgeInsetsDirectional.fromSTEB(
                                    grip == null ? spacing.md : 0,
                                    spacing.sm,
                                    spacing.sm,
                                    spacing.sm,
                                  ),
                                  child: Row(
                                    children: [
                                      ?grip,
                                      Icon(
                                        open
                                            ? AppIcons.collapse
                                            : AppIcons.expand,
                                        size: AppIconSize.md,
                                        color: colors.textMuted,
                                      ),
                                      SizedBox(width: spacing.sm),
                                      CategoryIcon(
                                        icon: group.icon,
                                        fetched: group.isFetched,
                                        color: group.enabled
                                            ? colors.textSecondary
                                            : colors.textMuted,
                                      ),
                                      SizedBox(width: spacing.sm),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            PrivateText(
                                              group.name,
                                              category: PrivacyCategory.rules,
                                              style: context.typography.body
                                                  .copyWith(
                                                    color: group.enabled
                                                        ? colors.textPrimary
                                                        : colors.textMuted,
                                                  ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            Text(
                                              _subtitle(l10n, held),
                                              style: context.typography.label
                                                  .copyWith(
                                                    color:
                                                        _failing || held != null
                                                        ? colors.warning
                                                        : colors.textMuted,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      _RowActions(
                                        label: covered
                                            ? l10n.ruleGroup
                                            : group.name,
                                        enabled: group.enabled,
                                        onChanged: (value) => unawaited(
                                          controller.toggleGroup(
                                            group.id,
                                            enabled: value,
                                          ),
                                        ),
                                        busy: _fetching,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        AppReveal(
                          child: open
                              ? Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (group.source
                                        case final RuleSource source)
                                      Padding(
                                        padding: EdgeInsets.fromLTRB(
                                          spacing.lg,
                                          0,
                                          spacing.lg,
                                          spacing.sm,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (held != null)
                                              AppStatusLine(
                                                text: l10n.heldUpdateLoaded(
                                                  agoLabel(
                                                    l10n,
                                                    DateTime.now().difference(
                                                      held.fetchedAt,
                                                    ),
                                                  ),
                                                ),
                                                tone: AppStatusTone.warning,
                                                tapHint: l10n.heldUpdateDecide,
                                                onTap: () => unawaited(
                                                  context.push<void>(
                                                    heldUpdateLocation(
                                                      group.id,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            PrivateText(
                                              source.url,
                                              category: PrivacyCategory.rules,
                                              style: context.typography.mono
                                                  .copyWith(
                                                    color: colors.textMuted,
                                                  ),
                                            ),
                                            SizedBox(height: spacing.xs),
                                            InkWell(
                                              onTap: () => unawaited(
                                                _chooseSchedule(source),
                                              ),
                                              child: Padding(
                                                padding: EdgeInsets.symmetric(
                                                  vertical: spacing.xs,
                                                ),
                                                child: Text(
                                                  '${l10n.splitSourceSchedule}: '
                                                  '${sourceScheduleLabel(source.schedule, l10n)}',
                                                  style: context
                                                      .typography
                                                      .label
                                                      .copyWith(
                                                        color:
                                                            colors.accentText,
                                                      ),
                                                ),
                                              ),
                                            ),
                                            Text(
                                              l10n.splitSourceManaged,
                                              style: context.typography.label
                                                  .copyWith(
                                                    color: colors.textMuted,
                                                  ),
                                            ),
                                            AppSwitchTile(
                                              flush: true,
                                              title: l10n.splitSourceViaTunnel,
                                              value: source.viaTunnel,
                                              onChanged: (value) => unawaited(
                                                controller.setSourceViaTunnel(
                                                  group,
                                                  viaTunnel: value,
                                                ),
                                              ),
                                            ),
                                            // Asked for the tunnel but undone by this policy.
                                            if (source.viaTunnel &&
                                                _hostLeavesTheTunnel(source))
                                              Padding(
                                                padding: EdgeInsets.only(
                                                  top: spacing.xs,
                                                ),
                                                child: Text(
                                                  l10n.splitSourceLeavesTunnel,
                                                  style: context
                                                      .typography
                                                      .label
                                                      .copyWith(
                                                        color: colors.warning,
                                                      ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    if (widget.rules.isEmpty &&
                                        !group.isFetched)
                                      Padding(
                                        padding: EdgeInsets.fromLTRB(
                                          spacing.lg,
                                          spacing.sm,
                                          spacing.lg,
                                          spacing.lg,
                                        ),
                                        child: Text(
                                          l10n.splitGroupEmpty,
                                          style: context.typography.label
                                              .copyWith(
                                                color: colors.textMuted,
                                              ),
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
              ),
            ),
            AppSliverReveal(
              sliver: listed
                  ? SliverMainAxisGroup(
                      slivers: [
                        for (final rule in lists)
                          RuleListSummary(
                            key: ValueKey(rule.value),
                            rule: rule,
                            file: group.source?.lists
                                .where((file) => file.digest == rule.value)
                                .firstOrNull,
                            exceptions:
                                rule.direction != group.source?.direction,
                            unsupported: circumstances.unsupported(rule),
                            dimmed: !group.enabled,
                            reveal: widget.reveal,
                          ),
                        SliverList.builder(
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final rule = rows[index];
                            return AppDropSlot<TrafficRule>(
                              accepts: (dragged) =>
                                  dragged != rule && !group.isFetched,
                              onDrop: (dragged, {required after}) =>
                                  offerMoveBack(
                                    ref,
                                    l10n,
                                    count: dragged.length,
                                    move: controller.placeRules(
                                      dragged,
                                      rule,
                                      after: after,
                                    ),
                                    back: controller.putPlacesBack,
                                  ),
                              child: _RuleTile(
                                rule: rule,
                                reason: circumstances.unsupported(rule),
                                overriddenBy: _overridingKey(
                                  rule,
                                  widget.keyRules,
                                ),
                                dimmed: !group.enabled,
                                managed: group.isFetched,
                                order: rows,
                              ),
                            );
                          },
                        ),
                      ],
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  bool get _failing => widget.group.source?.failure != null;

  /// A list counts as the names and zones its file holds.
  int get _entries {
    final files = widget.group.source?.lists ?? const <RuleListFile>[];
    var count = 0;
    for (final rule in widget.rules) {
      if (rule.kind != RuleKind.list) {
        count++;
        continue;
      }
      for (final file in files) {
        if (file.digest == rule.value) count += file.entries;
      }
    }
    return count;
  }

  /// Asked of the whole policy, this category included: a list naming its own
  /// host is the case worth catching.
  bool _hostLeavesTheTunnel(RuleSource source) {
    final host = ruleSourceHost(source.url);
    if (host.isEmpty) return false;
    final policy = ref.watch(editedTrafficPolicyProvider);
    if (policy == null || !policy.rulesEnabled) return false;
    return directionOfName(
          policy,
          host,
          lists: ref.watch(ruleListLookupProvider),
        ) ==
        RuleDirection.bypass;
  }

  /// The fetch failure wins over the count: a category acting on last week's
  /// list is not the one it claims.
  String _subtitle(AppLocalizations l10n, HeldUpdate? held) {
    final group = widget.group;
    if (!group.enabled) return l10n.splitGroupOff;
    final count = l10n.splitRuleCount(_entries);
    final source = group.source;
    if (source == null) return count;
    if (source.failure case final RuleSourceFailure failure) {
      return '$count · ${sourceFailureLabel(failure, l10n)}';
    }
    if (held != null) {
      final waiting = DateTime.now().difference(held.since);
      return '$count · ${l10n.heldUpdateAge(agoLabel(l10n, waiting))}';
    }
    final updatedAt = source.updatedAt;
    return updatedAt == null
        ? '$count · ${l10n.splitSourceNever}'
        : '$count · ${agoLabel(l10n, DateTime.now().difference(updatedAt))}';
  }

  Future<void> _refresh() async {
    if (_fetching) return;
    setState(() => _fetching = true);
    await ref
        .read(trafficPolicyControllerProvider.notifier)
        .refreshSource(widget.group);
    if (mounted) setState(() => _fetching = false);
  }

  Future<void> _chooseSchedule(RuleSource source) async {
    final l10n = AppLocalizations.of(context);
    final chosen = await showAppSheet<RuleSourceSchedule>(
      context: context,
      title: l10n.splitSourceSchedule,
      builder: (context) => AppChoiceList<RuleSourceSchedule>(
        flush: true,
        choices: [
          for (final schedule in RuleSourceSchedule.values)
            AppChoice(
              value: schedule,
              title: sourceScheduleLabel(schedule, l10n),
            ),
        ],
        value: source.schedule,
        onChanged: (schedule) => Navigator.of(context).pop(schedule),
      ),
    );
    if (chosen == null) return;
    await ref
        .read(trafficPolicyControllerProvider.notifier)
        .setSourceSchedule(widget.group, chosen);
  }
}

/// The row stays and says so: a vanished rule reads as a lost setting.
KeyBoundRules? _overridingKey(TrafficRule rule, KeyBoundRules keyRules) =>
    keyRules.rules.contains(rule) ? keyRules : null;

class _RuleTile extends ConsumerWidget {
  const _RuleTile({
    required this.rule,
    required this.reason,
    this.overriddenBy,
    this.dimmed = false,
    this.managed = false,
    this.order = const [],
  });

  final TrafficRule rule;

  /// The rules of the list it stands in, as shown.
  final List<TrafficRule> order;
  final RuleUnsupportedReason? reason;

  /// The key whose rule about the same thing wins over this one, or null when
  /// none does.
  final KeyBoundRules? overriddenBy;

  /// Set when the rule is inside a switched-off category: it keeps its own
  /// state, it just has no say while the category is off.
  final bool dimmed;

  /// Can be switched off but not deleted or moved: either is undone on the next
  /// fetch.
  final bool managed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final controller = ref.read(trafficPolicyControllerProvider.notifier);
    final selecting = _Selecting.maybeOf(context);
    final deleter = _Selecting.deleterOf(context);
    void delete() => deleter == null
        ? unawaited(controller.removeRule(rule))
        : deleter({rule});
    final unsupported = reason;
    final covered = ref.watch(privacyHidesProvider(PrivacyCategory.rules));
    final circumstances = ref.watch(ruleCircumstancesProvider);
    // Said on the rule too: the screen is where somebody can act on it.
    final needsTables = circumstances.needsTables(rule);
    final unnamed = circumstances.unnamed(rule);

    Widget tile(Widget? grip) => Opacity(
      opacity: dimmed ? 0.5 : 1,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          grip == null ? spacing.lg : 0,
          spacing.sm,
          spacing.sm,
          spacing.sm,
        ),
        child: Row(
          children: [
            ?grip,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  PrivateText(
                    rule.displayValue,
                    category: PrivacyCategory.rules,
                    style: context.typography.body.copyWith(
                      color: unsupported == null
                          ? colors.textPrimary
                          : colors.textMuted,
                    ),
                  ),
                  SizedBox(height: spacing.xs),
                  Text(
                    ruleSubtitle(
                      rule,
                      unsupported,
                      l10n,
                      bypass: ref.watch(dpiBypassEnabledControllerProvider),
                    ),
                    style: context.typography.label.copyWith(
                      color: unsupported == null
                          ? colors.textMuted
                          : colors.warning,
                    ),
                  ),
                  if (overriddenBy case final KeyBoundRules key)
                    Padding(
                      padding: EdgeInsets.only(top: spacing.xs),
                      child: Text(
                        keyRuleOverriddenLabel(ref, key, l10n),
                        style: context.typography.label.copyWith(
                          color: colors.accentText,
                        ),
                      ),
                    ),
                  if (needsTables)
                    Padding(
                      padding: EdgeInsets.only(top: spacing.xs),
                      child: Text(
                        l10n.geoTablesNeeded,
                        style: context.typography.label.copyWith(
                          color: colors.warning,
                        ),
                      ),
                    ),
                  if (unnamed)
                    Padding(
                      padding: EdgeInsets.only(top: spacing.xs),
                      child: Text(
                        l10n.ruleSetUnknown,
                        style: context.typography.label.copyWith(
                          color: colors.warning,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(width: spacing.sm),
            if (selecting case final selection?)
              AppCheckbox(
                value: selection.selected.contains(rule),
                onChanged: managed
                    ? null
                    : (_) => selection.pick(rule, appPickGesture(), order),
                label: null,
              )
            else
              _RowActions(
                label: covered
                    ? ruleKindLabel(rule.kind, l10n)
                    : rule.displayValue,
                enabled: rule.enabled,
                onChanged: (value) =>
                    controller.toggleRule(rule, enabled: value),
              ),
          ],
        ),
      ),
    );

    final move = _Selecting.moverOf(context);
    final row = AppDragRow<TrafficRule>(
      data: rule,
      draggable: !managed,
      onTap: selecting == null || managed
          ? null
          : () => selecting.pick(rule, appPickGesture(), order),
      carries: () => switch (selecting) {
        final selection? when selection.selected.contains(rule) => [
          ...selection.selected,
        ],
        _ => [rule],
      },
      entries: tidyMenuEntries([
        AppMenuItem(
          label: l10n.commonCopy,
          icon: AppIcons.copy,
          onSelected: () => unawaited(copyText(ref, l10n, rule.displayValue)),
        ),
        if (rule.kind == RuleKind.geosite &&
            rule.table == null &&
            !needsTables &&
            !unnamed)
          AppMenuItem(
            label: l10n.geoCategoryContents,
            icon: AppIcons.search,
            onSelected: () =>
                unawaited(showGeoCategorySheet(context, rule.value)),
          ),
        if (!managed && move != null)
          AppMenuItem(
            label: l10n.splitMoveTo,
            icon: AppIcons.group,
            onSelected: () => move({rule}),
          ),
        if (!managed && rule.groupId != null)
          AppMenuItem(
            label: l10n.splitTakeOut,
            icon: AppIcons.close,
            onSelected: () => unawaited(controller.setRuleGroup(rule, null)),
          ),
        const AppMenuDivider(),
        if (!managed)
          AppMenuItem(
            label: l10n.commonDelete,
            icon: AppIcons.delete,
            danger: true,
            onSelected: delete,
          ),
      ]),
      builder: (context, grip) => switch (_Selecting.pickerOf(context)) {
        final pick? when selecting == null && !managed => AppModifierClicks(
          onClick: (gesture) => pick(rule, gesture, order),
          child: tile(grip),
        ),
        _ => tile(grip),
      },
    );
    return switch (selecting) {
      final selection? => Semantics(
        checked: selection.selected.contains(rule),
        child: row,
      ),
      null => row,
    };
  }
}

/// A rule let go here leaves its category.
class _OutOfCategories extends ConsumerWidget {
  const _OutOfCategories({required this.child, this.borderRadius});

  final Widget child;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppDropZone<TrafficRule>(
    accepts: (rule) => rule.groupId != null,
    onDrop: (rules) {
      final controller = ref.read(trafficPolicyControllerProvider.notifier);
      return offerMoveBack(
        ref,
        AppLocalizations.of(context),
        count: rules.length,
        move: controller.moveRules(rules.toSet(), null),
        back: controller.putPlacesBack,
      );
    },
    borderRadius: borderRadius,
    child: child,
  );
}

/// The switch. Everything else a row offers is in its menu.
class _RowActions extends StatelessWidget {
  const _RowActions({
    required this.label,
    required this.enabled,
    required this.onChanged,
    this.busy = false,
  });

  /// What the switch turns on, for whoever cannot see which row it stands in.
  final String label;

  final bool enabled;
  final ValueChanged<bool> onChanged;

  /// A fetch running for the row, which the menu started.
  final bool busy;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (busy)
        SizedBox.square(
          dimension: kMinInteractiveDimension,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: context.colors.textMuted,
            ),
          ),
        ),
      // Its own semantics node, so the switch does not merge into the row.
      Semantics(
        container: true,
        child: AppSwitch(label: label, value: enabled, onChanged: onChanged),
      ),
    ],
  );
}

/// Under an including list of programs the rules only add what other programs
/// send into the tunnel, and what still acts on the chosen ones depends on the
/// engine.
class _AppIncludeNotice extends ConsumerWidget {
  const _AppIncludeNotice();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(editedTrafficPolicyProvider);
    final protocol = ref.watch(activeProtocolProvider);
    if (policy == null ||
        !policy.appsOnlyListed(onDesktop: true) ||
        !programsDecide(
          policy,
          onDesktop: ref.watch(onDesktopHostProvider),
          appEngineReady:
              ref.watch(splitDriverControllerProvider).value?.ready ?? false,
        )) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    final core = protocol == VpnProtocol.xray || protocol == VpnProtocol.ssXray;
    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.sm),
      child: AppHint(
        title: core
            ? l10n.splitRulesAppIncludeXray
            : l10n.splitRulesAppIncludeRoutes,
      ),
    );
  }
}

/// One imported country can become twenty-two thousand routes, paid on every
/// connect and disconnect.
class _RouteCount extends ConsumerWidget {
  const _RouteCount();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(editedTrafficPolicyProvider);
    final server = ref.watch(activeServerProvider);
    if (policy == null || server == null) return const SizedBox.shrink();

    final estimate = estimateRoutes(
      policy,
      protocol: server.defaultContainer?.container?.protocol,
      onDesktop: ref.watch(onDesktopHostProvider),
      routesNames: ref.watch(nameRoutingProvider),
      geo: ref.watch(geoSetsProvider).value ?? GeoSets.empty,
      bypassLocalNetwork: ref.watch(localNetworkControllerProvider),
    );
    if (estimate == null || estimate.total <= routeNoticeAbove) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.sm),
      child: AppHint(
        title: l10n.splitRoutesNotice(estimate.total),
        text: estimate.inverted ? l10n.splitRoutesInverted : null,
      ),
    );
  }
}
