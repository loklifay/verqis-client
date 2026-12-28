import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/app_group_reach.dart';
import 'package:verqis_client/data/traffic/app_way.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy_edits.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';

ProviderContainer _container(InMemorySecureStore store) {
  final container = ProviderContainer(
    overrides: [
      trafficPolicyStoreProvider.overrideWith((ref) async => store),
      settingsProfilesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

final class _RefusingPreferences extends InMemorySharedPreferencesAsync {
  _RefusingPreferences() : super.empty();

  bool refusing = false;

  @override
  Future<bool> setBool(
    String key,
    bool value,
    SharedPreferencesOptions options,
  ) => refusing
      ? throw PlatformException(code: 'disk-full')
      : super.setBool(key, value, options);
}

/// The traffic policy and the preferences as a fresh start reads them.
Future<ProviderContainer> _started(InMemorySecureStore store) async {
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );
  final container = ProviderContainer(
    overrides: [
      listChecksStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      trafficPolicyStoreProvider.overrideWith((ref) async => store),
      settingsProfilesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      sharedPreferencesProvider.overrideWithValue(preferences),
    ],
  );
  addTearDown(container.dispose);
  await container.read(trafficPolicyControllerProvider.future);
  return container;
}

TrafficRule _rule(String value, {RuleDirection? direction}) => TrafficRule(
  kind: RuleKind.domain,
  value: value,
  direction: direction ?? RuleDirection.tunnel,
);

void main() {
  group('the traffic policy', () {
    test(
      'two changes begun together both land, on screen and on disk',
      () async {
        final store = InMemorySecureStore();
        final container = _container(store);
        final controller = container.read(
          trafficPolicyControllerProvider.notifier,
        );

        await Future.wait([
          controller.addRule(_rule('a.example')),
          controller.setKillSwitch(KillSwitchMode.strict),
          controller.addRule(_rule('b.example')),
        ]);

        final shown = container.read(trafficPolicyControllerProvider).value;
        final stored = await _container(store)
            .read(trafficPolicyControllerProvider.future);
        for (final policy in [shown, stored]) {
          expect(policy?.rules.map((rule) => rule.value), [
            'a.example',
            'b.example',
          ]);
          expect(policy?.killSwitch, KillSwitchMode.strict);
        }
      },
    );

    test(
      'a change made while the policy still loads keeps what was stored',
      () async {
        final store = InMemorySecureStore();
        await _container(store)
            .read(trafficPolicyControllerProvider.notifier)
            .addRule(_rule('kept'));

        final container = _container(store);
        await container
            .read(trafficPolicyControllerProvider.notifier)
            .addRule(_rule('added'));

        expect(
          container
              .read(trafficPolicyControllerProvider)
              .value
              ?.rules
              .map((rule) => rule.value),
          ['kept', 'added'],
        );
      },
    );

    test('a local resolver leaves no rule of its own behind', () async {
      const printer = ResolverRule(
        kind: RuleKind.domain,
        value: 'printer.lan',
        resolver: '192.168.1.1',
      );
      final container = _container(InMemorySecureStore());
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );

      await controller.saveResolverRule(printer);
      final policy = container.read(trafficPolicyControllerProvider).value;
      await controller.removeResolverRule(printer);

      expect(policy?.resolverRules, [printer]);
      expect(policy?.rules, isEmpty);
      expect(
        container
            .read(trafficPolicyControllerProvider)
            .value
            ?.resolverDirections,
        isEmpty,
      );
    });

    test('a list edited after a dialog keeps what changed meanwhile', () async {
      final container = _container(InMemorySecureStore());
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );

      await Future.wait([
        controller.editAppPaths((paths) => [...paths, r'C:\a.exe']),
        controller.editAppPaths((paths) => [...paths, r'C:\b.exe']),
      ]);

      expect(container.read(trafficPolicyControllerProvider).value?.appPaths, [
        r'C:\a.exe',
        r'C:\b.exe',
      ]);
    });

    test('a deleted app category comes back where it stood', () async {
      const banks = AppGroup(id: 'a1', name: 'Banks');
      const shops = AppGroup(id: 'a2', name: 'Shops');
      final store = InMemorySecureStore();
      final container = ProviderContainer(
        overrides: [
          trafficPolicyStoreProvider.overrideWith((ref) async => store),
          settingsProfilesStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(),
          ),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPackages(const ['bank', 'shop', 'notes']);
      await controller.fileApps({'bank'}, banks, onDesktop: false);
      await controller.fileApps({'shop'}, shops, onDesktop: false);

      final removed = await controller.removeAppGroup(banks, withApps: true);
      expect(container.read(trafficPolicyControllerProvider).value?.appGroups, [
        shops,
      ]);
      await controller.putBackAppGroup(
        (removed as Success<AppGroupRemoval>).value,
      );

      final stored = await _container(store)
          .read(trafficPolicyControllerProvider.future);
      expect(stored.appGroups.map((group) => group.name), ['Banks', 'Shops']);
      expect(stored.appPackages, ['bank', 'shop', 'notes']);
      expect(stored.appGroupOf, {'bank': 'a1', 'shop': 'a2'});
    });

    test('a refused save says so and changes nothing', () async {
      final store = InMemorySecureStore();
      final container = _container(store);
      await container.read(trafficPolicyControllerProvider.future);
      store.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      final added = await container
          .read(trafficPolicyControllerProvider.notifier)
          .saveResolverRule(
            const ResolverRule(
              kind: RuleKind.domain,
              value: 'printer.lan',
              resolver: '192.168.1.1',
            ),
          );

      expect(added, isA<Failure<void>>());
      final policy = container.read(trafficPolicyControllerProvider).value;
      expect(policy?.resolverRules, isEmpty);
      expect(policy?.rules, isEmpty);
    });
  });

  group('the strict mode and the local network bypass', () {
    late InMemorySecureStore store;
    late _RefusingPreferences disk;

    setUp(() {
      store = InMemorySecureStore();
      disk = _RefusingPreferences();
      SharedPreferencesAsyncPlatform.instance = disk;
    });

    Future<(KillSwitchMode, bool)> pair(ProviderContainer container) async => (
      (await container.read(trafficPolicyControllerProvider.future)).killSwitch,
      container.read(localNetworkControllerProvider),
    );

    Future<ProviderContainer> holding(
      KillSwitchMode mode, {
      required bool localNetwork,
    }) async {
      final container = await _started(store);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitch(mode);
      await container
          .read(localNetworkControllerProvider.notifier)
          .set(enabled: localNetwork);
      return container;
    }

    test('change together, and a fresh start reads the new pair', () async {
      final container = await holding(
        KillSwitchMode.strict,
        localNetwork: false,
      );

      final changed = await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitchAndLocalNetwork(
            KillSwitchMode.soft,
            localNetwork: true,
          );

      expect(changed, isA<Success<void>>());
      expect(await pair(container), (KillSwitchMode.soft, true));
      expect(await pair(await _started(store)), (KillSwitchMode.soft, true));
    });

    test('a softer mode the store refused leaves the bypass off', () async {
      final container = await holding(
        KillSwitchMode.strict,
        localNetwork: false,
      );
      store.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      final changed = await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitchAndLocalNetwork(
            KillSwitchMode.soft,
            localNetwork: true,
          );

      expect(changed, isA<Failure<void>>());
      expect(await pair(container), (KillSwitchMode.strict, false));
      expect(await pair(await _started(store)), (KillSwitchMode.strict, false));
    });

    test('a bypass the disk refused puts the strict mode back', () async {
      final container = await holding(
        KillSwitchMode.strict,
        localNetwork: false,
      );
      disk.refusing = true;

      final changed = await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitchAndLocalNetwork(
            KillSwitchMode.soft,
            localNetwork: true,
          );

      expect(changed, isA<Failure<void>>());
      expect(await pair(container), (KillSwitchMode.strict, false));
      expect(
        container.read(sharedPreferencesProvider).getBool(localNetworkKey),
        isNull,
      );
      expect(await pair(await _started(store)), (KillSwitchMode.strict, false));
    });

    test('a strict mode the store refused gives the bypass back', () async {
      final container = await holding(KillSwitchMode.off, localNetwork: true);
      store.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      final changed = await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitchAndLocalNetwork(
            KillSwitchMode.strict,
            localNetwork: false,
          );

      expect(changed, isA<Failure<void>>());
      expect(await pair(container), (KillSwitchMode.off, true));
      expect(await pair(await _started(store)), (KillSwitchMode.off, true));
    });

    test('a bypass the disk kept on leaves the mode as it was', () async {
      final container = await holding(KillSwitchMode.off, localNetwork: true);
      disk.refusing = true;

      final changed = await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitchAndLocalNetwork(
            KillSwitchMode.strict,
            localNetwork: false,
          );

      expect(changed, isA<Failure<void>>());
      expect(await pair(container), (KillSwitchMode.off, true));
      expect(await pair(await _started(store)), (KillSwitchMode.off, true));
    });
  });

  group('the policy under a profile', () {
    late InMemorySecureStore policyStore;
    late InMemorySecureStore profileStore;
    late _RefusingPreferences disk;

    Future<ProviderContainer> profiled({bool enabled = true}) async {
      disk = _RefusingPreferences();
      SharedPreferencesAsyncPlatform.instance = disk;
      final preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      await preferences.setBool(profilesEnabledKey, enabled);
      policyStore = InMemorySecureStore();
      profileStore = InMemorySecureStore(
        entries: storedProfilesDocument(
          const SettingsProfiles(
            profiles: [
              SettingsProfile(
                id: 'p1',
                name: 'Abroad',
                rules: SessionRules(
                  rulesEnabled: true,
                  defaultDirection: RuleDirection.bypass,
                ),
              ),
              SettingsProfile(
                id: 'p2',
                name: 'Office',
                rules: SessionRules(rulesEnabled: true),
              ),
            ],
            servers: {'home': 'p1'},
          ),
        ),
      );
      final server = decodeServer(id: 'home', json: amneziaServerJson());
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          listChecksStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(),
          ),
          trafficPolicyStoreProvider.overrideWith((ref) async => policyStore),
          settingsProfilesStoreProvider.overrideWith(
            (ref) async => profileStore,
          ),
          secureStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(),
          ),
          activeServerProvider.overrideWith((ref) => server),
        ],
      );
      addTearDown(container.dispose);
      await container.read(trafficPolicyControllerProvider.future);
      await container.read(settingsProfilesControllerProvider.future);
      return container;
    }

    SettingsProfile? stored(ProviderContainer container, [String id = 'p1']) =>
        container.read(settingsProfilesControllerProvider).value?.byId(id);

    test(
      'the chosen server\'s profile is in force, the standard one stays',
      () async {
        final container = await profiled();

        final active = container.read(activeTrafficPolicyProvider);
        final standard = container.read(standardTrafficPolicyProvider);

        expect(active.rulesEnabled, isTrue);
        expect(active.defaultDirection, RuleDirection.bypass);
        expect(standard.rulesEnabled, isFalse);
      },
    );

    test('switched off, no profile acts and none is edited', () async {
      final container = await profiled(enabled: false);
      container.read(editedProfileIdProvider.notifier).edit('p1');

      expect(container.read(activeTrafficPolicyProvider).rulesEnabled, isFalse);
      expect(container.read(editedProfileIdProvider), isNull);
    });

    test(
      'switching the profiles off returns the screens to the standard',
      () async {
        final container = await profiled();
        container.read(editedProfileIdProvider.notifier).edit('p1');

        await container
            .read(profilesEnabledControllerProvider.notifier)
            .set(enabled: false);

        expect(container.read(editedProfileIdProvider), isNull);
        expect(
          container.read(activeTrafficPolicyProvider).rulesEnabled,
          isFalse,
        );
      },
    );

    test('a switch the disk refused leaves the profile edited', () async {
      final container = await profiled();
      container.read(editedProfileIdProvider.notifier).edit('p1');
      disk.refusing = true;

      final changed = await container
          .read(profilesEnabledControllerProvider.notifier)
          .set(enabled: false);

      expect(changed, isA<Failure<void>>());
      expect(container.read(profilesEnabledControllerProvider), isTrue);
      expect(container.read(editedProfileIdProvider), 'p1');
      expect(
        (await _started(policyStore)).read(profilesEnabledControllerProvider),
        isTrue,
      );
    });

    test('switched twice at once, the last choice is the stored one', () async {
      final container = await profiled();
      final controller = container.read(
        profilesEnabledControllerProvider.notifier,
      );

      await Future.wait([
        controller.set(enabled: false),
        controller.set(enabled: true),
      ]);

      expect(container.read(profilesEnabledControllerProvider), isTrue);
      expect(
        (await _started(policyStore)).read(profilesEnabledControllerProvider),
        isTrue,
      );
    });

    test('an edit of its own section stays in the profile', () async {
      final container = await profiled();
      container.read(editedProfileIdProvider.notifier).edit('p1');

      final added = await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(_rule('abroad.example'));

      expect(added, isA<Success<void>>());
      expect(stored(container)?.rules?.rules.single.value, 'abroad.example');
      expect(
        container.read(editedTrafficPolicyProvider)?.rules.single.value,
        'abroad.example',
      );
      expect(container.read(standardTrafficPolicyProvider).rules, isEmpty);
    });

    test('an edit still waiting lands where it was made', () async {
      final container = await profiled();
      final editor = container.read(editedProfileIdProvider.notifier);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      editor.edit('p1');

      final waiting = [
        controller.setKillSwitch(KillSwitchMode.strict),
        controller.addRule(_rule('abroad.example')),
      ];
      editor.edit('p2');
      waiting.add(controller.addRule(_rule('office.example')));
      editor.edit(null);

      expect(await Future.wait(waiting), everyElement(isA<Success<void>>()));
      expect(stored(container)?.rules?.rules, [_rule('abroad.example')]);
      expect(stored(container, 'p2')?.rules?.rules, [_rule('office.example')]);
      expect(container.read(standardTrafficPolicyProvider).rules, isEmpty);
    });

    test('an edit of a profile deleted meanwhile is refused', () async {
      final container = await profiled();
      container.read(editedProfileIdProvider.notifier).edit('p1');
      final profiles = container.read(
        settingsProfilesControllerProvider.notifier,
      );

      final deleted = profiles.delete('p1');
      container.read(editedProfileIdProvider.notifier).edit('p1');
      final added = container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(_rule('abroad.example'));
      container.read(editedProfileIdProvider.notifier).edit('p2');

      expect(await deleted, isA<Success<void>>());
      expect(
        await added,
        isA<Failure<void>>().having(
          (failure) => failure.failure,
          'failure',
          const ProfileFailure(ProfileFailureReason.gone),
        ),
      );
      expect(stored(container), isNull);
      expect(stored(container, 'p2')?.rules?.rules, isEmpty);
      expect(container.read(standardTrafficPolicyProvider).rules, isEmpty);
    });

    test('a section given back meanwhile does not become its own', () async {
      final container = await profiled();
      container.read(editedProfileIdProvider.notifier).edit('p1');

      final given = container
          .read(profileDraftsProvider.notifier)
          .setSectionOwned(
            'p1',
            ProfileSection.rules,
            own: false,
            standard: container.read(standardTrafficPolicyProvider).session,
            standardNetwork: container.read(standardSessionNetworkProvider),
          );
      final added = container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(_rule('abroad.example'));

      expect(await given, isA<Success<void>>());
      expect(
        await added,
        isA<Failure<void>>().having(
          (failure) => failure.failure,
          'failure',
          const ProfileFailure(ProfileFailureReason.sectionInherited),
        ),
      );
      expect(stored(container)?.rules, isNull);
    });

    test('rules deleted from a profile come back to it alone', () async {
      final container = await profiled();
      final editor = container.read(editedProfileIdProvider.notifier);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      editor.edit('p1');
      await controller.addRule(_rule('a.example'));
      await controller.addRule(_rule('b.example'));

      final removed = await controller.removeRules({_rule('a.example')});
      editor.edit('p2');
      await controller.putBackRules(
        (removed as Success<Undoable<List<RemovedRule>>>).value,
      );

      expect(stored(container)?.rules?.rules, [
        _rule('a.example'),
        _rule('b.example'),
      ]);
      expect(stored(container, 'p2')?.rules?.rules, isEmpty);
    });

    test('the device part edited under a profile is the device\'s', () async {
      final container = await profiled();
      container.read(editedProfileIdProvider.notifier).edit('p1');

      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitch(KillSwitchMode.strict);

      expect(
        container.read(trafficPolicyControllerProvider).value?.killSwitch,
        KillSwitchMode.strict,
      );
      expect(stored(container)?.rules?.defaultDirection, RuleDirection.bypass);
    });

    test(
      'a section the profile inherits is refused, then taken whole',
      () async {
        final container = await profiled();
        container.read(editedProfileIdProvider.notifier).edit('p1');
        final policies = container.read(
          trafficPolicyControllerProvider.notifier,
        );

        final refused = await policies.setResolvers(primary: '9.9.9.9');

        expect(
          refused,
          isA<Failure<void>>().having(
            (failure) => failure.failure,
            'failure',
            const ProfileFailure(ProfileFailureReason.sectionInherited),
          ),
        );
        expect(
          container.read(standardTrafficPolicyProvider).primaryDns,
          isNull,
        );

        await container
            .read(profileDraftsProvider.notifier)
            .setSectionOwned(
              'p1',
              ProfileSection.dns,
              own: true,
              standard: container.read(standardTrafficPolicyProvider).session,
              standardNetwork: container.read(standardSessionNetworkProvider),
            );
        final taken = await policies.setResolvers(primary: '9.9.9.9');

        expect(taken, isA<Success<void>>());
        expect(stored(container)?.dns?.primaryDns, '9.9.9.9');
        expect(
          container.read(standardTrafficPolicyProvider).primaryDns,
          isNull,
        );
      },
    );

    test(
      'the MTU of an inherited network is refused under a profile',
      () async {
        final container = await profiled();
        container.read(editedProfileIdProvider.notifier).edit('p1');
        final network = container.read(editedSessionNetworkProvider.notifier);

        final refused = await network.setMtu(1300);
        await container
            .read(profileDraftsProvider.notifier)
            .setSectionOwned(
              'p1',
              ProfileSection.network,
              own: true,
              standard: container.read(standardTrafficPolicyProvider).session,
              standardNetwork: container.read(standardSessionNetworkProvider),
            );
        final taken = await network.setMtu(1300);

        expect(refused, isA<Failure<void>>());
        expect(taken, isA<Success<void>>());
        expect(stored(container)?.network?.mtu, 1300);
        expect(container.read(standardSessionNetworkProvider).mtu, isNull);
        expect(container.read(activeSessionNetworkProvider).mtu, 1300);
      },
    );

    test(
      'deleting the edited profile returns to the standard settings',
      () async {
        final container = await profiled();
        container.read(editedProfileIdProvider.notifier).edit('p1');

        await container
            .read(settingsProfilesControllerProvider.notifier)
            .delete('p1');

        expect(container.read(editedProfileIdProvider), isNull);
        expect(
          container.read(activeTrafficPolicyProvider).rulesEnabled,
          isFalse,
        );
      },
    );
  });

  group('one way for apps in several profiles', () {
    const mailAndChat = {'mail', 'chat'};
    const everywhere = {
      (profileId: null),
      (profileId: 'only'),
      (profileId: 'except'),
    };
    late InMemorySecureStore policyStore;
    late InMemorySecureStore profileStore;

    AppWayEdit sending(AppWay way) =>
        (apps: mailAndChat, way: way, onDesktop: false, companions: const {});

    Future<ProviderContainer> stored() async {
      policyStore = InMemorySecureStore();
      profileStore = InMemorySecureStore(
        entries: storedProfilesDocument(
          const SettingsProfiles(
            profiles: [
              SettingsProfile(
                id: 'only',
                name: 'Work',
                apps: SessionApps(
                  appsEnabled: true,
                  appsMode: AppsMode.onlyListed,
                  appPackages: ['mail'],
                ),
              ),
              SettingsProfile(
                id: 'except',
                name: 'Office',
                apps: SessionApps(
                  appsEnabled: true,
                  appPackages: ['chat', 'music'],
                ),
              ),
              SettingsProfile(id: 'inherits', name: 'Home'),
              SettingsProfile(
                id: 'bystander',
                name: 'Cinema',
                apps: SessionApps(appPackages: ['mail']),
              ),
            ],
          ),
        ),
      );
      final container = ProviderContainer(
        overrides: [
          trafficPolicyStoreProvider.overrideWith((ref) async => policyStore),
          settingsProfilesStoreProvider.overrideWith(
            (ref) async => profileStore,
          ),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPackages(const ['mail', 'news']);
      await container.read(settingsProfilesControllerProvider.future);
      policyStore.saves = 0;
      return container;
    }

    List<String>? listOf(ProviderContainer container, String? id) => id == null
        ? container.read(trafficPolicyControllerProvider).value?.appPackages
        : container
              .read(settingsProfilesControllerProvider)
              .value
              ?.byId(id)
              ?.apps
              ?.appPackages;

    AppWayOutcome outcomeOf(Result<AppWayOutcome> result) =>
        (result as Success<AppWayOutcome>).value;

    test('turns into adding or removing by each list\'s mode', () async {
      final container = await stored();

      final sent = await container
          .read(trafficPolicyControllerProvider.notifier)
          .sendApps(
            sending(AppWay.tunnel),
            targets: everywhere,
            mayEmpty: const {},
          );

      expect(outcomeOf(sent).made.keys, everywhere);
      expect(outcomeOf(sent).skipped, isEmpty);
      expect(listOf(container, 'only'), ['mail', 'chat']);
      expect(listOf(container, 'except'), ['music']);
      expect(listOf(container, null), ['news']);
      expect(listOf(container, 'bystander'), ['mail']);
      expect((profileStore.saves, policyStore.saves), (1, 1));
    });

    test('one undo returns every list it touched', () async {
      final container = await stored();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      final sent = await controller.sendApps(
        sending(AppWay.tunnel),
        targets: everywhere,
        mayEmpty: const {},
      );

      final undone = await controller.takeBackApps(
        outcomeOf(sent).made,
        onDesktop: false,
      );

      expect(outcomeOf(undone).skipped, isEmpty);
      expect(listOf(container, 'only'), ['mail']);
      expect(listOf(container, 'except'), ['chat', 'music']);
      expect(listOf(container, null), ['mail', 'news']);
      expect(profileStore.saves, 2);
    });

    test('a profile gone or inheriting by the write is named', () async {
      final container = await stored();
      final profiles = container.read(
        settingsProfilesControllerProvider.notifier,
      );

      final deleted = profiles.delete('only');
      final sent = await container
          .read(trafficPolicyControllerProvider.notifier)
          .sendApps(
            sending(AppWay.tunnel),
            targets: const {
              (profileId: 'only'),
              (profileId: 'inherits'),
              (profileId: 'except'),
            },
            mayEmpty: const {},
          );

      expect(await deleted, isA<Success<void>>());
      expect(outcomeOf(sent).skipped, const {
        (profileId: 'only'): AppWaySkip.gone,
        (profileId: 'inherits'): AppWaySkip.inherits,
      });
      expect(outcomeOf(sent).made.keys, const {(profileId: 'except')});
      expect(listOf(container, 'inherits'), isNull);
    });

    test('the change is worked out from the list at the write', () async {
      final container = await stored();
      final profiles = container.read(
        settingsProfilesControllerProvider.notifier,
      );

      final turned = profiles.editProfile(
        'only',
        (profile) => profile.copyWith(
          apps: const SessionApps(
            appsEnabled: true,
            appPackages: ['mail', 'maps'],
          ),
        ),
      );
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .sendApps(
            sending(AppWay.tunnel),
            targets: const {(profileId: 'only')},
            mayEmpty: const {},
          );

      expect(await turned, isA<Success<void>>());
      expect(listOf(container, 'only'), ['maps']);
    });

    test('a list is emptied only where that was agreed to', () async {
      final container = await stored();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );

      final refused = await controller.sendApps(
        sending(AppWay.past),
        targets: const {(profileId: 'only')},
        mayEmpty: const {},
      );
      expect(outcomeOf(refused).skipped, const {
        (profileId: 'only'): AppWaySkip.wouldEmpty,
      });
      expect(outcomeOf(refused).made, isEmpty);
      expect(listOf(container, 'only'), ['mail']);
      expect(profileStore.saves, 0);

      await controller.sendApps(
        sending(AppWay.past),
        targets: const {(profileId: 'only')},
        mayEmpty: const {(profileId: 'only')},
      );
      expect(listOf(container, 'only'), isEmpty);
    });

    test('a blocked app stays blocked and off every list', () async {
      final container = await stored();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setBlockedApps(const ['chat'], onDesktop: false);

      await controller.sendApps(
        sending(AppWay.tunnel),
        targets: everywhere,
        mayEmpty: const {},
      );

      final policy = container.read(trafficPolicyControllerProvider).value;
      expect(policy?.blockedAppPackages, ['chat']);
      expect(listOf(container, 'only'), ['mail']);
      expect(listOf(container, 'except'), ['chat', 'music']);
    });

    test('an app leaving the standard list keeps its group', () async {
      final container = await stored();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      const work = AppGroup(id: 'g', name: 'Work');
      await controller.fileApps(const {'mail'}, work, onDesktop: false);

      await controller.sendApps(
        sending(AppWay.tunnel),
        targets: everywhere,
        mayEmpty: const {},
      );

      final policy = container.read(trafficPolicyControllerProvider).value;
      expect(policy?.appPackages, ['news']);
      expect(policy?.appGroupOf, {'mail': 'g'});
    });

    test('an app no list holds any more still returns to its group', () async {
      final container = await stored();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      const work = AppGroup(id: 'g', name: 'Work');
      await controller.fileApps(const {'news'}, work, onDesktop: false);

      final sent = outcomeOf(
        await controller.sendApps(
          (
            apps: const {'news'},
            way: AppWay.tunnel,
            onDesktop: false,
            companions: const {},
          ),
          targets: const {(profileId: null)},
          mayEmpty: const {},
        ),
      );
      expect(listOf(container, null), ['mail']);
      await controller.takeBackApps(sent.made, onDesktop: false);

      final policy = container.read(trafficPolicyControllerProvider).value;
      expect(policy?.appsByGroup(policy.appPackages), {
        'g': {'news'},
      });
    });

    test('profiles that refuse the write leave the standard alone', () async {
      final container = await stored();
      profileStore.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      final sent = await container
          .read(trafficPolicyControllerProvider.notifier)
          .sendApps(
            sending(AppWay.tunnel),
            targets: everywhere,
            mayEmpty: const {},
          );

      expect(sent, isA<Failure<AppWayOutcome>>());
      expect(listOf(container, 'only'), ['mail']);
      expect(listOf(container, null), ['mail', 'news']);
      expect(policyStore.saves, 0);
    });

    test('a standard policy that refuses is told beside the rest', () async {
      final container = await stored();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      const refusal = StorageFailure(StorageFailureReason.writeFailed);
      policyStore.saveFailure = refusal;

      final sent = outcomeOf(
        await controller.sendApps(
          sending(AppWay.tunnel),
          targets: everywhere,
          mayEmpty: const {},
        ),
      );

      expect(sent.standardFailure, refusal);
      expect(sent.made.keys, const {
        (profileId: 'only'),
        (profileId: 'except'),
      });
      expect(listOf(container, null), ['mail', 'news']);

      await controller.takeBackApps(sent.made, onDesktop: false);
      expect(listOf(container, 'only'), ['mail']);
      expect(listOf(container, 'except'), ['chat', 'music']);
    });
  });

  group('what every app list shares', () {
    const only = (profileId: 'only');
    late InMemorySecureStore policyStore;
    late InMemorySecureStore profileStore;

    Future<ProviderContainer> started() async {
      final container = ProviderContainer(
        overrides: [
          trafficPolicyStoreProvider.overrideWith((ref) async => policyStore),
          settingsProfilesStoreProvider.overrideWith(
            (ref) async => profileStore,
          ),
          profilesEnabledControllerProvider.overrideWith(_ProfilesOn.new),
        ],
      );
      addTearDown(container.dispose);
      await container.read(trafficPolicyControllerProvider.future);
      await container.read(settingsProfilesControllerProvider.future);
      return container;
    }

    setUp(() {
      policyStore = InMemorySecureStore(
        entries: <String, Object?>{
          PolicyKeys.policy: encodeTrafficPolicy(
            TrafficPolicy(
              appsEnabled: true,
              appPackages: const ['news', 'bank'],
              blockedAppPackages: const ['game'],
              blockedAppNetworks: const {'game': AppBlockNetwork.cellular},
              appGroups: const [
                AppGroup(id: 'g', name: 'Press'),
                AppGroup(id: 'h', name: 'Play'),
              ],
              appGroupOf: const {'news': 'g', 'game': 'h', 'chat': 'h'},
            ),
          ),
        },
      );
      profileStore = InMemorySecureStore(
        entries: storedProfilesDocument(
          const SettingsProfiles(
            profiles: [
              SettingsProfile(
                id: 'only',
                name: 'Work',
                apps: SessionApps(
                  appsEnabled: true,
                  appsMode: AppsMode.onlyListed,
                  appPackages: ['mail', 'game'],
                ),
              ),
              SettingsProfile(
                id: 'other',
                name: 'Office',
                apps: SessionApps(appPackages: ['chat']),
              ),
              SettingsProfile(id: 'inherits', name: 'Home'),
            ],
          ),
        ),
      );
    });

    TrafficPolicy policyOf(ProviderContainer container) =>
        container.read(trafficPolicyControllerProvider).requireValue;

    test('a group keeps an app another list holds, after a restart', () async {
      final container = await started();

      await container
          .read(trafficPolicyControllerProvider.notifier)
          .takeAppList(
            const ['maps'],
            onDesktop: false,
            groups: const [],
            groupOf: const {},
            replace: true,
            target: only,
          );

      const filed = {'news': 'g', 'game': 'h', 'chat': 'h'};
      expect(policyOf(container).appGroupOf, filed);
      expect(policyOf(await started()).appGroupOf, filed);
    });

    test('an app leaves its group once no list holds it', () async {
      final container = await started();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );

      container.read(editedProfileIdProvider.notifier).edit('other');
      await controller.setAppPackages(const ['mail']);

      expect(policyOf(container).appGroupOf, {'news': 'g', 'game': 'h'});
    });

    test('a group is not judged by profiles that did not read', () async {
      profileStore.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );
      final container = await started();

      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPackages(const ['news']);

      expect(policyOf(container).appGroupOf, {
        'news': 'g',
        'game': 'h',
        'chat': 'h',
      });
    });

    test('a group deleted under a profile comes back whole', () async {
      final container = await started();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      container.read(editedProfileIdProvider.notifier).edit('only');

      final removed = await controller.removeAppGroup(
        policyOf(container).appGroups.first,
        withApps: false,
      );
      expect(policyOf(container).appGroupOf, {'game': 'h', 'chat': 'h'});
      await controller.putBackAppGroup(
        (removed as Success<AppGroupRemoval>).value,
      );

      expect(policyOf(container).appGroupOf, {
        'news': 'g',
        'game': 'h',
        'chat': 'h',
      });
    });

    List<String>? listOf(ProviderContainer container, String id) => container
        .read(settingsProfilesControllerProvider)
        .value
        ?.byId(id)
        ?.apps
        ?.appPackages;

    test('a group deleted with its apps leaves every list', () async {
      final container = await started();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );

      final removed = await controller.removeAppGroup(
        policyOf(container).appGroups.last,
        withApps: true,
      );

      expect(listOf(container, 'only'), ['mail']);
      expect(listOf(container, 'other'), isEmpty);
      expect(policyOf(container).blockedAppPackages, isEmpty);
      expect(profileStore.saves, 1);

      await controller.putBackAppGroup(
        (removed as Success<AppGroupRemoval>).value,
      );

      expect(listOf(container, 'only'), ['mail', 'game']);
      expect(listOf(container, 'other'), ['chat']);
      expect(policyOf(container).blockedAppNetworks, {
        'game': AppBlockNetwork.cellular,
      });
      expect(policyOf(container).appGroupOf, {
        'news': 'g',
        'game': 'h',
        'chat': 'h',
      });
    });

    test('a group the standard settings kept leaves no list short', () async {
      final container = await started();
      policyStore.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      final removed = await container
          .read(trafficPolicyControllerProvider.notifier)
          .removeAppGroup(policyOf(container).appGroups.last, withApps: true);

      expect(removed, isA<Failure<AppGroupRemoval>>());
      expect(policyOf(container).appGroups, hasLength(2));
      expect(listOf(container, 'only'), ['mail', 'game']);
      expect(listOf(container, 'other'), ['chat']);
    });

    test('a group is not deleted past profiles that did not read', () async {
      profileStore.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );
      final container = await started();

      final removed = await container
          .read(trafficPolicyControllerProvider.notifier)
          .removeAppGroup(policyOf(container).appGroups.last, withApps: true);

      expect(removed, isA<Failure<AppGroupRemoval>>());
      expect(policyOf(container).blockedAppPackages, ['game']);
    });

    test('an app blocked since its group went stays off the lists', () async {
      final container = await started();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      final removed = await controller.removeAppGroup(
        policyOf(container).appGroups.last,
        withApps: true,
      );
      await controller.setBlockedApps(const ['chat'], onDesktop: false);

      await controller.putBackAppGroup(
        (removed as Success<AppGroupRemoval>).value,
      );

      expect(listOf(container, 'only'), ['mail', 'game']);
      expect(listOf(container, 'other'), isEmpty);
    });

    test('an app bypassed out of a group switched off wakes in no other '
        'list', () async {
      final container = await started();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.toggleAppGroup(
        policyOf(container).appGroups.last,
        enabled: false,
      );

      await controller.listApp('chat', onDesktop: false);

      expect(policyOf(container).appPackages, ['news', 'bank', 'chat']);
      expect(policyOf(container).appGroupOf, {'news': 'g', 'game': 'h'});
      expect(listOf(container, 'other'), isEmpty);
      expect(listOf(container, 'only'), ['mail', 'game']);
    });

    test('bypassed under a profile, it leaves the standard list, or stays in '
        'it with the profile refused', () async {
      final container = await started();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.toggleAppGroup(
        policyOf(container).appGroups.first,
        enabled: false,
      );
      container.read(editedProfileIdProvider.notifier).edit('other');

      profileStore.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );
      expect(
        await controller.bypassApps(const {'news'}, onDesktop: false),
        isA<Failure<AppListsNamed>>(),
      );
      expect(policyOf(container).appPackages, ['news', 'bank']);
      expect(policyOf(container).appGroupOf['news'], 'g');
      expect(listOf(container, 'other'), ['chat']);

      profileStore.saveFailure = null;
      final left = await controller.bypassApps(const {
        'news',
      }, onDesktop: false);
      expect((left as Success<AppListsNamed>).value.lists, {null});
      expect(policyOf(container).appPackages, ['bank']);
      expect(listOf(container, 'other'), ['chat', 'news']);
    });

    test('a bypass keeps an app in a group that is on', () async {
      final container = await started();
      container.read(editedProfileIdProvider.notifier).edit('other');

      await container.read(trafficPolicyControllerProvider.notifier).bypassApps(
        const {'news'},
        onDesktop: false,
      );

      expect(policyOf(container).appGroupOf['news'], 'g');
    });

    test('a profile that listed a blocked app does not unblock it', () async {
      final container = await started();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      container.read(editedProfileIdProvider.notifier).edit('only');

      await controller.editAppPackages((packages) => [...packages, 'maps']);
      expect(policyOf(container).blockedAppPackages, ['game']);
      expect(policyOf(container).blockedAppNetworks, {
        'game': AppBlockNetwork.cellular,
      });

      await controller.editAppPackages((packages) => const ['mail']);
      await controller.editAppPackages((packages) => [...packages, 'game']);
      expect(policyOf(container).blockedAppPackages, isEmpty);
    });

    test('an app is blocked from under any profile', () async {
      final container = await started();
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      container.read(editedProfileIdProvider.notifier).edit('inherits');

      final blocked = await controller.editBlockedAppPackages(
        (packages) => [...packages, 'bank'],
      );

      expect(blocked, isA<Success<void>>());
      expect(policyOf(container).blockedAppPackages, ['game', 'bank']);
      expect(policyOf(container).appPackages, ['news']);
    });
  });
}

final class _ProfilesOn extends ProfilesEnabledController {
  @override
  bool build() => true;
}
