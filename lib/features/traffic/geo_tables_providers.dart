import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/geo_codes.dart';
import '../../data/config/multihop_codec.dart';
import '../../data/geo/geo_download.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/geo/geo_service_tables.dart';
import '../../data/geo/geo_sets.dart';
import '../../data/geo/geo_table_format.dart';
import '../../data/geo/geo_tables.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../servers/provider_rules_providers.dart';
import '../servers/servers_providers.dart';
import 'traffic_providers.dart';

part 'geo_tables_providers.g.dart';

const AppLogger _logger = AppLogger('geo');

enum GeoTablesStep { idle, downloading, reading, saving }

typedef GeoTablesState = ({GeoTablesStep step, AppFailure? failure});

/// A country here needs a download of `geoip.dat`, a category a cut from the
/// archive kept beside `geosite.dat`.
typedef GeoCodesInUse = ({Set<String> countries, Set<String> categories});

@Riverpod(keepAlive: true)
GeoCodesInUse geoCodesInUse(Ref ref) {
  final countries = <String>{};
  final categories = <String>{};
  void add(RuleKind kind, String value) {
    switch (kind) {
      case RuleKind.geoip:
        countries.add(normalizeGeoCode(value));
      case RuleKind.geosite:
        categories.add(normalizeGeoCode(value));
      case _:
        break;
    }
  }

  for (final rule in ref.watch(activeTrafficPolicyProvider).rules) {
    add(rule.kind, rule.value);
  }
  for (final Server server
      in ref.watch(serversControllerProvider).value?.servers ??
          const <Server>[]) {
    final asked = geoCodesInRouting(server);
    countries.addAll(asked.countries.map(normalizeGeoCode));
    categories.addAll(asked.categories.map(normalizeGeoCode));
    for (final container in server.containers) {
      for (final rule in container.keyBoundRules.rules) {
        add(rule.kind, rule.value);
      }
      final link = decodeMultihop(
        container.settingsOfPatch(ServerPatchId.multihop),
      );
      countries.addAll(link?.stay.countries ?? const []);
      for (final hop in container.hopsBefore) {
        countries.addAll(hop.stay.countries);
      }
    }
  }
  // A provider set rides on the device's tables for the kinds it brings none of.
  for (final state
      in ref.watch(providerRulesControllerProvider).value?.values ??
          const <ProviderRulesState>[]) {
    for (final rule in state.inForce) {
      if (rule.table == null) add(rule.kind, rule.value);
    }
  }
  return (countries: countries, categories: categories);
}

/// Only a fresh download adds one: `geoip.dat` is published whole. Empty where
/// nothing is installed at all.
@Riverpod(keepAlive: true)
List<String> geoCountriesAwaited(Ref ref) {
  final sets = ref.watch(installedGeoTablesProvider).value?.sets;
  if (sets == null) return const <String>[];
  final wanted = <String>{
    ...ref.watch(geoCountriesProvider),
    ...ref.watch(geoCodesInUseProvider).countries,
  };
  return <String>[
    for (final code in wanted)
      if (!sets.knowsCountry(code)) code,
  ]..sort();
}

/// What a category of the device's own table holds, null where there is no
/// table to read. Read again with each set installed.
@riverpod
Future<List<GeoSiteEntry>?> geoCategoryEntries(Ref ref, String code) async {
  ref.watch(installedGeoTablesProvider);
  final tables = await ref.watch(geoTablesStoreProvider).readTables();
  if (tables == null) return null;
  final geosite = tables.geosite;
  return Isolate.run(() => geoSiteEntriesOf(geosite, code));
}

/// Its own provider: it changes with every chunk, and only the bar rebuilds.
@Riverpod(keepAlive: true)
class GeoDownloadProgress extends _$GeoDownloadProgress {
  @override
  ({int received, int total}) build() => (received: 0, total: 0);

  void arrived(int received, int total) =>
      state = (received: received, total: total);
}

@Riverpod(keepAlive: true)
class GeoTablesController extends _$GeoTablesController {
  /// Asked while another operation held the tables, and carried out once it
  /// lets them go.
  bool _reconcileAsked = false;
  bool _mirrorAsked = false;

  @override
  GeoTablesState build() => (step: GeoTablesStep.idle, failure: null);

  /// What is installed stays installed until the new set is whole. [releases]
  /// pins tags already read. A [quiet] failure is only returned, so the sheet
  /// keeps showing what the last press came to.
  Future<AppFailure?> update({
    GeoReleaseTags? releases,
    bool quiet = false,
  }) async {
    if (state.step != GeoTablesStep.idle) return null;
    final shown = state.failure;
    state = (step: GeoTablesStep.downloading, failure: null);
    ref.read(geoDownloadProgressProvider.notifier).arrived(0, 0);
    AppFailure? failure;
    try {
      return failure = await _download(releases);
    } finally {
      _idle(quiet ? shown : failure);
    }
  }

  Future<AppFailure?> _download(GeoReleaseTags? releases) async {
    final store = ref.read(geoTablesStoreProvider);
    final Directory? scratch;
    try {
      scratch = await store.scratch();
    } on FileSystemException {
      return const GeoTablesFailure(GeoTablesFailureReason.storageFailed);
    }
    if (scratch == null) {
      return const GeoTablesFailure(GeoTablesFailureReason.storageFailed);
    }

    try {
      final downloaded = await ref
          .read(geoTablesDownloaderProvider)
          .download(
            scratch,
            onProgress: ref.read(geoDownloadProgressProvider.notifier).arrived,
            releases: releases,
          );
      if (downloaded case Failure(:final failure)) return failure;

      state = (step: GeoTablesStep.reading, failure: null);
      final tables = (downloaded as Success<DownloadedGeoTables>).value;
      final previous = await ref.read(installedGeoTablesProvider.future);
      final inUse = ref.read(geoCodesInUseProvider);
      final chosen = ref.read(geoCountriesProvider).toSet();
      final prepared = await Isolate.run(
        () => prepareGeoTables(
          geoip: tables.geoip,
          geosite: tables.geosite,
          downloadedAt: DateTime.now(),
          previous: previous?.sets,
          chosen: chosen,
          named: inUse.countries,
          categories: inUse.categories,
        ),
      );
      if (prepared case Failure(:final failure)) return failure;

      state = (step: GeoTablesStep.saving, failure: null);
      return await _install((prepared as Success<PreparedGeoTables>).value);
    } finally {
      await _clear(scratch);
    }
  }

  /// Needs no network, so a rule naming a category works at once. Without the
  /// archive the screen asks for a download.
  Future<void> reconcile() async {
    if (state.step != GeoTablesStep.idle) {
      _reconcileAsked = true;
      return;
    }
    if (ref.read(geoCodesInUseProvider).categories.isEmpty) return;
    await ref.read(installedGeoTablesProvider.future);
    // No await before the claim below, so no operation replaces the set meanwhile.
    if (state.step != GeoTablesStep.idle) {
      _reconcileAsked = true;
      return;
    }
    final categories = ref.read(geoCodesInUseProvider).categories;
    final installed = ref.read(installedGeoTablesProvider).value;
    if (installed == null) return;
    final wanted = <String>{
      for (final code in categories)
        if (installed.sets.knowsCategory(code)) geoCategoryOf(code),
    };
    if (wanted.every(installed.sets.carriesCategory)) return;

    await _saving((shown) => _recut(installed, wanted, shown));
  }

  Future<AppFailure?> _recut(
    GeoTablesManifest installed,
    Set<String> wanted,
    AppFailure? shown,
  ) async {
    final store = ref.read(geoTablesStoreProvider);
    final archive = await store.readArchive();
    if (archive == null) {
      _logger.warning('A category was named and no archive is kept for it');
      return shown;
    }

    final rebuilt = await Isolate.run(
      () => rebuildGeoSite(
        archive: archive,
        manifest: installed,
        categories: wanted,
      ),
    );
    if (rebuilt case Failure(:final failure)) return failure;

    final value =
        (rebuilt as Success<({Uint8List geosite, GeoTablesManifest manifest})>)
            .value;
    switch (await store.replaceGeoSite(value.geosite, value.manifest)) {
      case Failure(:final failure):
        return failure;
      case Success():
        ref.read(installedGeoTablesProvider.notifier).hold(value.manifest);
        await _mirror();
        return null;
    }
  }

  /// Takes the tables off this device and off the service with it.
  Future<void> remove() async {
    if (state.step != GeoTablesStep.idle) return;
    await _saving((_) => _remove());
  }

  Future<AppFailure?> _remove() async {
    final service = ref.read(serviceGeoTablesProvider);
    if (service != null) {
      try {
        await service.remove();
      } on AppFailure {
        return const GeoTablesFailure(GeoTablesFailureReason.serviceRefused);
      }
    }
    switch (await ref.read(geoTablesStoreProvider).remove()) {
      case Failure(:final failure):
        return failure;
      case Success():
        ref.read(installedGeoTablesProvider.notifier).hold(null);
        return null;
    }
  }

  /// Repeated whenever the service comes back: an uninstall takes its
  /// ProgramData copy with it.
  Future<void> mirrorToService() async {
    final service = ref.read(serviceGeoTablesProvider);
    if (service == null) return;
    if (state.step != GeoTablesStep.idle) {
      _mirrorAsked = true;
      return;
    }
    await _saving((shown) async {
      final store = ref.read(geoTablesStoreProvider);
      if (await store.reachable()) {
        await mirrorGeoTablesToService(service, store);
      }
      return shown;
    });
  }

  Future<AppFailure?> _install(PreparedGeoTables prepared) async {
    // The service first: tables it refused must not show as installed.
    final service = ref.read(serviceGeoTablesProvider);
    if (service != null) {
      try {
        await service.install(prepared.geoip, prepared.geosite);
      } on AppFailure {
        return const GeoTablesFailure(GeoTablesFailureReason.serviceRefused);
      }
    }
    switch (await ref.read(geoTablesStoreProvider).install(prepared)) {
      case Failure(:final failure):
        return failure;
      case Success():
        ref.read(installedGeoTablesProvider.notifier).hold(prepared.manifest);
        return null;
    }
  }

  /// Otherwise the service keeps matching the categories of the previous file.
  Future<void> _mirror() async {
    final service = ref.read(serviceGeoTablesProvider);
    if (service == null) return;
    await mirrorGeoTablesToService(service, ref.read(geoTablesStoreProvider));
  }

  Future<void> _clear(Directory scratch) async {
    try {
      if (await scratch.exists()) await scratch.delete(recursive: true);
    } on FileSystemException catch (error) {
      _logger.warning('A download was left behind', error);
    }
  }

  /// [work] is handed the failure on the screen and answers with the next one.
  Future<void> _saving(
    Future<AppFailure?> Function(AppFailure? shown) work,
  ) async {
    final shown = state.failure;
    var failure = shown;
    state = (step: GeoTablesStep.saving, failure: null);
    try {
      failure = await work(shown);
    } finally {
      _idle(failure);
    }
  }

  void _idle(AppFailure? failure) {
    if (!ref.mounted) return;
    state = (step: GeoTablesStep.idle, failure: failure);
    unawaited(_catchUp());
  }

  Future<void> _catchUp() async {
    if (_mirrorAsked) {
      _mirrorAsked = false;
      await mirrorToService();
    }
    if (_reconcileAsked && ref.mounted) {
      _reconcileAsked = false;
      await reconcile();
    }
  }
}
