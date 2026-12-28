import 'package:meta/meta.dart';

/// A skin of the app monitor's wide table: a named [AppMonitorTable], or the
/// user's own.
enum AppMonitorSkin {
  /// One-line rows in a grid of tinted cells, like a task manager.
  dense,

  /// Two-line rows, each direction in a column of its own.
  classic,

  /// The classic table under tiles of the totals.
  summary,

  /// The classic table split by route, each route with its totals.
  grouped,

  /// The total with a bar of its share, the directions small under it.
  share,

  /// The two rates alone, lit while they run, the route a switch in the row.
  speedFirst,

  /// The table as the user set it.
  custom;

  /// Null for [custom].
  AppMonitorTable? get preset => switch (this) {
    dense => AppMonitorTable.densePreset,
    classic => AppMonitorTable.classicPreset,
    summary => AppMonitorTable.summaryPreset,
    grouped => AppMonitorTable.groupedPreset,
    share => AppMonitorTable.sharePreset,
    speedFirst => AppMonitorTable.speedFirstPreset,
    custom => null,
  };
}

/// The number columns, in the order they stand.
enum AppMonitorColumn { share, total, received, sent, rate }

/// The two rates in one column on two lines, or a column each.
enum AppMonitorRates { stacked, split }

enum AppMonitorPath { below, inline, hidden }

/// A tag, a word or a switch in a column at the end, or a glyph before the
/// app's icon.
enum AppMonitorRouteMark { tag, text, glyph, toggle }

/// The totals in a line beside the search, or tiles above it.
enum AppMonitorSummary { line, tiles }

enum AppMonitorDensity { regular, compact }

/// The scale of the table's figures: picked for each value, or one for all,
/// which then stands under the heads, not in the cells.
enum AppMonitorUnits { auto, kilobytes, megabytes, gigabytes }

/// A cell's ground: none, deeper with its share of the column's largest, or
/// a rate's in its direction's colour while it is above zero.
enum AppMonitorShading { none, gradient, activity }

/// What the wide table draws: one set of choices that every skin fills in.
@immutable
final class AppMonitorTable {
  const AppMonitorTable({
    required this.columns,
    required this.rates,
    required this.ratesFirst,
    required this.totalDetail,
    required this.path,
    required this.route,
    required this.summary,
    required this.grouped,
    required this.shading,
    required this.stripes,
    required this.gridLines,
    required this.density,
    required this.units,
    required this.activityDot,
  });

  static const AppMonitorTable densePreset = AppMonitorTable(
    columns: {
      AppMonitorColumn.total,
      AppMonitorColumn.received,
      AppMonitorColumn.sent,
      AppMonitorColumn.rate,
    },
    rates: AppMonitorRates.split,
    ratesFirst: false,
    totalDetail: false,
    path: AppMonitorPath.inline,
    route: AppMonitorRouteMark.text,
    summary: AppMonitorSummary.line,
    grouped: false,
    shading: AppMonitorShading.gradient,
    stripes: false,
    gridLines: true,
    density: AppMonitorDensity.compact,
    units: AppMonitorUnits.auto,
    activityDot: false,
  );

  static const AppMonitorTable classicPreset = AppMonitorTable(
    columns: {
      AppMonitorColumn.received,
      AppMonitorColumn.sent,
      AppMonitorColumn.rate,
    },
    rates: AppMonitorRates.split,
    ratesFirst: false,
    totalDetail: false,
    path: AppMonitorPath.below,
    route: AppMonitorRouteMark.tag,
    summary: AppMonitorSummary.line,
    grouped: false,
    shading: AppMonitorShading.none,
    stripes: true,
    gridLines: false,
    density: AppMonitorDensity.regular,
    units: AppMonitorUnits.auto,
    activityDot: false,
  );

  static const AppMonitorTable summaryPreset = AppMonitorTable(
    columns: {
      AppMonitorColumn.received,
      AppMonitorColumn.sent,
      AppMonitorColumn.rate,
    },
    rates: AppMonitorRates.stacked,
    ratesFirst: false,
    totalDetail: false,
    path: AppMonitorPath.below,
    route: AppMonitorRouteMark.tag,
    summary: AppMonitorSummary.tiles,
    grouped: false,
    shading: AppMonitorShading.none,
    stripes: true,
    gridLines: false,
    density: AppMonitorDensity.regular,
    units: AppMonitorUnits.auto,
    activityDot: false,
  );

  static const AppMonitorTable groupedPreset = AppMonitorTable(
    columns: {
      AppMonitorColumn.received,
      AppMonitorColumn.sent,
      AppMonitorColumn.rate,
    },
    rates: AppMonitorRates.split,
    ratesFirst: false,
    totalDetail: false,
    path: AppMonitorPath.below,
    route: AppMonitorRouteMark.tag,
    summary: AppMonitorSummary.line,
    grouped: true,
    shading: AppMonitorShading.none,
    stripes: false,
    gridLines: false,
    density: AppMonitorDensity.regular,
    units: AppMonitorUnits.auto,
    activityDot: false,
  );

  static const AppMonitorTable sharePreset = AppMonitorTable(
    columns: {
      AppMonitorColumn.share,
      AppMonitorColumn.total,
      AppMonitorColumn.rate,
    },
    rates: AppMonitorRates.stacked,
    ratesFirst: false,
    totalDetail: true,
    path: AppMonitorPath.below,
    route: AppMonitorRouteMark.glyph,
    summary: AppMonitorSummary.line,
    grouped: false,
    shading: AppMonitorShading.none,
    stripes: false,
    gridLines: false,
    density: AppMonitorDensity.regular,
    units: AppMonitorUnits.auto,
    activityDot: false,
  );

  static const AppMonitorTable speedFirstPreset = AppMonitorTable(
    columns: {AppMonitorColumn.rate},
    rates: AppMonitorRates.split,
    ratesFirst: true,
    totalDetail: false,
    path: AppMonitorPath.hidden,
    route: AppMonitorRouteMark.toggle,
    summary: AppMonitorSummary.line,
    grouped: false,
    shading: AppMonitorShading.activity,
    stripes: false,
    gridLines: false,
    density: AppMonitorDensity.compact,
    units: AppMonitorUnits.auto,
    activityDot: true,
  );

  final Set<AppMonitorColumn> columns;
  final AppMonitorRates rates;

  /// The rate columns stand ahead of the amounts.
  final bool ratesFirst;

  /// What was received and sent, small under the total.
  final bool totalDetail;

  final AppMonitorPath path;
  final AppMonitorRouteMark route;
  final AppMonitorSummary summary;
  final bool grouped;

  final AppMonitorShading shading;

  final bool stripes;
  final bool gridLines;
  final AppMonitorDensity density;
  final AppMonitorUnits units;

  /// A dot before the app while its rate is above zero.
  final bool activityDot;

  bool shows(AppMonitorColumn column) => columns.contains(column);

  bool get drawsRates => shows(AppMonitorColumn.rate);

  bool get drawsTotalDetail => shows(AppMonitorColumn.total);

  bool get drawsRatesFirst => drawsRates;

  /// The amounts in the order they stand, rates included.
  List<AppMonitorColumn> get ordered {
    final amounts = [
      for (final column in AppMonitorColumn.values)
        if (column != AppMonitorColumn.rate && shows(column)) column,
    ];
    if (!drawsRates) return amounts;
    return ratesFirst
        ? [AppMonitorColumn.rate, ...amounts]
        : [...amounts, AppMonitorColumn.rate];
  }

  AppMonitorTable copyWith({
    Set<AppMonitorColumn>? columns,
    AppMonitorRates? rates,
    bool? ratesFirst,
    bool? totalDetail,
    AppMonitorPath? path,
    AppMonitorRouteMark? route,
    AppMonitorSummary? summary,
    bool? grouped,
    AppMonitorShading? shading,
    bool? stripes,
    bool? gridLines,
    AppMonitorDensity? density,
    AppMonitorUnits? units,
    bool? activityDot,
  }) => AppMonitorTable(
    columns: columns ?? this.columns,
    rates: rates ?? this.rates,
    ratesFirst: ratesFirst ?? this.ratesFirst,
    totalDetail: totalDetail ?? this.totalDetail,
    path: path ?? this.path,
    route: route ?? this.route,
    summary: summary ?? this.summary,
    grouped: grouped ?? this.grouped,
    shading: shading ?? this.shading,
    stripes: stripes ?? this.stripes,
    gridLines: gridLines ?? this.gridLines,
    density: density ?? this.density,
    units: units ?? this.units,
    activityDot: activityDot ?? this.activityDot,
  );

  AppMonitorTable toggled(AppMonitorColumn column, {required bool on}) =>
      copyWith(
        columns: on ? {...columns, column} : ({...columns}..remove(column)),
      );

  @override
  bool operator ==(Object other) =>
      other is AppMonitorTable &&
      other.columns.length == columns.length &&
      other.columns.containsAll(columns) &&
      other.rates == rates &&
      other.ratesFirst == ratesFirst &&
      other.totalDetail == totalDetail &&
      other.path == path &&
      other.route == route &&
      other.summary == summary &&
      other.grouped == grouped &&
      other.shading == shading &&
      other.stripes == stripes &&
      other.gridLines == gridLines &&
      other.density == density &&
      other.units == units &&
      other.activityDot == activityDot;

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(columns),
    rates,
    ratesFirst,
    totalDetail,
    path,
    route,
    summary,
    grouped,
    shading,
    stripes,
    gridLines,
    density,
    units,
    activityDot,
  );
}

/// The skin worn and the user's own table, kept while a preset is worn so
/// that coming back to [AppMonitorSkin.custom] finds it.
@immutable
final class AppMonitorLook {
  const AppMonitorLook({
    this.skin = AppMonitorSkin.dense,
    this.custom = AppMonitorTable.densePreset,
  });

  final AppMonitorSkin skin;
  final AppMonitorTable custom;

  AppMonitorTable get table => skin.preset ?? custom;

  /// A change to any choice makes the table the user's own.
  AppMonitorLook edited(AppMonitorTable Function(AppMonitorTable) change) =>
      AppMonitorLook(skin: AppMonitorSkin.custom, custom: change(table));

  @override
  bool operator ==(Object other) =>
      other is AppMonitorLook && other.skin == skin && other.custom == custom;

  @override
  int get hashCode => Object.hash(skin, custom);
}
