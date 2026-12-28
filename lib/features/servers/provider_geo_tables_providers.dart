import 'dart:async';
import 'dart:typed_data';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/geo/geo_service_tables.dart';
import '../../data/geo/provider_geo_store.dart';
import '../../data/geo/provider_geo_tables.dart';
import '../../data/net/https_fetch.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/storage/digest_file_store.dart';
import '../../data/storage/platform_storage.dart';
import '../../data/subscription/provider_rules_codec.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../home/connection_providers.dart';
import '../traffic/rule_list_providers.dart';
import 'provider_rules_providers.dart';

part 'provider_geo_tables_providers.g.dart';

const AppLogger _logger = AppLogger('geo');

@Riverpod(keepAlive: true)
ProviderGeoTablesStore providerGeoTablesStore(Ref ref) =>
    ProviderGeoTablesStore(platformSupportDirectoryOrNone);

/// A seam, so tests need no network.
@Riverpod(keepAlive: true)
ProviderTableFetch providerTableFetch(Ref ref) =>
    (url, kind) => fetchHttpsBytes(
      url,
      what: 'A provider table',
      maxBytes: providerTableCeiling(kind),
      limit: const Duration(minutes: 10),
      via: ref.read(ownFetchProxyProvider),
    );

/// The largest cut table a set may name, null where no service takes it.
@Riverpod(keepAlive: true)
int? providerTableServiceCeiling(Ref ref) =>
    hasDesktopService ? ServiceGeoTables.extraTableCeiling : null;

/// What the running session's config names, so every upkeep asks for it
/// without writing the config out again.
@Riverpod(keepAlive: true)
SessionFiles runningSessionFiles(Ref ref) =>
    switch (ref.watch(runningTunnelConfigProvider)) {
      final config? => sessionFilesIn(config),
      null => (tables: const {}, lists: const {}),
    };

/// The providers' own tables: each arrives before its version is offered, a
/// missing one is fetched again, and one nothing names is dropped, here and in
/// the desktop service. The state counts the tables that reached this device.
@Riverpod(keepAlive: true)
class ProviderGeoTablesController extends _$ProviderGeoTablesController {
  /// Preparations and upkeep run one after another: an upkeep in between
  /// would drop a table that has arrived for a version not yet stored.
  Future<void> _queue = Future<void>.value();

  final ArrivingFiles<ProviderGeoTableKey> _arriving = ArrivingFiles();

  /// Named by the sets on disk, which outlive a failed write of the next ones.
  /// Null while the sets are unread, when no table is known unowned.
  Set<ProviderGeoTableKey>? _stored;

  @override
  int build() => 0;

  void _arrived() {
    if (ref.mounted) state++;
  }

  Future<T> _serial<T>(Future<T> Function() task) {
    final run = _queue.then((_) => task());
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// Followed by [settled] once the version is stored or refused.
  Future<ProviderRulesRead> prepare(ProviderRuleSet set) => _serial(() async {
    final read = await prepareProviderRuleSet(
      set,
      fetch: ref.read(providerTableFetchProvider),
      store: ref.read(providerGeoTablesStoreProvider),
      ceiling: ref.read(providerTableServiceCeilingProvider),
    );
    if (read.set case final set? when set.tables.isNotEmpty) _arrived();
    _arriving.hold(
      providerTablesNamed([ProviderRulesState(received: read.set)]),
    );
    return read;
  });

  void settled(ProviderRuleSet? set) =>
      _arriving.letGo(providerTablesNamed([ProviderRulesState(received: set)]));

  /// The tables of rule lists, followed by [settledTables] once the policy
  /// naming them is stored or given up.
  void holdListTables(Iterable<ProviderGeoTableKey> keys) =>
      _arriving.hold(keys);

  /// Written in turn with the upkeep, unless an intact copy is here.
  Future<bool> keepListTable(ProviderGeoTableKey key, Uint8List table) =>
      _serial(() async {
        final store = ref.read(providerGeoTablesStoreProvider);
        if (await store.read(key) != null) return true;
        if (!await store.write(key, table)) return false;
        _arrived();
        return true;
      });

  void settledTables(Iterable<ProviderGeoTableKey> keys) =>
      _arriving.letGo(keys);

  /// What the rule store holds now, or null when it could not be read.
  void stored(Iterable<ProviderRulesState>? states) =>
      _stored = states == null ? null : providerTablesNamed(states);

  /// Makes the tables and rule lists [config] names available before the
  /// session starts. A provider table missing, as after a restore from a
  /// backup, or damaged is fetched again behind the upkeep.
  Future<void> handOver(Map<String, Object?> config) =>
      handOverFiles(sessionFilesIn(config));

  Future<void> handOverFiles(SessionFiles files) async {
    final (tables: named, :lists) = files;
    await ref.read(ruleListFilesProvider.notifier).handOver(lists);
    if (named.isEmpty) return;
    final store = ref.read(providerGeoTablesStoreProvider);
    final service = ref.read(serviceGeoTablesProvider);
    final wanted = service == null
        ? named
        : named.difference(await _heldBy(service));
    final gone = wanted.difference(await store.intact(wanted));
    if (await _ofRuleLists(gone)) {
      _logger.warning('The table of a rule list a session names is not here');
      throw const ConfigFailure(ConfigFailureReason.ruleListMissing);
    }
    if (gone.isNotEmpty && !await _restored(gone)) {
      throw const ConfigFailure(ConfigFailureReason.providerTableMissing);
    }
    if (service == null) return;
    await handProviderTablesToService(service, store, wanted);
  }

  /// A list's table is written only with its list, so nothing fetches it again.
  Future<bool> _ofRuleLists(Set<ProviderGeoTableKey> keys) async {
    if (keys.isEmpty) return false;
    final lists = await ref.read(ruleListsStoredProvider.future);
    return keys.any(
      (key) =>
          key.kind == RuleKind.geosite &&
          (lists ?? const {}).any((list) => list.table == key.digest),
    );
  }

  static Future<Set<ProviderGeoTableKey>> _heldBy(
    ServiceGeoTables service,
  ) async {
    try {
      return await service.heldExtra();
    } on AppFailure catch (failure) {
      _logger.failure('The service did not say which tables it holds', failure);
      throw const ConfigFailure(ConfigFailureReason.providerTableNotHanded);
    }
  }

  Future<bool> _restored(Set<ProviderGeoTableKey> named) async {
    final states = await ref.read(providerRulesControllerProvider.future);
    return _serial(() async {
      final store = ref.read(providerGeoTablesStoreProvider);
      final fetch = ref.read(providerTableFetchProvider);
      for (final key in named.difference(await store.held())) {
        final source = _sourceOf(key, states.values);
        if (source == null ||
            !await restoreProviderTable(
              source.set,
              source.table,
              fetch: fetch,
              store: store,
            )) {
          _logger.warning('A provider table a session names is not here');
          return false;
        }
        _arrived();
      }
      return true;
    });
  }

  static ({ProviderRuleSet set, ProviderGeoTable table})? _sourceOf(
    ProviderGeoTableKey key,
    Iterable<ProviderRulesState> states,
  ) {
    for (final state in states) {
      for (final set in [?state.accepted, ?state.received]) {
        for (final table in set.tables) {
          if (table.kind == key.kind && table.digest == key.digest) {
            return (set: set, table: table);
          }
        }
      }
    }
    return null;
  }

  /// [running] are the tables the live session names, which stay until it ends.
  /// The service is asked only when it answers, and its return asks again.
  Future<void> upkeep(
    Iterable<ProviderRulesState> states, {
    Set<ProviderGeoTableKey> running = const {},
    bool toService = false,
  }) => _serial(() async {
    // Ahead of the stored ones: a table let go meanwhile is not in those yet.
    final arriving = _arriving.keys;
    final stored = _stored;
    if (stored == null) return;
    final store = ref.read(providerGeoTablesStoreProvider);
    if (!await store.reachable()) return;
    final fetch = ref.read(providerTableFetchProvider);
    final held = {...await store.held()};
    for (final state in states) {
      for (final set in [?state.accepted, ?state.received]) {
        for (final table in set.tables) {
          final digest = table.digest;
          if (digest == null) continue;
          final key = (kind: table.kind, digest: digest);
          if (held.contains(key)) continue;
          if (await restoreProviderTable(
            set,
            table,
            fetch: fetch,
            store: store,
          )) {
            held.add(key);
            _arrived();
          } else {
            _logger.warning('A held provider table could not be fetched again');
          }
        }
      }
    }
    final lists = await ref.read(ruleListsStoredProvider.future);
    if (lists == null) return;
    final kept = {
      ...providerTablesNamed(states),
      ...stored,
      for (final list in lists)
        if (list.table case final String table)
          (kind: RuleKind.geosite, digest: table),
      ...running,
      ...arriving,
    };
    await store.retain(kept);
    if (!toService) return;
    if (ref.read(serviceGeoTablesProvider) case final service?) {
      await mirrorProviderTablesToService(service, store, kept);
    }
  });
}
