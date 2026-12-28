import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/app_monitor_look.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/byte_rate.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/private_text.dart';
import 'app_monitor_providers.dart';
import 'installed_app_icon.dart';

/// The largest of each figure among the rows shown, for the cells' shading
/// and the share bars.
@immutable
final class AppMonitorPeaks {
  const AppMonitorPeaks({
    this.total = 0,
    this.received = 0,
    this.sent = 0,
    this.receivedRate = 0,
    this.sentRate = 0,
  });

  factory AppMonitorPeaks.of(List<MonitoredApp> apps) {
    var peaks = const AppMonitorPeaks();
    for (final MonitoredApp(:row) in apps) {
      peaks = AppMonitorPeaks(
        total: math.max(peaks.total, row.total),
        received: math.max(peaks.received, row.received),
        sent: math.max(peaks.sent, row.sent),
        receivedRate: math.max(peaks.receivedRate, row.receivedPerSecond ?? 0),
        sentRate: math.max(peaks.sentRate, row.sentPerSecond ?? 0),
      );
    }
    return peaks;
  }

  final int total;
  final int received;
  final int sent;
  final double receivedRate;
  final double sentRate;

  static double fraction(num value, num peak) =>
      peak <= 0 ? 0 : (value / peak).clamp(0, 1).toDouble();
}

/// How a route reads in a row.
@immutable
final class AppMonitorRouteOf {
  const AppMonitorRouteOf({
    required this.throughTunnel,
    required this.sandboxed,
  });

  final bool throughTunnel;
  final bool sandboxed;

  bool get tunnelled => throughTunnel && !sandboxed;

  String short(AppLocalizations l10n) => sandboxed
      ? l10n.appMonitorRouteSandboxed
      : throughTunnel
      ? l10n.appMonitorFilterTunnel
      : l10n.appMonitorFilterBypassing;

  String long(AppLocalizations l10n) => sandboxed
      ? l10n.appMonitorSandboxed
      : throughTunnel
      ? l10n.appMonitorThroughTunnel
      : l10n.appMonitorBypassing;

  IconData get glyph => sandboxed
      ? AppIcons.info
      : throughTunnel
      ? AppIcons.tunnel
      : AppIcons.transport;
}

/// The widths and gaps every row and the heads share, so their cells line up.
final class _Grid {
  _Grid(BuildContext context, this.table)
    : spacing = context.spacing,
      compact = table.density == AppMonitorDensity.compact;

  final AppMonitorTable table;
  final AppSpacing spacing;
  final bool compact;

  static const double _glyph = 28;

  double get iconSize => compact ? 20 : 32;

  bool get shaded => table.shading != AppMonitorShading.none || table.gridLines;

  double get cellInset => shaded ? spacing.sm : 0;

  double get rowInset => compact ? spacing.xs : spacing.sm;

  bool get hasMenuButton => !compact;

  double width(AppMonitorColumn column) => switch (column) {
    AppMonitorColumn.share => 140,
    AppMonitorColumn.total =>
      table.drawsTotalDetail && table.totalDetail ? 168 : 96,
    AppMonitorColumn.received || AppMonitorColumn.sent => 88,
    AppMonitorColumn.rate => table.rates == AppMonitorRates.split ? 100 : 128,
  };

  /// Null while each figure picks its own unit.
  ByteScale? get scale => switch (table.units) {
    AppMonitorUnits.auto => null,
    AppMonitorUnits.kilobytes => ByteScale.kilobytes,
    AppMonitorUnits.megabytes => ByteScale.megabytes,
    AppMonitorUnits.gigabytes => ByteScale.gigabytes,
  };

  String amount(int bytes, AppLocalizations l10n) => switch (scale) {
    final scale? => formatByteFigure(bytes, scale),
    null => formatByteAmount(bytes, l10n),
  };

  /// What the head says under its name when the cells carry no unit.
  String? unit(AppLocalizations l10n, {bool perSecond = false}) =>
      switch (scale) {
        final scale? => byteScaleUnit(scale, l10n, perSecond: perSecond),
        null => null,
      };

  static const double _dot = 16;

  double get routeWidth => switch (table.route) {
    AppMonitorRouteMark.tag => 128,
    AppMonitorRouteMark.text => 112,
    AppMonitorRouteMark.toggle => 112,
    AppMonitorRouteMark.glyph => _glyph,
  };

  /// Between two cells: a hairline in a grid, air otherwise.
  Widget gap(BuildContext context) => table.gridLines
      ? SizedBox(width: 1, child: ColoredBox(color: context.colors.background))
      : SizedBox(width: compact ? spacing.lg : spacing.xl);

  /// [dot] stands first where the table draws one, [lead] is the route's
  /// glyph cell, [icon] the app's, [name] fills the rest. [cells] follow in
  /// the order of [AppMonitorTable.ordered].
  List<Widget> line(
    BuildContext context, {
    required Widget? dot,
    required Widget? lead,
    required Widget icon,
    required Widget name,
    required List<Widget> cells,
    required Widget? route,
    required Widget? trailing,
  }) => [
    if (table.activityDot) SizedBox(width: _dot, child: dot),
    if (lead != null) SizedBox(width: _glyph, child: lead),
    icon,
    SizedBox(width: compact ? spacing.sm : spacing.md),
    Expanded(child: name),
    for (final cell in cells) ...[gap(context), cell],
    if (route != null) ...[gap(context), route],
    ?trailing,
  ];
}

/// A cell box, padded so that a grid's grounds meet their neighbours'.
/// [shade] is the cell's share of its column's largest, [lit] the colour of
/// a running rate.
class _Cell extends StatelessWidget {
  const _Cell({
    required this.grid,
    required this.child,
    this.width,
    this.shade = 0,
    this.lit,
    this.end = true,
    this.tight = false,
  });

  final _Grid grid;
  final Widget child;
  final double? width;
  final double shade;
  final Color? lit;
  final bool end;

  /// For a control whose own box is already as tall as a row may be.
  final bool tight;

  @override
  Widget build(BuildContext context) {
    final ground = switch (grid.table.shading) {
      AppMonitorShading.gradient when shade > 0 =>
        context.colors.accent.withValues(alpha: 0.04 + 0.2 * shade),
      AppMonitorShading.activity => lit?.withValues(alpha: 0.45),
      _ => null,
    };
    return Container(
      width: width,
      color: ground,
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: grid.cellInset,
        vertical: tight ? 0 : grid.rowInset,
      ),
      alignment: end
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: child,
    );
  }
}

TextStyle _figures(BuildContext context) => context.typography.label.copyWith(
  color: context.colors.textSecondary,
  fontFeatures: const [FontFeature.tabularFigures()],
);

TextStyle _muted(BuildContext context) =>
    context.typography.label.copyWith(color: context.colors.textMuted);

/// The heads over the wide table. A press sorts by a figure, a second press
/// turns the order round, and the route's head filters.
class AppMonitorHeads extends StatelessWidget {
  const AppMonitorHeads({
    required this.table,
    required this.order,
    required this.reversed,
    required this.route,
    required this.onSort,
    required this.onRoute,
    super.key,
  });

  final AppMonitorTable table;
  final AppMonitorOrder order;
  final bool reversed;
  final AppMonitorRoute route;
  final ValueChanged<AppMonitorOrder>? onSort;
  final ValueChanged<AppMonitorRoute>? onRoute;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final grid = _Grid(context, table);
    Widget sort(
      AppMonitorOrder by,
      String label, {
      bool end = true,
      String? unit,
    }) => _SortHead(
      label: label,
      unit: unit,
      sorted: by == order,
      ascending: by.ascendingFirst != reversed,
      end: end,
      onTap: switch (onSort) {
        final onSort? => () => onSort(by),
        null => null,
      },
    );
    final routeHead = _RouteHead(
      route: route,
      label: table.route == AppMonitorRouteMark.glyph
          ? null
          : l10n.appMonitorColumnRoute,
      onRoute: onRoute,
    );

    final cells = <Widget>[
      for (final column in table.ordered)
        ...switch (column) {
          AppMonitorColumn.share => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              end: false,
              child: sort(
                AppMonitorOrder.total,
                l10n.appMonitorColumnShare,
                end: false,
              ),
            ),
          ],
          AppMonitorColumn.total => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              child: sort(
                AppMonitorOrder.total,
                l10n.appMonitorColumnTotal,
                unit: grid.unit(l10n),
              ),
            ),
          ],
          AppMonitorColumn.received => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              child: sort(
                AppMonitorOrder.received,
                l10n.appMonitorColumnReceived,
                unit: grid.unit(l10n),
              ),
            ),
          ],
          AppMonitorColumn.sent => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              child: sort(
                AppMonitorOrder.sent,
                l10n.appMonitorColumnSent,
                unit: grid.unit(l10n),
              ),
            ),
          ],
          AppMonitorColumn.rate when table.rates == AppMonitorRates.split => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              child: sort(
                AppMonitorOrder.receivedRate,
                l10n.appMonitorColumnReceivedRate,
                unit: grid.unit(l10n, perSecond: true),
              ),
            ),
            _Cell(
              grid: grid,
              width: grid.width(column),
              child: sort(
                AppMonitorOrder.sentRate,
                l10n.appMonitorColumnSentRate,
                unit: grid.unit(l10n, perSecond: true),
              ),
            ),
          ],
          AppMonitorColumn.rate => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              child: sort(
                AppMonitorOrder.rate,
                l10n.appMonitorColumnRate,
                unit: grid.unit(l10n, perSecond: true),
              ),
            ),
          ],
        },
    ];

    return Row(
      children: grid.line(
        context,
        dot: null,
        lead: table.route == AppMonitorRouteMark.glyph ? routeHead : null,
        icon: SizedBox(width: grid.iconSize),
        name: _Cell(
          grid: grid,
          end: false,
          child: sort(
            AppMonitorOrder.name,
            l10n.appMonitorColumnApp,
            end: false,
          ),
        ),
        cells: cells,
        route: table.route == AppMonitorRouteMark.glyph
            ? null
            : _Cell(
                grid: grid,
                width: grid.routeWidth,
                end: false,
                child: routeHead,
              ),
        trailing: grid.hasMenuButton
            ? const SizedBox(width: kMinInteractiveDimension)
            : null,
      ),
    );
  }
}

class _SortHead extends StatelessWidget {
  const _SortHead({
    required this.label,
    required this.unit,
    required this.sorted,
    required this.ascending,
    required this.end,
    required this.onTap,
  });

  final String label;
  final String? unit;
  final bool sorted;
  final bool ascending;
  final bool end;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final style = context.typography.label.copyWith(
      color: sorted ? colors.textPrimary : colors.textMuted,
      fontWeight: sorted ? FontWeight.w600 : null,
      fontVariations: sorted ? const [FontVariation('wght', 600)] : null,
    );
    return Semantics(
      button: onTap != null,
      label: [label, ?unit].join(', '),
      value: sorted
          ? ascending
                ? l10n.appMonitorSortedAscending
                : l10n.appMonitorSortedDescending
          : null,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: context.radii.smAll,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: end
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: end
                    ? MainAxisAlignment.end
                    : MainAxisAlignment.start,
                children: [
                  if (sorted) ...[
                    Icon(
                      ascending ? AppIcons.upload : AppIcons.download,
                      size: 14,
                      color: colors.accentText,
                    ),
                    SizedBox(width: context.spacing.xs),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                ],
              ),
              if (unit case final unit?)
                Text(
                  unit,
                  maxLines: 1,
                  style: context.typography.label.copyWith(
                    color: colors.textMuted,
                    fontSize: 11,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [label] null draws the filter glyph alone, over a column of glyphs.
class _RouteHead extends StatelessWidget {
  const _RouteHead({
    required this.route,
    required this.label,
    required this.onRoute,
  });

  final AppMonitorRoute route;
  final String? label;
  final ValueChanged<AppMonitorRoute>? onRoute;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final filtered = route != AppMonitorRoute.all;
    final color = filtered ? colors.accentText : colors.textMuted;
    final text = label;
    final onRoute = this.onRoute;

    return Semantics(
      button: onRoute != null,
      label: l10n.appMonitorColumnRoute,
      value: _routeLabel(route, l10n),
      excludeSemantics: true,
      child: InkWell(
        borderRadius: context.radii.smAll,
        onTap: onRoute == null
            ? null
            : () => unawaited(_open(context, l10n, onRoute)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (text != null) ...[
                Flexible(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.typography.label.copyWith(
                      color: filtered ? colors.textPrimary : colors.textMuted,
                      fontWeight: filtered ? FontWeight.w600 : null,
                      fontVariations: filtered
                          ? const [FontVariation('wght', 600)]
                          : null,
                    ),
                  ),
                ),
                SizedBox(width: context.spacing.xs),
              ],
              Icon(
                filtered || text == null ? AppIcons.filter : AppIcons.expand,
                size: 14,
                color: color,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _open(
    BuildContext context,
    AppLocalizations l10n,
    ValueChanged<AppMonitorRoute> onRoute,
  ) async {
    final anchor = popupRectOf(context);
    if (anchor == null) return;
    await showAppMenuAt(
      context: context,
      anchor: anchor,
      entries: appMonitorRouteEntries(route, l10n, onRoute),
    );
  }
}

String _routeLabel(AppMonitorRoute route, AppLocalizations l10n) =>
    switch (route) {
      AppMonitorRoute.all => l10n.appMonitorFilterAll,
      AppMonitorRoute.tunnel => l10n.appMonitorFilterTunnel,
      AppMonitorRoute.bypassing => l10n.appMonitorFilterBypassing,
    };

/// The route filter as menu rows, for the route's head and the screen's menu.
List<AppMenuEntry> appMonitorRouteEntries(
  AppMonitorRoute current,
  AppLocalizations l10n,
  ValueChanged<AppMonitorRoute> onRoute,
) => [
  for (final route in AppMonitorRoute.values)
    AppMenuItem(
      label: _routeLabel(route, l10n),
      icon: switch (route) {
        AppMonitorRoute.all => AppIcons.viewList,
        AppMonitorRoute.tunnel => AppIcons.tunnel,
        AppMonitorRoute.bypassing => AppIcons.transport,
      },
      checked: route == current,
      onSelected: () => onRoute(route),
    ),
];

/// One app of the wide table. [entries] open on a press of the row and,
/// where the row has room, from its button. [onRoute] flips the route from a
/// switch where the table draws one.
class AppMonitorTableRow extends StatelessWidget {
  const AppMonitorTableRow({
    required this.monitored,
    required this.table,
    required this.peaks,
    required this.route,
    required this.onDesktop,
    required this.entries,
    this.striped = false,
    this.onRoute,
    super.key,
  });

  final MonitoredApp monitored;
  final AppMonitorTable table;
  final AppMonitorPeaks peaks;
  final AppMonitorRouteOf route;
  final bool onDesktop;
  final List<AppMenuEntry> entries;
  final bool striped;
  final VoidCallback? onRoute;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final grid = _Grid(context, table);
    final app = monitored.app;
    final row = monitored.row;
    final figures = _figures(context);
    Text figure(String text) => Text(text, maxLines: 1, style: figures);
    final lights = table.shading == AppMonitorShading.activity;
    TextStyle running(double? perSecond) => lights && (perSecond ?? 0) > 0
        ? figures.copyWith(color: colors.textPrimary)
        : figures;
    double fraction(num value, num peak) =>
        AppMonitorPeaks.fraction(value, peak);

    final cells = <Widget>[
      for (final column in table.ordered)
        ...switch (column) {
          AppMonitorColumn.share => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              end: false,
              child: AppMonitorShareBar(
                share: fraction(row.total, peaks.total),
                color: route.tunnelled ? colors.accent : colors.textMuted,
                height: 6,
              ),
            ),
          ],
          AppMonitorColumn.total => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              shade: fraction(row.total, peaks.total),
              child: table.totalDetail
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          grid.amount(row.total, l10n),
                          maxLines: 1,
                          style: figures.copyWith(color: colors.textPrimary),
                        ),
                        Text(
                          l10n.appMonitorDirections(
                            grid.amount(row.received, l10n),
                            grid.amount(row.sent, l10n),
                          ),
                          maxLines: 1,
                          style: _muted(context).copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    )
                  : figure(grid.amount(row.total, l10n)),
            ),
          ],
          AppMonitorColumn.received => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              shade: fraction(row.received, peaks.received),
              child: figure(grid.amount(row.received, l10n)),
            ),
          ],
          AppMonitorColumn.sent => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              shade: fraction(row.sent, peaks.sent),
              child: figure(grid.amount(row.sent, l10n)),
            ),
          ],
          AppMonitorColumn.rate when table.rates == AppMonitorRates.split => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              shade: fraction(row.receivedPerSecond ?? 0, peaks.receivedRate),
              lit: (row.receivedPerSecond ?? 0) > 0 ? colors.info : null,
              child: _Rate(
                row.receivedPerSecond,
                scale: grid.scale,
                style: running(row.receivedPerSecond),
              ),
            ),
            _Cell(
              grid: grid,
              width: grid.width(column),
              shade: fraction(row.sentPerSecond ?? 0, peaks.sentRate),
              lit: (row.sentPerSecond ?? 0) > 0 ? colors.success : null,
              child: _Rate(
                row.sentPerSecond,
                scale: grid.scale,
                style: running(row.sentPerSecond),
              ),
            ),
          ],
          AppMonitorColumn.rate => [
            _Cell(
              grid: grid,
              width: grid.width(column),
              shade: fraction(
                (row.receivedPerSecond ?? 0) + (row.sentPerSecond ?? 0),
                peaks.receivedRate + peaks.sentRate,
              ),
              lit: (row.receivedPerSecond ?? 0) + (row.sentPerSecond ?? 0) > 0
                  ? colors.info
                  : null,
              child: _StackedRates(
                row: row,
                scale: grid.scale,
                style: running(
                  (row.receivedPerSecond ?? 0) + (row.sentPerSecond ?? 0),
                ),
              ),
            ),
          ],
        },
    ];

    final name = Text(
      app.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.typography.body.copyWith(color: colors.textPrimary),
    );
    final Widget? path = switch (app.name) {
      null => null,
      _ when table.path == AppMonitorPath.hidden => null,
      _ when onDesktop => PrivateText(
        app.packageName,
        category: PrivacyCategory.rules,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _muted(context),
      ),
      _ => Text(
        app.packageName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: _muted(context),
      ),
    };
    final nameCell = switch (path) {
      null => name,
      final Widget path when table.path == AppMonitorPath.inline => Row(
        children: [
          Flexible(child: name),
          SizedBox(width: grid.spacing.sm),
          Expanded(child: path),
        ],
      ),
      final Widget path => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [name, path],
      ),
    };

    final routeMark = Tooltip(
      message: route.long(l10n),
      child: switch (table.route) {
        AppMonitorRouteMark.tag => _RouteTag(route: route),
        AppMonitorRouteMark.text => Text(
          route.short(l10n),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _muted(context)
              .copyWith(color: route.tunnelled ? colors.accentText : null),
        ),
        AppMonitorRouteMark.glyph => Icon(
          route.glyph,
          size: AppIconSize.sm,
          color: route.tunnelled ? colors.accentText : colors.textMuted,
        ),
        AppMonitorRouteMark.toggle => AppSwitch(
          value: route.throughTunnel,
          label: route.long(l10n),
          onChanged: route.sandboxed || onRoute == null
              ? null
              : (_) => onRoute?.call(),
        ),
      },
    );

    return AppMenuAnchor(
      entries: entries,
      opensOnTap: true,
      child: ColoredBox(
        color: striped
            ? colors.surfaceSunken.withValues(alpha: 0.5)
            : Colors.transparent,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: grid.line(
              context,
              dot: Center(
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: monitored.running
                        ? colors.success
                        : colors.surfaceRaised,
                  ),
                ),
              ),
              lead: table.route == AppMonitorRouteMark.glyph
                  ? Center(child: routeMark)
                  : null,
              icon: Center(
                child: InstalledAppIcon(
                  packageName: app.packageName,
                  hasIcon: app.hasIcon,
                  size: grid.iconSize,
                ),
              ),
              name: _Cell(grid: grid, end: false, child: nameCell),
              cells: cells,
              route: table.route == AppMonitorRouteMark.glyph
                  ? null
                  : _Cell(
                      grid: grid,
                      width: grid.routeWidth,
                      end: false,
                      tight: table.route == AppMonitorRouteMark.toggle,
                      child: routeMark,
                    ),
              trailing: grid.hasMenuButton
                  ? Center(
                      child: AppMenuButton(
                        tooltip: l10n.commonMore,
                        entries: entries,
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _Rate extends StatelessWidget {
  const _Rate(this.perSecond, {required this.scale, required this.style});

  final double? perSecond;
  final ByteScale? scale;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => switch (perSecond) {
    final perSecond? => Text(
      switch (scale) {
        final scale? => formatByteFigure(perSecond, scale),
        null => formatByteRate(perSecond.round(), AppLocalizations.of(context)),
      },
      maxLines: 1,
      style: style,
    ),
    null => const SizedBox.shrink(),
  };
}

class _StackedRates extends StatelessWidget {
  const _StackedRates({
    required this.row,
    required this.scale,
    required this.style,
  });

  final AppTrafficRow row;
  final ByteScale? scale;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    if (row.receivedPerSecond == null && row.sentPerSecond == null) {
      return const SizedBox.shrink();
    }
    Widget line(IconData icon, double? perSecond) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: context.colors.textMuted),
        SizedBox(width: context.spacing.xs),
        Flexible(
          child: _Rate(perSecond ?? 0, scale: scale, style: style),
        ),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        line(AppIcons.download, row.receivedPerSecond),
        line(AppIcons.upload, row.sentPerSecond),
      ],
    );
  }
}

class _RouteTag extends StatelessWidget {
  const _RouteTag({required this.route});

  final AppMonitorRouteOf route;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final color = route.tunnelled ? colors.accentText : colors.textMuted;
    return Container(
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: spacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: route.tunnelled
            ? colors.accent.withValues(alpha: 0.14)
            : colors.surfaceSunken,
        borderRadius: context.radii.pillAll,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(route.glyph, size: 13, color: color),
          SizedBox(width: spacing.xs),
          Flexible(
            child: Text(
              route.short(AppLocalizations.of(context)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.typography.label.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// The head of a route's rows when the table is grouped: a press folds them.
class AppMonitorGroupHead extends StatelessWidget {
  const AppMonitorGroupHead({
    required this.tunnel,
    required this.apps,
    required this.open,
    required this.onTap,
    super.key,
  });

  final bool tunnel;
  final List<MonitoredApp> apps;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    var received = 0;
    var sent = 0;
    for (final MonitoredApp(:row) in apps) {
      received += row.received;
      sent += row.sent;
    }
    return Padding(
      padding: EdgeInsets.only(top: spacing.sm),
      child: Material(
        color: colors.surfaceSunken,
        borderRadius: context.radii.mdAll,
        child: InkWell(
          onTap: onTap,
          borderRadius: context.radii.mdAll,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.symmetric(horizontal: spacing.md),
              child: Row(
                children: [
                  Icon(
                    open ? AppIcons.collapse : AppIcons.expand,
                    size: AppIconSize.sm,
                    color: colors.textMuted,
                  ),
                  SizedBox(width: spacing.sm),
                  Icon(
                    tunnel ? AppIcons.tunnel : AppIcons.transport,
                    size: AppIconSize.sm,
                    color: tunnel ? colors.accentText : colors.textMuted,
                  ),
                  SizedBox(width: spacing.sm),
                  Expanded(
                    child: Text(
                      l10n.appMonitorGroupTitle(
                        tunnel
                            ? l10n.appMonitorThroughTunnel
                            : l10n.appMonitorBypassing,
                        apps.length,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.typography.body.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    l10n.appMonitorDirections(
                      formatByteAmount(received, l10n),
                      formatByteAmount(sent, l10n),
                    ),
                    style: _figures(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AppMonitorShareBar extends StatelessWidget {
  const AppMonitorShareBar({
    required this.share,
    required this.color,
    this.height = 4,
    super.key,
  });

  final double share;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: context.radii.pillAll,
    child: SizedBox(
      height: height,
      child: ColoredBox(
        color: context.colors.surfaceSunken,
        child: FractionallySizedBox(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: share.clamp(0, 1),
          child: ColoredBox(color: color),
        ),
      ),
    ),
  );
}
