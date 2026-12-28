import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../data/platform/system_channel.dart';
import '../../data/traffic/app_traffic.dart';
import '../../domain/settings/app_monitor_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/byte_rate.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../traffic/app_monitor_look_providers.dart';
import '../traffic/app_monitor_providers.dart';
import '../traffic/app_monitor_table.dart';

/// How the app monitor's wide table looks: a preset, or every choice of it
/// at hand, a change to any of which makes the table the user's own.
class AppMonitorLookScreen extends ConsumerWidget {
  const AppMonitorLookScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final look = ref.watch(appMonitorLookControllerProvider);
    final controller = ref.read(appMonitorLookControllerProvider.notifier);
    final table = look.table;
    void edit(AppMonitorTable Function(AppMonitorTable) change) =>
        unawaited(controller.edit(change));
    ValueChanged<T>? when<T>(
      bool drawn,
      AppMonitorTable Function(AppMonitorTable, T) change,
    ) => drawn ? (value) => edit((table) => change(table, value)) : null;
    Widget column(AppMonitorColumn column, String title, IconData icon) =>
        AppSwitchTile(
          title: title,
          icon: icon,
          value: table.shows(column),
          onChanged: (on) => edit((table) => table.toggled(column, on: on)),
        );
    Widget switchTile(
      String title,
      IconData icon,
      bool value,
      ValueChanged<bool>? onChanged,
    ) => AppSwitchTile(
      title: title,
      icon: icon,
      value: value,
      onChanged: onChanged,
    );
    Widget tiles<T>(
      String label,
      List<AppChoice<T>> choices,
      T value,
      ValueChanged<T>? onChanged,
    ) => AppSection(
      label: label,
      child: AppCard(
        child: AppChoiceTiles<T>(
          flush: true,
          choices: choices,
          value: value,
          onChanged: onChanged,
        ),
      ),
    );

    return AppScreen(
      title: l10n.appMonitorTitle,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          _Preview(table: table),
          SettingAnchor(
            link: SettingLink.appearanceAppMonitorSkin,
            child: AppSection(
              label: l10n.serverListSkin,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: AppChoiceList<AppMonitorSkin>(
                  choices: [
                    AppChoice(
                      value: AppMonitorSkin.dense,
                      title: l10n.appMonitorSkinDense,
                      icon: AppIcons.listCompact,
                    ),
                    AppChoice(
                      value: AppMonitorSkin.classic,
                      title: l10n.appMonitorSkinClassic,
                      icon: AppIcons.listStandard,
                    ),
                    AppChoice(
                      value: AppMonitorSkin.summary,
                      title: l10n.appMonitorSkinSummary,
                      icon: AppIcons.viewGrid,
                    ),
                    AppChoice(
                      value: AppMonitorSkin.grouped,
                      title: l10n.appMonitorSkinGrouped,
                      icon: AppIcons.group,
                    ),
                    AppChoice(
                      value: AppMonitorSkin.share,
                      title: l10n.appMonitorSkinShare,
                      icon: AppIcons.shareBars,
                    ),
                    AppChoice(
                      value: AppMonitorSkin.speedFirst,
                      title: l10n.appMonitorSkinSpeedFirst,
                      icon: AppIcons.speedFirst,
                    ),
                    AppChoice(
                      value: AppMonitorSkin.custom,
                      title: l10n.appMonitorSkinCustom,
                      description: l10n.appMonitorLookCustomHint,
                      icon: AppIcons.manualSetup,
                    ),
                  ],
                  value: look.skin,
                  onChanged: (skin) => unawaited(controller.setSkin(skin)),
                ),
              ),
            ),
          ),
          AppSection(
            label: l10n.appMonitorLookColumns,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  column(
                    AppMonitorColumn.share,
                    l10n.appMonitorColumnShare,
                    AppIcons.shareBars,
                  ),
                  column(
                    AppMonitorColumn.total,
                    l10n.appMonitorColumnTotal,
                    AppIcons.sortByAmount,
                  ),
                  column(
                    AppMonitorColumn.received,
                    l10n.appMonitorColumnReceived,
                    AppIcons.download,
                  ),
                  column(
                    AppMonitorColumn.sent,
                    l10n.appMonitorColumnSent,
                    AppIcons.upload,
                  ),
                  column(
                    AppMonitorColumn.rate,
                    l10n.appMonitorColumnRate,
                    AppIcons.sortByRate,
                  ),
                  switchTile(
                    l10n.appMonitorLookTotalDetail,
                    AppIcons.sortByAmount,
                    table.totalDetail,
                    when(
                      table.drawsTotalDetail,
                      (table, bool on) => table.copyWith(totalDetail: on),
                    ),
                  ),
                  switchTile(
                    l10n.appMonitorLookRatesFirst,
                    AppIcons.speedFirst,
                    table.ratesFirst,
                    when(
                      table.drawsRatesFirst,
                      (table, bool on) => table.copyWith(ratesFirst: on),
                    ),
                  ),
                ],
              ),
            ),
          ),
          tiles<AppMonitorRates>(
            l10n.appMonitorColumnRate,
            [
              AppChoice(
                value: AppMonitorRates.stacked,
                title: l10n.appMonitorLookRatesStacked,
                icon: AppIcons.listStandard,
              ),
              AppChoice(
                value: AppMonitorRates.split,
                title: l10n.appMonitorLookRatesSplit,
                icon: AppIcons.viewGrid,
              ),
            ],
            table.rates,
            when(
              table.drawsRates,
              (table, AppMonitorRates rates) => table.copyWith(rates: rates),
            ),
          ),
          tiles<AppMonitorPath>(
            l10n.appMonitorLookPath,
            [
              AppChoice(
                value: AppMonitorPath.below,
                title: l10n.appMonitorLookPathBelow,
                icon: AppIcons.listStandard,
              ),
              AppChoice(
                value: AppMonitorPath.inline,
                title: l10n.appMonitorLookPathInline,
                icon: AppIcons.listCompact,
              ),
              AppChoice(
                value: AppMonitorPath.hidden,
                title: l10n.appMonitorLookPathHidden,
                icon: AppIcons.hide,
              ),
            ],
            table.path,
            when(
              true,
              (table, AppMonitorPath path) => table.copyWith(path: path),
            ),
          ),
          AppSection(
            label: l10n.appMonitorColumnRoute,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppChoiceList<AppMonitorRouteMark>(
                choices: [
                  AppChoice(
                    value: AppMonitorRouteMark.tag,
                    title: l10n.appMonitorLookRouteTag,
                    icon: AppIcons.version,
                  ),
                  AppChoice(
                    value: AppMonitorRouteMark.text,
                    title: l10n.appMonitorLookRouteText,
                    icon: AppIcons.rename,
                  ),
                  AppChoice(
                    value: AppMonitorRouteMark.glyph,
                    title: l10n.appMonitorLookRouteGlyph,
                    icon: AppIcons.tunnel,
                  ),
                  AppChoice(
                    value: AppMonitorRouteMark.toggle,
                    title: l10n.appMonitorLookRouteToggle,
                    icon: AppIcons.transport,
                  ),
                ],
                value: table.route,
                onChanged: (route) =>
                    edit((table) => table.copyWith(route: route)),
              ),
            ),
          ),
          tiles<AppMonitorSummary>(
            l10n.appMonitorLookSummary,
            [
              AppChoice(
                value: AppMonitorSummary.line,
                title: l10n.appMonitorLookSummaryLine,
                icon: AppIcons.listCompact,
              ),
              AppChoice(
                value: AppMonitorSummary.tiles,
                title: l10n.appMonitorLookSummaryTiles,
                icon: AppIcons.viewGrid,
              ),
            ],
            table.summary,
            when(
              true,
              (table, AppMonitorSummary summary) =>
                  table.copyWith(summary: summary),
            ),
          ),
          tiles<AppMonitorShading>(
            l10n.appMonitorLookShading,
            [
              AppChoice(
                value: AppMonitorShading.none,
                title: l10n.appMonitorLookShadingNone,
                icon: AppIcons.close,
              ),
              AppChoice(
                value: AppMonitorShading.gradient,
                title: l10n.appMonitorLookShadingGradient,
                icon: AppIcons.sortByAmount,
              ),
              AppChoice(
                value: AppMonitorShading.activity,
                title: l10n.appMonitorLookShadingActivity,
                icon: AppIcons.sortByRate,
              ),
            ],
            table.shading,
            when(
              true,
              (table, AppMonitorShading shading) =>
                  table.copyWith(shading: shading),
            ),
          ),
          AppSection(
            label: l10n.appMonitorLookRows,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  switchTile(
                    l10n.appMonitorLookGrouped,
                    AppIcons.group,
                    table.grouped,
                    (on) => edit((table) => table.copyWith(grouped: on)),
                  ),
                  switchTile(
                    l10n.appMonitorLookStripes,
                    AppIcons.listStandard,
                    table.stripes,
                    (on) => edit((table) => table.copyWith(stripes: on)),
                  ),
                  switchTile(
                    l10n.appMonitorLookActivityDot,
                    AppIcons.activityDot,
                    table.activityDot,
                    (on) => edit((table) => table.copyWith(activityDot: on)),
                  ),
                  switchTile(
                    l10n.appMonitorLookGridLines,
                    AppIcons.viewGrid,
                    table.gridLines,
                    (on) => edit((table) => table.copyWith(gridLines: on)),
                  ),
                ],
              ),
            ),
          ),
          AppSection(
            label: l10n.appMonitorLookUnits,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppChoiceList<AppMonitorUnits>(
                choices: [
                  AppChoice(
                    value: AppMonitorUnits.auto,
                    title: l10n.appMonitorLookUnitsAuto,
                    icon: AppIcons.unitsAuto,
                  ),
                  for (final (units, scale) in const [
                    (AppMonitorUnits.kilobytes, ByteScale.kilobytes),
                    (AppMonitorUnits.megabytes, ByteScale.megabytes),
                    (AppMonitorUnits.gigabytes, ByteScale.gigabytes),
                  ])
                    AppChoice(
                      value: units,
                      title: byteScaleUnit(scale, l10n),
                      icon: AppIcons.unitsFixed,
                    ),
                ],
                value: table.units,
                onChanged: (units) =>
                    edit((table) => table.copyWith(units: units)),
              ),
            ),
          ),
          tiles<AppMonitorDensity>(
            l10n.appMonitorLookDensity,
            [
              AppChoice(
                value: AppMonitorDensity.regular,
                title: l10n.appMonitorLookDensityRegular,
                icon: AppIcons.listStandard,
              ),
              AppChoice(
                value: AppMonitorDensity.compact,
                title: l10n.appMonitorLookDensityCompact,
                icon: AppIcons.listCompact,
              ),
            ],
            table.density,
            when(
              true,
              (table, AppMonitorDensity density) =>
                  table.copyWith(density: density),
            ),
          ),
        ],
      ),
    );
  }
}

/// The table on made-up rows, as wide as it stands on the monitor and scaled
/// down to the column it is shown in.
class _Preview extends StatelessWidget {
  const _Preview({required this.table});

  final AppMonitorTable table;

  static const double _width = 960;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    MonitoredApp app(
      String name,
      String file,
      int received,
      int sent, {
      required double receivedRate,
      required double sentRate,
    }) => MonitoredApp(
      app: InstalledApp(
        packageName: file,
        name: name,
        hasIcon: false,
        isLaunchable: true,
        isSystem: false,
      ),
      row: AppTrafficRow(
        owner: ProgramOwner(path: file, name: name, sandboxed: false),
        received: received,
        sent: sent,
        receivedPerSecond: receivedRate,
        sentPerSecond: sentRate,
      ),
    );
    const megabyte = 1024 * 1024;
    final apps = [
      (
        app(
          l10n.appMonitorPreviewGames,
          r'C:\Games\launcher.exe',
          1900 * megabyte,
          22 * megabyte,
          receivedRate: 4.6 * megabyte,
          sentRate: 41 * 1024,
        ),
        false,
      ),
      (
        app(
          l10n.appMonitorPreviewBrowser,
          r'C:\Programs\Browser\browser.exe',
          943 * megabyte,
          41 * megabyte,
          receivedRate: 525,
          sentRate: 268,
        ),
        true,
      ),
      (
        app(
          l10n.appMonitorPreviewMessenger,
          r'C:\Programs\Messenger\messenger.exe',
          212 * megabyte,
          18 * megabyte,
          receivedRate: 12 * 1024,
          sentRate: 0,
        ),
        true,
      ),
      (
        app(
          l10n.appMonitorPreviewUpdates,
          r'C:\System\updates.exe',
          64 * megabyte,
          9 * megabyte,
          receivedRate: 0,
          sentRate: 0,
        ),
        false,
      ),
    ];
    final peaks = AppMonitorPeaks.of([for (final (app, _) in apps) app]);
    final groups = table.grouped
        ? [
            for (final tunnel in const [true, false])
              (
                tunnel,
                [
                  for (final (app, through) in apps)
                    if (through == tunnel) app,
                ],
              ),
          ]
        : [
            (null, [for (final (app, _) in apps) app]),
          ];
    bool through(MonitoredApp monitored) =>
        apps.firstWhere((entry) => entry.$1 == monitored).$2;

    return AppSection(
      label: l10n.serverListPreview,
      child: AppCard(
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.topStart,
              child: SizedBox(
                width: _width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppMonitorHeads(
                      table: table,
                      order: AppMonitorOrder.total,
                      reversed: false,
                      route: AppMonitorRoute.all,
                      onSort: null,
                      onRoute: null,
                    ),
                    for (final (tunnel, rows) in groups) ...[
                      if (tunnel != null)
                        AppMonitorGroupHead(
                          tunnel: tunnel,
                          apps: rows,
                          open: true,
                          onTap: () {},
                        ),
                      for (final (index, monitored) in rows.indexed)
                        AppMonitorTableRow(
                          monitored: monitored,
                          table: table,
                          peaks: peaks,
                          route: AppMonitorRouteOf(
                            throughTunnel: through(monitored),
                            sandboxed: false,
                          ),
                          onDesktop: false,
                          entries: const [],
                          striped: table.stripes && index.isOdd,
                          onRoute: () {},
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
