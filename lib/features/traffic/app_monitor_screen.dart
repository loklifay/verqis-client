import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/traffic/app_group_reach.dart';
import '../../data/traffic/app_traffic.dart';
import '../../domain/settings/app_monitor_look.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/byte_rate.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/in_sight.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/search_field.dart';
import 'app_groups.dart';
import 'app_monitor_look_providers.dart';
import 'app_monitor_providers.dart';
import 'app_monitor_table.dart';
import 'installed_app_icon.dart';
import 'shared_network_text.dart';
import 'traffic_providers.dart';

/// From this width a row lays its numbers out in columns under named heads.
const double _tableWidth = 840;

/// Wider than a settings screen: the columns would leave the name no room.
const double _contentWidth = 1120;

class AppMonitorScreen extends ConsumerStatefulWidget {
  const AppMonitorScreen({super.key});

  @override
  ConsumerState<AppMonitorScreen> createState() => _AppMonitorScreenState();
}

class _AppMonitorScreenState extends ConsumerState<AppMonitorScreen>
    with InSight {
  AppMonitorOrder _order = AppMonitorOrder.total;
  bool _reversed = false;
  AppMonitorRoute _route = AppMonitorRoute.all;
  AppMonitorActivity _activity = AppMonitorActivity.all;
  String _query = '';

  /// The routes whose group is folded, by whether they go through the tunnel.
  final Set<bool> _folded = {};

  /// Usage access is granted on a system page, so returning from it asks again.
  @override
  void onInSight({required bool inSight}) =>
      ref.read(appMonitorProvider.notifier).setVisible(visible: inSight);

  /// The same order again turns it round.
  void _sort(AppMonitorOrder order) => setState(() {
    _reversed = order == _order && !_reversed;
    _order = order;
  });

  void _filter(AppMonitorRoute route) => setState(() => _route = route);

  void _filterActivity(AppMonitorActivity activity) =>
      setState(() => _activity = activity);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final state = ref.watch(appMonitorProvider);
    final policy =
        ref.watch(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
    final apps = ref.watch(monitoredAppsProvider);
    final onDesktop = ref.watch(onDesktopHostProvider);
    final table = ref.watch(appMonitorLookControllerProvider).table;
    final routing = policy.appRouting(onDesktop: onDesktop);
    bool throughTunnel(MonitoredApp monitored) =>
        routing.sendsGroupThroughTunnel(monitored.packages);
    final shown = arrangeMonitoredApps(
      apps,
      order: _order,
      reversed: _reversed,
      route: _route,
      query: _query,
      activity: _activity,
      throughTunnel: throughTunnel,
    );
    final peaks = AppMonitorPeaks.of(shown);

    final body = switch (state) {
      AppMonitorStarting() => const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: AppProgress()),
        ),
      ],
      AppMonitorNeedsAccess() => [
        SliverToBoxAdapter(
          child: AppBanner(
            kind: AppMessageKind.important,
            title: l10n.appMonitorAccessTitle,
            message: l10n.appMonitorAccessMessage,
            action: AppButton(
              label: l10n.appMonitorAccessAction,
              variant: AppButtonVariant.tonal,
              onPressed: () => unawaited(
                ref.read(appMonitorProvider.notifier).requestAccess(),
              ),
            ),
          ),
        ),
      ],
      AppMonitorFailed(:final failure) => [
        SliverFillRemaining(
          hasScrollBody: false,
          child: AppEmptyState(
            title: l10n.appMonitorFailedTitle,
            message: failure.localized(l10n),
          ),
        ),
      ],
      AppMonitorCounting() when apps.isEmpty => [
        SliverFillRemaining(
          hasScrollBody: false,
          child: AppEmptyState(
            title: l10n.appMonitorEmptyTitle,
            message: l10n.appMonitorEmptyMessage,
          ),
        ),
      ],
      AppMonitorCounting() => [
        _Rows(
          shown: shown,
          table: table,
          peaks: peaks,
          policy: policy,
          routing: routing,
          onDesktop: onDesktop,
          throughTunnel: throughTunnel,
          order: _order,
          reversed: _reversed,
          route: _route,
          folded: _folded,
          onSort: _sort,
          onRoute: _filter,
          onFold: (tunnel) => setState(
            () => _folded.contains(tunnel)
                ? _folded.remove(tunnel)
                : _folded.add(tunnel),
          ),
        ),
      ],
    };
    final counting = state is AppMonitorCounting && apps.isNotEmpty;

    return AppScreen(
      title: l10n.appMonitorTitle,
      maxContentWidth: _contentWidth,
      menu: [
        for (final order in const [
          AppMonitorOrder.total,
          AppMonitorOrder.received,
          AppMonitorOrder.sent,
          AppMonitorOrder.rate,
          AppMonitorOrder.name,
        ])
          AppMenuItem(
            label: _orderLabel(order, l10n),
            icon: _orderIcon(order),
            checked: order == _order,
            onSelected: () => _sort(order),
          ),
        const AppMenuDivider(),
        ...appMonitorRouteEntries(_route, l10n, _filter),
        const AppMenuDivider(),
        for (final activity in AppMonitorActivity.values)
          AppMenuItem(
            label: _activityLabel(activity, l10n),
            icon: _activityIcon(activity),
            checked: activity == _activity,
            onSelected: () => _filterActivity(activity),
          ),
        if (MediaQuery.sizeOf(context).width >= _tableWidth) ...[
          const AppMenuDivider(),
          AppMenuItem(
            label: l10n.appMonitorLookAction,
            icon: AppIcons.viewGrid,
            onSelected: () =>
                GoRouter.of(context)
                    .openSetting(SettingLink.appearanceAppMonitor),
          ),
        ],
      ],
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(bottom: spacing.md),
            child: _Header(
              policy: policy,
              onDesktop: onDesktop,
              table: table,
              apps: counting ? apps : null,
              shown: counting ? shown : null,
              query: _query,
              onQuery: (query) => setState(() => _query = query),
              activity: _activity,
              onActivity: _filterActivity,
            ),
          ),
        ),
        ...body,
      ],
    );
  }

  static String _orderLabel(AppMonitorOrder order, AppLocalizations l10n) =>
      switch (order) {
        AppMonitorOrder.total => l10n.appMonitorSortTotal,
        AppMonitorOrder.received => l10n.appMonitorSortReceived,
        AppMonitorOrder.sent => l10n.appMonitorSortSent,
        AppMonitorOrder.rate ||
        AppMonitorOrder.receivedRate ||
        AppMonitorOrder.sentRate => l10n.appMonitorSortRate,
        AppMonitorOrder.name => l10n.appMonitorSortName,
      };

  static IconData _activityIcon(AppMonitorActivity activity) =>
      switch (activity) {
        AppMonitorActivity.all => AppIcons.viewList,
        AppMonitorActivity.running => AppIcons.appsRunning,
        AppMonitorActivity.quiet => AppIcons.appsQuiet,
      };

  static IconData _orderIcon(AppMonitorOrder order) => switch (order) {
    AppMonitorOrder.total => AppIcons.sortByAmount,
    AppMonitorOrder.received => AppIcons.download,
    AppMonitorOrder.sent => AppIcons.upload,
    AppMonitorOrder.rate ||
    AppMonitorOrder.receivedRate ||
    AppMonitorOrder.sentRate => AppIcons.sortByRate,
    AppMonitorOrder.name => AppIcons.sortByName,
  };
}

String _activityLabel(AppMonitorActivity activity, AppLocalizations l10n) =>
    switch (activity) {
      AppMonitorActivity.all => l10n.appMonitorFilterAll,
      AppMonitorActivity.running => l10n.appMonitorActivityRunning,
      AppMonitorActivity.quiet => l10n.appMonitorActivityQuiet,
    };

/// What all of the shown apps took, since when, and the search. The split
/// list's state matters only where acting on a row would change it.
class _Header extends StatelessWidget {
  const _Header({
    required this.policy,
    required this.onDesktop,
    required this.table,
    required this.apps,
    required this.shown,
    required this.query,
    required this.onQuery,
    required this.activity,
    required this.onActivity,
  });

  final TrafficPolicy policy;
  final bool onDesktop;
  final AppMonitorTable table;

  /// Null until there is something counted to sum.
  final List<MonitoredApp>? apps;
  final List<MonitoredApp>? shown;
  final String query;
  final ValueChanged<String> onQuery;
  final AppMonitorActivity activity;
  final ValueChanged<AppMonitorActivity> onActivity;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final all = apps;
    final rows = shown ?? const <MonitoredApp>[];
    var received = 0;
    var sent = 0;
    var receivedRate = 0.0;
    var sentRate = 0.0;
    for (final MonitoredApp(:row) in rows) {
      received += row.received;
      sent += row.sent;
      receivedRate += row.receivedPerSecond ?? 0;
      sentRate += row.sentPerSecond ?? 0;
    }
    final note = [
      onDesktop ? l10n.appMonitorNote : l10n.appMonitorNoteToday,
      if (all != null && rows.length < all.length)
        l10n.appMonitorShown(rows.length, all.length),
    ].join(' · ');
    final noteText = Text(
      note,
      style: typography.label.copyWith(color: colors.textSecondary),
    );
    final search = SearchField(
      hint: onDesktop
          ? l10n.appMonitorSearchProgram
          : l10n.appMonitorSearchPackage,
      query: query,
      onQuery: onQuery,
    );
    final tiles = all != null && table.summary == AppMonitorSummary.tiles;
    final totals = Text(
      l10n.appMonitorDirections(
        formatByteAmount(received, l10n),
        formatByteAmount(sent, l10n),
      ),
      style: typography.title.copyWith(
        color: colors.textPrimary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tiles) ...[
          Row(
            children: [
              Expanded(
                child: _Tile(
                  icon: AppIcons.download,
                  label: l10n.appMonitorColumnReceived,
                  value: formatByteAmount(received, l10n),
                ),
              ),
              SizedBox(width: spacing.md),
              Expanded(
                child: _Tile(
                  icon: AppIcons.upload,
                  label: l10n.appMonitorColumnSent,
                  value: formatByteAmount(sent, l10n),
                ),
              ),
              SizedBox(width: spacing.md),
              Expanded(
                child: _Tile(
                  icon: AppIcons.sortByRate,
                  label: l10n.appMonitorNow,
                  value: l10n.appMonitorDirections(
                    formatByteRate(receivedRate.round(), l10n),
                    formatByteRate(sentRate.round(), l10n),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: spacing.md),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < _tableWidth) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (all != null && !tiles) ...[
                    totals,
                    SizedBox(height: spacing.xs),
                  ],
                  noteText,
                  SizedBox(height: spacing.md),
                  search,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    if (all != null && !tiles) ...[
                      totals,
                      SizedBox(width: spacing.md),
                    ],
                    Expanded(child: noteText),
                  ],
                ),
                SizedBox(height: spacing.md),
                Row(
                  children: [
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 360),
                        child: search,
                      ),
                    ),
                    SizedBox(width: spacing.md),
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: AppSegmented<AppMonitorActivity>(
                          segments: [
                            for (final activity in AppMonitorActivity.values)
                              AppSegment(
                                value: activity,
                                label: _activityLabel(activity, l10n),
                              ),
                          ],
                          value: activity,
                          onChanged: onActivity,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
        if (!policy.appListActs(onDesktop: onDesktop))
          AppHint(
            title: l10n.appBypassSuggestTurnsOn,
            text: policy.bypassingAppsReplacesList(onDesktop: onDesktop)
                ? l10n.appMonitorReplaces
                : null,
          ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AppCard(
      child: Row(
        children: [
          Icon(icon, size: AppIconSize.md, color: colors.textMuted),
          SizedBox(width: context.spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.typography.label.copyWith(
                    color: colors.textMuted,
                  ),
                ),
                Text(
                  value,
                  maxLines: 2,
                  style: context.typography.subtitle.copyWith(
                    color: colors.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Rows extends StatelessWidget {
  const _Rows({
    required this.shown,
    required this.table,
    required this.peaks,
    required this.policy,
    required this.routing,
    required this.onDesktop,
    required this.throughTunnel,
    required this.order,
    required this.reversed,
    required this.route,
    required this.folded,
    required this.onSort,
    required this.onRoute,
    required this.onFold,
  });

  final List<MonitoredApp> shown;
  final AppMonitorTable table;
  final AppMonitorPeaks peaks;
  final TrafficPolicy policy;
  final AppRouting routing;
  final bool onDesktop;
  final bool Function(MonitoredApp) throughTunnel;
  final AppMonitorOrder order;
  final bool reversed;
  final AppMonitorRoute route;
  final Set<bool> folded;
  final ValueChanged<AppMonitorOrder> onSort;
  final ValueChanged<AppMonitorRoute> onRoute;
  final ValueChanged<bool> onFold;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    Widget list(List<MonitoredApp> apps) => SliverList.builder(
      itemCount: apps.length,
      itemBuilder: (context, index) {
        final monitored = apps[index];
        return LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth >= _tableWidth
              ? _WideRow(
                  monitored: monitored,
                  table: table,
                  peaks: peaks,
                  policy: policy,
                  routing: routing,
                  onDesktop: onDesktop,
                  throughTunnel: throughTunnel(monitored),
                  striped: table.stripes && index.isOdd,
                )
              : _MonitorRow(
                  monitored: monitored,
                  policy: policy,
                  routing: routing,
                  onDesktop: onDesktop,
                  throughTunnel: throughTunnel(monitored),
                  share: AppMonitorPeaks.fraction(
                    monitored.row.total,
                    peaks.total,
                  ),
                ),
        );
      },
    );

    final groups = table.grouped
        ? [
            for (final tunnel in const [true, false])
              if (shown.where((app) => throughTunnel(app) == tunnel).toList()
                  case final apps when apps.isNotEmpty)
                (tunnel, apps),
          ]
        : null;

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: LayoutBuilder(
            builder: (context, constraints) =>
                constraints.maxWidth < _tableWidth
                ? const SizedBox.shrink()
                : AppMonitorHeads(
                    table: table,
                    order: order,
                    reversed: reversed,
                    route: route,
                    onSort: onSort,
                    onRoute: onRoute,
                  ),
          ),
        ),
        if (shown.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: AppEmptyState(title: l10n.commonNothingFound),
          )
        else if (groups != null)
          for (final (tunnel, apps) in groups) ...[
            SliverToBoxAdapter(
              child: AppMonitorGroupHead(
                tunnel: tunnel,
                apps: apps,
                open: !folded.contains(tunnel),
                onTap: () => onFold(tunnel),
              ),
            ),
            AppSliverReveal(
              sliver: folded.contains(tunnel) ? null : list(apps),
            ),
          ]
        else
          list(shown),
      ],
    );
  }
}

/// The menu of a row and what its route's switch does: the menu's first
/// action, which always turns the route round.
({List<AppMenuEntry> entries, VoidCallback? flip}) _rowActions(
  BuildContext context,
  WidgetRef ref,
  AppLocalizations l10n, {
  required MonitoredApp monitored,
  required TrafficPolicy policy,
  required AppRouting routing,
  required bool onDesktop,
}) {
  final app = monitored.app;
  final chosen = monitored.packages.where(routing.isChosen).toSet();
  final controller = ref.read(trafficPolicyControllerProvider.notifier);
  final toasts = ref.read(toastQueueProvider.notifier);
  final monitor = ref.read(appMonitorProvider.notifier);
  Future<void> unlist() async {
    final unlisted = await controller.unlistApps(chosen, onDesktop: onDesktop);
    if (unlisted case Failure(:final failure)) toasts.failure(failure, l10n);
  }

  Future<void> tell(Future<Result<AppListsNamed>> edit) async {
    switch (await edit) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success(value: final left):
        if (!context.mounted) return;
        if (leftOffGroupText(ref, l10n, left) case final String told) {
          toasts.info(told);
        }
    }
  }

  /// Off the list, the last app of «only these» would stay in the tunnel with
  /// every other.
  Future<void> sendPast() async {
    final agreed = await showAppConfirm(
      context: context,
      title: l10n.appMonitorExclude,
      message: l10n.appMonitorEmptiesList,
      subject: app.label,
      subjectPrivacy: PrivacyCategory.rules,
      confirmLabel: l10n.appMonitorExclude,
      icon: AppIcons.warning,
    );
    if (!agreed || !context.mounted) return;
    await tell(controller.bypassApps(chosen, onDesktop: onDesktop));
  }

  final acts = policy.appListActs(onDesktop: onDesktop);
  final listed = acts && chosen.isNotEmpty;
  final including = policy.appsOnlyListed(onDesktop: onDesktop);
  final last = listed && policy.bypassEmptiesList(chosen, onDesktop: onDesktop);
  final program = switch (monitored.row.owner) {
    ProgramOwner() => true,
    UidOwner() => false,
  };
  final VoidCallback? flip = monitored.sandboxed
      ? null
      : last
      ? () => unawaited(sendPast())
      : listed
      ? () => unawaited(unlist())
      : () => unawaited(
          tell(controller.listApp(app.packageName, onDesktop: onDesktop)),
        );

  return (
    flip: flip,
    entries: [
      if (flip != null) ...[
        AppMenuItem(
          label: last
              ? l10n.appMonitorExclude
              : listed
              ? l10n.appMonitorUnlist
              : including
              ? l10n.appMonitorInclude
              : l10n.appMonitorExclude,
          icon: last
              ? AppIcons.transport
              : listed
              ? AppIcons.close
              : including
              ? AppIcons.security
              : AppIcons.transport,
          onSelected: flip,
        ),
        if (monitored.sharing.isNotEmpty)
          AppMenuItem(
            label: sharesNetworkText(
              l10n,
              monitored.sharing,
              checked: chosen.contains(app.packageName),
              chosen: acts ? chosen : const {},
            ),
            icon: AppIcons.info,
            enabled: false,
            onSelected: () {},
          ),
        const AppMenuDivider(),
      ] else ...[
        AppMenuItem(
          label: l10n.appMonitorSandboxed,
          icon: AppIcons.info,
          enabled: false,
          onSelected: () {},
        ),
        const AppMenuDivider(),
      ],
      AppMenuItem(
        label: l10n.appMonitorCopyName,
        icon: AppIcons.copy,
        onSelected: () => unawaited(copyText(ref, l10n, app.label)),
      ),
      AppMenuItem(
        label: program ? l10n.appMonitorCopyPath : l10n.appMonitorCopyPackage,
        icon: AppIcons.copy,
        onSelected: () => unawaited(copyText(ref, l10n, app.packageName)),
      ),
      AppMenuItem(
        label: program ? l10n.appMonitorShowInFolder : l10n.appMonitorAppInfo,
        icon: program ? AppIcons.showInFolder : AppIcons.info,
        onSelected: () => unawaited(() async {
          if (!await monitor.showApp(app.packageName)) {
            toasts.error(l10n.appMonitorShowFailed);
          }
        }()),
      ),
    ],
  );
}

class _WideRow extends ConsumerWidget {
  const _WideRow({
    required this.monitored,
    required this.table,
    required this.peaks,
    required this.policy,
    required this.routing,
    required this.onDesktop,
    required this.throughTunnel,
    required this.striped,
  });

  final MonitoredApp monitored;
  final AppMonitorTable table;
  final AppMonitorPeaks peaks;
  final TrafficPolicy policy;
  final AppRouting routing;
  final bool onDesktop;
  final bool throughTunnel;
  final bool striped;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = _rowActions(
      context,
      ref,
      AppLocalizations.of(context),
      monitored: monitored,
      policy: policy,
      routing: routing,
      onDesktop: onDesktop,
    );
    return AppMonitorTableRow(
      monitored: monitored,
      table: table,
      peaks: peaks,
      route: AppMonitorRouteOf(
        throughTunnel: throughTunnel,
        sandboxed: monitored.sandboxed,
      ),
      onDesktop: onDesktop,
      entries: actions.entries,
      onRoute: actions.flip,
      striped: striped,
    );
  }
}

const double _iconSize = 32;

/// A row of a narrow window: the values stacked under the name, and the whole
/// row opens the menu, as it has no room to spare for a button.
class _MonitorRow extends ConsumerWidget {
  const _MonitorRow({
    required this.monitored,
    required this.policy,
    required this.routing,
    required this.onDesktop,
    required this.throughTunnel,
    required this.share,
  });

  final MonitoredApp monitored;
  final TrafficPolicy policy;
  final AppRouting routing;
  final bool onDesktop;
  final bool throughTunnel;

  /// Of the busiest app shown, for the bar under the name.
  final double share;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final app = monitored.app;
    final row = monitored.row;
    final entries = _rowActions(
      context,
      ref,
      l10n,
      monitored: monitored,
      policy: policy,
      routing: routing,
      onDesktop: onDesktop,
    ).entries;

    final muted = context.typography.label.copyWith(color: colors.textMuted);
    final numbers = muted.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final tunnelled = throughTunnel && !monitored.sandboxed;
    final route = Text(
      monitored.sandboxed
          ? l10n.appMonitorSandboxed
          : throughTunnel
          ? l10n.appMonitorThroughTunnel
          : l10n.appMonitorBypassing,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: muted.copyWith(
        color: tunnelled ? colors.accentText : colors.textMuted,
      ),
    );
    final subtitle = switch (app.name) {
      null => null,
      _ when onDesktop => PrivateText(
        app.packageName,
        category: PrivacyCategory.rules,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: muted,
      ),
      _ => Text(
        app.packageName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: muted,
      ),
    };
    Text number(String text) => Text(text, maxLines: 1, style: numbers);

    return AppMenuAnchor(
      entries: entries,
      opensOnTap: true,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: spacing.md,
          vertical: spacing.sm,
        ),
        child: Row(
          children: [
            InstalledAppIcon(
              packageName: app.packageName,
              hasIcon: app.hasIcon,
              size: _iconSize,
            ),
            SizedBox(width: spacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          app.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.typography.body,
                        ),
                      ),
                      SizedBox(width: spacing.sm),
                      Text(
                        formatByteAmount(row.total, l10n),
                        maxLines: 1,
                        style: context.typography.body.copyWith(
                          color: colors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  ?subtitle,
                  SizedBox(height: spacing.xs),
                  AppMonitorShareBar(
                    share: share,
                    color: tunnelled ? colors.accentText : colors.textMuted,
                  ),
                  SizedBox(height: spacing.xs),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: route),
                      SizedBox(width: spacing.sm),
                      number(
                        l10n.appMonitorDirections(
                          formatByteAmount(row.received, l10n),
                          formatByteAmount(row.sent, l10n),
                        ),
                      ),
                    ],
                  ),
                  if ((row.receivedPerSecond, row.sentPerSecond) case (
                    final double received,
                    final double sent,
                  ))
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: number(
                        l10n.appMonitorDirections(
                          formatByteRate(received.round(), l10n),
                          formatByteRate(sent.round(), l10n),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
