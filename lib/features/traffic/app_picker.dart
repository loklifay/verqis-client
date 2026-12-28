import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/platform/system_channel.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_drag.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_paired_lists.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_pick.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/search_field.dart';
import 'apps_providers.dart';
import 'shared_network_text.dart';
import 'installed_app_icon.dart';
import 'installed_app_row.dart';

/// One tick at a time rather than the list it makes: a list stored
/// asynchronously would lose a tick made before the previous one was saved.
typedef AppToggled = void Function(String package, {required bool checked});

/// [list] with [package] ticked or not, in its place.
List<String> withAppToggled(
  List<String> list,
  String package, {
  required bool checked,
}) => [
  for (final listed in list)
    if (checked || listed != package) listed,
  if (checked && !list.contains(package)) package,
];

/// Reports a tick and stores nothing: of the two screens asking, only one is
/// this device's policy.
class AppPicker extends ConsumerStatefulWidget {
  const AppPicker({
    required this.selected,
    required this.onToggled,
    this.padding = EdgeInsets.zero,
    this.namesSharedUid = false,
    this.header,
    this.rowMenu,
    this.usageOf,
    this.noteOf,
    this.selection,
    this.onSelection,
    this.picksAny = false,
    this.sections = const <AppPickerSection>[],
    this.onFileOut,
    this.onPlace,
    this.anchor,
    this.onTickAll,
    super.key,
  });

  final List<String> selected;
  final AppToggled onToggled;
  final EdgeInsets padding;

  /// Only for this device's policy: an issued key applies on another device,
  /// whose uids are its own.
  final bool namesSharedUid;

  /// Scrolls away above the search, so it steals no rows from the list once
  /// the apps are reached.
  final Widget? header;

  /// Offered on a held finger, a right click and the menu key. With it a row
  /// can be dragged into a section and out of it.
  final List<AppMenuEntry> Function(String package)? rowMenu;

  /// What the app took, for any row, ticked or not.
  final String? Function(String package)? usageOf;

  /// What another list does with the app, ahead of its usage.
  final String? Function(String package)? noteOf;

  /// Non-null while apps are being picked out for one action, when a tap picks
  /// rather than ticks. Only chosen ones are listed, unless [picksAny].
  final Set<String>? selection;
  final ValueChanged<Set<String>>? onSelection;

  /// Whether any app may be picked out, chosen or not. The rows then say which
  /// are chosen, their checkbox being the pick.
  final bool picksAny;

  /// Under the search, each holding its apps instead of the list.
  final List<AppPickerSection> sections;

  /// Apps of a section let go over the list.
  final AppFiler? onFileOut;

  /// An app let go beside one in a section, which keeps the order it is given.
  final AppPlacer? onPlace;

  /// Where a Shift range starts, kept by whoever also extends it by keys.
  final AppPickAnchor<String>? anchor;

  /// Offered in the filter menu where given, with the installed apps the
  /// filter shows unticked.
  final ValueChanged<List<String>>? onTickAll;

  @override
  ConsumerState<AppPicker> createState() => _AppPickerState();
}

typedef AppPlacer = FutureOr<void> Function(
  List<String> apps,
  String beside, {
  required bool after,
});

typedef AppFiler = FutureOr<void> Function(List<String> apps);

/// Apps filed apart: they leave the list and stand in [build]'s card, still
/// under the search.
final class AppPickerSection {
  const AppPickerSection({required this.members, required this.build});

  final Set<String> members;

  /// [narrowed] is set while a search runs, which opens a folded section.
  final Widget Function(BuildContext context, List<Widget> rows, bool narrowed)
  build;
}

class _AppPickerState extends ConsumerState<AppPicker> {
  final AppPickAnchor<String> _anchor = AppPickAnchor();

  String _query = '';

  /// Starts over on every visit, unlike the remembered half of the menu.
  AppsShown _shown = AppsShown.all;
  AppsOrder _order = AppsOrder.name;

  @override
  Widget build(BuildContext context) {
    final padding = widget.padding;
    final sides = EdgeInsets.only(left: padding.left, right: padding.right);
    final search = Row(
      children: [
        Expanded(
          child: SearchField(
            hint: AppLocalizations.of(context).splitSearch,
            query: _query,
            onQuery: (value) => setState(() => _query = value),
          ),
        ),
        _FilterButton(
          shown: _shown,
          order: _order,
          onShown: (value) => setState(() => _shown = value),
          onOrder: (value) => setState(() => _order = value),
          every: _every(AppLocalizations.of(context)),
        ),
      ],
    );
    _AppList list(_Part part, EdgeInsets padding) => _AppList(
      part: part,
      padding: padding,
      selected: widget.selected,
      onToggled: widget.onToggled,
      query: _query,
      shown: _shown,
      order: _order,
      namesSharedUid: widget.namesSharedUid,
      rowMenu: widget.rowMenu,
      usageOf: widget.usageOf,
      noteOf: widget.noteOf,
      selection: widget.selection,
      onSelection: widget.onSelection,
      picksAny: widget.picksAny,
      anchor: widget.anchor ?? _anchor,
      sections: widget.sections,
      onFileOut: widget.onFileOut,
      onPlace: widget.onPlace,
    );
    final header = widget.header;
    final l10n = AppLocalizations.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        // Picking out lists the apps in one place, sections and all.
        if (widget.sections.isNotEmpty &&
            widget.selection == null &&
            AppPairedLists.fits(context, constraints.maxWidth, sides)) {
          return AppPairedLists(
            column: sides,
            bottom: EdgeInsets.only(bottom: padding.bottom),
            top: Padding(
              padding: EdgeInsets.only(bottom: context.spacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (header != null) ...[
                    header,
                    SizedBox(height: context.spacing.md),
                  ],
                  search,
                ],
              ),
            ),
            start: [
              SliverToBoxAdapter(
                child: AppSectionHeader(title: l10n.splitUngrouped),
              ),
              list(_Part.rows, EdgeInsets.zero),
            ],
            end: [
              SliverToBoxAdapter(
                child: AppSectionHeader(title: l10n.splitCategories),
              ),
              list(_Part.sections, EdgeInsets.zero),
            ],
          );
        }
        // One scroll for the header and the apps, so a drag anywhere moves both.
        return CustomScrollView(
          slivers: [
            if (header != null)
              SliverPadding(
                padding: sides.copyWith(bottom: context.spacing.md),
                sliver: SliverToBoxAdapter(child: header),
              ),
            PinnedHeaderSliver(
              child: Padding(
                padding: sides.copyWith(bottom: context.spacing.md),
                child: search,
              ),
            ),
            // Cut at the pinned search, so the wallpaper under glass shows behind it.
            SliverClipRect(sliver: list(_Part.all, padding)),
          ],
        );
      },
    );
  }

  /// Null where nothing is offered for every app shown at once.
  _Every? _every(AppLocalizations l10n) {
    if (widget.selection case final picked?) {
      final onSelection = widget.onSelection;
      if (!widget.picksAny || onSelection == null) return null;
      return (
        label: l10n.appGroupSelectShown,
        apps: () => _shownOutside(picked),
        onAll: (apps) => onSelection({...picked, ...apps}),
      );
    }
    final onTickAll = widget.onTickAll;
    if (onTickAll == null) return null;
    return (
      label: l10n.appSplitTickAll,
      apps: () => _shownOutside(widget.selected.toSet()),
      onAll: onTickAll,
    );
  }

  List<String> _shownOutside(Set<String> taken) {
    final installed = ref.read(installedAppsProvider).value;
    if (installed == null) return const [];
    final chosen = widget.selected.toSet();
    return [
      for (final app in viewApps(
        installed,
        query: _query,
        chosen: chosen,
        shown: _shown,
        showSystem: ref.read(showSystemAppsProvider),
      ))
        if (!taken.contains(app.packageName)) app.packageName,
    ];
  }
}

/// What the filter menu offers for [apps], asked for when it opens.
typedef _Every = ({
  String label,
  List<String> Function() apps,
  ValueChanged<List<String>> onAll,
});

class _FilterButton extends ConsumerWidget {
  const _FilterButton({
    required this.shown,
    required this.order,
    required this.onShown,
    required this.onOrder,
    required this.every,
  });

  final AppsShown shown;
  final AppsOrder order;
  final ValueChanged<AppsShown> onShown;
  final ValueChanged<AppsOrder> onOrder;
  final _Every? every;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Builder(
    builder: (context) => AppIconButton(
      icon: AppIcons.filter,
      tooltip: AppLocalizations.of(context).splitFilters,
      onPressed: () => unawaited(_open(context, ref)),
    ),
  );

  Future<void> _open(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final box = context.findRenderObject();
    final system = ref.read(showSystemAppsProvider);
    final view = ref.read(appsViewControllerProvider);
    final every = this.every;
    final left = every?.apps();

    AppMenuItem choice<T>(
      String label,
      T value,
      T current,
      void Function(T) pick,
    ) => AppMenuItem(
      label: label,
      icon: value == current ? AppIcons.check : null,
      onSelected: () => pick(value),
    );

    return showAppMenu(
      context: context,
      at: box is RenderBox
          ? box.localToGlobal(box.size.center(Offset.zero))
          : Offset.zero,
      entries: [
        if (every != null && left != null) ...[
          AppMenuItem(
            label: every.label,
            icon: AppIcons.success,
            enabled: left.isNotEmpty,
            onSelected: () => every.onAll(left),
          ),
          const AppMenuDivider(),
        ],
        choice(l10n.appSplitShowAll, AppsShown.all, shown, onShown),
        choice(l10n.appSplitShowChosen, AppsShown.chosen, shown, onShown),
        choice(l10n.appSplitShowRest, AppsShown.rest, shown, onShown),
        const AppMenuDivider(),
        AppMenuItem(
          label: l10n.appSplitSystemApps,
          icon: system ? AppIcons.check : null,
          onSelected: () => unawaited(
            ref.read(showSystemAppsProvider.notifier).setShown(shown: !system),
          ),
        ),
        const AppMenuDivider(),
        choice(l10n.appSplitOrderName, AppsOrder.name, order, onOrder),
        choice(l10n.appSplitOrderChosen, AppsOrder.chosenFirst, order, onOrder),
        const AppMenuDivider(),
        AppMenuItem(
          label: l10n.appSplitViewList,
          icon: view == AppsView.list ? AppIcons.check : AppIcons.viewList,
          onSelected: () => unawaited(
            ref.read(appsViewControllerProvider.notifier).select(AppsView.list),
          ),
        ),
        AppMenuItem(
          label: l10n.appSplitViewGrid,
          icon: view == AppsView.grid ? AppIcons.check : AppIcons.viewGrid,
          onSelected: () => unawaited(
            ref.read(appsViewControllerProvider.notifier).select(AppsView.grid),
          ),
        ),
        const AppMenuDivider(),
        AppMenuItem(
          label: l10n.appSplitRefresh,
          icon: AppIcons.reconnect,
          onSelected: () => ref.invalidate(installedAppsProvider),
        ),
      ],
    );
  }
}

/// Which of the apps a sliver holds: side by side the sections stand apart
/// from the rest.
enum _Part { all, sections, rows }

class _AppList extends ConsumerWidget {
  const _AppList({
    required this.part,
    required this.padding,
    required this.selected,
    required this.onToggled,
    required this.query,
    required this.shown,
    required this.order,
    required this.namesSharedUid,
    required this.rowMenu,
    required this.usageOf,
    required this.noteOf,
    required this.selection,
    required this.onSelection,
    required this.picksAny,
    required this.anchor,
    required this.sections,
    required this.onFileOut,
    required this.onPlace,
  });

  final _Part part;
  final EdgeInsets padding;
  final List<String> selected;
  final AppToggled onToggled;
  final Set<String>? selection;
  final ValueChanged<Set<String>>? onSelection;
  final bool picksAny;
  final AppPickAnchor<String> anchor;
  final String query;
  final AppsShown shown;
  final AppsOrder order;
  final bool namesSharedUid;
  final List<AppMenuEntry> Function(String package)? rowMenu;
  final String? Function(String package)? usageOf;
  final String? Function(String package)? noteOf;
  final List<AppPickerSection> sections;
  final AppFiler? onFileOut;
  final AppPlacer? onPlace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    final installed = ref.watch(installedAppsProvider);
    if (part == _Part.sections && installed is! AsyncData) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    switch (installed) {
      case AsyncError(:final error):
        return SliverPadding(
          padding: padding,
          sliver: SliverToBoxAdapter(
            child: AppEmptyState(
              icon: AppIcons.error,
              title: l10n.appSplitFailedTitle,
              message: error is AppFailure
                  ? error.localized(l10n)
                  : l10n.appSplitFailedTitle,
              actionLabel: l10n.commonRetry,
              onAction: () => ref.invalidate(installedAppsProvider),
            ),
          ),
        );
      case AsyncData(:final value):
        final chosen = selected.toSet();
        // Picking out lists the apps in one place, filed or not.
        final filing = selection == null
            ? sections
            : const <AppPickerSection>[];
        final filed = {for (final section in filing) ...section.members};
        final rows = _RowMaker(
          installed: {for (final app in value) app.packageName},
          uidGroups: namesSharedUid
              ? sharedUidGroups(value)
              : const <String, List<InstalledApp>>{},
          chosen: chosen,
          filed: filed,
          onToggled: onToggled,
          rowMenu: rowMenu,
          usageOf: usageOf,
          noteOf: noteOf,
          selection: selection,
          onSelection: onSelection,
          picksAny: picksAny,
          anchor: anchor,
          onFileOut: onFileOut,
        );
        final sectioned = part == _Part.rows
            ? const <AppPickerSection>[]
            : filing;
        final members = sectioned.isEmpty
            ? const <InstalledApp>[]
            : _inChosenOrder(value, chosen);
        final sides = EdgeInsets.only(left: padding.left, right: padding.right);
        return SliverMainAxisGroup(
          slivers: [
            for (final section in sectioned)
              SliverPadding(
                padding: sides.copyWith(bottom: context.spacing.sm),
                sliver: SliverToBoxAdapter(
                  child: section.build(
                    context,
                    _sectionRows(context, rows, [
                      for (final app in members)
                        if (section.members.contains(app.packageName)) app,
                    ]),
                    query.trim().isNotEmpty,
                  ),
                ),
              ),
            if (part != _Part.sections)
              _Rows(
                padding: padding,
                apps: [
                  for (final app in viewApps(
                    value,
                    query: query,
                    chosen: chosen,
                    shown: selection == null || picksAny
                        ? shown
                        : AppsShown.chosen,
                    held: selection ?? const {},
                    order: order,
                    showSystem: ref.watch(showSystemAppsProvider),
                  ))
                    if (!filed.contains(app.packageName)) app,
                ],
                rows: rows,
              ),
          ],
        );
      default:
        return const SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: AppProgress()),
        );
    }
  }

  /// The chosen apps the search leaves, in the order they are [selected] in.
  List<InstalledApp> _inChosenOrder(
    List<InstalledApp> apps,
    Set<String> chosen,
  ) {
    final place = {
      for (final (index, package) in selected.indexed) package: index,
    };
    return viewApps(
      apps,
      query: query,
      chosen: chosen,
      shown: AppsShown.chosen,
      showSystem: true,
    )..sort(
      (first, second) => (place[first.packageName] ?? 0).compareTo(
        place[second.packageName] ?? 0,
      ),
    );
  }

  List<Widget> _sectionRows(
    BuildContext context,
    _RowMaker rows,
    List<InstalledApp> apps,
  ) {
    final order = [for (final app in apps) app.packageName];
    return [
      for (final app in apps)
        _beside(app.packageName, rows.listRow(context, app, order: order)),
    ];
  }

  Widget _beside(String package, Widget row) {
    final placer = onPlace;
    if (placer == null) return row;
    return AppDropSlot<String>(
      accepts: (dragged) => dragged != package,
      onDrop: (dragged, {required after}) =>
          placer(dragged, package, after: after),
      child: row,
    );
  }
}

/// Builds a row the same way in the list and in a section.
final class _RowMaker {
  const _RowMaker({
    required this.installed,
    required this.uidGroups,
    required this.chosen,
    required this.filed,
    required this.onToggled,
    required this.rowMenu,
    required this.usageOf,
    required this.noteOf,
    required this.selection,
    required this.onSelection,
    required this.picksAny,
    required this.anchor,
    required this.onFileOut,
  });

  final Set<String> installed;
  final Map<String, List<InstalledApp>> uidGroups;
  final Set<String> chosen;

  /// The apps a section lists rather than the list.
  final Set<String> filed;
  final AppToggled onToggled;
  final List<AppMenuEntry> Function(String package)? rowMenu;
  final String? Function(String package)? usageOf;
  final String? Function(String package)? noteOf;
  final Set<String>? selection;
  final ValueChanged<Set<String>>? onSelection;
  final bool picksAny;
  final AppPickAnchor<String> anchor;
  final AppFiler? onFileOut;

  void toggle(String package, {required bool checked}) =>
      onToggled(package, checked: checked);

  /// [order] is the list the press happened in, which a Shift range follows.
  void pick(String package, AppPickGesture gesture, List<String> order) =>
      onSelection?.call(anchor.pick(selection, package, gesture, order));

  /// A row of the list proper takes an app let go over it out of its section.
  /// A Ctrl or Shift press on an app that may be picked starts picking out.
  Widget listRow(
    BuildContext context,
    InstalledApp app, {
    required List<String> order,
    bool loose = false,
  }) {
    final l10n = AppLocalizations.of(context);
    final package = app.packageName;
    final checked = chosen.contains(package);
    final details = [
      if (!installed.contains(package)) l10n.keyAppsMissing,
      if (picksAny && selection != null && checked) l10n.appSplitListed,
      if (uidGroups[package] case final group?)
        sharesNetworkText(
          l10n,
          [
            for (final other in group)
              if (other.packageName != package) other,
          ],
          checked: checked,
          chosen: chosen,
        ),
      ?noteOf?.call(package),
      ?usageOf?.call(package),
    ];
    Widget row(Widget? grip) => Semantics(
      checked: selection?.contains(package) ?? checked,
      child: InstalledAppRow(
        app: app,
        grip: grip,
        onTap: () {
          final gesture = appPickGesture();
          final picks =
              onSelection != null &&
              (selection != null ||
                  ((checked || picksAny) && gesture != AppPickGesture.tap));
          if (picks) {
            pick(package, gesture, order);
          } else {
            toggle(package, checked: !checked);
          }
        },
        detail: details.isEmpty ? null : details.join(' · '),
        trailing: switch (selection) {
          final picked? => AppCheckbox(
            value: picked.contains(package),
            onChanged: (_) => pick(package, appPickGesture(), order),
            label: null,
          ),
          null => AppCheckbox(
            value: checked,
            onChanged: (value) => toggle(package, checked: value),
            label: null,
          ),
        },
      ),
    );
    final menu = rowMenu;
    if (menu == null) return row(null);
    final picked = selection;
    final dragged = AppDragRow<String>(
      data: package,
      entries: picked == null ? menu(package) : const <AppMenuEntry>[],
      carries: () =>
          picked != null && picked.contains(package) ? [...picked] : [package],
      builder: (context, grip) => row(grip),
    );
    final out = onFileOut;
    if (!loose || out == null || filed.isEmpty) return dragged;
    return AppDropZone<String>(
      accepts: filed.contains,
      onDrop: out,
      borderRadius: context.radii.mdAll,
      child: dragged,
    );
  }

  Widget cell(BuildContext context, InstalledApp app) {
    final package = app.packageName;
    final checked = chosen.contains(package);
    final cell = _AppCell(
      app: app,
      checked: checked,
      onChanged: (value) => toggle(package, checked: value),
    );
    final menu = rowMenu;
    return menu == null
        ? cell
        : AppMenuAnchor(entries: menu(package), child: cell);
  }
}

class _Rows extends ConsumerWidget {
  const _Rows({required this.padding, required this.apps, required this.rows});

  final EdgeInsets padding;
  final List<InstalledApp> apps;
  final _RowMaker rows;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    if (apps.isEmpty) {
      return SliverPadding(
        padding: padding,
        sliver: SliverToBoxAdapter(
          child: AppEmptyState(
            icon: AppIcons.info,
            title: l10n.commonNothingFound,
          ),
        ),
      );
    }

    final order = [for (final app in apps) app.packageName];
    // A grid has no room to tell a picked icon from a chosen one.
    final grid =
        rows.selection == null &&
        ref.watch(appsViewControllerProvider) == AppsView.grid;
    return SliverPadding(
      padding: padding,
      sliver: grid
          ? SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 72,
              ),
              itemCount: apps.length,
              itemBuilder: (context, index) => rows.cell(context, apps[index]),
            )
          : SliverList.builder(
              itemCount: apps.length,
              itemBuilder: (context, index) =>
                  rows.listRow(context, apps[index], order: order, loose: true),
            ),
    );
  }
}

/// The plate behind a chosen icon is square, so a run of chosen neighbours
/// reads as one block. The name is in the tooltip and the semantics.
class _AppCell extends StatelessWidget {
  const _AppCell({
    required this.app,
    required this.checked,
    required this.onChanged,
  });

  final InstalledApp app;
  final bool checked;
  final ValueChanged<bool> onChanged;

  static const double _fill = 0.62;

  static const double _packageSize = 11;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    final typography = context.typography;

    return Tooltip(
      preferBelow: false,
      richMessage: TextSpan(
        children: [
          TextSpan(text: app.label),
          if (app.name != null)
            TextSpan(
              text: '\n${app.packageName}',
              style: typography.label.copyWith(
                color: colors.textMuted,
                fontSize: _packageSize,
              ),
            ),
        ],
      ),
      child: Semantics(
        button: true,
        selected: checked,
        label: app.label,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final side = constraints.biggest.shortestSide;
            return InkWell(
              onTap: () => onChanged(!checked),
              child: Center(
                child: AnimatedContainer(
                  duration: context.motion.menu,
                  curve: context.motion.standard,
                  width: side,
                  height: side,
                  alignment: Alignment.center,
                  color: checked ? colors.accent : Colors.transparent,
                  child: InstalledAppIcon(
                    packageName: app.packageName,
                    hasIcon: app.hasIcon,
                    size: side * _fill,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
