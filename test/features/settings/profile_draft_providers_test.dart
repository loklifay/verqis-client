import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/features/traffic/rule_list_providers.dart';
import 'package:verqis_client/features/traffic/list_checks_providers.dart';
import 'package:verqis_client/domain/traffic/held_update.dart';
import 'package:verqis_client/data/traffic/control_routes.dart';
import 'package:verqis_client/data/traffic/app_way.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/settings/settings_profiles_repository.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/live_answer.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/rule_draft.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/live_reconfigure_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/profile_draft_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore profileStore;
  late InMemorySecureStore policyStore;
  late ProviderContainer container;
  late List<InstalledApp> installed;

  const work = SettingsProfile(
    id: 'work',
    name: 'Work',
    rules: SessionRules(),
    apps: SessionApps(),
    dns: SessionDns(primaryDns: '198.51.100.53'),
    network: SessionNetwork(),
  );

  Future<void> settle() => pumpEventQueue(times: 60);

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    installed = const [];
    policyStore = InMemorySecureStore();
    profileStore = InMemorySecureStore(
      entries: storedProfilesDocument(
        const SettingsProfiles(profiles: [work], servers: {'home': 'work'}),
      ),
    );
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setBool(profilesEnabledKey, true);
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(
          trafficPolicy: policyStore,
          settingsProfiles: profileStore,
        ).overrides,
        onDesktopHostProvider.overrideWithValue(false),
        nameRoutingProvider.overrideWithValue(true),
        installedAppsProvider.overrideWith((ref) async => installed),
      ],
    );
    for (final id in ['home', 'office']) {
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: id,
              json: amneziaServerJson()
                ..remove('dns1')
                ..remove('dns2'),
            ),
          );
    }
    await container.read(serversControllerProvider.notifier).activate('home');
    await container.read(trafficPolicyControllerProvider.future);
    await container.read(settingsProfilesControllerProvider.future);
    container.listen(profileDraftApplyingProvider('work'), (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> connect({required bool takes}) async {
    channel.reconfigureAnswer = takes;
    await container.read(connectionStateControllerProvider.notifier).connect();
    channel.emitStatus(ConnectionStatus.connected);
    await settle();
    container
      ..listen(liveReconfigureProvider, (_, _) {})
      ..listen(unsentConfigDigestProvider, (_, _) {});
  }

  ProfileDrafts drafts() => container.read(profileDraftsProvider.notifier);

  TrafficPolicyController policies() =>
      container.read(trafficPolicyControllerProvider.notifier);

  ProfileDraftApplying applying() =>
      container.read(profileDraftApplyingProvider('work').notifier);

  SettingsProfile? stored() =>
      container.read(settingsProfilesControllerProvider).value?.byId('work');

  /// One edit of each section, as the screens make them.
  Future<void> editFourSections() async {
    container.read(editedProfileIdProvider.notifier).edit('work');
    await policies().setResolvers(primary: '192.0.2.53');
    await policies().setRulesEnabled(enabled: true);
    await policies().addRule(
      const TrafficRule(
        kind: RuleKind.zone,
        value: 'stand.example',
        direction: RuleDirection.bypass,
      ),
    );
    await policies().setAppsEnabled(enabled: true);
    await policies().setAppPackages(['com.example.mail']);
    await container.read(editedSessionNetworkProvider.notifier).setMtu(1360);
  }

  Future<void> storedElsewhere(
    SettingsProfile Function(SettingsProfile profile) change,
  ) => SettingsProfilesRepository(profileStore).update(
    (profiles) => switch (profiles.byId('work')) {
      final profile? => profiles.withProfile(change(profile)),
      null => null,
    },
  );

  test('edits of four sections wait in the draft', () async {
    await connect(takes: true);
    drafts().begin('work');

    await editFourSections();
    await settle();

    expect(channel.reconfiguredWith, isEmpty);
    expect(profileStore.saves, 0);
    expect(policyStore.saves, 0);
    expect(stored()?.network?.mtu, isNull);
    expect(
      container.read(profileDraftProvider('work'))?.draft.touched,
      ProfileSection.values.toSet(),
    );
    final shown = container.read(editedTrafficPolicyProvider);
    expect(shown?.primaryDns, '192.0.2.53');
    expect(shown?.appPackages, ['com.example.mail']);
    expect(container.read(editedSessionNetworkProvider).mtu, 1360);
    expect(container.read(activeTrafficPolicyProvider).rules, isEmpty);
  });

  test('applied, they are one config for the session and one write', () async {
    await connect(takes: true);
    drafts().begin('work');
    await editFourSections();

    final applied = await applying().apply();
    await settle();

    expect((applied as Success<DraftOutcome>).value, DraftOutcome.applied);
    expect(
      channel.reconfiguredWith.single,
      allOf(
        containsPair(ConfigKeys.dns1, '192.0.2.53'),
        predicate(
          (config) => '$config'.contains('mtu: 1360'),
          'carries the MTU',
        ),
      ),
    );
    expect(profileStore.saves, 1);
    expect(stored()?.rules?.rules.single.value, 'stand.example');
    expect(stored()?.apps?.appPackages, ['com.example.mail']);
    expect(container.read(profileDraftProvider('work')), isNull);
    expect(container.read(tunnelConfigDriftProvider), isFalse);
  });

  group('edited again while the session answers', () {
    late Completer<bool> answer;
    late Future<Result<DraftOutcome>> applied;

    setUp(() async {
      await connect(takes: false);
      drafts().begin('work');
      container.read(editedProfileIdProvider.notifier).edit('work');
      await policies().setResolvers(primary: '192.0.2.53');
      answer = channel.reconfigureHeld = Completer<bool>();
      applied = applying().apply();
      await settle();
      expect(channel.reconfiguredWith, hasLength(1));
      channel.reconfigureHeld = null;
    });

    test('another section stays in the draft', () async {
      await policies().setAppsEnabled(enabled: true);
      answer.complete(true);
      expect(
        (await applied as Success<DraftOutcome>).value,
        DraftOutcome.applied,
      );
      await settle();

      expect(stored()?.dns?.primaryDns, '192.0.2.53');
      expect(stored()?.apps?.appsEnabled, isFalse);
      final left = container.read(profileDraftProvider('work'));
      expect(left?.draft.touched, {ProfileSection.apps});
    });

    test('the same section stays there as an edit of its own', () async {
      await policies().setResolvers(primary: '203.0.113.53');
      answer.complete(true);
      await applied;
      await settle();

      expect(stored()?.dns?.primaryDns, '192.0.2.53');
      final left = container.read(profileDraftProvider('work'));
      expect(left?.draft.edited.dns?.primaryDns, '203.0.113.53');
      expect(left?.draft.conflictsWith(left.stored), isEmpty);
    });
  });

  group('refused by the session', () {
    setUp(() async {
      await connect(takes: false);
      channel.reconfigureWaitsFor = LiveWait.dns;
      drafts().begin('work');
      await editFourSections();
      await applying().apply();
    });

    test('nothing is stored and the reason is told', () {
      final state = container.read(profileDraftApplyingProvider('work'));
      expect(state.refused, isTrue);
      expect(state.waitsFor, LiveWait.dns);
      expect(profileStore.saves, 0);
      expect(container.read(profileDraftProvider('work')), isNotNull);
    });

    test('a later edit asks the session anew', () async {
      await policies().setResolvers(primary: '198.51.100.53');
      await settle();

      expect(
        container.read(profileDraftApplyingProvider('work')).refused,
        isFalse,
      );
    });

    test('kept for the next connection, it is not offered again', () async {
      await applying().store(reconnect: false);
      await settle();

      expect(stored()?.dns?.primaryDns, '192.0.2.53');
      expect(channel.reconfiguredWith, hasLength(1));
      expect(channel.stopCalls, 0);
    });

    test('a reconnect raises the session with it', () async {
      final reconnected = applying().store(reconnect: true);
      await settle();
      channel.emitStatus(ConnectionStatus.disconnected);
      await reconnected;

      expect(channel.stopCalls, 1);
      expect(channel.startedWith.last[ConfigKeys.dns1], '192.0.2.53');
    });
  });

  test('edits the store refused leave the session on the stored '
      'settings', () async {
    await connect(takes: true);
    drafts().begin('work');
    container.read(editedProfileIdProvider.notifier).edit('work');
    await policies().setResolvers(primary: '192.0.2.53');
    profileStore.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );

    final applied = await applying().apply();
    await settle();

    expect(
      (applied as Success<DraftOutcome>).value,
      DraftOutcome.takenNotStored,
    );
    expect(
      [for (final config in channel.reconfiguredWith) config[ConfigKeys.dns1]],
      ['192.0.2.53', '198.51.100.53'],
    );
    expect(container.read(profileDraftProvider('work'))?.draft.touched, {
      ProfileSection.dns,
    });
  });

  test(
    'a session on another server than the chosen one is not asked',
    () async {
      await connect(takes: true);
      container.read(runningTunnelConfigProvider.notifier).started({
        ...?container.read(runningTunnelConfigProvider),
        ConfigKeys.sessionServerId: 'office',
      });
      drafts().begin('work');
      await editFourSections();

      await applying().apply();
      await settle();

      expect(channel.reconfiguredWith, isEmpty);
      expect(profileStore.saves, 1);
    },
  );

  test('a draft of a profile the session is not under is only '
      'stored', () async {
    await container.read(serversControllerProvider.notifier).activate('office');
    await connect(takes: true);
    drafts().begin('work');
    await editFourSections();

    await applying().apply();
    await settle();

    expect(channel.reconfiguredWith, isEmpty);
    expect(profileStore.saves, 1);
  });

  test('a section stored by another hand meanwhile refuses the draft until '
      'settled', () async {
    await connect(takes: true);
    drafts().begin('work');
    await editFourSections();
    await storedElsewhere(
      (profile) =>
          profile.copyWith(dns: const SessionDns(primaryDns: '203.0.113.53')),
    );

    final refused = await applying().apply();

    expect(
      (refused as Failure<DraftOutcome>).failure,
      const ProfileFailure(ProfileFailureReason.changedMeanwhile),
    );
    expect(channel.reconfiguredWith, isEmpty);
    final view = container.read(profileDraftProvider('work'));
    expect(view?.draft.conflictsWith(view.stored), {ProfileSection.dns});

    drafts().settle('work', ProfileSection.dns, keepDraft: true);
    await applying().apply();

    expect(stored()?.dns?.primaryDns, '192.0.2.53');
    expect(stored()?.network?.mtu, 1360);
  });

  test('a list fetched meanwhile is no change by another hand', () async {
    const source = RuleSource(
      url: 'https://example.org/list.txt',
      direction: RuleDirection.bypass,
    );
    container.read(editedProfileIdProvider.notifier).edit('work');
    final group = RuleGroup.named('Public', source: source);
    await policies().applyRuleEdit(
      RuleImport(
        const [
          TrafficRule(
            kind: RuleKind.ip,
            value: '198.51.100.0/24',
            direction: RuleDirection.bypass,
          ),
        ],
        replace: true,
        into: group,
      ),
    );
    drafts().begin('work');
    await policies().setRulesEnabled(enabled: true);

    await policies().refreshSource(group);

    final view = container.read(profileDraftProvider('work'));
    expect(view?.stored.rules?.groups.single.source?.failure, isNotNull);
    expect(view?.draft.edited.rules?.groups.single.source?.failure, isNotNull);
    expect(view?.draft.conflictsWith(view.stored), isEmpty);
  });

  test('a section made its own in the draft is inherited until '
      'applied', () async {
    await storedElsewhere(
      (profile) => const SettingsProfile(id: 'work', name: 'Work'),
    );
    container.invalidate(settingsProfilesControllerProvider);
    await container.read(settingsProfilesControllerProvider.future);
    container.read(editedProfileIdProvider.notifier).edit('work');
    drafts().begin('work');

    final refused = await policies().setResolvers(primary: '192.0.2.53');
    await drafts().setSectionOwned(
      'work',
      ProfileSection.dns,
      own: true,
      standard: const SessionPolicy(),
      standardNetwork: const SessionNetwork(),
    );
    await policies().setResolvers(primary: '192.0.2.53');

    expect(
      (refused as Failure<void>).failure,
      const ProfileFailure(ProfileFailureReason.sectionInherited),
    );
    expect(stored()?.dns, isNull);
    await applying().apply();
    expect(stored()?.dns?.primaryDns, '192.0.2.53');
  });

  test('a deleted profile takes its draft along', () async {
    drafts().begin('work');
    await editFourSections();
    expect(container.read(unappliedDraftsProvider), hasLength(1));

    await container
        .read(settingsProfilesControllerProvider.notifier)
        .delete('work');

    expect(container.read(profileDraftProvider('work')), isNull);
    expect(container.read(unappliedDraftsProvider), isEmpty);
    final late = await drafts().revise('work', Result.success);
    expect(
      (late as Failure<void>).failure,
      const ProfileFailure(ProfileFailureReason.gone),
    );
  });

  test('a discarded draft changes nothing, and a new one starts from what '
      'is stored', () async {
    drafts().begin('work');
    await editFourSections();
    drafts().discard('work');

    expect(profileStore.saves, 0);
    expect(
      container.read(editedTrafficPolicyProvider)?.primaryDns,
      '198.51.100.53',
    );
    drafts().begin('work');
    expect(container.read(profileDraftProvider('work'))?.draft.isEmpty, isTrue);
  });

  test('an edit of the device under a draft is stored at once', () async {
    container.read(editedProfileIdProvider.notifier).edit('work');
    drafts().begin('work');

    await policies().setBlockedAppsNotify(notify: true);

    expect(
      container.read(trafficPolicyControllerProvider).value?.blockedAppsNotify,
      isTrue,
    );
    expect(container.read(profileDraftProvider('work'))?.draft.isEmpty, isTrue);
  });

  group('apps sent one way in several profiles meanwhile', () {
    const edit = (
      apps: {'com.example.mail'},
      way: AppWay.past,
      onDesktop: false,
      companions: <String, Set<String>>{},
    );

    Future<Map<SettingsTarget, AppWayChange>> send() async {
      final sent = await policies().sendApps(
        edit,
        targets: {(profileId: 'work')},
        mayEmpty: const {},
      );
      return (sent as Success<AppWayOutcome>).value.made;
    }

    test(
      'are stored, and a draft that leaves the apps alone follows',
      () async {
        container.read(editedProfileIdProvider.notifier).edit('work');
        drafts().begin('work');
        await policies().setResolvers(primary: '192.0.2.53');

        await send();

        expect(stored()?.apps?.appPackages, ['com.example.mail']);
        final view = container.read(profileDraftProvider('work'));
        expect(view?.draft.touched, {ProfileSection.dns});
        expect(view?.draft.edited.apps?.appPackages, ['com.example.mail']);
      },
    );

    test('are a conflict in a draft that edits them, until taken '
        'back', () async {
      container.read(editedProfileIdProvider.notifier).edit('work');
      drafts().begin('work');
      await policies().setAppPackages(['com.example.chat']);

      final made = await send();
      Set<ProfileSection>? conflicts() {
        final view = container.read(profileDraftProvider('work'));
        return view?.draft.conflictsWith(view.stored);
      }

      expect(conflicts(), {ProfileSection.apps});

      await policies().takeBackApps(made, onDesktop: false);

      expect(stored()?.apps?.appPackages, isEmpty);
      expect(conflicts(), isEmpty);
      expect(
        container.read(profileDraftProvider('work'))?.draft.edited.apps,
        isA<SessionApps>().having((apps) => apps.appPackages, 'apps', [
          'com.example.chat',
        ]),
      );
    });
  });

  test('a category keeps an app only a draft lists, and lets it go with the '
      'draft', () async {
    Map<String, String>? filed() =>
        container.read(trafficPolicyControllerProvider).value?.appGroupOf;
    container.read(editedProfileIdProvider.notifier).edit('work');
    drafts().begin('work');
    await policies().fileApps(
      {'com.example.mail'},
      AppGroup.named('Mail'),
      onDesktop: false,
    );
    expect(stored()?.apps?.appPackages, isEmpty);

    await policies().setBlockedAppsNotify(notify: true);
    expect(filed()?.keys, ['com.example.mail']);

    drafts().discard('work');
    await policies().setBlockedAppsNotify(notify: false);
    expect(filed(), isEmpty);
  });

  test('a category deleted with its apps is no change by another hand in a '
      'draft, nor is its return', () async {
    container.read(editedProfileIdProvider.notifier).edit('work');
    final mail = AppGroup.named('Mail');
    await policies().fileApps({'com.example.mail'}, mail, onDesktop: false);
    drafts().begin('work');
    await policies().editAppPackages((apps) => ['com.example.chat', ...apps]);
    ProfileDraftView? view() => container.read(profileDraftProvider('work'));

    final removed = await policies().removeAppGroup(mail, withApps: true);

    expect(stored()?.apps?.appPackages, isEmpty);
    expect(view()?.draft.edited.apps?.appPackages, ['com.example.chat']);
    expect(view()?.draft.conflictsWith(view()!.stored), isEmpty);

    await policies().putBackAppGroup(
      (removed as Success<AppGroupRemoval>).value,
    );

    expect(stored()?.apps?.appPackages, ['com.example.mail']);
    expect(view()?.draft.edited.apps?.appPackages, [
      'com.example.chat',
      'com.example.mail',
    ]);
    expect(view()?.draft.conflictsWith(view()!.stored), isEmpty);
  });

  test('a category lets go an app the list of a profile dropped', () async {
    container.read(editedProfileIdProvider.notifier).edit('work');
    await policies().fileApps(
      {'com.example.mail'},
      AppGroup.named('Mail'),
      onDesktop: false,
    );

    await policies().setAppPackages(const []);

    expect(
      container.read(trafficPolicyControllerProvider).value?.appGroupOf,
      isEmpty,
    );
  });

  test('a control name pinned against an update acts at once and stays in '
      'the draft', () async {
    await connect(takes: true);
    container.read(editedProfileIdProvider.notifier).edit('work');
    await policies().setRulesEnabled(enabled: true);
    await settle();
    final sent = channel.reconfiguredWith.length;
    drafts().begin('work');
    await policies().addRule(
      const TrafficRule(
        kind: RuleKind.zone,
        value: 'stand.example',
        direction: RuleDirection.bypass,
      ),
    );

    await policies().pinControlRoute(
      const ControlCheck(
        profileId: 'work',
        name: 'bank.example',
        expected: RuleDirection.bypass,
        before: ControlVerdict(way: RuleDirection.bypass),
        after: ControlVerdict(way: RuleDirection.tunnel),
      ),
    );
    await policies().setControlRoute(
      'bank.example',
      RuleDirection.bypass,
      target: (profileId: 'work'),
    );
    await settle();

    expect(stored()?.rules?.rules.map((rule) => rule.value), ['bank.example']);
    expect(stored()?.rules?.controlRoutes.keys, ['bank.example']);
    expect(channel.reconfiguredWith, hasLength(greaterThan(sent)));
    final view = container.read(profileDraftProvider('work'));
    expect(view?.draft.conflictsWith(view.stored), isEmpty);
    expect(
      view?.draft.edited.rules?.rules.map((rule) => rule.value),
      unorderedEquals(['stand.example', 'bank.example']),
    );
    expect(view?.draft.edited.rules?.controlRoutes.keys, ['bank.example']);
  });

  group('the control names of a draft', () {
    setUp(() async {
      container.read(editedProfileIdProvider.notifier).edit('work');
      await policies().setRulesEnabled(enabled: true);
      await policies().addRule(
        const TrafficRule(
          kind: RuleKind.domain,
          value: 'portal.example',
          direction: RuleDirection.bypass,
        ),
      );
      for (final name in ['portal.example', 'www.example.org']) {
        await policies().setControlRoute(
          name,
          RuleDirection.bypass,
          target: (profileId: 'work'),
        );
      }
      await settle();
      drafts().begin('work');
      container.listen(profileDraftControlsProvider('work'), (_, _) {});
    });

    Future<List<ControlCheck>> found() async {
      await settle();
      return container.read(profileDraftControlsProvider('work').future);
    }

    test('tell only of those the draft turns', () async {
      await policies().setAppsEnabled(enabled: true);
      expect(await found(), isEmpty);

      await drafts().setSectionOwned(
        'work',
        ProfileSection.rules,
        own: false,
        standard: const SessionPolicy(),
        standardNetwork: const SessionNetwork(),
      );
      final check = (await found()).single;

      expect(check.name, 'portal.example');
      expect(check.turned, isTrue);
      expect(check.after.way, RuleDirection.tunnel);
    });

    test('are turned by the rules switched off', () async {
      await policies().setRulesEnabled(enabled: false);

      expect((await found()).single.turned, isTrue);
    });

    test('are apart where the rules left do not say', () async {
      await policies().addRule(
        TrafficRule(
          kind: RuleKind.domain,
          value: 'portal.example',
          direction: RuleDirection.block,
          flow: FlowCondition.of(network: RuleNetwork.udp),
        ),
      );

      final check = (await found()).single;
      expect(check.turned, isFalse);
      expect(check.lost, isTrue);
    });
  });

  group('the apps of a draft', () {
    Future<List<(String, RuleDirection)>> moved() async {
      await settle();
      return [
        for (final (:app, :now) in container.read(
          profileDraftAppsProvider('work'),
        ))
          (app.packageName, now),
      ];
    }

    setUp(() async {
      installed = const [
        InstalledApp(
          packageName: 'com.example.mail',
          name: 'Mail',
          uid: 10001,
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
        InstalledApp(
          packageName: 'com.example.calendar',
          name: 'Calendar',
          uid: 10001,
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
        InstalledApp(
          packageName: 'com.example.chat',
          name: 'Chat',
          uid: 10002,
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
      ];
      container.read(editedProfileIdProvider.notifier).edit('work');
      drafts().begin('work');
      container.listen(profileDraftAppsProvider('work'), (_, _) {});
      await policies().setAppsEnabled(enabled: true);
    });

    test('move with those of their uid', () async {
      expect(await moved(), isEmpty);
      await policies().setAppPackages(['com.example.mail']);

      expect(await moved(), [
        ('com.example.calendar', RuleDirection.bypass),
        ('com.example.mail', RuleDirection.bypass),
      ]);
    });

    test('are all the others under an only listed mode', () async {
      await policies().setAppPackages(['com.example.mail']);
      await policies().setAppsMode(AppsMode.onlyListed);

      expect(await moved(), [('com.example.chat', RuleDirection.bypass)]);
    });

    test('stay where the only listed one is kept off the network', () async {
      await policies().setAppPackages(['com.example.chat']);
      await policies().setAppsMode(AppsMode.onlyListed);
      await policies().editBlockedAppPackages((_) => ['com.example.chat']);

      expect(await moved(), isEmpty);
    });
  });

  test('the files of a held update and of a draft both stay', () async {
    TrafficRule list(String digest) => TrafficRule(
      kind: RuleKind.list,
      value: digest,
      direction: RuleDirection.bypass,
    );
    container.read(editedProfileIdProvider.notifier).edit('work');
    drafts().begin('work');
    await policies().addRule(list('drafted'));
    final set = RuleListSet(lists: const [], inline: [list('held')]);
    await container
        .read(listChecksControllerProvider.notifier)
        .hold('public', set, set.digest, DateTime.utc(2026, 12, 17));

    final kept = await container.read(ruleListsStoredProvider.future);

    expect(
      kept?.map((reference) => reference.digest),
      containsAll(['drafted', 'held']),
    );
  });
}
