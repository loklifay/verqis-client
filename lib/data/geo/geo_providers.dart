import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../desktop/service_providers.dart';
import '../platform/host_capabilities.dart' as capabilities;
import '../storage/platform_storage.dart';
import 'geo_download.dart';
import 'geo_service_tables.dart';
import 'geo_sets.dart';
import 'geo_store.dart';
import 'geo_table_format.dart';
import 'geo_tables.dart';
import '../settings/preference_writes.dart';

part 'geo_providers.g.dart';

const String _geoCountriesKey = 'geo.countries';

/// Chosen on the tables sheet, so a reset of the settings clears it.
const String geoBackgroundUpdateKey = 'geo.backgroundUpdate';

/// What the background update learned, its own and never reset.
const String geoBackgroundCheckedKey = 'geo.backgroundChecked';
const String geoBackgroundAttemptedKey = 'geo.backgroundAttempted';
const String geoBackgroundFailureKey = 'geo.backgroundFailure';

const Set<String> geoPreferenceKeys = <String>{
  _geoCountriesKey,
  geoBackgroundUpdateKey,
  geoBackgroundCheckedKey,
  geoBackgroundAttemptedKey,
  geoBackgroundFailureKey,
};

@Riverpod(keepAlive: true)
GeoTablesStore geoTablesStore(Ref ref) =>
    const GeoTablesStore(platformSupportDirectoryOrNone);

@Riverpod(keepAlive: true)
GeoTablesDownloader geoTablesDownloader(Ref ref) => GithubGeoTablesDownloader();

/// Null where the engines read the device's own directory.
@Riverpod(keepAlive: true)
ServiceGeoTables? serviceGeoTables(Ref ref) => capabilities.geoTablesInService
    ? ServiceGeoTables(ref.watch(serviceClientProvider))
    : null;

/// `private` is always included: 240 bytes, and imported XRay documents name
/// it.
@Riverpod(keepAlive: true)
class GeoCountries extends _$GeoCountries {
  @override
  List<String> build() {
    final stored = ref
        .watch(sharedPreferencesProvider)
        .getStringList(_geoCountriesKey);
    return _kept(stored ?? defaultGeoipCountries);
  }

  Future<void> choose(Iterable<String> codes) async {
    final kept = _kept(codes);
    if (kept.length == state.length && kept.every(state.contains)) return;
    state = kept;
    await ref
        .read(sharedPreferencesProvider)
        .persistStringList(_geoCountriesKey, kept);
  }

  static List<String> _kept(Iterable<String> codes) => <String>{
    _private,
    for (final code in codes)
      if (code.trim().isNotEmpty) normalizeGeoCode(code),
  }.toList()..sort();

  static const String _private = 'private';
}

/// Off by default: a download of 24 MB nobody asked for.
@Riverpod(keepAlive: true)
class GeoBackgroundUpdate extends _$GeoBackgroundUpdate {
  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(geoBackgroundUpdateKey) ??
      false;

  Future<void> set(bool enabled) async {
    if (enabled == state) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(geoBackgroundUpdateKey, enabled);
  }
}

@Riverpod(keepAlive: true)
class InstalledGeoTables extends _$InstalledGeoTables {
  @override
  Future<GeoTablesManifest?> build() =>
      ref.watch(geoTablesStoreProvider).read();

  /// Called by whoever wrote the directory, so nothing reads it back.
  void hold(GeoTablesManifest? manifest) =>
      state = AsyncValue<GeoTablesManifest?>.data(manifest);
}

@Riverpod(keepAlive: true)
Future<GeoSets> geoSets(Ref ref) async =>
    (await ref.watch(installedGeoTablesProvider.future))?.sets ?? GeoSets.empty;

/// False while not yet known.
@Riverpod(keepAlive: true)
bool geoTablesMissing(Ref ref) =>
    switch (ref.watch(installedGeoTablesProvider)) {
      AsyncData(:final value) => value == null,
      _ => false,
    };
