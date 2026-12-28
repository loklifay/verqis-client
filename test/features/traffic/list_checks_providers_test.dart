import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_store.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/held_update.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy_edits.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/servers/provider_geo_tables_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/list_checks_providers.dart';
import 'package:verqis_client/features/traffic/rule_list_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/storage/in_memory_secure_store.dart';

const String _portal = 'portal.example.org';

final DateTime _lastWeek = DateTime.now().subtract(const Duration(days: 7));

final RuleGroup _public = RuleGroup(
  id: 'public',
  name: 'Public',
  source: RuleSource(
    url: 'https://lists.example/names.txt',
    direction: RuleDirection.bypass,
    updatedAt: _lastWeek,
  ),
);

/// The control name goes into the tunnel by a zone, which an exact name of the
/// list outranks.
TrafficPolicy _controlled({
  bool checks = true,
  RuleDirection expected = RuleDirection.tunnel,
}) => TrafficPolicy(
  rulesEnabled: true,
  defaultDirection: RuleDirection.bypass,
  groups: [_public],
  rules: const [
    TrafficRule(
      kind: RuleKind.zone,
      value: 'example.org',
      direction: RuleDirection.tunnel,
    ),
  ],
  favorites: const [_portal],
  controlRoutes: {_portal: expected},
  checksListUpdates: checks,
);

/// `hosts` lines, which give exact names.
String _body(List<String> names) =>
    [for (final name in names) '0.0.0.0 $name'].join('\n');

String _digestOf(List<String> names) =>
    writeRuleList(names: names, zones: const []).description.digest;

void main() {
  late InMemorySecureStore policyStore;
  late InMemorySecureStore profilesStore;
  late InMemorySecureStore checksStore;
  late Directory files;
  late SharedPreferencesWithCache preferences;
  late List<String> answers;
  late int asked;

  /// Set, every fetch fails with it.
  RuleSourceFailure? refusal;

  /// Holds the next read of a list file, as the check makes one.
  Completer<void>? fileReads;
  late Completer<void> readAsked;

  ProviderContainer container() {
    Future<Directory?> root() async => files;
    final created = ProviderContainer(
      overrides: [
        trafficPolicyStoreProvider.overrideWith((ref) async => policyStore),
        settingsProfilesStoreProvider.overrideWith(
          (ref) async => profilesStore,
        ),
        listChecksStoreProvider.overrideWith((ref) async => checksStore),
        ruleListStoreProvider.overrideWithValue(RuleListStore(root)),
        ruleListReaderProvider.overrideWith((ref) {
          final store = ref.watch(ruleListStoreProvider);
          return (digest) async {
            if (fileReads case final held?) {
              fileReads = null;
              readAsked.complete();
              await held.future;
            }
            return store.read(digest);
          };
        }),
        providerGeoTablesStoreProvider.overrideWithValue(
          ProviderGeoTablesStore(root),
        ),
        ruleSourceFetchProvider.overrideWithValue((url) async {
          asked++;
          return refusal == null
              ? (body: answers.removeAt(0), failure: null)
              : (body: null, failure: refusal);
        }),
        tunnelIsUpProvider.overrideWithValue(true),
        sharedPreferencesProvider.overrideWithValue(preferences),
      ],
    );
    addTearDown(created.dispose);
    return created;
  }

  InMemorySecureStore holding(TrafficPolicy policy) => InMemorySecureStore(
    entries: {PolicyKeys.policy: encodeTrafficPolicy(policy)},
  );

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    files = Directory.systemTemp.createTempSync('list-checks');
    addTearDown(() => files.deleteSync(recursive: true));
    policyStore = holding(_controlled());
    profilesStore = InMemorySecureStore();
    checksStore = InMemorySecureStore();
    answers = [];
    asked = 0;
    refusal = null;
    fileReads = null;
    readAsked = Completer<void>();
  });

  Future<TrafficPolicyController> controllerOf(
    ProviderContainer container,
  ) async {
    await container.read(trafficPolicyControllerProvider.future);
    return container.read(trafficPolicyControllerProvider.notifier);
  }

  TrafficPolicy policyOf(ProviderContainer container) =>
      container.read(trafficPolicyControllerProvider).value ??
      TrafficPolicy.empty;

  List<String> listsOf(ProviderContainer container) => [
    for (final rule in policyOf(container).rules)
      if (rule.kind == RuleKind.list) rule.value,
  ];

  Future<ListCheck?> checkOf(ProviderContainer container) async =>
      (await container.read(listChecksControllerProvider.future))[_public.id];

  Future<HeldUpdate> heldBy(ProviderContainer container) async {
    answers.add(_body([_portal]));
    await (await controllerOf(container)).refreshStaleSources();
    final held = (await checkOf(container))?.held;
    if (held == null) throw TestFailure('nothing is held');
    return held;
  }

  group('an update that turns a control route', () {
    test('waits, and the rules in force stay', () async {
      final providers = container();

      final held = await heldBy(providers);

      expect(held.set.files.single.digest, _digestOf([_portal]));
      expect(listsOf(providers), isEmpty);
      expect(policyOf(providers).groups.single.source?.updatedAt, _lastWeek);
      expect(policyStore.saves, 0);
    });

    test('is there after a restart with its file', () async {
      final held = await heldBy(container());

      final restarted = container();
      final again = (await checkOf(restarted))?.held;
      expect(again?.digest, held.digest);
      expect(again?.since, held.since);

      await restarted.read(ruleListFilesProvider.notifier).upkeep();
      expect(await restarted.read(ruleListStoreProvider).held(), {
        _digestOf([_portal]),
      });
    });

    test('is not asked for again before its schedule says so', () async {
      final providers = container();
      await heldBy(providers);

      await (await controllerOf(providers)).refreshStaleSources();

      expect((await checkOf(providers))?.held, isNotNull);
    });

    test('in one profile waits in all of them', () async {
      policyStore = holding(
        _controlled().copyWith(controlRoutes: const {}, favorites: const []),
      );
      profilesStore = InMemorySecureStore(
        entries: storedProfilesDocument(
          SettingsProfiles(
            profiles: [
              SettingsProfile(
                id: 'work',
                name: 'Work',
                rules: _controlled().session.rules,
              ),
            ],
          ),
        ),
      );
      await preferences.setBool(profilesEnabledKey, true);
      final providers = container();

      await heldBy(providers);

      expect(listsOf(providers), isEmpty);
      final work = (await providers.read(
        settingsProfilesControllerProvider.future,
      )).byId('work');
      expect(
        work?.rules?.rules.any((rule) => rule.kind == RuleKind.list),
        isFalse,
      );
    });

    test('is taken at once with the check switched off', () async {
      policyStore = holding(_controlled(checks: false));
      answers.add(_body([_portal]));
      final providers = container();

      await (await controllerOf(providers)).refreshStaleSources();

      expect(listsOf(providers), [
        _digestOf([_portal]),
      ]);
      expect(await checkOf(providers), isNull);
    });
  });

  group('a list refused for what it holds', () {
    const unreadable = '# nothing but a comment';

    test('is not downloaded again before its schedule says so', () async {
      final providers = container();
      final controller = await controllerOf(providers);
      answers.add(unreadable);
      await controller.refreshStaleSources();

      await controller.refreshStaleSources();

      expect(asked, 1);
      expect(
        policyOf(providers).groups.single.source?.failure,
        RuleSourceFailure.unreadable,
      );
    });

    test('over the size waits as well', () async {
      final controller = await controllerOf(container());
      refusal = RuleSourceFailure.tooLarge;
      await controller.refreshStaleSources();

      await controller.refreshStaleSources();

      expect(asked, 1);
    });

    test('is downloaded at once by hand', () async {
      final providers = container();
      final controller = await controllerOf(providers);
      answers.addAll([
        unreadable,
        _body(['other.example']),
      ]);
      await controller.refreshStaleSources();

      await controller.refreshSource(_public);

      expect(listsOf(providers), [
        _digestOf(['other.example']),
      ]);
      expect(await checkOf(providers), isNull);
    });

    test('keeps the update held before it and the one skipped', () async {
      final providers = container();
      final controller = await controllerOf(providers);
      final held = await heldBy(providers);
      answers.addAll([unreadable, unreadable]);

      await controller.refreshSource(_public);
      expect((await checkOf(providers))?.held?.digest, held.digest);

      await providers
          .read(listChecksControllerProvider.notifier)
          .skip(_public.id, held);
      await controller.refreshSource(_public);
      expect((await checkOf(providers))?.skipped, held.digest);
    });
  });

  test('a list that could not be reached is asked for on every tick', () async {
    final controller = await controllerOf(container());
    refusal = RuleSourceFailure.unreachable;
    await controller.refreshStaleSources();

    await controller.refreshStaleSources();

    expect(asked, 2);
  });

  test(
    'an update that turns nothing is taken and frees the held one',
    () async {
      final providers = container();
      final controller = await controllerOf(providers);
      await heldBy(providers);

      answers.add(_body(['other.example']));
      await controller.refreshSource(_public);

      expect(listsOf(providers), [
        _digestOf(['other.example']),
      ]);
      expect(await checkOf(providers), isNull);
    },
  );

  test('a newer held set keeps the moment the waiting began', () async {
    final providers = container();
    final controller = await controllerOf(providers);
    final first = await heldBy(providers);

    answers.add(_body([_portal, 'other.example']));
    await controller.refreshSource(_public);

    final second = (await checkOf(providers))?.held;
    expect(second?.digest, isNot(first.digest));
    expect(second?.since, first.since);
  });

  test('a policy changed during the check is compared again', () async {
    final providers = container();
    final controller = await controllerOf(providers);
    answers.add(_body([_portal]));
    final reading = fileReads = Completer<void>();

    final refresh = controller.refreshSource(_public);
    await readAsked.future;
    await controller.addRule(
      const TrafficRule(
        kind: RuleKind.domain,
        value: _portal,
        direction: RuleDirection.tunnel,
      ),
    );
    reading.complete();
    await refresh;

    expect(listsOf(providers), [
      _digestOf([_portal]),
    ]);
  });

  group('the answer', () {
    test('accepted, the update is in force as of its fetch', () async {
      final providers = container();
      final held = await heldBy(providers);

      final accepted = await (await controllerOf(providers))
          .acceptHeldUpdate(_public.id, held);

      expect((accepted as Success<bool>).value, isTrue);
      expect(listsOf(providers), [
        _digestOf([_portal]),
      ]);
      expect(
        policyOf(providers).groups.single.source?.updatedAt,
        held.fetchedAt,
      );
      expect(await checkOf(providers), isNull);
    });

    test('for another set than the one held changes nothing', () async {
      final providers = container();
      final controller = await controllerOf(providers);
      final first = await heldBy(providers);
      answers.add(_body([_portal, 'other.example']));
      await controller.refreshSource(_public);

      final accepted = await controller.acceptHeldUpdate(_public.id, first);

      expect((accepted as Success<bool>).value, isFalse);
      expect(listsOf(providers), isEmpty);
      expect((await checkOf(providers))?.held, isNotNull);
    });

    test('«keep the old one» passes over that very set alone', () async {
      final providers = container();
      final checks = providers.read(listChecksControllerProvider.notifier);
      final controller = await controllerOf(providers);
      final held = await heldBy(providers);

      await checks.skip(_public.id, held);
      answers.add(_body([_portal]));
      await controller.refreshSource(_public, automatic: true);
      expect((await checkOf(providers))?.held, isNull);
      expect(listsOf(providers), isEmpty);

      answers.add(_body([_portal, 'other.example']));
      await controller.refreshSource(_public, automatic: true);
      expect((await checkOf(providers))?.held, isNotNull);
    });

    test('a skipped set asked for by hand is offered again', () async {
      final providers = container();
      final held = await heldBy(providers);
      await providers
          .read(listChecksControllerProvider.notifier)
          .skip(_public.id, held);

      answers.add(_body([_portal]));
      await (await controllerOf(providers)).refreshSource(_public);

      expect((await checkOf(providers))?.held?.digest, held.digest);
    });
  });

  test('a category that went takes its held update with it', () async {
    final providers = container();
    final controller = await controllerOf(providers);
    await heldBy(providers);
    policyStore = holding(_controlled().withoutGroup(_public.id));
    providers.invalidate(trafficPolicyStoreProvider);
    await providers.read(trafficPolicyControllerProvider.future);

    await controller.refreshStaleSources();

    expect(await checkOf(providers), isNull);
  });

  test('a store that did not read frees no list file', () async {
    checksStore.loadFailure = const StorageFailure(
      StorageFailureReason.unreadable,
    );

    expect(await container().read(ruleListsStoredProvider.future), isNull);
  });
}
