import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/settings/app_monitor_look.dart';
import '../../app/theme/look_preferences.dart';

part 'app_monitor_look_providers.g.dart';

const String _skinKey = 'appMonitor.skin';
const String _columnsKey = 'appMonitor.columns';
const String _ratesKey = 'appMonitor.rates';
const String _ratesFirstKey = 'appMonitor.ratesFirst';
const String _totalDetailKey = 'appMonitor.totalDetail';
const String _pathKey = 'appMonitor.path';
const String _routeKey = 'appMonitor.route';
const String _summaryKey = 'appMonitor.summary';
const String _groupedKey = 'appMonitor.grouped';
const String _shadingKey = 'appMonitor.shading';
const String _stripesKey = 'appMonitor.stripes';
const String _gridLinesKey = 'appMonitor.gridLines';
const String _densityKey = 'appMonitor.density';
const String _unitsKey = 'appMonitor.units';
const String _activityDotKey = 'appMonitor.activityDot';

/// Chosen on the monitor's look screen, so a reset of the settings takes them.
const Set<String> appMonitorLookPreferenceKeys = <String>{
  _skinKey,
  _columnsKey,
  _ratesKey,
  _ratesFirstKey,
  _totalDetailKey,
  _pathKey,
  _routeKey,
  _summaryKey,
  _groupedKey,
  _shadingKey,
  _stripesKey,
  _gridLinesKey,
  _densityKey,
  _unitsKey,
  _activityDotKey,
};

@Riverpod(keepAlive: true)
class AppMonitorLookController extends _$AppMonitorLookController {
  @override
  AppMonitorLook build() {
    final preferences = ref.watch(lookPreferencesProvider);
    const defaults = AppMonitorLook();
    final fallback = defaults.custom;
    final named = preferences.named;
    bool flag(String key, bool otherwise) =>
        preferences.getBool(key) ?? otherwise;

    final columns = preferences.getStringList(_columnsKey);
    return AppMonitorLook(
      skin: named(AppMonitorSkin.values, _skinKey, defaults.skin),
      custom: AppMonitorTable(
        columns: columns == null
            ? fallback.columns
            : {
                for (final column in AppMonitorColumn.values)
                  if (columns.contains(column.name)) column,
              },
        rates: named(AppMonitorRates.values, _ratesKey, fallback.rates),
        ratesFirst: flag(_ratesFirstKey, fallback.ratesFirst),
        totalDetail: flag(_totalDetailKey, fallback.totalDetail),
        path: named(AppMonitorPath.values, _pathKey, fallback.path),
        route: named(AppMonitorRouteMark.values, _routeKey, fallback.route),
        summary: named(AppMonitorSummary.values, _summaryKey, fallback.summary),
        grouped: flag(_groupedKey, fallback.grouped),
        shading: named(AppMonitorShading.values, _shadingKey, fallback.shading),
        stripes: flag(_stripesKey, fallback.stripes),
        gridLines: flag(_gridLinesKey, fallback.gridLines),
        density: named(AppMonitorDensity.values, _densityKey, fallback.density),
        units: named(AppMonitorUnits.values, _unitsKey, fallback.units),
        activityDot: flag(_activityDotKey, fallback.activityDot),
      ),
    );
  }

  Future<void> setSkin(AppMonitorSkin skin) async {
    state = AppMonitorLook(skin: skin, custom: state.custom);
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_skinKey, skin.name);
  }

  /// Makes the table the user's own, starting from the one worn.
  Future<void> edit(AppMonitorTable Function(AppMonitorTable) change) async {
    state = state.edited(change);
    final table = state.custom;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistString(_skinKey, state.skin.name);
    await preferences.persistStringList(_columnsKey, [
      for (final column in table.columns) column.name,
    ]);
    await preferences.persistString(_ratesKey, table.rates.name);
    await preferences.persistBool(_ratesFirstKey, table.ratesFirst);
    await preferences.persistBool(_totalDetailKey, table.totalDetail);
    await preferences.persistString(_pathKey, table.path.name);
    await preferences.persistString(_routeKey, table.route.name);
    await preferences.persistString(_summaryKey, table.summary.name);
    await preferences.persistBool(_groupedKey, table.grouped);
    await preferences.persistString(_shadingKey, table.shading.name);
    await preferences.persistBool(_stripesKey, table.stripes);
    await preferences.persistBool(_gridLinesKey, table.gridLines);
    await preferences.persistString(_densityKey, table.density.name);
    await preferences.persistString(_unitsKey, table.units.name);
    await preferences.persistBool(_activityDotKey, table.activityDot);
  }
}
