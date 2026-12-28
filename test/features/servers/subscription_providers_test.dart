import 'dart:async';
import 'dart:io';

import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/local_copies.dart';
import 'package:verqis_client/core/digest.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/data/net/https_fetch.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/storage/servers_repository.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/subscription/device_identity.dart';
import 'package:verqis_client/data/subscription/provider_rules_codec.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/domain/server/subscription_view.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/provider_geo_tables_providers.dart';
import 'package:verqis_client/features/servers/provider_rules_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/servers/subscription_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/geo/geo_table_format_test.dart' show country, table;
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String _address = 'https://panel.example/sub/token';

final DeviceIdentity _device = DeviceIdentity(
  secret: List<int>.filled(32, 7),
  system: 'Android',
  release: '16',
);

String _trojan(String password, String name) =>
    'trojan://$password@nl.example.org:443?security=tls#$name';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late HttpsAnswer answer;
  late Map<Uri, HttpsAnswer> answers;
  late List<({Uri url, Duration limit})> asked;
  late int fetches;
  late Map<String, String> sent;
  late Map<String, String> sentToHost;
  late Uri? fetched;
  late Directory geoRoot;
  late Map<Uri, Uint8List> tables;
  late int tableFetches;
  int? ceiling;
  late InMemorySecureStore serversStore;
  late InMemorySecureStore acceptedRules;
  late InMemorySecureStore receivedRules;

  /// Set, each fetch waits for it before it answers.
  late Completer<void>? held;

  /// Set, each table fetch waits for it before it answers.
  late Completer<void>? tableHeld;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    fetches = 0;
    held = null;
    tableHeld = null;
    answers = {};
    tables = {};
    ceiling = null;
    geoRoot = Directory.systemTemp.createTempSync('provider-geo');
    serversStore = InMemorySecureStore();
    acceptedRules = InMemorySecureStore();
    receivedRules = InMemorySecureStore();
    asked = [];
    fetched = null;
    sent = const {};
    sentToHost = const {};
    tableFetches = 0;
    answer = (
      body: '${_trojan('a', 'A')}\n${_trojan('b', 'B')}',
      headers: const {'profile-title': 'Provider'},
      failure: null,
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        secureStoreProvider.overrideWith((ref) async => serversStore),
        settingsProfilesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        listChecksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trafficPolicyStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        iconImagesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        savedAwgSetsStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        savedXraySetsStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        providerRulesStoreProvider.overrideWith((ref) async => acceptedRules),
        receivedProviderRulesStoreProvider.overrideWith(
          (ref) async => receivedRules,
        ),
        localCopiesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trustedNetworksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        proxyProfileStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        subscriptionFetchProvider.overrideWithValue((
          url,
          headers, {
          required limit,
          hostHeaders = const {},
        }) async {
          fetches += 1;
          if (held case final wait?) await wait.future;
          fetched = url;
          sent = {...headers, ...hostHeaders};
          sentToHost = hostHeaders;
          asked.add((url: url, limit: limit));
          return answers[url] ?? answer;
        }),
        providerGeoTablesStoreProvider.overrideWithValue(
          ProviderGeoTablesStore(() async => geoRoot),
        ),
        providerTableServiceCeilingProvider.overrideWith((ref) => ceiling),
        providerTableFetchProvider.overrideWithValue((url, kind) async {
          tableFetches += 1;
          if (tableHeld case final wait?) await wait.future;
          return (
            bytes: tables[url],
            headers: const <String, String>{},
            failure: tables[url] == null ? HttpsFetchFailure.unreachable : null,
          );
        }),
        serviceGeoTablesProvider.overrideWithValue(null),
        deviceIdentityProvider.overrideWith(
          (ref) async => Result.success(_device),
        ),
      ],
    );
    container.read(connectionStateControllerProvider);
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
    geoRoot.deleteSync(recursive: true);
  });

  SubscriptionsController subscriptions() =>
      container.read(subscriptionsControllerProvider.notifier);

  ServersState state() =>
      container.read(serversControllerProvider).requireValue;

  ServerGroup groupOf(String id) => state().catalog.groupWithId(id)!;

  List<String> namesOf(String id) => [
    for (final serverId in groupOf(id).serverIds)
      state().servers.withId(serverId)!.name,
  ];

  Future<SubscriptionFailureReason?> reasonOf(
    Future<Result<String>> result,
  ) async => switch (await result) {
    Failure(failure: SubscriptionFailure(:final reason)) => reason,
    _ => null,
  };

  Future<String> added() async => switch (await subscriptions().add(_address)) {
    Success(:final value) => value,
    Failure(:final failure) => fail('the subscription was not added: $failure'),
  };

  group('adding', () {
    test('lays the servers into a group named by the provider', () async {
      await container.read(serversControllerProvider.future);

      final id = await added();

      expect(groupOf(id).name, 'Provider');
      expect(namesOf(id), ['A', 'B']);
      expect(groupOf(id).subscription?.url, _address);
      expect(groupOf(id).subscription?.arrival.updatedAt, isNotNull);
    });

    test('a name the link gave stands in for a missing title', () async {
      answer = (body: _trojan('a', 'A'), headers: const {}, failure: null);

      final added = await subscriptions().add(_address, name: 'From link');

      expect(added, isA<Success<String>>());
      expect(state().catalog.groups.single.name, 'From link');
    });

    test('refuses an address that is not https', () async {
      expect(
        await reasonOf(subscriptions().add('http://panel.example/sub')),
        SubscriptionFailureReason.notHttps,
      );
      expect(fetches, 0);
    });

    test('refuses the same address twice', () async {
      await added();

      expect(
        await reasonOf(subscriptions().add(_address)),
        SubscriptionFailureReason.duplicate,
      );
    });

    test('refuses an answer with no server in it', () async {
      answer = (body: 'not a link', headers: const {}, failure: null);

      expect(
        await reasonOf(subscriptions().add(_address)),
        SubscriptionFailureReason.empty,
      );
      expect(state().catalog.groups, isEmpty);
    });
  });

  group('updating', () {
    test('keeps what was changed here and follows the rest', () async {
      final id = await added();
      final first = groupOf(id).serverIds.first;
      await container
          .read(serversControllerProvider.notifier)
          .rename(first, 'Mine');
      await container
          .read(serversControllerProvider.notifier)
          .setIcon(first, const SymbolIcon(IconSymbol.home));
      answer = (
        body:
            '${_trojan('b', 'B2')}\n${_trojan('a', 'A2')}\n${_trojan('c', 'C')}',
        headers: const {'profile-title': 'Renamed provider'},
        failure: null,
      );

      await subscriptions().refresh(id);

      expect(namesOf(id), ['B2', 'Mine', 'C']);
      expect(
        state().servers.withId(first)?.icon,
        const SymbolIcon(IconSymbol.home),
      );
      expect(groupOf(id).name, 'Renamed provider');
    });

    test('what was changed during the fetch stays', () async {
      final id = await added();
      final servers = container.read(serversControllerProvider.notifier);
      final wait = held = Completer<void>();
      final refreshing = subscriptions().refresh(id);
      await pumpEventQueue();

      await servers.setPinned(id, groupOf(id).serverIds.last, pinned: true);
      await servers.add(decodeServer(id: 'own', json: amneziaServerJson()));
      wait.complete();
      await refreshing;

      expect(groupOf(id).pinned, hasLength(1));
      expect(state().servers.withId('own'), isNotNull);
      expect(namesOf(id), ['A', 'B']);
    });

    test('a group removed during the fetch does not come back', () async {
      final id = await added();
      final wait = held = Completer<void>();
      final refreshing = subscriptions().refresh(id);
      await pumpEventQueue();

      await container
          .read(serversControllerProvider.notifier)
          .deleteGroup(id, withServers: true);
      wait.complete();

      expect(await refreshing, isA<Success<SubscriptionChanges?>>());
      expect(state().catalog.groupWithId(id), isNull);
      expect(state().servers, isEmpty);
    });

    test('a caller joining an update already running gets its changes', () async {
      final id = await added();
      final wait = held = Completer<void>();
      answer = (
        body:
            '${_trojan('a', 'A')}\n${_trojan('b', 'B')}\n${_trojan('c', 'C')}',
        headers: const {'profile-title': 'Provider'},
        failure: null,
      );
      final refreshing = subscriptions().refresh(id);
      await pumpEventQueue();
      final joined = subscriptions().refreshJoining(id);
      wait.complete();

      final changes = await joined;
      expect(changes, same(await refreshing));
      expect(
        changes,
        isA<Success<SubscriptionChanges?>>().having(
          (success) => success.value,
          'value',
          const SubscriptionChanges(added: 1),
        ),
      );
      expect(fetches, 2);
    });

    test('a group renamed here keeps its name', () async {
      final id = await added();
      await container
          .read(serversControllerProvider.notifier)
          .renameGroup(id, 'My VPN');

      await subscriptions().refresh(id);

      expect(groupOf(id).name, 'My VPN');
    });

    test('a group renamed here takes the title back at once', () async {
      final id = await added();
      await container
          .read(serversControllerProvider.notifier)
          .renameGroup(id, 'My VPN');
      final before = fetches;

      await subscriptions().followTitle(id);

      expect(groupOf(id).name, 'Provider');
      expect(groupOf(id).subscription?.titleOrigin, SettingOrigin.provider);
      expect(fetches, before);
    });

    test('says what changed, and keeps it for the card', () async {
      final id = await added();
      expect(groupOf(id).subscription?.arrival.changes, isNull);
      answer = (
        body: '${_trojan('rotated', 'A')}\n${_trojan('c', 'C')}',
        headers: const {},
        failure: null,
      );

      final refreshed = await subscriptions().refresh(id);

      const changes = SubscriptionChanges(added: 1, changed: 1, removed: 1);
      expect(
        refreshed,
        isA<Success<SubscriptionChanges?>>().having(
          (result) => result.value,
          'value',
          changes,
        ),
      );
      expect(groupOf(id).subscription?.arrival.changes, changes);
    });

    test('keeps every choice made here about the subscription', () async {
      final id = await added();
      await subscriptions().setUserAgent(id, 'Happ/3.0.0');
      await subscriptions().setRefreshesOnLaunch(id, refreshes: true);
      await subscriptions().setView(
        id,
        const SubscriptionView(sort: SubscriptionSort.ping, hideSilent: true),
      );
      await subscriptions().setInterval(id, SubscriptionInterval.hours6);

      await subscriptions().refresh(id);

      final source = groupOf(id).subscription;
      expect(source?.userAgent, 'Happ/3.0.0');
      expect(source?.refreshesOnLaunch, isTrue);
      expect(
        source?.view,
        const SubscriptionView(sort: SubscriptionSort.ping, hideSilent: true),
      );
      expect(source?.interval, SubscriptionInterval.hours6);
      expect(sent['user-agent'], 'Happ/3.0.0');
    });

    test('a failure is noted and the servers stay', () async {
      final id = await added();
      answer = (
        body: null,
        headers: const {},
        failure: HttpsFetchFailure.unreachable,
      );

      await subscriptions().refresh(id);

      expect(namesOf(id), ['A', 'B']);
      expect(
        groupOf(id).subscription?.failure,
        const SubscriptionFailure(SubscriptionFailureReason.unreachable),
      );
    });

    test('a refusal in an Outline key keeps the provider\'s words', () async {
      final id = await added();
      answer = (
        body: 'error:\n  message: Quota exceeded\n  details: Used 100GB\n',
        headers: const {},
        failure: null,
      );

      await subscriptions().refresh(id);

      expect(namesOf(id), ['A', 'B']);
      expect(
        groupOf(id).subscription?.failure,
        const SubscriptionFailure(
          SubscriptionFailureReason.provider,
          said: 'Quota exceeded\nUsed 100GB',
        ),
      );
    });

    test('a device limit keeps the servers, not the placeholders', () async {
      final id = await added();
      answer = (
        body:
            'vless://00000000-0000-0000-0000-000000000000@0.0.0.0:1'
            '?encryption=none&type=tcp&security=none#Device%20limit',
        headers: const {
          'x-hwid-max-devices-reached': 'true',
          'x-hwid-limit': 'true',
        },
        failure: null,
      );

      await subscriptions().refresh(id);

      expect(namesOf(id), ['A', 'B']);
      expect(
        groupOf(id).subscription?.failure,
        const SubscriptionFailure(
          SubscriptionFailureReason.deviceLimit,
          said: 'Device limit',
        ),
      );
    });

    test('a server in use the provider dropped hands the mark on', () async {
      final id = await added();
      final gone = groupOf(id).serverIds.last;
      await container.read(serversControllerProvider.notifier).activate(gone);
      answer = (body: _trojan('a', 'A'), headers: const {}, failure: null);

      await subscriptions().refresh(id);

      expect(namesOf(id), ['A']);
      expect(state().activeServer?.name, 'A');
    });

    test('a live session keeps the server the provider dropped', () async {
      final id = await added();
      final gone = groupOf(id).serverIds.last;
      await container.read(serversControllerProvider.notifier).activate(gone);
      channel.emitStatus(ConnectionStatus.connected);
      await Future<void>.delayed(Duration.zero);
      answer = (body: _trojan('a', 'A'), headers: const {}, failure: null);

      await subscriptions().refresh(id);

      expect(namesOf(id), ['A', 'B']);
      expect(state().snapshot.activeServerId, gone);
    });
  });

  group('the tag of an answer', () {
    Future<String> tagged() async {
      answer = (
        body: '${_trojan('a', 'A')}\n${_trojan('b', 'B')}',
        headers: const {'profile-title': 'Provider', 'etag': '"v1"'},
        failure: null,
      );
      return added();
    }

    const unchanged = (
      body: null,
      headers: <String, String>{
        'subscription-userinfo': 'upload=5; download=6; total=100',
      },
      failure: HttpsFetchFailure.unchanged,
    );

    test(
      'is asked with, and a 304 leaves the servers and takes the usage',
      () async {
        final id = await tagged();
        final arrived = groupOf(id).subscription!.arrival.updatedAt!;
        answer = unchanged;

        final refreshed = await subscriptions().refresh(id);

        expect(sent['if-none-match'], '"v1"');
        expect(
          refreshed,
          isA<Success<SubscriptionChanges?>>().having(
            (result) => result.value,
            'value',
            const SubscriptionChanges(),
          ),
        );
        expect(namesOf(id), ['A', 'B']);
        final arrival = groupOf(id).subscription!.arrival;
        expect(arrival.title, 'Provider');
        expect(arrival.usage?.total, 100);
        expect(arrival.updatedAt!.isBefore(arrived), isFalse);
        expect(arrival.entityTag, (url: _address, value: '"v1"'));
      },
    );

    test('a new answer replaces it', () async {
      final id = await tagged();
      answer = (
        body: _trojan('a', 'A'),
        headers: const {'etag': '"v2"'},
        failure: null,
      );

      await subscriptions().refresh(id);
      await subscriptions().refresh(id);

      expect(sent['if-none-match'], '"v2"');
      expect(namesOf(id), ['A']);
    });

    test('goes only to the address that gave it', () async {
      const backup = 'https://backup.example/sub/token';
      answer = (
        body: _trojan('a', 'A'),
        headers: const {'fallback-url': backup, 'etag': '"v1"'},
        failure: null,
      );
      final id = await added();
      answers[Uri.parse(_address)] = (
        body: null,
        headers: const {},
        failure: HttpsFetchFailure.unreachable,
      );
      answers[Uri.parse(backup)] = (
        body: _trojan('c', 'C'),
        headers: const {},
        failure: null,
      );

      await subscriptions().refresh(id);

      expect(fetched, Uri.parse(backup));
      expect(sent.containsKey('if-none-match'), isFalse);
      expect(namesOf(id), ['C']);
      expect(groupOf(id).subscription!.arrival.entityTag, isNull);
    });
  });

  group('a local copy', () {
    Future<List<LocalCopy>> copies() async =>
        switch (await container.read(localCopiesProvider.future)) {
          Success(:final value) => value,
          Failure(:final failure) => fail('the copies did not read: $failure'),
        };

    test('is taken before an update drops a server', () async {
      final id = await added();
      answer = (body: _trojan('a', 'A'), headers: const {}, failure: null);

      await subscriptions().refresh(id);

      final [copy] = await copies();
      expect(copy.reason, LocalCopyReason.subscriptionTrimmed);
      expect(copy.subject, 'Provider');
      expect(
        readObjectList(copy.entries, StorageKeys.serversList),
        hasLength(2),
      );
    });

    test('is not taken when an update drops nothing', () async {
      final id = await added();
      answer = (
        body: '${_trojan('rotated', 'A')}\n${_trojan('b', 'B')}',
        headers: const {},
        failure: null,
      );

      await subscriptions().refresh(id);

      expect(await copies(), isEmpty);
    });

    test(
      'is not taken when the dropped server stays for the session',
      () async {
        final id = await added();
        final gone = groupOf(id).serverIds.last;
        await container.read(serversControllerProvider.notifier).activate(gone);
        channel.emitStatus(ConnectionStatus.connected);
        await Future<void>.delayed(Duration.zero);
        answer = (
          body: '${_trojan('a', 'A')}\n${_trojan('c', 'C')}',
          headers: const {},
          failure: null,
        );

        await subscriptions().refresh(id);

        expect(await copies(), isEmpty);
      },
    );
  });

  group('the link', () {
    const replacement = 'https://mirror.example/sub/token';

    test('replaced, it is fetched at once and the servers stay', () async {
      final id = await added();
      final first = groupOf(id).serverIds.first;
      await container
          .read(serversControllerProvider.notifier)
          .rename(first, 'Mine');

      final replaced = await subscriptions().replaceAddress(id, replacement);

      expect(replaced, isA<Success<void>>());
      expect(fetched, Uri.parse(replacement));
      expect(groupOf(id).subscription?.url, replacement);
      expect(groupOf(id).serverIds.first, first);
      expect(namesOf(id), ['Mine', 'B']);
    });

    test('one that does not answer is not kept', () async {
      final id = await added();
      answer = (
        body: null,
        headers: const {},
        failure: HttpsFetchFailure.unreachable,
      );

      final replaced = await subscriptions().replaceAddress(id, replacement);

      expect(replaced, isA<Failure<void>>());
      expect(groupOf(id).subscription?.url, _address);
      expect(groupOf(id).subscription?.failure, isNull);
    });

    test('one another subscription holds is refused', () async {
      final id = await added();
      await subscriptions().add(replacement);

      final replaced = await subscriptions().replaceAddress(id, replacement);

      expect(
        replaced,
        isA<Failure<void>>().having(
          (result) => result.failure,
          'failure',
          const SubscriptionFailure(SubscriptionFailureReason.duplicate),
        ),
      );
    });
  });

  group('the backup link', () {
    const backup = 'https://backup.example/sub/token';
    const missing = (
      body: null,
      headers: <String, String>{},
      failure: HttpsFetchFailure.unreachable,
    );

    Future<String> addedWithBackup() async {
      answer = (
        body: _trojan('a', 'A'),
        headers: const {'profile-title': 'Provider', 'fallback-url': backup},
        failure: null,
      );
      final id = await added();
      asked.clear();
      return id;
    }

    test('is asked when the link does not answer', () async {
      final id = await addedWithBackup();
      answers[Uri.parse(_address)] = missing;
      answers[Uri.parse(backup)] = (
        body: '${_trojan('a', 'A')}\n${_trojan('c', 'C')}',
        headers: const {},
        failure: null,
      );

      expect(await subscriptions().refresh(id), isA<Success<void>>());

      expect(asked, [
        (url: Uri.parse(_address), limit: const Duration(seconds: 10)),
        (url: Uri.parse(backup), limit: const Duration(seconds: 20)),
      ]);
      expect(namesOf(id), ['A', 'C']);
      expect(groupOf(id).subscription?.arrival.fromFallback, isTrue);
      expect(groupOf(id).subscription?.failure, isNull);
    });

    test('is asked when the link fails on its side', () async {
      final id = await addedWithBackup();
      answers[Uri.parse(_address)] = (
        body: null,
        headers: const {},
        failure: HttpsFetchFailure.unavailable,
      );

      await subscriptions().refresh(id);

      expect(fetched, Uri.parse(backup));
    });

    test('is not asked when the provider refuses', () async {
      final id = await addedWithBackup();
      answers[Uri.parse(_address)] = (
        body: null,
        headers: const {},
        failure: HttpsFetchFailure.refused,
      );

      await subscriptions().refresh(id);

      expect(asked.map((entry) => entry.url), [Uri.parse(_address)]);
      expect(
        groupOf(id).subscription?.failure,
        const SubscriptionFailure(SubscriptionFailureReason.refused),
      );
    });

    test('failing too, it leaves the servers and notes why', () async {
      final id = await addedWithBackup();
      answers[Uri.parse(_address)] = missing;
      answers[Uri.parse(backup)] = missing;

      await subscriptions().refresh(id);

      expect(namesOf(id), ['A']);
      expect(
        groupOf(id).subscription?.failure,
        const SubscriptionFailure(SubscriptionFailureReason.unreachable),
      );
    });

    test('gets the device id the link gets', () async {
      final id = await addedWithBackup();
      await subscriptions().setSendsDeviceId(id, sends: true);
      answers[Uri.parse(_address)] = missing;

      await subscriptions().refresh(id);

      expect(fetched, Uri.parse(backup));
      expect(sent['x-hwid'], _device.headersFor(Uri.parse(_address))['x-hwid']);
    });

    test('one given here is asked before the provider\'s', () async {
      const mine = 'https://mine.example/sub/token';
      final id = await addedWithBackup();
      expect(
        await subscriptions().setFallbackAddress(id, mine),
        isA<Success<void>>(),
      );
      answers[Uri.parse(_address)] = missing;

      await subscriptions().refresh(id);

      expect(fetched, Uri.parse(mine));
      expect(groupOf(id).subscription?.arrival.fallbackUrl, backup);

      await subscriptions().setFallbackAddress(id, '');
      await subscriptions().refresh(id);
      expect(fetched, Uri.parse(backup));
    });

    test('the link itself is refused as its own backup', () async {
      final id = await added();

      final saved = await subscriptions().setFallbackAddress(id, _address);

      expect(
        saved,
        isA<Failure<void>>().having(
          (result) => result.failure,
          'failure',
          const SubscriptionFailure(SubscriptionFailureReason.sameAddress),
        ),
      );
    });

    test('without one the link alone has the whole time', () async {
      final id = await added();
      asked.clear();

      await subscriptions().refresh(id);

      expect(asked.single.limit, const Duration(seconds: 30));
    });
  });

  group('the resolvers for the server names', () {
    test('a link that named them keeps them through an update', () async {
      final id = switch (await subscriptions().add(
        _address,
        serverResolvers: const ['tls://9.9.9.9:853'],
      )) {
        Success(:final value) => value,
        Failure(:final failure) => fail(
          'the subscription was not added: $failure',
        ),
      };

      await subscriptions().refresh(id);

      expect(groupOf(id).subscription?.serverResolvers, ['tls://9.9.9.9:853']);
    });

    test('are changed here and emptied back to the built-in ones', () async {
      final id = await added();

      await subscriptions().setServerResolvers(id, const ['tls://8.8.8.8:853']);
      expect(groupOf(id).subscription?.serverResolvers, ['tls://8.8.8.8:853']);

      await subscriptions().setServerResolvers(id, const []);
      expect(groupOf(id).subscription?.serverResolvers, isEmpty);
    });
  });

  group('the agent', () {
    test('is this application unless one is chosen', () async {
      final id = await added();
      expect(sent.containsKey('user-agent'), isFalse);

      await subscriptions().setUserAgent(id, 'Happ/3.0.0');
      expect(sent['user-agent'], 'Happ/3.0.0');
      expect(fetches, 2);

      await subscriptions().setUserAgent(id, '  ');
      expect(groupOf(id).subscription?.userAgent, isNull);
      expect(sent.containsKey('user-agent'), isFalse);
    });
  });

  group('the device id', () {
    test('is not sent unless allowed', () async {
      final id = await added();

      expect(sent, isEmpty);
      expect(groupOf(id).subscription?.sendsDeviceId, isFalse);
    });

    test('allowed when adding, it goes with the first fetch', () async {
      await subscriptions().add(_address, sendsDeviceId: true);

      expect(sent, _device.headersFor(Uri.parse(_address)));
      expect(state().catalog.groups.single.subscription?.sendsDeviceId, isTrue);
    });

    test('allowed later, it is tried at once and kept by updates', () async {
      final id = await added();

      await subscriptions().setSendsDeviceId(id, sends: true);
      expect(fetches, 2);
      expect(sent['x-hwid'], _device.headersFor(Uri.parse(_address))['x-hwid']);

      await subscriptions().refresh(id);
      expect(groupOf(id).subscription?.sendsDeviceId, isTrue);
      expect(sent, isNotEmpty);

      await subscriptions().setSendsDeviceId(id, sends: false);
      await subscriptions().refresh(id);
      expect(sent, isEmpty);
    });
  });

  group('on its own', () {
    test('only a subscription whose interval ran out is fetched', () async {
      final id = await added();
      final updated = groupOf(id).subscription!.arrival.updatedAt!;
      fetches = 0;
      held = null;

      await subscriptions().refreshDue(
        now: updated.add(const Duration(hours: 1)),
      );
      expect(fetches, 0);

      await subscriptions().refreshDue(
        now: updated.add(const Duration(hours: 13)),
      );
      expect(fetches, 1);

      await subscriptions().setInterval(id, SubscriptionInterval.manual);
      fetches = 0;
      held = null;
      await subscriptions().refreshDue(
        now: updated.add(const Duration(days: 30)),
      );
      expect(fetches, 0);
    });

    test('at launch one set to update then is fetched early', () async {
      final id = await added();
      final updated = groupOf(id).subscription!.arrival.updatedAt!;
      final soon = updated.add(const Duration(hours: 1));
      fetches = 0;
      held = null;

      await subscriptions().refreshDue(now: soon, launch: true);
      expect(fetches, 0);

      await subscriptions().setRefreshesOnLaunch(id, refreshes: true);
      await subscriptions().refreshDue(now: soon);
      expect(fetches, 0);
      await subscriptions().refreshDue(now: soon, launch: true);
      expect(fetches, 1);
    });

    test('at launch the provider\'s word stands until one here', () async {
      answer = (
        body: _trojan('a', 'A'),
        headers: const {'update-always': 'true'},
        failure: null,
      );
      final id = await added();
      final updated = groupOf(id).subscription!.arrival.updatedAt!;
      final soon = updated.add(const Duration(hours: 1));
      expect(groupOf(id).subscription?.launchOrigin, SettingOrigin.provider);
      fetches = 0;
      held = null;

      await subscriptions().refreshDue(now: soon, launch: true);
      expect(fetches, 1);

      await subscriptions().setRefreshesOnLaunch(id, refreshes: false);
      fetches = 0;
      await subscriptions().refreshDue(now: soon, launch: true);
      expect(fetches, 0);
      expect(groupOf(id).subscription?.launchOrigin, SettingOrigin.here);
    });

    test('a failed one is tried again when asked', () async {
      final id = await added();
      answer = (
        body: null,
        headers: const {},
        failure: HttpsFetchFailure.refused,
      );
      await subscriptions().refresh(id);
      answer = (body: _trojan('a', 'A'), headers: const {}, failure: null);

      await subscriptions().retryFailed();

      expect(groupOf(id).subscription?.failure, isNull);
      expect(namesOf(id), ['A']);
    });

    test('one told to come back later waits, but not for the button', () async {
      final id = await added();
      answer = (
        body: null,
        headers: const {'retry-after': '3600'},
        failure: HttpsFetchFailure.unavailable,
      );
      await subscriptions().refresh(id);
      final askAfter = groupOf(id).subscription?.failure?.askAfter;
      expect(askAfter, isNotNull);
      answer = (body: _trojan('a', 'A'), headers: const {}, failure: null);
      fetches = 0;

      await subscriptions().retryFailed();
      await subscriptions().refreshDue(launch: true);
      expect(fetches, 0);

      await subscriptions().retryFailed(now: askAfter);
      expect(fetches, 1);
      expect(groupOf(id).subscription?.failure, isNull);
    });

    test('a retry-after is held to a day at most', () async {
      final id = await added();
      answer = (
        body: null,
        headers: const {'retry-after': '604800'},
        failure: HttpsFetchFailure.unavailable,
      );
      await subscriptions().refresh(id);
      final after = DateTime.now();

      final askAfter = groupOf(id).subscription?.failure?.askAfter;
      expect(
        askAfter?.isAfter(after.add(SubscriptionSource.longestHoldOff)),
        isFalse,
      );
    });

    test(
      'one failing for three days waits for the button or a tunnel',
      () async {
        final id = await added();
        answer = (
          body: null,
          headers: const {},
          failure: HttpsFetchFailure.unreachable,
        );
        await subscriptions().refresh(id);
        final since = groupOf(id).subscription!.failingSince!;
        await subscriptions().refresh(id);
        expect(groupOf(id).subscription?.failingSince, since);
        await subscriptions().setRefreshesOnLaunch(id, refreshes: true);
        final later = since.add(const Duration(days: 3, hours: 1));
        fetches = 0;

        await subscriptions().refreshDue(now: later, launch: true);
        expect(fetches, 0);

        answer = (body: _trojan('a', 'A'), headers: const {}, failure: null);
        await subscriptions().retryFailed();
        expect(fetches, 1);
        expect(groupOf(id).subscription?.failure, isNull);
        expect(groupOf(id).subscription?.failingSince, isNull);
      },
    );
  });

  group('several subscriptions', () {
    test('deleted at once come back with one undo', () async {
      final first = await added();
      final second = switch (await subscriptions().add(
        'https://other.example/sub/token',
      )) {
        Success(:final value) => value,
        Failure(:final failure) => fail('not added: $failure'),
      };
      final before = state().catalog;
      final servers = container.read(serversControllerProvider.notifier);

      final removed = switch (await servers.deleteGroups([
        first,
        second,
      ], withServers: true)) {
        Success(:final value?) => value,
        _ => fail('nothing was deleted'),
      };
      expect(state().catalog.groups, isEmpty);
      expect(state().servers, isEmpty);
      expect(removed.groups.map((group) => group.id), [first, second]);

      await servers.putGroupBack(removed);
      expect(state().catalog, before);
      expect(namesOf(first), ['A', 'B']);
      expect(namesOf(second), ['A', 'B']);
    });
  });

  group('a turn in the queue of automatic updates', () {
    final otherUrl = Uri.parse('https://other.example/sub/token');

    /// [first] fails and is asked again, held at the fetch, while [meanwhile]
    /// runs.
    Future<List<Uri>> retriedWhile(
      Future<void> Function(String second) meanwhile,
    ) async {
      final first = await added();
      final second = switch (await subscriptions().add('$otherUrl')) {
        Success(:final value) => value,
        Failure(:final failure) => fail('not added: $failure'),
      };
      answer = (
        body: null,
        headers: const {},
        failure: HttpsFetchFailure.unreachable,
      );
      await subscriptions().refresh(first);
      await subscriptions().refresh(second);
      asked.clear();

      final wait = held = Completer<void>();
      final retried = subscriptions().retryFailed();
      await pumpEventQueue();
      held = null;
      await meanwhile(second);
      asked.clear();
      wait.complete();
      await retried;
      return [for (final (:url, limit: _) in asked) url];
    }

    test('is lost to a wait the provider asked for by hand', () async {
      final urls = await retriedWhile((second) async {
        answers[otherUrl] = (
          body: null,
          headers: const {'retry-after': '3600'},
          failure: HttpsFetchFailure.unavailable,
        );
        await subscriptions().refresh(second);
      });

      expect(urls, [Uri.parse(_address)]);
    });

    test('is lost with the subscription itself', () async {
      final urls = await retriedWhile(
        (second) => container
            .read(serversControllerProvider.notifier)
            .deleteGroups([second], withServers: true),
      );

      expect(urls, [Uri.parse(_address)]);
    });
  });

  group('a rule set of the provider', () {
    const rulesAddress = 'https://panel.example/rules.json';
    final rulesUrl = Uri.parse(rulesAddress);

    HttpsAnswer offering(String body, {String at = rulesAddress}) {
      answers[Uri.parse(at)] = (body: body, headers: const {}, failure: null);
      return (
        body: _trojan('a', 'A'),
        headers: {'verqis-rules': at},
        failure: null,
      );
    }

    const tunnelExample =
        '{"version":1,"rules":[{"kind":"zone","value":"example.com",'
        '"direction":"bypass"}]}';

    ProviderRulesState? rulesOf(String id) =>
        container.read(providerRulesControllerProvider).value?[id];

    List<TrafficRule> inForceOn(String serverId) =>
        switch (container.read(ruleSetsOfServerProvider(serverId))) {
          Success(:final value) => value,
          Failure(:final failure) => fail('refused: $failure'),
        };

    ProviderRuleSet shownOf(String id) =>
        rulesOf(id)?.waiting ?? fail('no version waits');

    test('waits for the person, asked for with the subscription\'s '
        'headers', () async {
      final id = await added();
      await subscriptions().setUserAgent(id, 'Happ/3.0.0');
      answer = offering(tunnelExample);

      await subscriptions().refresh(id);

      expect(fetched, rulesUrl);
      expect(sent['user-agent'], 'Happ/3.0.0');
      expect(rulesOf(id)?.waiting?.rules.single.value, 'example.com');
      expect((rulesOf(id)?.inForce ?? const <TrafficRule>[]), isEmpty);

      await container
          .read(providerRulesControllerProvider.notifier)
          .accept(id, shownOf(id));

      expect(
        (rulesOf(id)?.inForce ?? const <TrafficRule>[]).single.direction,
        RuleDirection.bypass,
      );
      expect(rulesOf(id)?.waiting, isNull);
    });

    test('the same version asks nothing again, a declined one stays '
        'declined until another arrives', () async {
      final id = await added();
      answer = offering(tunnelExample);
      await subscriptions().refresh(id);
      final controller = container.read(
        providerRulesControllerProvider.notifier,
      );
      await controller.accept(id, shownOf(id));

      await subscriptions().refresh(id);
      expect(rulesOf(id)?.waiting, isNull);

      answer = offering(tunnelExample.replaceFirst('bypass', 'block'));
      await subscriptions().refresh(id);
      await controller.decline(id, shownOf(id));
      await subscriptions().refresh(id);
      expect(rulesOf(id)?.waiting, isNull);
      expect(
        (rulesOf(id)?.inForce ?? const <TrafficRule>[]).single.direction,
        RuleDirection.bypass,
      );

      answer = offering(tunnelExample.replaceFirst('bypass', 'tunnel'));
      await subscriptions().refresh(id);
      expect(
        rulesOf(id)?.waiting?.rules.single.direction,
        RuleDirection.tunnel,
      );
    });

    Future<void> reloadRules() async {
      container.invalidate(providerRulesControllerProvider);
      await container.read(providerRulesControllerProvider.future);
    }

    test('an accepted set acts while the waiting versions cannot be '
        'read', () async {
      final id = await added();
      answer = offering(tunnelExample);
      await subscriptions().refresh(id);
      await container
          .read(providerRulesControllerProvider.notifier)
          .accept(id, shownOf(id));
      answer = offering(tunnelExample.replaceFirst('bypass', 'block'));
      await subscriptions().refresh(id);

      receivedRules.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );
      await reloadRules();

      final inForce = inForceOn(groupOf(id).serverIds.first);
      expect(inForce.single.value, 'example.com');
      expect(inForce.single.direction, RuleDirection.bypass);
      expect(rulesOf(id)?.waiting, isNull);
    });

    group('marked on beside the servers', () {
      const unreadable = StorageFailure(StorageFailureReason.unreadable);
      const writeFailed = StorageFailure(StorageFailureReason.writeFailed);

      ProviderRulesController controller() =>
          container.read(providerRulesControllerProvider.notifier);

      Future<Set<String>> marked() async =>
          switch (await ServersRepository(serversStore).load()) {
            Success(:final value) => value.ownersWithSetOn,
            Failure(:final failure) => fail('no servers: $failure'),
          };

      Future<String> accepted() async {
        final id = await added();
        answer = offering(tunnelExample);
        await subscriptions().refresh(id);
        await controller().accept(id, shownOf(id));
        return id;
      }

      test('while the set is accepted and on', () async {
        final id = await accepted();
        expect(await marked(), {id});

        await controller().setEnabled(id, enabled: false);
        expect(await marked(), isEmpty);
      });

      test('refuse a server of the subscription while the sets cannot be '
          'read, until it goes without them', () async {
        final id = await accepted();
        final server = groupOf(id).serverIds.first;

        acceptedRules.loadFailure = unreadable;
        await reloadRules();

        expect(
          container.read(ruleSetsOfServerProvider(server)),
          isA<Failure<List<TrafficRule>>>().having(
            (refusal) => refusal.failure,
            'failure',
            ConfigFailure(
              ConfigFailureReason.providerRulesUnreadable,
              detail: server,
            ),
          ),
        );
        await container
            .read(serversControllerProvider.notifier)
            .activate(server);
        expect(
          container.read(activeTunnelConfigProvider),
          isA<Failure<Map<String, Object?>>>().having(
            (refusal) => refusal.failure,
            'failure',
            ConfigFailure(
              ConfigFailureReason.providerRulesUnreadable,
              detail: server,
            ),
          ),
        );

        expect(await controller().goWithout(server), isA<Success<void>>());
        expect(inForceOn(server), isEmpty);
        expect(await marked(), isEmpty);
      });

      test('refuse a server of a list stored before the marks while the sets '
          'cannot be read', () async {
        final id = await accepted();
        final server = groupOf(id).serverIds.first;
        final stored = switch (await serversStore.load()) {
          Success(:final value) => value,
          Failure(:final failure) => fail('no servers: $failure'),
        };
        await serversStore.save({...stored}..remove(StorageKeys.ruleSetsOn));
        container.invalidate(serversControllerProvider);
        await container.read(serversControllerProvider.future);

        acceptedRules.loadFailure = unreadable;
        await reloadRules();

        expect(
          container.read(ruleSetsOfServerProvider(server)),
          isA<Failure<List<TrafficRule>>>(),
        );
      });

      test('a set switched off holds nothing back while the sets cannot be '
          'read', () async {
        final id = await accepted();
        await controller().setEnabled(id, enabled: false);

        acceptedRules.loadFailure = unreadable;
        await reloadRules();

        expect(inForceOn(groupOf(id).serverIds.first), isEmpty);
      });

      test('anew at every reading of the sets', () async {
        final id = await accepted();
        final servers = container.read(serversControllerProvider.notifier);

        await servers.change((stored) => stored.withOwnersWithSetOn({}));
        await reloadRules();
        expect(await marked(), {id});

        await controller().setEnabled(id, enabled: false);
        await servers.change((stored) => stored.withOwnersWithSetOn({id}));
        await reloadRules();
        expect(await marked(), isEmpty);
      });

      test(
        'first, so a set whose mark was not written is not stored',
        () async {
          final id = await added();
          answer = offering(tunnelExample);
          await subscriptions().refresh(id);

          serversStore.saveFailure = writeFailed;
          final refused = await controller().accept(id, shownOf(id));
          serversStore.saveFailure = null;

          expect(refused, isA<Failure<bool>>());
          await reloadRules();
          expect(rulesOf(id)?.inForce, isEmpty);
          expect(await marked(), isEmpty);
        },
      );

      test('ahead of a set that was not stored is taken back by the next '
          'reading', () async {
        final id = await added();
        answer = offering(tunnelExample);
        await subscriptions().refresh(id);

        acceptedRules.saveFailure = writeFailed;
        await controller().accept(id, shownOf(id));
        expect(await marked(), {id});

        acceptedRules.saveFailure = null;
        await reloadRules();
        expect(rulesOf(id)?.inForce, isEmpty);
        expect(await marked(), isEmpty);
      });
    });

    test('an accepted version that was not stored does not act, and can be '
        'accepted again', () async {
      final id = await added();
      answer = offering(tunnelExample);
      await subscriptions().refresh(id);
      final controller = container.read(
        providerRulesControllerProvider.notifier,
      );

      acceptedRules.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );
      final refused = await controller.accept(id, shownOf(id));

      expect(refused, isA<Failure<void>>());
      expect(rulesOf(id)?.inForce, isEmpty);
      expect(rulesOf(id)?.waiting?.rules.single.value, 'example.com');
      await reloadRules();
      expect(rulesOf(id)?.inForce, isEmpty);

      acceptedRules.saveFailure = null;
      expect(await controller.accept(id, shownOf(id)), isA<Success<void>>());
      expect(rulesOf(id)?.inForce.single.value, 'example.com');
    });

    test('an accepted version stored without its waiting copy cleared is '
        'not offered again', () async {
      final id = await added();
      answer = offering(tunnelExample);
      await subscriptions().refresh(id);

      receivedRules.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );
      final accepted = await container
          .read(providerRulesControllerProvider.notifier)
          .accept(id, shownOf(id));

      expect(accepted, isA<Success<void>>());
      expect(rulesOf(id)?.inForce.single.value, 'example.com');
      await reloadRules();
      expect(rulesOf(id)?.inForce.single.value, 'example.com');
      expect(rulesOf(id)?.waiting, isNull);
    });

    test('a decline that was not stored fails and the version waits after '
        'a restart', () async {
      final id = await added();
      answer = offering(tunnelExample);
      await subscriptions().refresh(id);
      final controller = container.read(
        providerRulesControllerProvider.notifier,
      );
      final shown = rulesOf(id)!.waiting!;

      receivedRules.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );
      expect(await controller.decline(id, shown), isA<Failure<bool>>());
      await reloadRules();
      expect(rulesOf(id)?.waiting, isNotNull);

      receivedRules.saveFailure = null;
      expect(await controller.decline(id, shown), isA<Success<bool>>());
      await reloadRules();
      expect(rulesOf(id)?.waiting, isNull);
    });

    test('an answer to a version no longer waiting leaves the new one '
        'waiting', () async {
      final id = await added();
      answer = offering(tunnelExample);
      await subscriptions().refresh(id);
      final controller = container.read(
        providerRulesControllerProvider.notifier,
      );
      final shown = rulesOf(id)!.waiting!;
      answer = offering(tunnelExample.replaceFirst('bypass', 'block'));
      await subscriptions().refresh(id);

      final declined = await controller.decline(id, shown);
      final accepted = await controller.accept(id, shown);

      expect(
        declined,
        isA<Success<bool>>().having((s) => s.value, 'value', false),
      );
      expect(
        accepted,
        isA<Success<bool>>().having((s) => s.value, 'value', false),
      );
      expect(rulesOf(id)?.inForce, isEmpty);
      expect(rulesOf(id)?.waiting?.rules.single.direction, RuleDirection.block);
    });

    group('with a table of its own', () {
      final tableUrl = Uri.parse('https://panel.example/geoip.dat');
      final whole = table(<Uint8List>[
        country('RU', ranges: 2),
        country('US', ranges: 1),
      ]);
      String bringing(String sha256) =>
          '{"version":1,"rules":[{"kind":"geoip","value":"ru",'
          '"direction":"bypass"}],"geo":[{"set":"geoip",'
          '"url":"$tableUrl","sha256":"$sha256"}]}';

      test('waits only once the table has arrived, and acts by it', () async {
        final id = await added();
        tables[tableUrl] = whole;
        answer = offering(bringing(sha256Hex(whole)));

        await subscriptions().refresh(id);
        await container
            .read(providerRulesControllerProvider.notifier)
            .accept(id, shownOf(id));

        final digest = sha256Hex(table(<Uint8List>[country('RU', ranges: 2)]));
        expect(
          (rulesOf(id)?.inForce ?? const <TrafficRule>[]).single.table,
          digest,
        );
        expect(await container.read(providerGeoTablesStoreProvider).held(), {
          (kind: RuleKind.geoip, digest: digest),
        });
      });

      test('a table the service could not be handed refuses the set before '
          'it is offered', () async {
        final id = await added();
        tables[tableUrl] = whole;
        ceiling = 8;
        answer = offering(bringing(sha256Hex(whole)));

        await subscriptions().refresh(id);

        expect(
          rulesOf(id)?.refusal,
          const ProviderRulesRefusal(
            ProviderRulesRefusalReason.tableTooLarge,
            value: 'geoip',
          ),
        );
        expect(rulesOf(id)?.waiting, isNull);
        expect(
          await container.read(providerGeoTablesStoreProvider).held(),
          isEmpty,
        );
      });

      String bringingOf(String code) =>
          bringing(sha256Hex(whole)).replaceFirst('"ru"', '"$code"');

      final ru = (
        kind: RuleKind.geoip,
        digest: sha256Hex(table(<Uint8List>[country('RU', ranges: 2)])),
      );
      final us = (
        kind: RuleKind.geoip,
        digest: sha256Hex(table(<Uint8List>[country('US', ranges: 1)])),
      );

      Future<void> upkeep() async => container
          .read(providerGeoTablesControllerProvider.notifier)
          .upkeep(
            container.read(providerRulesControllerProvider).value?.values ??
                const <ProviderRulesState>[],
          );

      Future<Set<ProviderGeoTableKey>> held() =>
          container.read(providerGeoTablesStoreProvider).held();

      Future<void> reload() async {
        container.invalidate(providerRulesControllerProvider);
        await container.read(providerRulesControllerProvider.future);
      }

      test('stays while the sets cannot be read, and needs no fetch '
          'once they can', () async {
        final id = await added();
        tables[tableUrl] = whole;
        answer = offering(bringing(sha256Hex(whole)));
        await subscriptions().refresh(id);
        await container
            .read(providerRulesControllerProvider.notifier)
            .accept(id, shownOf(id));
        tables.clear();

        acceptedRules.loadFailure = const StorageFailure(
          StorageFailureReason.unreadable,
        );
        await reload();
        await upkeep();
        expect(await held(), {ru});

        acceptedRules.loadFailure = null;
        await reload();
        await upkeep();
        expect(await held(), {ru});
        expect(
          (rulesOf(id)?.inForce ?? const <TrafficRule>[]).single.table,
          ru.digest,
        );
      });

      test('of the stored set stays until its replacement is stored', () async {
        final id = await added();
        tables[tableUrl] = whole;
        answer = offering(bringing(sha256Hex(whole)));
        await subscriptions().refresh(id);
        final controller = container.read(
          providerRulesControllerProvider.notifier,
        );
        await controller.accept(id, shownOf(id));
        answer = offering(bringingOf('us'));
        await subscriptions().refresh(id);

        acceptedRules.saveFailure = const StorageFailure(
          StorageFailureReason.writeFailed,
        );
        await controller.accept(id, shownOf(id));
        await upkeep();
        await reload();
        expect(
          (rulesOf(id)?.inForce ?? const <TrafficRule>[]).single.table,
          ru.digest,
        );
        expect(await held(), {ru, us});

        acceptedRules.saveFailure = null;
        await controller.accept(id, shownOf(id));
        await upkeep();
        expect(await held(), {us});
      });

      test('moved to another address keeps its digest and is fetched again '
          'from there', () async {
        final id = await added();
        tables[tableUrl] = whole;
        answer = offering(bringing(sha256Hex(whole)));
        await subscriptions().refresh(id);
        await container
            .read(providerRulesControllerProvider.notifier)
            .accept(id, shownOf(id));
        final movedUrl = Uri.parse('https://mirror.example/geoip.dat');
        answer = offering(
          bringing(sha256Hex(whole))
              .replaceFirst(tableUrl.toString(), movedUrl.toString()),
        );
        await subscriptions().refresh(id);

        tables
          ..clear()
          ..[movedUrl] = whole;
        await container.read(providerGeoTablesStoreProvider).retain({});
        await reload();
        await upkeep();

        expect(rulesOf(id)?.accepted?.tables.single.url, movedUrl);
        expect(rulesOf(id)?.waiting, isNull);
        expect(await held(), {ru});
      });

      test('fetched again counts as arrived, so what lacked it can try '
          'again', () async {
        final id = await added();
        tables[tableUrl] = whole;
        answer = offering(bringing(sha256Hex(whole)));
        await subscriptions().refresh(id);
        await container
            .read(providerRulesControllerProvider.notifier)
            .accept(id, shownOf(id));
        await container.read(providerGeoTablesStoreProvider).retain({});
        final before = container.read(providerGeoTablesControllerProvider);

        await reload();
        await upkeep();

        expect(await held(), {ru});
        expect(container.read(providerGeoTablesControllerProvider), before + 1);
      });

      for (final (how, bytes) in [
        ('emptied', const <int>[]),
        ('changed', const <int>[1, 2, 3]),
      ]) {
        test('$how on this device is fetched again before a session that '
            'names it starts', () async {
          final id = await added();
          tables[tableUrl] = whole;
          answer = offering(bringing(sha256Hex(whole)));
          await subscriptions().refresh(id);
          await container
              .read(providerRulesControllerProvider.notifier)
              .accept(id, shownOf(id));
          final store = container.read(providerGeoTablesStoreProvider);
          File(
            '${geoRoot.path}/${ProviderGeoTablesStore.directoryName}/'
            '${ProviderGeoTablesStore.fileName(ru.kind, ru.digest)}',
          ).writeAsBytesSync(bytes);

          await container
              .read(providerGeoTablesControllerProvider.notifier)
              .handOver({
                'rules': [
                  {'kind': 'geoip', 'value': 'ru', 'table': ru.digest},
                ],
              });

          expect(await store.read(ru), isNotNull);
          expect(tableFetches, 2);
        });
      }

      group('named by the version in force and the waiting one', () {
        final mirrorUrl = Uri.parse('https://mirror.example/geoip.dat');

        Future<void> bothWithout() async {
          final id = await added();
          tables[tableUrl] = whole;
          tables[mirrorUrl] = whole;
          answer = offering(bringing(sha256Hex(whole)));
          await subscriptions().refresh(id);
          await container
              .read(providerRulesControllerProvider.notifier)
              .accept(id, shownOf(id));
          answer = offering(
            bringing(sha256Hex(whole))
                .replaceFirst('$tableUrl', '$mirrorUrl')
                .replaceFirst(
                  '"rules":[',
                  '"rules":[{"kind":"zone","value":"example.org",'
                      '"direction":"bypass"},',
                ),
          );
          await subscriptions().refresh(id);
          expect(rulesOf(id)?.waiting, isNotNull);
          await container.read(providerGeoTablesStoreProvider).retain({});
          tableFetches = 0;
        }

        test('is fetched once', () async {
          await bothWithout();

          await upkeep();

          expect(await held(), {ru});
          expect(tableFetches, 1);
        });

        test('comes from the second where the first is gone', () async {
          await bothWithout();
          tables.remove(tableUrl);

          await upkeep();

          expect(await held(), {ru});
          expect(tableFetches, 2);
        });
      });

      test('gone from this device is fetched again before a session that '
          'names it starts', () async {
        final id = await added();
        tables[tableUrl] = whole;
        answer = offering(bringing(sha256Hex(whole)));
        await subscriptions().refresh(id);
        await container
            .read(providerRulesControllerProvider.notifier)
            .accept(id, shownOf(id));
        await container.read(providerGeoTablesStoreProvider).retain({});
        final gate = Completer<void>();
        tableHeld = gate;

        var handed = false;
        final handing = container
            .read(providerGeoTablesControllerProvider.notifier)
            .handOver({
              'rules': [
                {'kind': 'geoip', 'value': 'ru', 'table': ru.digest},
              ],
            })
            .then((_) => handed = true);
        await pumpEventQueue();
        expect(handed, isFalse);

        gate.complete();
        await handing;
        expect(await held(), {ru});
      });

      test(
        'gone from this device and not fetched again fails the start',
        () async {
          final id = await added();
          tables[tableUrl] = whole;
          answer = offering(bringing(sha256Hex(whole)));
          await subscriptions().refresh(id);
          await container
              .read(providerRulesControllerProvider.notifier)
              .accept(id, shownOf(id));
          await container.read(providerGeoTablesStoreProvider).retain({});
          tables.clear();

          await expectLater(
            container
                .read(providerGeoTablesControllerProvider.notifier)
                .handOver({
                  'rules': [
                    {'kind': 'geoip', 'value': 'ru', 'table': ru.digest},
                  ],
                }),
            throwsA(
              const ConfigFailure(ConfigFailureReason.providerTableMissing),
            ),
          );
        },
      );

      group('that is not the one published', () {
        final bad = bringing(sha256Hex(Uint8List(1)));

        Future<String> refused() async {
          final id = await added();
          tables[tableUrl] = whole;
          answer = offering(bad);
          await subscriptions().refresh(id);
          expect(
            rulesOf(id)?.refusal?.reason,
            ProviderRulesRefusalReason.tableMismatch,
          );
          expect(tableFetches, 1);
          return id;
        }

        Future<void> dueIn(Duration time) =>
            subscriptions().refreshDue(now: DateTime.now().add(time));

        test('is not downloaded again by the next updates', () async {
          final id = await refused();

          await dueIn(const Duration(hours: 13));
          await reload();
          await dueIn(const Duration(hours: 26));

          expect(fetched, rulesUrl);
          expect(tableFetches, 1);
          expect(
            rulesOf(id)?.refusal?.reason,
            ProviderRulesRefusalReason.tableMismatch,
          );
        });

        test('is downloaded again by hand', () async {
          final id = await refused();

          await subscriptions().refresh(id);

          expect(tableFetches, 2);
        });

        test('gives way to the next version at once', () async {
          final id = await refused();
          answer = offering(bringing(sha256Hex(whole)));

          await dueIn(const Duration(hours: 13));

          expect(tableFetches, 2);
          expect(rulesOf(id)?.refusal, isNull);
          expect(rulesOf(id)?.waiting, isNotNull);
        });
      });

      test('a table that did not arrive is asked for by the next '
          'update', () async {
        final id = await added();
        answer = offering(bringing(sha256Hex(whole)));
        await subscriptions().refresh(id);
        tables[tableUrl] = whole;

        await subscriptions().refreshDue(
          now: DateTime.now().add(const Duration(hours: 13)),
        );

        expect(rulesOf(id)?.waiting, isNotNull);
      });

      test('a table that does not arrive offers nothing and keeps what was '
          'accepted', () async {
        final id = await added();
        answer = offering(tunnelExample);
        await subscriptions().refresh(id);
        await container
            .read(providerRulesControllerProvider.notifier)
            .accept(id, shownOf(id));

        answer = offering(bringing(sha256Hex(whole)));
        await subscriptions().refresh(id);

        expect(
          rulesOf(id)?.refusal,
          const ProviderRulesRefusal(
            ProviderRulesRefusalReason.tableUnreachable,
            value: 'geoip',
          ),
        );
        expect(rulesOf(id)?.waiting, isNull);
        expect(
          (rulesOf(id)?.inForce ?? const <TrafficRule>[]).single.value,
          'example.com',
        );
      });
    });

    group('and the device id', () {
      Future<String> allowed() async {
        final id = await added();
        await subscriptions().setSendsDeviceId(id, sends: true);
        return id;
      }

      test('goes to the subscription\'s host alone, whatever the '
          'port', () async {
        const ported = 'https://panel.example:8443/rules.json';
        final id = await allowed();
        answer = offering(tunnelExample, at: ported);

        await subscriptions().refresh(id);

        expect(fetched, Uri.parse(ported));
        expect(sentToHost, _device.headersFor(Uri.parse(_address)));
      });

      test('stays away from another host, which still gets the '
          'agent', () async {
        const foreign = 'https://rules.example/rules.json';
        final id = await allowed();
        await subscriptions().setUserAgent(id, 'Happ/3.0.0');
        answer = offering(tunnelExample, at: foreign);

        await subscriptions().refresh(id);

        expect(fetched, Uri.parse(foreign));
        expect(sent, {'user-agent': 'Happ/3.0.0'});
        expect(rulesOf(id)?.waiting?.rules.single.value, 'example.com');
      });

      test('switched off during the update does not go', () async {
        final id = await allowed();
        answer = offering(tunnelExample);
        final wait = held = Completer<void>();
        final refreshing = subscriptions().refresh(id);
        await pumpEventQueue();

        await subscriptions().setSendsDeviceId(id, sends: false);
        wait.complete();
        await refreshing;

        expect(fetched, rulesUrl);
        expect(sent, isEmpty);
      });
    });

    test('a set arriving for a subscription removed meanwhile is not '
        'kept', () async {
      final id = await added();

      await container
          .read(providerRulesControllerProvider.notifier)
          .offer('$id-removed', parseProviderRuleSet(tunnelExample));

      expect(rulesOf('$id-removed'), isNull);
    });

    test('a refused set keeps its reason and never fails the '
        'subscription', () async {
      final id = await added();
      answer = offering('{"outbounds":[]}');

      final refreshed = await subscriptions().refresh(id);

      expect(refreshed, isA<Success<SubscriptionChanges?>>());
      expect(
        rulesOf(id)?.refusal?.reason,
        ProviderRulesRefusalReason.foreignFormat,
      );
      expect(rulesOf(id)?.waiting, isNull);
    });
  });
}
