import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/geo/geo_service_tables.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/geo/provider_geo_store.dart';
import '../../data/storage/digest_file_store.dart';
import '../../data/storage/platform_storage.dart';
import '../../data/traffic/profile_policy.dart';
import '../../data/traffic/resolver_sets.dart';
import '../../data/traffic/rule_list_format.dart';
import '../../data/traffic/rule_list_index.dart';
import '../../data/traffic/rule_list_store.dart';
import '../../data/traffic/source_lists.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/rule_list.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../servers/provider_geo_tables_providers.dart';
import '../settings/settings_profiles_providers.dart';
import 'list_checks_providers.dart';
import 'traffic_providers.dart';

part 'rule_list_providers.g.dart';

const AppLogger _logger = AppLogger('rules');

@Riverpod(keepAlive: true)
RuleListStore ruleListStore(Ref ref) =>
    RuleListStore(platformSupportDirectoryOrNone);

@Riverpod(keepAlive: true)
RuleListReader ruleListReader(Ref ref) => ref.watch(ruleListStoreProvider).read;

/// Null where the engines read this device's own directory. Lists go over as
/// the provider tables do, so wherever those go.
@Riverpod(keepAlive: true)
ServiceRuleLists? serviceRuleLists(Ref ref) =>
    ref.watch(serviceGeoTablesProvider) == null
    ? null
    : ServiceRuleLists(ref.watch(serviceClientProvider));

/// Asked again on every change of the service's state. Unknown reads as yes,
/// which refuses nothing here and leaves an older service to refuse the start.
@Riverpod(keepAlive: true)
Future<bool> serviceKeepsRuleLists(Ref ref) async {
  ref.listen(desktopServiceStatusProvider, (previous, next) {
    if (previous?.value != next.value) ref.invalidateSelf();
  });
  final service = ref.watch(serviceRuleListsProvider);
  if (service == null) return true;
  try {
    return await service.held() != null;
  } on AppFailure catch (failure) {
    _logger.failure('The service did not say whether it keeps lists', failure);
    return true;
  }
}

/// A list as a stored policy names it: its file, and the table the XRay core
/// reads in its place.
typedef RuleListReference = ({String digest, String? table});

/// What the standard policy, every profile, every draft and the updates held
/// back name. Null while one of them is unread, when no file is known unowned.
@Riverpod(keepAlive: true)
Future<Set<RuleListReference>?> ruleListsStored(Ref ref) async {
  final policy = await ref.watch(trafficPolicyControllerProvider.future);
  if (identical(policy, unreadTrafficPolicy)) return null;
  final profiles = await ref.watch(settingsProfilesControllerProvider.future);
  if (identical(profiles, unreadSettingsProfiles)) return null;
  final checks = await ref.watch(listChecksControllerProvider.future);
  if (identical(checks, unreadListChecks)) return null;
  return {
    for (final rule in [
      ...policy.rules,
      for (final profile in profiles.profiles) ...?profile.rules?.rules,
      for (final check in checks.values) ...?check.held?.set.rules,
      for (final draft in ref.watch(profileDraftsProvider).values)
        ...?draft.edited.rules?.rules,
    ])
      if (rule.kind == RuleKind.list) (digest: rule.value, table: rule.table),
  };
}

/// The list files: each is written before a policy names it, stays while a
/// stored policy or the running session does, and reaches the desktop service
/// before a session that reads it.
@Riverpod(keepAlive: true)
class RuleListFiles extends _$RuleListFiles {
  /// Writes and upkeep run one after another: an upkeep in between would drop
  /// a file written for a policy not yet stored.
  Future<void> _queue = Future<void>.value();

  final ArrivingFiles<String> _arriving = ArrivingFiles();

  @override
  void build() {}

  Future<T> _serial<T>(Future<T> Function() task) {
    final run = _queue.then((_) => task());
    _queue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// False when a file or its table could not be kept. An intact copy stays as
  /// it is. [settled] follows once the policy is stored or given up.
  Future<bool> keep(List<SourceListPart> lists) {
    final tables = ref.read(providerGeoTablesControllerProvider.notifier);
    _arriving.hold(_digestsOf(lists));
    tables.holdListTables(_tablesOf(lists));
    return _serial(() async {
      final store = ref.read(ruleListStoreProvider);
      for (final (direction: _, :write) in lists) {
        final digest = write.description.digest;
        if (await store.read(digest) == null) {
          if (!await store.write(digest, write.file)) return false;
          if (ref.mounted) {
            ref
              ..invalidate(ruleListIndexProvider(digest))
              ..invalidate(resolverSetsProvider);
          }
        }
        if (!await tables.keepListTable(_tableOf(write), write.table)) {
          return false;
        }
      }
      return true;
    });
  }

  void settled(List<SourceListPart> lists) {
    _arriving.letGo(_digestsOf(lists));
    ref
        .read(providerGeoTablesControllerProvider.notifier)
        .settledTables(_tablesOf(lists));
  }

  static List<String> _digestsOf(List<SourceListPart> lists) => [
    for (final (direction: _, :write) in lists) write.description.digest,
  ];

  static List<ProviderGeoTableKey> _tablesOf(List<SourceListPart> lists) => [
    for (final (direction: _, :write) in lists) _tableOf(write),
  ];

  static ProviderGeoTableKey _tableOf(RuleListWrite write) =>
      (kind: RuleKind.geosite, digest: write.tableDigest);

  /// [running] are the lists the live session names, which stay until it ends.
  /// The service is told only when it answers, and its return tells it again.
  Future<void> upkeep({
    Set<String> running = const {},
    bool toService = false,
  }) => _serial(() async {
    // Ahead of the stored ones: a file let go meanwhile is not in those yet.
    final arriving = _arriving.keys;
    final stored = await ref.read(ruleListsStoredProvider.future);
    if (stored == null) return;
    final kept = {
      for (final list in stored) list.digest,
      ...running,
      ...arriving,
    };
    await ref.read(ruleListStoreProvider).retain(kept);
    if (!toService) return;
    if (ref.read(serviceRuleListsProvider) case final service?) {
      await retainRuleListsInService(service, kept);
    }
  });

  /// The files a config names are here, and in the desktop service where one
  /// runs the session, before the session starts.
  Future<void> handOver(Set<String> named) async {
    if (named.isEmpty) return;
    final store = ref.read(ruleListStoreProvider);
    if (ref.read(serviceRuleListsProvider) case final service?) {
      return handRuleListsToService(service, store, named);
    }
    if (named.difference(await store.intact(named)).isNotEmpty) {
      _logger.warning('A rule list a session names is not here');
      throw const ConfigFailure(ConfigFailureReason.ruleListMissing);
    }
  }
}

/// Kept while watched, so a screen asking about names reads each file once.
@riverpod
Future<RuleListIndex?> ruleListIndex(Ref ref, String digest) =>
    loadRuleListIndex(ref.watch(ruleListReaderProvider), digest);

/// What a session on any profile asks the lists and categories for the names
/// with a resolver of their own. Answers at once where there is nothing to read.
@Riverpod(keepAlive: true)
FutureOr<RuleSets> resolverSets(Ref ref) {
  final standard = ref.watch(standardTrafficPolicyProvider);
  final policies = [
    standard,
    if (ref.watch(profilesEnabledControllerProvider))
      for (final profile
          in ref.watch(settingsProfilesControllerProvider).value?.profiles ??
              const <SettingsProfile>[])
        policyUnder(standard, profile),
  ];
  if (!asksResolverSets(policies)) return noSetsHeld;
  // Both tell of a table written anew.
  ref
    ..watch(installedGeoTablesProvider)
    ..watch(providerGeoTablesControllerProvider);
  return resolverSetsOf(
    policies,
    lists: ref.watch(ruleListReaderProvider),
    categories: geoSiteReaderOf(
      ref.watch(geoTablesStoreProvider),
      ref.watch(providerGeoTablesStoreProvider),
    ),
  );
}

typedef RuleListSearch = Future<RuleListMatches> Function(
  RuleListIndex index,
  String query,
);

/// Runs on another isolate, which a widget test cannot wait for.
@Riverpod(keepAlive: true)
RuleListSearch ruleListSearch(Ref ref) => searchRuleList;

/// The lists of the policy as far as they are loaded, rebuilt as each arrives.
@riverpod
RuleListLookup ruleListLookup(Ref ref) {
  final digests = {
    for (final policy in [
      ref.watch(activeTrafficPolicyProvider),
      ?ref.watch(editedTrafficPolicyProvider),
    ])
      for (final rule in policy.rules)
        if (rule.kind == RuleKind.list) rule.value,
  };
  final loaded = <String, RuleListIndex>{
    for (final digest in digests)
      digest: ?ref.watch(ruleListIndexProvider(digest)).value,
  };
  return (digest) => loaded[digest];
}
