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
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/data/net/https_fetch.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/subscription/provider_rules_repository.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/provider_geo_tables_providers.dart';
import 'package:verqis_client/features/servers/provider_rules_providers.dart';
import 'package:verqis_client/features/servers/server_removal_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/servers/subscription_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String _address = 'https://panel.example/sub/token';
const String _rulesAddress = 'https://panel.example/rules.json';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late Directory geoRoot;
  late InMemorySecureStore acceptedRules;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    geoRoot = Directory.systemTemp.createTempSync('server-removal');
    acceptedRules = InMemorySecureStore();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        secureStoreProvider.overrideWith((ref) async => InMemorySecureStore()),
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
          (ref) async => InMemorySecureStore(),
        ),
        localCopiesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trustedNetworksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        subscriptionFetchProvider.overrideWithValue((
          url,
          headers, {
          required limit,
          hostHeaders = const {},
        }) async {
          if (url.toString() == _rulesAddress) {
            return (
              body:
                  '{"version":1,"rules":[{"kind":"zone","value":"example.com",'
                  '"direction":"bypass"}]}',
              headers: const <String, String>{},
              failure: null,
            );
          }
          return (
            body:
                'trojan://a@nl.example.org:443?security=tls#A\n'
                'trojan://b@nl.example.org:443?security=tls#B',
            headers: const {
              'profile-title': 'Provider',
              'verqis-rules': _rulesAddress,
            },
            failure: null,
          );
        }),
        providerGeoTablesStoreProvider.overrideWithValue(
          ProviderGeoTablesStore(() async => geoRoot),
        ),
        providerTableFetchProvider.overrideWithValue(
          (url, kind) async => (
            bytes: null,
            headers: const <String, String>{},
            failure: HttpsFetchFailure.unreachable,
          ),
        ),
        serviceGeoTablesProvider.overrideWithValue(null),
        // A refused stop waits this long for a report that never comes.
        disconnectTimeoutProvider.overrideWithValue(
          const Duration(milliseconds: 200),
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

  ServersState state() =>
      container.read(serversControllerProvider).requireValue;

  ServerRemoval removal() => container.read(serverRemovalProvider.notifier);

  ProviderRulesState? rulesOf(String id) =>
      container.read(providerRulesControllerProvider).value?[id];

  ConnectionStatus status() =>
      container.read(connectionStateControllerProvider);

  /// A subscription whose rule set is accepted, beside a server of its own.
  Future<String> subscribed() async {
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(id: 'own', json: amneziaServerJson()),
          activate: false,
        );
    final id = switch (await container
        .read(subscriptionsControllerProvider.notifier)
        .add(_address)) {
      Success(:final value) => value,
      Failure(:final failure) => fail('not added: $failure'),
    };
    final rules = container.read(providerRulesControllerProvider.notifier);
    await rules.accept(id, rulesOf(id)?.waiting ?? fail('no set waits'));
    expect(rulesOf(id)?.accepted, isNotNull);
    return id;
  }

  Future<void> sessionOn(String serverId) async {
    channel.emitStatus(
      ConnectionStatus.connected,
      session: RunningSession(serverId: serverId),
    );
    await pumpEventQueue();
  }

  group('deleting a subscription', () {
    test('takes down a session on one of its servers before they go, and '
        'leaves it down', () async {
      final id = await subscribed();
      final going = state().catalog.groupWithId(id)!.serverIds.toSet();
      await sessionOn(going.last);

      final deleting = removal().deleteGroup(id, withServers: true);
      await pumpEventQueue();
      expect(channel.stopCalls, 1);
      expect(state().catalog.groupWithId(id), isNotNull);

      channel.emitStatus(ConnectionStatus.disconnected);
      final removed = await deleting;
      await pumpEventQueue();

      expect(removed, isA<Success<Removal<RemovedGroup?>>>());
      expect(state().catalog.groupWithId(id), isNull);
      expect(state().servers.map((server) => server.id), ['own']);
      expect(status(), ConnectionStatus.disconnected);
      expect(channel.startedWith, isEmpty);
      expect(channel.serversForgotten, [going]);
    });

    test('leaves a session on another server running', () async {
      final id = await subscribed();
      await sessionOn('own');

      final removed = await removal().deleteGroup(id, withServers: true);
      await pumpEventQueue();

      expect(removed, isA<Success<Removal<RemovedGroup?>>>());
      expect(state().catalog.groupWithId(id), isNull);
      expect(channel.stopCalls, 0);
      expect(status(), ConnectionStatus.connected);
    });

    test('is refused while the session on it does not stop', () async {
      final id = await subscribed();
      await sessionOn(state().catalog.groupWithId(id)!.serverIds.first);
      channel.stopFailure = const TunnelFailure(
        TunnelFailureReason.serviceUnavailable,
      );

      final removed = await removal().deleteGroup(id, withServers: true);

      expect(removed, isA<Failure<Removal<RemovedGroup?>>>());
      expect(state().catalog.groupWithId(id), isNotNull);
      expect(rulesOf(id)?.accepted, isNotNull);
    });

    test('takes its rule set along, and the undo brings it back', () async {
      final id = await subscribed();

      final removed = switch (await removal().deleteGroup(
        id,
        withServers: true,
      )) {
        Success(value: (:final RemovedGroup taken, :final ruleSets)) => (
          taken: taken,
          ruleSets: ruleSets,
        ),
        _ => fail('nothing was deleted'),
      };
      expect(rulesOf(id), isNull);
      expect(switch (await acceptedRules.load()) {
        Success(
          value: {ProviderRulesKeys.accepted: final Map<String, Object?> sets},
        ) =>
          sets.keys,
        _ => fail('the accepted sets were not read'),
      }, isEmpty);

      await removal().putGroupBack(removed);

      expect(state().catalog.groupWithId(id), isNotNull);
      expect(rulesOf(id)?.accepted?.rules.single.value, 'example.com');
      expect(state().snapshot.ownersWithSetOn, contains(id));
    });
  });
}
