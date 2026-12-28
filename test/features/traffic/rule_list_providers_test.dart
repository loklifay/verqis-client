import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/data/geo/geo_service_tables.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_store.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/provider_geo_tables_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/rule_list_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/storage/in_memory_secure_store.dart';

final class _CountedConfig {
  int written = 0;

  Object? toJson() {
    written += 1;
    return const <String, Object?>{};
  }
}

void main() {
  final written = writeRuleList(names: ['cdn.example'], zones: ['example']);
  final digest = written.description.digest;

  ProviderContainer container({required bool kept}) {
    final created = ProviderContainer(
      overrides: [
        listChecksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trafficPolicyStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        settingsProfilesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        activeTrafficPolicyProvider.overrideWithValue(
          TrafficPolicy(
            rulesEnabled: true,
            rules: [
              TrafficRule(
                kind: RuleKind.list,
                value: digest,
                direction: RuleDirection.bypass,
              ),
            ],
          ),
        ),
        ruleListReaderProvider.overrideWithValue(
          (asked) async => kept && asked == digest ? written.file : null,
        ),
      ],
    );
    addTearDown(created.dispose);
    return created;
  }

  test('a list of the policy answers once its file is read', () async {
    final providers = container(kept: true);
    providers.listen(ruleListLookupProvider, (_, _) {});

    expect(providers.read(ruleListLookupProvider)(digest), isNull);
    await providers.read(ruleListIndexProvider(digest).future);

    final index = providers.read(ruleListLookupProvider)(digest);
    expect(index?.specificityOf('www.example'), isNotNull);
    expect(index?.names, {'cdn.example'});
  });

  test('a list with no file stays unknown', () async {
    final providers = container(kept: false);
    providers.listen(ruleListLookupProvider, (_, _) {});

    await providers.read(ruleListIndexProvider(digest).future);

    expect(providers.read(ruleListLookupProvider)(digest), isNull);
  });

  group('the list files kept here', () {
    final named = writeRuleList(names: ['named.example'], zones: const []);
    final unnamed = writeRuleList(names: ['gone.example'], zones: const []);
    late Directory root;
    late RuleListStore lists;
    late ProviderGeoTablesStore tables;

    setUp(() async {
      root = Directory.systemTemp.createTempSync('rule-lists');
      lists = RuleListStore(() async => root);
      tables = ProviderGeoTablesStore(() async => root);
      for (final written in [named, unnamed]) {
        await lists.write(written.description.digest, written.file);
        await tables.write((
          kind: RuleKind.geosite,
          digest: written.tableDigest,
        ), written.table);
      }
    });
    tearDown(() => root.deleteSync(recursive: true));

    ProviderContainer kept({List<Override> also = const []}) {
      final created = ProviderContainer(
        overrides: [
          ...also,
          listChecksStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(),
          ),
          trafficPolicyStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(
              entries: {
                PolicyKeys.policy: encodeTrafficPolicy(
                  TrafficPolicy(
                    rules: [
                      TrafficRule(
                        kind: RuleKind.list,
                        value: named.description.digest,
                        direction: RuleDirection.bypass,
                        table: named.tableDigest,
                      ),
                    ],
                  ),
                ),
              },
            ),
          ),
          settingsProfilesStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(),
          ),
          ruleListStoreProvider.overrideWithValue(lists),
          providerGeoTablesStoreProvider.overrideWithValue(tables),
          serviceGeoTablesProvider.overrideWithValue(null),
          geoTablesStoreProvider.overrideWithValue(
            GeoTablesStore(() async => root),
          ),
        ],
      );
      addTearDown(created.dispose);
      return created;
    }

    test('one a stored policy names stays, the other goes', () async {
      await kept().read(ruleListFilesProvider.notifier).upkeep();

      expect(await lists.held(), {named.description.digest});
    });

    test('one missing at the start answers for the resolvers once it is kept '
        'again', () async {
      final digest = named.description.digest;
      await lists.retain(const {});
      final providers = kept(
        also: [
          profilesEnabledControllerProvider.overrideWithBuild((_, _) => false),
          standardTrafficPolicyProvider.overrideWithValue(
            TrafficPolicy(
              rulesEnabled: true,
              rules: [
                TrafficRule(
                  kind: RuleKind.list,
                  value: digest,
                  direction: RuleDirection.tunnel,
                ),
              ],
              resolverRules: const [
                ResolverRule(
                  kind: RuleKind.domain,
                  value: 'named.example',
                  resolver: '9.9.9.9',
                ),
              ],
            ),
          ),
        ],
      );
      providers.listen(resolverSetsProvider, (_, _) {});
      final before = await providers.read(resolverSetsProvider.future);
      expect(before.lists(digest), isNull);

      final written = await providers.read(ruleListFilesProvider.notifier).keep(
        [(direction: RuleDirection.tunnel, write: named)],
      );

      expect(written, isTrue);
      final after = await providers.read(resolverSetsProvider.future);
      expect(after.lists(digest)?.names, {'named.example'});
    });

    test(
      'a category answers for the resolvers once its table is cut in',
      () async {
        final providers = kept(
          also: [
            profilesEnabledControllerProvider.overrideWithBuild(
              (_, _) => false,
            ),
            standardTrafficPolicyProvider.overrideWithValue(
              TrafficPolicy(
                rulesEnabled: true,
                rules: const [
                  TrafficRule(
                    kind: RuleKind.geosite,
                    value: 'work',
                    direction: RuleDirection.tunnel,
                  ),
                ],
                resolverRules: const [
                  ResolverRule(
                    kind: RuleKind.domain,
                    value: 'git.corp.example',
                    resolver: '9.9.9.9',
                  ),
                ],
              ),
            ),
          ],
        );
        Future<bool> held() async =>
            (await providers.read(resolverSetsProvider.future))
                .categories('work', null, 'git.corp.example');
        providers.listen(resolverSetsProvider, (_, _) {});
        expect(await held(), isFalse);

        final tables = Directory('${root.path}/geo')..createSync();
        File('${tables.path}/geosite.dat').writeAsBytesSync(
          encodeGeoSiteTable({
            'WORK': [(GeoSiteMatch.zone, 'corp.example')],
          }),
        );
        providers
            .read(installedGeoTablesProvider.notifier)
            .hold(
              GeoTablesManifest(
                downloadedAt: DateTime.utc(2026, 12, 27),
                geoipRelease: '1',
                geositeRelease: '1',
                geoipDigest: 'a' * 64,
                geositeDigest: 'b' * 64,
                archiveDigest: 'c' * 64,
                geoipBytes: 1,
                geositeBytes: 1,
                archiveBytes: 1,
                sets: GeoSets.empty,
              ),
            );

        expect(await held(), isTrue);
      },
    );

    test('one the running session names stays until it ends', () async {
      await kept()
          .read(ruleListFilesProvider.notifier)
          .upkeep(running: {unnamed.description.digest});

      expect(await lists.held(), {
        named.description.digest,
        unnamed.description.digest,
      });
    });

    test(
      'the table of a named list outlives the provider tables upkeep',
      () async {
        final container = kept();
        final controller = container.read(
          providerGeoTablesControllerProvider.notifier,
        )..stored(const []);

        await controller.upkeep(const []);

        expect(await tables.held(), {
          (kind: RuleKind.geosite, digest: named.tableDigest),
        });
      },
    );

    test(
      'a session naming a list not here is refused before it starts',
      () async {
        await lists.retain(const {});

        await expectLater(
          kept().read(ruleListFilesProvider.notifier).handOver({
            named.description.digest,
          }),
          throwsA(const ConfigFailure(ConfigFailureReason.ruleListMissing)),
        );
      },
    );
  });

  test('a config is written out once for its lists and its tables', () async {
    final config = _CountedConfig();
    final providers = ProviderContainer(
      overrides: [
        ruleListStoreProvider.overrideWithValue(
          RuleListStore(() async => null),
        ),
        providerGeoTablesStoreProvider.overrideWithValue(
          ProviderGeoTablesStore(() async => null),
        ),
      ],
    );
    addTearDown(providers.dispose);

    await providers.read(providerGeoTablesControllerProvider.notifier).handOver(
      {'server': config},
    );

    expect(config.written, 1);
  });

  test('a running config is written out once, however often the files are '
      'tidied', () {
    final config = _CountedConfig();
    final providers = ProviderContainer();
    addTearDown(providers.dispose);
    expect(providers.read(runningSessionFilesProvider).lists, isEmpty);

    providers.read(runningTunnelConfigProvider.notifier).started({
      'server': config,
      'domainRules': [
        {'kind': 'list', 'value': digest, 'direction': 'bypass'},
        {'kind': 'geoip', 'value': 'ru', 'table': 'b' * 64},
      ],
    });

    for (var event = 0; event < 3; event++) {
      final files = providers.read(runningSessionFilesProvider);
      expect(files.lists, {digest});
      expect(files.tables, {(kind: RuleKind.geoip, digest: 'b' * 64)});
    }
    expect(config.written, 1);
  });

  group('whether the desktop service keeps lists', () {
    late FakeService service;
    late ServiceClient client;

    setUp(() {
      service = FakeService();
      client = ServiceClient(service.connect);
    });
    tearDown(() => client.dispose());

    Future<bool> asked() {
      final created = ProviderContainer(
        overrides: [
          serviceRuleListsProvider.overrideWithValue(ServiceRuleLists(client)),
          desktopServiceStatusProvider.overrideWith(
            (ref) => Stream.value(ServiceStatus.ready),
          ),
        ],
      );
      addTearDown(created.dispose);
      return created.read(serviceKeepsRuleListsProvider.future);
    }

    test('one that answers about them does', () async {
      expect(await asked(), isTrue);
    });

    test('one from before them does not', () async {
      service.ruleLists = null;

      expect(await asked(), isFalse);
    });
  });
}
