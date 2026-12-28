import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/traffic/traffic_selector.dart';
import 'package:verqis_client/features/traffic/rule_list_providers.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/data/traffic/rule_list_index.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/config/xray_routing.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/logging/app_logger.dart';
import 'package:verqis_client/core/poll.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/port_range_codec.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/network/trusted_networks_repository.dart';
import 'package:verqis_client/data/settings/proxy_repository.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/subscription/provider_rules_repository.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/data/tunnel/tunnel_config_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/connection/dual_path_mode.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/server/local_session.dart';
import 'package:verqis_client/domain/server/obfuscation_handover.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_repository.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/features/home/connection_providers.dart';

import '../../data/traffic/fake_split_driver.dart';

import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:verqis_client/data/traffic/rule_translation.dart';
import 'package:verqis_client/data/traffic/traffic_repository.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/traffic/split_driver_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/features/home/live_reconfigure_providers.dart';
import 'package:verqis_client/features/home/server_switch_providers.dart';
import 'package:verqis_client/features/servers/provider_geo_tables_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/proxy_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/settings/widget_look_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/session_terms_codec.dart';
import 'package:verqis_client/domain/connection/session_terms.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/storage/held_store.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final class _SystemChannel extends SystemChannelDefaults {
  bool localNetwork = true;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> localNetworkGranted() async => localNetwork;

  bool widget = false;

  @override
  Future<bool> widgetPlaced() async => widget;
}

final class _Measured extends ServerLivenessController {
  void answered(
    ConnectionVariant variant,
    Duration roundTrip, {
    Duration ago = Duration.zero,
  }) => state = state.copyWith(
    results: {...state.results, variant.encode(): ProbeAnswered(roundTrip)},
    measuredAt: {
      ...state.measuredAt,
      variant.encode(): DateTime.now().subtract(ago),
    },
  );
}

typedef _Handing = ({List<Object?> asked, Completer<void>? held});

final class _HeldTables extends ProviderGeoTablesController {
  _HeldTables(this._handing);

  final _Handing Function() _handing;

  @override
  Future<void> handOver(Map<String, Object?> config) async {
    final (:asked, :held) = _handing();
    asked.add(config[ConfigKeys.sessionServerId]);
    await held?.future;
  }
}

void main() {
  // The statistics controller watches the app lifecycle, which needs a binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late InMemorySecureStore policies;
  late SecureStore networks;
  late SecureStore proxies;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late List<Override> overrides;
  late _SystemChannel system;

  /// Stands for the handshake race, which needs a live server.
  var chooseEndpoint = (Map<String, Object?> config) => config;

  setUp(() async {
    chooseEndpoint = (config) => config;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    policies = InMemorySecureStore();
    networks = InMemorySecureStore();
    proxies = InMemorySecureStore();
    system = _SystemChannel();
    overrides = [
      sharedPreferencesProvider.overrideWithValue(preferences),
      tunnelChannelProvider.overrideWithValue(channel),
      systemChannelProvider.overrideWithValue(system),
      secureStoreProvider.overrideWith((ref) async => store),
      settingsProfilesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      listChecksStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      trafficPolicyStoreProvider.overrideWith((ref) async => policies),
      iconImagesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      savedAwgSetsStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      savedXraySetsStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      providerRulesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      receivedProviderRulesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      localCopiesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      trustedNetworksStoreProvider.overrideWith((ref) async => networks),
      proxyProfileStoreProvider.overrideWith((ref) async => proxies),
      endpointChooserProvider.overrideWithValue(
        (config) async => chooseEndpoint(config),
      ),
      // Long enough that the counters of a test are in before it runs out.
      serverSwitchWindowProvider.overrideWithValue(
        const Duration(milliseconds: 400),
      ),
      // A test reports the stop itself, and 20 ms ran out first on a CI runner.
      disconnectTimeoutProvider.overrideWithValue(const Duration(seconds: 2)),
    ];
    container = ProviderContainer(
      overrides: [
        ...overrides,
        splitDriverProvider.overrideWithValue(FakeSplitDriver()),
      ],
    );
    container.read(connectionStateControllerProvider);
    container.read(tunnelStatisticsControllerProvider);
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  ConnectionStatus status() =>
      container.read(connectionStateControllerProvider);

  _Measured measured() =>
      switch (container.read(serverLivenessControllerProvider.notifier)) {
        final _Measured controller => controller,
        _ => fail('the answers are not overridden'),
      };

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  /// A device reports the ladder one state at a time, never straight to `hidden`.
  Future<void> setLifecycleStates(List<AppLifecycleState> states) async {
    for (final state in states) {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'flutter/lifecycle',
            const StringCodec().encodeMessage(state.toString()),
            (_) {},
          );
    }
  }

  Future<void> leaveScreen() => setLifecycleStates(<AppLifecycleState>[
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
  ]);

  Future<void> returnToScreen() => setLifecycleStates(<AppLifecycleState>[
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]);

  Future<Map<String, Object?>> useConfig({
    String id = 'a',
    String name = 'Test server',
    String host = '203.0.113.10',
  }) async {
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: id,
            json: amneziaServerJson(name: name, host: host),
          ),
        );
    return switch (container.read(activeTunnelConfigProvider)) {
      Success(:final value) => value,
      _ => fail('the active server produced no tunnel config'),
    };
  }

  /// What the platform says of a session raised with [config] to a window
  /// opened over it.
  Future<void> reportStanding(Map<String, Object?> config) async {
    final serverId = readString(config, ConfigKeys.sessionServerId);
    channel.emitStatus(
      ConnectionStatus.connected,
      session: RunningSession(
        serverId: serverId,
        container: readString(config, ConfigKeys.sessionContainer),
        terms: decodeSessionTerms(
          config[ConfigKeys.sessionTerms],
          serverId: serverId,
        ),
      ),
      configDigest: readString(config, ConfigKeys.sessionConfigDigest),
    );
    for (var turn = 0; turn < 3; turn++) {
      await settle();
    }
  }

  void listenForEdits() {
    channel.reconfigureAnswer = true;
    container.listen(liveReconfigureProvider, (_, _) {});
    container.listen(unsentConfigDigestProvider, (_, _) {});
  }

  group('the circle of servers', () {
    Future<Object?> circleWith({required bool widget}) async {
      system.widget = widget;
      container.dispose();
      container = ProviderContainer(
        overrides: [
          ...overrides,
          splitDriverProvider.overrideWithValue(FakeSplitDriver()),
          onDesktopHostProvider.overrideWith((ref) => false),
        ],
      );
      await container.read(widgetPlacedProvider.future);
      await useConfig(id: 'b', name: 'Second', host: '203.0.113.11');
      final config = await useConfig();
      return config[ConfigKeys.serverCircle];
    }

    test('stays out of the config while nothing steps through it', () async {
      expect(await circleWith(widget: false), isNull);
    });

    test('goes into the config for a widget on the home screen, the '
        'notification\'s button off', () async {
      expect(await circleWith(widget: true), hasLength(2));
    });

    test('carries the very config a network was given, built once', () async {
      await circleWith(widget: true);
      await container.read(networkServersControllerProvider.future);
      await container
          .read(networkServersControllerProvider.notifier)
          .choose(NetworkTransport.wifi, serverId: 'b');

      final config = switch (container.read(activeTunnelConfigProvider)) {
        Success(:final value) => value,
        _ => fail('the active server produced no tunnel config'),
      };
      final ofNetwork = switch (config[ConfigKeys.networkServers]) {
        [{'config': final Object config}] => config,
        final other => fail('not one server of a network: $other'),
      };
      final ofCircle = switch (config[ConfigKeys.serverCircle]) {
        [{'config': final Object config}, _] => config,
        final other => fail('not a circle of two: $other'),
      };
      expect(ofCircle, same(ofNetwork));
    });
  });

  group('connection state', () {
    test('starts the tunnel with the config of the active server', () async {
      final config = await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();

      expect(channel.startedWith, [config]);
      expect(status(), ConnectionStatus.connecting);
    });

    test('a start before the split driver answered waits for it', () async {
      const program = r'C:\Program Files\Browser\browser.exe';
      final driver = FakeSplitDriver(installed: true)..held = Completer<void>();
      container.dispose();
      container = ProviderContainer(
        overrides: [
          ...overrides,
          splitDriverProvider.overrideWithValue(driver),
          onDesktopHostProvider.overrideWith((ref) => true),
          standardTrafficPolicyProvider.overrideWith(
            (ref) => TrafficPolicy(
              appsEnabled: true,
              appsMode: AppsMode.onlyListed,
              appPaths: [program],
            ),
          ),
        ],
      );
      await useConfig();

      final started = container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      await settle();
      driver.held?.complete();
      await started;

      expect(channel.startedWith.single[SplitTunnelKeys.apps], [program]);
    });

    group('while the provider rule sets are still being read', () {
      late Completer<void> rules;

      setUp(() {
        rules = Completer<void>();
        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides,
            splitDriverProvider.overrideWithValue(FakeSplitDriver()),
            providerRulesRepositoryProvider.overrideWith((ref) async {
              await rules.future;
              return ProviderRulesRepository(
                accepted: InMemorySecureStore(),
                received: InMemorySecureStore(),
              );
            }),
          ],
        );
      });

      test('a server whose set is on waits for them', () async {
        await useConfig();
        await container
            .read(serversControllerProvider.notifier)
            .change(
              (stored) =>
                  stored.withOwnersWithSetOn({const ServerRuleSet('a').key}),
            );

        final started = container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        await settle();
        expect(channel.startedWith, isEmpty);
        expect(status(), ConnectionStatus.connecting);

        rules.complete();
        await started;
        expect(channel.startedWith, hasLength(1));
      });

      test('any other server does not wait', () async {
        await useConfig();

        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();

        expect(channel.startedWith, hasLength(1));
      });

      test('a session already up on a server whose set is on is sent '
          'nothing', () async {
        await useConfig();
        await container
            .read(serversControllerProvider.notifier)
            .change(
              (stored) =>
                  stored.withOwnersWithSetOn({const ServerRuleSet('a').key}),
            );
        channel.reconfigureAnswer = true;
        container.listen(liveReconfigureProvider, (_, _) {});
        container.listen(unsentConfigDigestProvider, (_, _) {});

        channel.emitStatus(
          ConnectionStatus.connected,
          configDigest: 'raised under the sets',
        );
        await settle();

        expect(container.read(tunnelConfigDriftProvider), isFalse);
        expect(channel.reconfiguredWith, isEmpty);
      });
    });

    group('after the provider rule sets could not be read', () {
      late InMemorySecureStore accepted;

      setUp(() {
        accepted = InMemorySecureStore(
          loadFailure: const StorageFailure(StorageFailureReason.unreadable),
        );
        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides,
            splitDriverProvider.overrideWithValue(FakeSplitDriver()),
            providerRulesRepositoryProvider.overrideWith(
              (ref) async => ProviderRulesRepository(
                accepted: accepted,
                received: InMemorySecureStore(),
              ),
            ),
          ],
        );
      });

      test('a connect to a server whose set is on reads them again', () async {
        await useConfig();
        await container
            .read(serversControllerProvider.notifier)
            .change(
              (stored) =>
                  stored.withOwnersWithSetOn({const ServerRuleSet('a').key}),
            );
        final connection = container.read(
          connectionStateControllerProvider.notifier,
        );

        await connection.connect();
        expect(channel.startedWith, isEmpty);
        expect(
          container.read(tunnelFailureControllerProvider),
          const ConfigFailure(
            ConfigFailureReason.providerRulesUnreadable,
            detail: 'a',
          ),
        );

        accepted.loadFailure = null;
        await connection.connect();
        expect(channel.startedWith, hasLength(1));
      });
    });

    test('a policy still being read holds a start and an edit back', () async {
      final policies = InMemorySecureStore();
      await TrafficRepository(policies)
          .save(TrafficPolicy(primaryDns: '9.9.9.9'));
      final opened = Completer<void>();
      container.dispose();
      container = ProviderContainer(
        overrides: [
          ...overrides,
          splitDriverProvider.overrideWithValue(FakeSplitDriver()),
          trafficRepositoryProvider.overrideWith(
            (ref) async => TrafficRepository(
              HeldStore(policies, holds: StoreOperation.load)
                ..held = opened.future,
            ),
          ),
        ],
      );
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson()
                ..remove('dns1')
                ..remove('dns2'),
            ),
          );
      final connection = container.read(
        connectionStateControllerProvider.notifier,
      );
      container.listen(liveReconfigureProvider, (_, _) {});
      container.listen(unsentConfigDigestProvider, (_, _) {});
      channel.emitStatus(
        ConnectionStatus.connected,
        configDigest: 'raised under the policy',
      );
      await settle();
      await settle();
      expect(channel.reconfiguredWith, isEmpty);
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();

      final started = connection.connect();
      await settle();
      expect(channel.startedWith, isEmpty);

      opened.complete();
      await started;
      expect(channel.startedWith.single[ConfigKeys.dns1], '9.9.9.9');
    });

    test('a policy that did not read refuses a start, and the next connect '
        'reads it again', () async {
      final policies = InMemorySecureStore();
      await TrafficRepository(policies)
          .save(TrafficPolicy(primaryDns: '9.9.9.9'));
      policies.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );
      container.dispose();
      container = ProviderContainer(
        overrides: [
          ...overrides,
          splitDriverProvider.overrideWithValue(FakeSplitDriver()),
          trafficRepositoryProvider.overrideWith(
            (ref) async => TrafficRepository(policies),
          ),
        ],
      );
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson()
                ..remove('dns1')
                ..remove('dns2'),
            ),
          );
      final connection = container.read(
        connectionStateControllerProvider.notifier,
      );

      await connection.connect();
      expect(channel.startedWith, isEmpty);
      expect(
        container.read(tunnelFailureControllerProvider),
        const StorageFailure(StorageFailureReason.unreadable),
      );

      policies.loadFailure = null;
      await connection.connect();
      expect(channel.startedWith.single[ConfigKeys.dns1], '9.9.9.9');
    });

    group('a setting the session is built from', () {
      const profile = ProxyProfile(
        mode: ProxyMode.loopback,
        port: 18080,
        user: 'user',
        password: 'password',
      );
      late Completer<void> read;

      setUp(() async {
        // Watched, as the screen watches it: an unwatched provider hears late.
        container.listen(connectionStateControllerProvider, (_, _) {});
        read = Completer<void>();
        final stored = InMemorySecureStore();
        await ProxyRepository(stored).save(profile);
        proxies = HeldStore(stored, holds: StoreOperation.load)
          ..held = read.future;
        await useConfig();
      });

      Future<void> connect() =>
          container.read(connectionStateControllerProvider.notifier).connect();

      test('is waited for by a start', () async {
        final started = connect();
        await settle();
        await settle();
        expect(channel.startedWith, isEmpty);
        expect(status(), ConnectionStatus.connecting);

        read.complete();
        await started;

        expect(
          readObject(channel.startedWith.single, ConfigKeys.proxy),
          containsPair('port', 18080),
        );
      });

      test('raises nothing once read after a disconnect', () async {
        final started = connect();
        await settle();
        await container
            .read(connectionStateControllerProvider.notifier)
            .disconnect();

        read.complete();
        await started;

        expect(channel.startedWith, isEmpty);
      });

      test('does not hold a start once it could not be read', () async {
        proxies = InMemorySecureStore()
          ..loadFailure = const StorageFailure(StorageFailureReason.unreadable);
        networks = InMemorySecureStore()
          ..loadFailure = const StorageFailure(StorageFailureReason.unreadable);
        container.invalidate(proxyProfileStoreProvider);

        await connect();

        expect(channel.startedWith.single[ConfigKeys.proxy], isNull);
      });
    });

    test('a start waits for the servers of networks to be read', () async {
      final read = Completer<void>();
      final stored = InMemorySecureStore();
      await TrustedNetworksRepository(stored).change(
        (rules) => (
          trusted: rules.trusted,
          servers: const [
            NetworkServerRule(
              transport: NetworkTransport.cellular,
              serverId: 'b',
            ),
          ],
        ),
      );
      networks = HeldStore(stored, holds: StoreOperation.load)
        ..held = read.future;
      await useConfig(id: 'b');
      await useConfig();
      final started = container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      await settle();
      await settle();
      expect(channel.startedWith, isEmpty);

      read.complete();
      await started;

      expect(channel.startedWith.single[ConfigKeys.networkServers], isNotEmpty);
    });

    group('with the profiles on and their store slow', () {
      late Completer<void> opened;
      late InMemorySecureStore profiles;

      setUp(() async {
        opened = Completer<void>();
        profiles = InMemorySecureStore();
        final own = SettingsProfile.named('Work')
            .copyWith(dns: const SessionDns(primaryDns: '9.9.9.9'));
        await SettingsProfilesRepository(
          profiles,
        ).update((stored) => stored.withProfile(own).withServer('a', own.id));
        await preferences.setBool(profilesEnabledKey, true);
        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides,
            splitDriverProvider.overrideWithValue(FakeSplitDriver()),
            settingsProfilesRepositoryProvider.overrideWith(
              (ref) async => SettingsProfilesRepository(
                HeldStore(profiles, holds: StoreOperation.load)
                  ..held = opened.future,
              ),
            ),
          ],
        );
        await container
            .read(serversControllerProvider.notifier)
            .add(
              decodeServer(
                id: 'a',
                json: amneziaServerJson()
                  ..remove('dns1')
                  ..remove('dns2'),
              ),
            );
        await container.read(trafficPolicyControllerProvider.future);
      });

      ConnectionStateController connection() =>
          container.read(connectionStateControllerProvider.notifier);

      test("a start waits for the server's own settings", () async {
        final started = connection().connect();
        await settle();
        expect(channel.startedWith, isEmpty);
        expect(status(), ConnectionStatus.connecting);

        opened.complete();
        await started;

        expect(channel.startedWith.single[ConfigKeys.dns1], '9.9.9.9');
      });

      test('a disconnect meanwhile raises nothing', () async {
        final started = connection().connect();
        await settle();
        await connection().disconnect();

        opened.complete();
        await started;

        expect(channel.startedWith, isEmpty);
      });

      test('a connect after a failed reading reads them again', () async {
        profiles.loadFailure = const StorageFailure(
          StorageFailureReason.unreadable,
        );
        opened.complete();

        await connection().connect();
        expect(channel.startedWith, isEmpty);
        expect(
          container.read(tunnelFailureControllerProvider),
          const StorageFailure(StorageFailureReason.unreadable),
        );

        profiles.loadFailure = null;
        await connection().connect();
        expect(channel.startedWith.single[ConfigKeys.dns1], '9.9.9.9');
      });

      test('with the profiles off a start waits for nothing', () async {
        await container
            .read(profilesEnabledControllerProvider.notifier)
            .set(enabled: false);

        await connection().connect();

        expect(channel.startedWith, hasLength(1));
      });

      test(
        'a session already up is sent nothing until they are read',
        () async {
          channel.reconfigureAnswer = true;
          container.listen(liveReconfigureProvider, (_, _) {});
          container.listen(unsentConfigDigestProvider, (_, _) {});
          container.read(connectionStateControllerProvider);

          channel.emitStatus(
            ConnectionStatus.connected,
            configDigest: 'raised under the profile',
          );
          await settle();
          expect(container.read(tunnelConfigDriftProvider), isFalse);
          expect(channel.reconfiguredWith, isEmpty);

          opened.complete();
          await settle();
          await settle();

          expect(channel.reconfiguredWith.single[ConfigKeys.dns1], '9.9.9.9');
        },
      );
    });

    test(
      "another server is not raised under the chosen one's profile",
      () async {
        final own = SettingsProfile.named('Work')
            .copyWith(dns: const SessionDns(primaryDns: '9.9.9.9'));
        await preferences.setBool(profilesEnabledKey, true);
        await container.read(settingsProfilesControllerProvider.future);
        await SettingsProfilesRepository(
          await container.read(settingsProfilesStoreProvider.future),
        ).update((stored) => stored.withProfile(own).withServer('a', own.id));
        container
          ..invalidate(profilesEnabledControllerProvider)
          ..invalidate(settingsProfilesControllerProvider);
        for (final id in ['a', 'b']) {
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
        await container.read(serversControllerProvider.notifier).activate('a');
        await container.read(trafficPolicyControllerProvider.future);
        await container.read(settingsProfilesControllerProvider.future);

        String? resolverOf(String id) =>
            switch (container.read(networkBaseConfigProvider(id))) {
              Success(:final value) => value[ConfigKeys.dns1] as String?,
              _ => null,
            };
        expect(resolverOf('a'), '9.9.9.9');
        expect(resolverOf('b'), isNot('9.9.9.9'));
      },
    );

    test('a window opened over a session keeps the profile of the server '
        'its chain set out from', () async {
      final profiles = InMemorySecureStore();
      final onA = SettingsProfile.named('A')
          .copyWith(dns: const SessionDns(primaryDns: '9.9.9.10'));
      final onB = SettingsProfile.named('B')
          .copyWith(dns: const SessionDns(primaryDns: '9.9.9.20'));
      await SettingsProfilesRepository(profiles).update(
        (stored) => stored
            .withProfile(onA)
            .withProfile(onB)
            .withServer('a', onA.id)
            .withServer('b', onB.id),
      );
      await preferences.setBool(profilesEnabledKey, true);
      Future<void> open() async {
        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides,
            splitDriverProvider.overrideWithValue(FakeSplitDriver()),
            settingsProfilesRepositoryProvider.overrideWith(
              (ref) async => SettingsProfilesRepository(profiles),
            ),
          ],
        );
        container.read(connectionStateControllerProvider);
        await container.read(serversControllerProvider.future);
        await container.read(trafficPolicyControllerProvider.future);
        await container.read(settingsProfilesControllerProvider.future);
      }

      await open();
      for (final id in ['a', 'b']) {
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
      await container.read(serversControllerProvider.notifier).activate('b');
      await container
          .read(connectionStateControllerProvider.notifier)
          .raise(
            const ConnectionVariant(
              serverId: 'b',
              containerName: 'amnezia-awg',
            ),
            terms: const SessionTerms(anchorServerId: 'a'),
          );
      final raised = channel.startedWith.single;
      expect(raised[ConfigKeys.dns1], '9.9.9.10');

      await open();
      listenForEdits();
      await reportStanding(raised);
      expect(channel.reconfiguredWith, isEmpty);

      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.bypass);
      await settle();
      await settle();
      expect(channel.reconfiguredWith.single[ConfigKeys.dns1], '9.9.9.10');
    });

    test('refuses to connect without a server', () async {
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();

      expect(channel.startedWith, isEmpty);
      expect(status(), ConnectionStatus.failed);
      expect(
        container.read(tunnelFailureControllerProvider),
        const ConfigFailure(ConfigFailureReason.missing),
      );
    });

    test('a server in the LAN is not raised without the permission', () async {
      system.localNetwork = false;
      await useConfig(host: '192.168.1.20');

      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();

      expect(channel.startedWith, isEmpty);
      expect(
        container.read(tunnelFailureControllerProvider),
        const TunnelFailure(TunnelFailureReason.localNetworkDenied),
      );
    });

    test('a server past the LAN needs no permission', () async {
      system.localNetwork = false;
      final config = await useConfig();

      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();

      expect(channel.startedWith, [config]);
    });

    test('a server the tunnel cannot raise fails by its own reason', () async {
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'x', json: openVpnServerJson()));

      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();

      expect(channel.startedWith, isEmpty);
      expect(
        container.read(tunnelFailureControllerProvider),
        const ConfigFailure(ConfigFailureReason.unsupportedProtocol),
      );
    });

    test('a start into a tunnel already up follows it', () async {
      await useConfig();
      channel.startFailure = const TunnelFailure(
        TunnelFailureReason.alreadyRunning,
      );
      final asked = channel.statusRequests;

      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();

      expect(channel.statusRequests, asked + 1);
      expect(status(), isNot(ConnectionStatus.failed));
      expect(container.read(runningTunnelConfigProvider), isNull);

      channel.emitStatus(ConnectionStatus.connected);
      await settle();
      expect(status(), ConnectionStatus.connected);
    });

    test('the state is known only once the platform has spoken', () async {
      var known = false;
      unawaited(
        container
            .read(connectionStateControllerProvider.notifier)
            .whenKnown()
            .then((_) => known = true),
      );
      await settle();
      expect(known, isFalse);

      channel.emitStatus(ConnectionStatus.connected);
      await settle();
      expect(known, isTrue);
    });

    test(
      'a platform that cannot be asked leaves nothing to wait for',
      () async {
        channel.statusFailure = const PlatformFailure(
          PlatformFailureReason.callFailed,
        );
        container.invalidate(connectionStateControllerProvider);

        await expectLater(
          container
              .read(connectionStateControllerProvider.notifier)
              .whenKnown()
              .timeout(const Duration(seconds: 5)),
          completes,
        );
      },
    );

    group('with an XRay session whose list holds a name with a resolver', () {
      final written = writeRuleList(names: const [], zones: ['corp.example']);

      Future<void> open(RuleListReader read) async {
        final group = RuleGroup.named(
          'Work',
          source: RuleSource(
            url: 'https://example.org/list.txt',
            direction: RuleDirection.tunnel,
            lists: [written.description],
          ),
        );
        await policies.save({
          PolicyKeys.policy: encodeTrafficPolicy(
            TrafficPolicy(
              rulesEnabled: true,
              defaultDirection: RuleDirection.bypass,
              groups: [group],
              rules: [
                TrafficRule(
                  kind: RuleKind.list,
                  value: written.description.digest,
                  direction: RuleDirection.tunnel,
                  groupId: group.id,
                  table: 'b' * 64,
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
        });
        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides,
            splitDriverProvider.overrideWithValue(FakeSplitDriver()),
            ruleListReaderProvider.overrideWithValue(read),
            providerGeoTablesControllerProvider.overrideWith(
              () => _HeldTables(() => (asked: [], held: null)),
            ),
          ],
        );
        container.listen(connectionStateControllerProvider, (_, _) {});
        await container
            .read(serversControllerProvider.notifier)
            .add(decodeServer(id: 'a', json: xrayIssuedServerJson()));
      }

      Object? resolverWay() {
        final data =
            channel.startedWith.single['xray_config_data']!
                as Map<String, Object?>;
        final document =
            jsonDecode(data['config']! as String) as Map<String, Object?>;
        return readObjectList(
          readObject(document, 'routing'),
          'rules',
        ).firstWhere(
          (rule) => '${rule['inboundTag']}'.contains(resolverTagPrefix),
        )['outboundTag'];
      }

      test('the start waits for the list and asks the way it says', () async {
        final reading = Completer<Uint8List?>();
        await open((_) => reading.future);

        final started = container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        await pumpEventQueue();
        expect(channel.startedWith, isEmpty);
        reading.complete(written.file);
        await started;

        expect(resolverWay(), XrayTags.proxy);
      });

      test(
        'a table installed while the list is read keeps no start waiting',
        () async {
          final reading = Completer<Uint8List?>();
          await open((_) => reading.future);

          final started = container
              .read(connectionStateControllerProvider.notifier)
              .connect();
          await pumpEventQueue();
          container.read(installedGeoTablesProvider.notifier).hold(null);
          await pumpEventQueue();
          reading.complete(written.file);
          await started;

          expect(resolverWay(), XrayTags.proxy);
        },
      );

      test('a list with no file holds no start back', () async {
        await open((_) async => null);

        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();

        expect(resolverWay(), XrayTags.direct);
      });
    });

    test('follows the platform status', () async {
      channel.emitStatus(ConnectionStatus.connecting);
      await settle();
      expect(status(), ConnectionStatus.connecting);

      channel.emitStatus(ConnectionStatus.connected);
      await settle();
      expect(status(), ConnectionStatus.connected);
    });

    test('a reconnect is told apart from a first connection', () async {
      channel.emitStatus(
        ConnectionStatus.connecting,
        stage: ConnectingStage.reconnecting,
      );
      await settle();
      expect(status(), ConnectionStatus.connecting);
      expect(
        container.read(connectingStageControllerProvider),
        ConnectingStage.reconnecting,
      );

      channel.emitStatus(ConnectionStatus.connected);
      await settle();
      expect(
        container.read(connectingStageControllerProvider),
        ConnectingStage.initial,
      );
    });

    test('a failure outlives the disconnected that follows it', () async {
      channel.emitFailure(const TunnelFailure(TunnelFailureReason.startFailed));
      await settle();
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();

      expect(status(), ConnectionStatus.failed);
      expect(
        container.read(tunnelFailureControllerProvider),
        const TunnelFailure(TunnelFailureReason.startFailed),
      );
    });

    test('the network the service stands on is heard over a failure', () async {
      const home = NetworkFingerprint(
        transport: NetworkTransport.wifi,
        subnet: '192.168.1.0/24',
      );
      const road = NetworkFingerprint(transport: NetworkTransport.cellular);
      ObservedNetwork on(NetworkFingerprint fingerprint) => (
        fingerprint: fingerprint,
        name: null,
        metered: false,
        routerMac: null,
      );
      NetworkFingerprint? heard() =>
          container.read(serviceNetworkControllerProvider)?.fingerprint;
      channel.emitStatus(ConnectionStatus.connecting, currentNetwork: on(home));
      await settle();
      channel.emitFailure(const TunnelFailure(TunnelFailureReason.startFailed));
      await settle();
      expect(heard(), home);

      for (final network in [on(road), null]) {
        channel.emitStatus(
          ConnectionStatus.disconnected,
          currentNetwork: network,
        );
        await settle();

        expect(heard(), network?.fingerprint);
        expect(status(), ConnectionStatus.failed);
        expect(
          container.read(tunnelFailureControllerProvider),
          const TunnelFailure(TunnelFailureReason.startFailed),
        );
      }
    });

    test('a tunnel beside it that went away is heard over a failure', () async {
      const warp = ForeignTunnel(name: 'CloudflareWARP');
      channel.emitStatus(
        ConnectionStatus.connecting,
        foreignTunnels: const [warp],
      );
      await settle();
      channel.emitFailure(const TunnelFailure(TunnelFailureReason.startFailed));
      await settle();
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();

      expect(status(), ConnectionStatus.failed);
      expect(container.read(foreignTunnelsControllerProvider), isEmpty);
    });

    test('a session of another server is named, of this one not', () async {
      await useConfig();
      const office = RunningSession(
        serverId: 'b',
        name: 'Office',
        protocol: VpnProtocol.xray,
      );

      channel.emitStatus(ConnectionStatus.connected, session: office);
      await settle();
      expect(container.read(foreignSessionProvider), office);

      // Another entrance of the same server is still this session.
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'a', container: 'amnezia-xray'),
      );
      await settle();
      expect(container.read(foreignSessionProvider), isNull);
    });

    test('the choice follows a session of another server it holds', () async {
      // Watched, as the screen watches it: an unwatched provider hears late.
      container.listen(connectionStateControllerProvider, (_, _) {});
      await useConfig();
      await useConfig(id: 'b', name: 'Second');
      await container.read(serversControllerProvider.notifier).activate('a');
      await settle();
      await settle();

      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'b', name: 'Second'),
      );
      await settle();
      await settle();

      expect(container.read(activeServerProvider)?.id, 'b');
      expect(container.read(foreignSessionProvider), isNull);
      expect(channel.startedWith, isEmpty);
      expect(channel.stopCalls, 0);
    });

    test('without a session named the choice follows what it raised', () async {
      // Watched, as the screen watches it: an unwatched provider hears late.
      container.listen(connectionStateControllerProvider, (_, _) {});
      await useConfig();
      await useConfig(id: 'b', name: 'Second');
      await container.read(serversControllerProvider.notifier).activate('a');
      container.read(runningTunnelConfigProvider.notifier).started({
        ConfigKeys.sessionServerId: 'b',
      });

      channel.emitStatus(ConnectionStatus.connected);
      await settle();
      await settle();

      expect(container.read(activeServerProvider)?.id, 'b');
      expect(channel.stopCalls, 0);
    });

    test(
      'a server chosen by hand is not pulled back by the old session',
      () async {
        // Watched, as the screen watches it: an unwatched provider hears late.
        container.listen(connectionStateControllerProvider, (_, _) {});
        await useConfig();
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: 'a'),
        );
        await settle();

        await useConfig(id: 'b', name: 'Second');
        await settle();
        // The service repeats the old session before its stop lands.
        channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: 'a'),
        );
        await settle();
        await settle();

        expect(container.read(activeServerProvider)?.id, 'b');
      },
    );

    test(
      'the old session repeated while the switch is asked does not pull back',
      () async {
        container.listen(connectionStateControllerProvider, (_, _) {});
        await useConfig();
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: 'a'),
        );
        await settle();
        final answer = channel.reconfigureHeld = Completer<bool>();

        await useConfig(id: 'b', name: 'Second');
        await settle();
        channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: 'a'),
        );
        await settle();
        answer.complete(false);
        await settle();
        await settle();

        expect(container.read(activeServerProvider)?.id, 'b');
      },
    );

    group('another server chosen while the switch to one is asked', () {
      late Completer<bool> answer;

      List<Object?> asked() => [
        for (final config in channel.reconfiguredWith)
          config[ConfigKeys.sessionServerId],
      ];

      List<Object?> raised() => [
        for (final config in channel.startedWith)
          config[ConfigKeys.sessionServerId],
      ];

      Future<void> choose(String id) async {
        await container.read(serversControllerProvider.notifier).activate(id);
        await settle();
      }

      Future<void> reportOn(String id) async {
        channel.emitStatus(
          ConnectionStatus.connected,
          session: RunningSession(serverId: id),
        );
        await settle();
        await settle();
      }

      setUp(() async {
        container.listen(connectionStateControllerProvider, (_, _) {});
        await useConfig();
        await useConfig(id: 'c', name: 'Third');
        await choose('a');
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        await reportOn('a');
        answer = channel.reconfigureHeld = Completer<bool>();
        await useConfig(id: 'b', name: 'Second');
        await settle();
        expect(asked(), ['b']);
        channel
          ..reconfigureHeld = null
          ..reconfigureAnswer = true;
      });

      test('the one left is returned to', () async {
        await choose('a');
        answer.complete(true);
        await settle();
        await reportOn('b');
        await reportOn('a');

        expect(asked(), ['b', 'a']);
        expect(container.read(activeServerProvider)?.id, 'a');
        expect(
          container.read(
            runningTunnelConfigProvider,
          )?[ConfigKeys.sessionServerId],
          'a',
        );
        expect(channel.stopCalls, 0);
      });

      test('the one left is kept where the other was refused', () async {
        await choose('a');
        answer.complete(false);
        await settle();
        await reportOn('a');

        expect(asked(), ['b']);
        expect(container.read(activeServerProvider)?.id, 'a');
        expect(channel.stopCalls, 0);
      });

      test('a third is moved to once the second is taken', () async {
        await choose('c');
        expect(asked(), ['b']);
        answer.complete(true);
        await settle();
        await reportOn('c');

        expect(asked(), ['b', 'c']);
        expect(container.read(activeServerProvider)?.id, 'c');
        expect(channel.stopCalls, 0);
      });

      test('a refused one is raised once', () async {
        channel.reconfigureAnswer = false;
        answer.complete(false);
        await settle();
        channel.emitStatus(ConnectionStatus.disconnected);
        await settle();
        await settle();
        channel.emitFailure(
          const TunnelFailure(TunnelFailureReason.startFailed),
        );
        await settle();
        await settle();

        expect(asked(), ['b']);
        expect(raised(), ['a', 'b']);
      });

      test('a stop ends it', () async {
        await choose('c');
        await container
            .read(connectionStateControllerProvider.notifier)
            .disconnect();
        answer.complete(false);
        await settle();
        channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
        await settle();
        await settle();

        expect(asked(), ['b']);
        expect(raised(), ['a']);
      });

      test('a pause ends it', () async {
        channel.emitStatus(
          ConnectionStatus.disconnected,
          stopAsked: true,
          pauseLeft: const Duration(minutes: 5),
        );
        await settle();
        answer.complete(false);
        await settle();
        await settle();

        expect(asked(), ['b']);
        expect(raised(), ['a']);
      });
    });

    group('from the session without a server', () {
      setUp(() async {
        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides,
            splitDriverProvider.overrideWithValue(FakeSplitDriver()),
            localSessionSupportedProvider.overrideWithValue(true),
          ],
        );
        container.listen(connectionStateControllerProvider, (_, _) {});
        await useConfig();
      });

      test('a server chosen is raised', () async {
        final servers = container.read(serversControllerProvider.notifier);
        await servers.activate(localSessionId);
        await settle();
        channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: localSessionId),
        );
        await settle();

        await servers.activate('a');
        await settle();
        await settle();
        channel.emitStatus(ConnectionStatus.disconnected);
        await settle();
        await settle();

        expect(channel.startedWith.map((config) => config['sessionServerId']), [
          'a',
        ]);
      });
    });

    group('an edit whose files are still handed over', () {
      late List<Object?> handed;
      Completer<void>? held;

      Future<void> connectOnFirst() async {
        handed = [];
        held = null;
        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides,
            splitDriverProvider.overrideWithValue(FakeSplitDriver()),
            providerGeoTablesControllerProvider.overrideWith(
              () => _HeldTables(() => (asked: handed, held: held)),
            ),
          ],
        );
        container
          ..listen(connectionStateControllerProvider, (_, _) {})
          ..listen(liveReconfigureProvider, (_, _) {})
          ..listen(unsentConfigDigestProvider, (_, _) {});
        await useConfig();
        await useConfig(id: 'b', name: 'Second');
        await container.read(serversControllerProvider.notifier).activate('a');
        await settle();
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: 'a'),
        );
        await settle();
        channel.reconfigureAnswer = true;
      }

      test('does not take the session back from the next server', () async {
        await connectOnFirst();
        final handing = held = Completer<void>();
        handed.clear();
        await container
            .read(localNetworkControllerProvider.notifier)
            .set(enabled: true);
        await settle();
        await settle();
        expect(handed, ['a']);

        await container.read(serversControllerProvider.notifier).activate('b');
        await settle();
        channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: 'b'),
        );
        await settle();
        handing.complete();
        await settle();
        await settle();

        expect(
          channel.reconfiguredWith.map((config) => config['sessionServerId']),
          everyElement('b'),
        );
        expect(
          container.read(runningTunnelConfigProvider)?['sessionServerId'],
          'b',
        );
        expect(container.read(liveReconfigureProvider), isNull);
      });
    });

    test('the session being left is not named while it moves', () async {
      container.listen(connectionStateControllerProvider, (_, _) {});
      await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'a', name: 'First'),
      );
      await settle();
      final answer = channel.reconfigureHeld = Completer<bool>();

      await useConfig(id: 'b', name: 'Second');
      await settle();
      expect(container.read(foreignSessionProvider), isNull);

      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'b', name: 'Second'),
      );
      answer.complete(true);
      await settle();
      await settle();

      expect(container.read(activeServerProvider)?.id, 'b');
      expect(container.read(foreignSessionProvider), isNull);
    });

    test('a session raised past every window belongs to none', () async {
      await useConfig();
      const raised = RunningSession(protocol: VpnProtocol.xray);

      channel.emitStatus(ConnectionStatus.connected, session: raised);
      await settle();

      expect(container.read(foreignSessionProvider), raised);
    });

    test('a session going down is no longer named', () async {
      await useConfig();
      const office = RunningSession(serverId: 'b', name: 'Office');
      channel.emitStatus(ConnectionStatus.connected, session: office);
      await settle();

      channel.emitStatus(ConnectionStatus.disconnecting, session: office);
      await settle();

      expect(container.read(foreignSessionProvider), isNull);
    });

    test(
      'a server unanswered over no network is the network failing',
      () async {
        channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.unvalidated,
        );
        await settle();
        channel.emitFailure(
          const TunnelFailure(TunnelFailureReason.handshakeTimeout),
        );
        await settle();
        channel.emitStatus(
          ConnectionStatus.disconnected,
          network: NetworkReachability.validated,
        );
        await settle();

        expect(
          container.read(tunnelFailureControllerProvider),
          const TunnelFailure(TunnelFailureReason.noInternet),
        );
      },
    );

    test(
      'a server name found nowhere over no network is the network failing',
      () async {
        channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.unvalidated,
        );
        await settle();
        channel.emitFailure(
          const TunnelFailure(TunnelFailureReason.serverUnresolved),
        );
        await settle();

        expect(
          container.read(tunnelFailureControllerProvider),
          const TunnelFailure(TunnelFailureReason.noInternet),
        );
      },
    );

    test('a server unanswered behind a captive portal is the portal', () async {
      channel.emitStatus(
        ConnectionStatus.connecting,
        network: NetworkReachability.portal,
      );
      await settle();
      channel.emitFailure(
        const TunnelFailure(TunnelFailureReason.handshakeTimeout),
      );
      await settle();

      expect(
        container.read(tunnelFailureControllerProvider),
        const TunnelFailure(TunnelFailureReason.captivePortal),
      );
    });

    test(
      'a server unanswered over a network that answers is the server',
      () async {
        channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.validated,
        );
        await settle();
        channel.emitFailure(
          const TunnelFailure(TunnelFailureReason.handshakeTimeout),
        );
        await settle();

        expect(
          container.read(tunnelFailureControllerProvider),
          const TunnelFailure(TunnelFailureReason.handshakeTimeout),
        );
      },
    );

    test(
      'a failure of the tunnel reaches the log at the level of its kind',
      () async {
        AppLogger.clearRecent();
        addTearDown(AppLogger.clearRecent);

        channel.emitFailure(
          const TunnelFailure(TunnelFailureReason.engineStopped),
        );
        await settle();

        expect(
          AppLogger.unexpected.single.failure,
          'TunnelFailure.engineStopped',
        );

        channel.emitFailure(
          const TunnelFailure(TunnelFailureReason.permissionDenied),
        );
        await settle();

        expect(
          AppLogger.unexpected,
          hasLength(1),
          reason: 'a permission that was refused is the world saying no',
        );
      },
    );

    test('a new attempt clears the failure', () async {
      channel.emitFailure(const TunnelFailure(TunnelFailureReason.startFailed));
      await settle();

      await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();

      expect(status(), ConnectionStatus.connecting);
      expect(container.read(tunnelFailureControllerProvider), isNull);
    });

    test('a raise on one way in clears the failure as well', () async {
      channel.emitFailure(const TunnelFailure(TunnelFailureReason.startFailed));
      await settle();

      await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .raise(
            const ConnectionVariant(
              serverId: 'a',
              containerName: 'amnezia-awg',
            ),
          );

      expect(status(), ConnectionStatus.connecting);
      expect(container.read(tunnelFailureControllerProvider), isNull);
    });

    test('a rejected start becomes a domain failure', () async {
      channel.startFailure = const TunnelFailure(
        TunnelFailureReason.permissionDenied,
      );
      await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();

      expect(status(), ConnectionStatus.failed);
      expect(
        container.read(tunnelFailureControllerProvider),
        const TunnelFailure(TunnelFailureReason.permissionDenied),
      );
    });

    test(
      'a second tap while connecting stops instead of starting again',
      () async {
        await useConfig();
        final controller = container.read(
          connectionStateControllerProvider.notifier,
        );
        await controller.toggle();
        await controller.toggle();

        expect(channel.startedWith, hasLength(1));
        expect(channel.stopCalls, 1);
        expect(status(), ConnectionStatus.disconnecting);
      },
    );

    test('switching the active server raises the tunnel again', () async {
      await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();

      final second = await useConfig(id: 'b', name: 'Second');
      await settle();
      expect(channel.stopCalls, 1);
      expect(channel.switchingStops, 1);

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();
      await settle();

      expect(channel.startedWith.last, second);
      expect(status(), ConnectionStatus.connecting);
    });

    test('a server the session takes while up is not raised again', () async {
      await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();
      channel.reconfigureAnswer = true;

      final second = await useConfig(id: 'b', name: 'Second');
      await settle();
      await settle();

      expect(channel.stopCalls, 0);
      expect(channel.reconfiguredWith.last, second);
      expect(
        container.read(runningTunnelConfigProvider)?['sessionServerId'],
        'b',
      );
      expect(status(), ConnectionStatus.connected);
    });

    test('every edit the console stores reaches a session it raised', () async {
      final console = ProviderContainer(
        overrides: [
          ...overrides,
          splitDriverProvider.overrideWithValue(FakeSplitDriver()),
        ],
      );
      addTearDown(console.dispose);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      await container.read(trafficPolicyControllerProvider.future);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setRulesEnabled(enabled: true);
      container
        ..listen(liveReconfigureProvider, (_, _) {})
        ..listen(unsentConfigDigestProvider, (_, _) {})
        ..read(connectionStateControllerProvider);
      channel.reconfigureAnswer = true;

      void said(String? digest) => channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'a', container: 'amnezia-awg'),
        configDigest: digest,
      );
      String? digestNow() =>
          switch (container.read(activeTunnelConfigProvider)) {
            Success(:final value) => readString(
              value,
              ConfigKeys.sessionConfigDigest,
            ),
            _ => null,
          };
      said(digestNow());
      await settle();
      expect(channel.reconfiguredWith, isEmpty);

      for (final (index, name) in const [
        'example.com',
        'example.org',
        'example.net',
      ].indexed) {
        console.invalidate(trafficPolicyControllerProvider);
        await console.read(trafficPolicyControllerProvider.future);
        await console
            .read(trafficPolicyControllerProvider.notifier)
            .addRule(
              TrafficRule(
                kind: RuleKind.zone,
                value: name,
                direction: RuleDirection.bypass,
              ),
            );
        container
          ..invalidate(sharedPreferencesProvider)
          ..invalidate(serversControllerProvider)
          ..invalidate(trafficPolicyControllerProvider)
          ..invalidate(settingsProfilesControllerProvider)
          ..invalidate(networkRulesControllerProvider);
        for (var turn = 0; turn < 6; turn++) {
          await settle();
        }

        expect(channel.reconfiguredWith, hasLength(index + 1), reason: name);
        said(
          readString(
            channel.reconfiguredWith.last,
            ConfigKeys.sessionConfigDigest,
          ),
        );
        await settle();
      }
    });

    group('another protocol of the server chosen while up', () {
      Future<void> connectTwoWaysIn() async {
        await container
            .read(serversControllerProvider.notifier)
            .add(decodeServer(id: 'a', json: twoContainerServerJson()));
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        channel.emitStatus(ConnectionStatus.connected);
        await settle();
      }

      Future<void> choose(String containerName) async {
        await container
            .read(serversControllerProvider.notifier)
            .setDefaultContainer('a', containerName);
        await container
            .read(connectionStateControllerProvider.notifier)
            .followActiveContainer();
      }

      test('is raised in place of the one running', () async {
        await connectTwoWaysIn();

        final following = choose('amnezia-xray');
        await settle();
        await settle();
        expect(
          container.read(unsentConfigDigestProvider),
          isNull,
          reason: 'another protocol is a move, not an edit sent live',
        );
        expect(channel.switchingStops, 1);
        channel.emitStatus(ConnectionStatus.disconnected);
        await following;

        expect(
          channel.startedWith.last[ConfigKeys.sessionContainer],
          'amnezia-xray',
        );
        expect(status(), ConnectionStatus.connecting);
      });

      test('is not raised again when the session takes it', () async {
        await connectTwoWaysIn();
        channel.reconfigureAnswer = true;

        await choose('amnezia-xray');

        expect(channel.stopCalls, 0);
        expect(
          container.read(
            runningTunnelConfigProvider,
          )?[ConfigKeys.sessionContainer],
          'amnezia-xray',
        );
      });

      test('the one already running is left alone', () async {
        await connectTwoWaysIn();

        await choose('amnezia-awg');

        expect(channel.reconfiguredWith, isEmpty);
        expect(channel.stopCalls, 0);
      });
    });

    group('a server switched to while up', () {
      Future<void> switchToSecond() async {
        await useConfig();
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        channel.emitStatus(ConnectionStatus.connected);
        channel.emitStatistics(receivedBytes: 500, sentBytes: 300);
        await settle();
        channel.reconfigureAnswer = true;
        await useConfig(id: 'b', name: 'Second');
        await settle();
        await settle();
      }

      test('goes back when it is asked and answers nothing', () async {
        await switchToSecond();
        channel.emitStatistics(receivedBytes: 500, sentBytes: 900);
        final back = await pollUntil(
          const Duration(seconds: 10),
          const Duration(milliseconds: 10),
          () => container.read(serverSwitchWatchProvider) != null,
        );
        expect(back, isTrue);
        await settle();

        expect(container.read(activeServerProvider)?.id, 'a');
        expect(container.read(serverSwitchWatchProvider)?.silent, 'b');
        expect(channel.reconfiguredWith.last['sessionServerId'], 'a');
      });

      test('stays once it answers a window hidden since', () async {
        await switchToSecond();
        channel.emitStatistics(receivedBytes: 500, sentBytes: 900);
        await settle();
        await leaveScreen();
        expect(channel.hasStatisticsListener, isTrue);
        channel.emitStatistics(receivedBytes: 700, sentBytes: 900);
        await pollUntil(
          const Duration(seconds: 10),
          const Duration(milliseconds: 10),
          () => !channel.hasStatisticsListener,
        );
        await settle();

        expect(container.read(activeServerProvider)?.id, 'b');
        expect(channel.hasStatisticsListener, isFalse);
        await returnToScreen();
      });

      for (final (:name, :answer, :goesBack) in const [
        (
          name: 'goes back when only a selector answers',
          answer: ProbeSilence() as ProbeResult,
          goesBack: true,
        ),
        (
          name: 'stays beside a selector once it answers a question of its own',
          answer: ProbeAnswered(Duration(milliseconds: 40)),
          goesBack: false,
        ),
      ]) {
        test(name, () async {
          await useConfig();
          await container
              .read(connectionStateControllerProvider.notifier)
              .connect();
          channel.emitStatus(ConnectionStatus.connected);
          channel.emitStatistics(receivedBytes: 500, sentBytes: 300);
          await settle();
          channel
            ..reconfigureAnswer = true
            ..xrayAnswer = const ProbeAnswered(Duration(milliseconds: 40));
          final servers = container.read(serversControllerProvider.notifier);
          await servers.add(
            decodeServer(id: 'b', json: xrayIssuedServerJson()),
          );
          container.read(activeTunnelConfigProvider);
          await pollUntil(
            const Duration(seconds: 10),
            const Duration(milliseconds: 10),
            () => channel.reconfiguredWith.isNotEmpty,
          );
          final asked = channel.xrayProbes.length;
          channel.xrayAnswer = answer;
          channel.emitStatistics(
            receivedBytes: 900,
            sentBytes: 900,
            selectorReceivedBytes: 400,
            selectorSentBytes: 200,
          );
          await pollUntil(
            const Duration(seconds: 10),
            const Duration(milliseconds: 10),
            () => channel.xrayProbes.length > asked,
          );
          await settle();
          await settle();

          expect(channel.xrayAroundTunnel.last, isTrue);
          expect(
            container.read(activeServerProvider)?.id,
            goesBack ? 'a' : 'b',
          );
          expect(
            container.read(serverSwitchWatchProvider)?.silent,
            goesBack ? 'b' : null,
          );
        });
      }

      test('stays once it answers', () async {
        await switchToSecond();
        channel.emitStatistics(receivedBytes: 700, sentBytes: 900);
        // The window is over by then, and it judges before its first await.
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await settle();

        expect(container.read(activeServerProvider)?.id, 'b');
        expect(container.read(serverSwitchWatchProvider), isNull);
      });
    });

    group('an XRay server switched to while up', () {
      late ProbeResult answer;
      late int asked;
      late int documentsAsked;

      Override channelProbe() => xrayProbeRunnerProvider.overrideWithValue((
        documents, {
        Duration? timeout,
        bool aroundTunnel = false,
        Future<void>? until,
      }) async {
        asked++;
        documentsAsked += documents.length;
        return [for (final _ in documents) answer];
      });

      setUp(() {
        answer = const ProbeSilence();
        asked = 0;
        documentsAsked = 0;
        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides,
            splitDriverProvider.overrideWithValue(FakeSplitDriver()),
            currentNetworkProvider.overrideWith((ref) async => null),
            channelProbe(),
          ],
        );
        container.read(connectionStateControllerProvider);
        container.read(tunnelStatisticsControllerProvider);
        container.listen(currentNetworkProvider, (_, _) {});
      });

      /// The switch is asked and taken, or held back, off the test's turn.
      Future<void> settled({bool heldBack = true}) async {
        await pollUntil(
          const Duration(seconds: 10),
          const Duration(milliseconds: 10),
          () =>
              heldBack && container.read(serverSwitchProbeProvider) != null ||
              channel.reconfiguredWith.isNotEmpty ||
              channel.switchingStops > 0,
        );
      }

      Future<void> chooseXray({Map<String, Object?>? json}) async {
        await useConfig();
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        channel.emitStatus(ConnectionStatus.connected);
        await settle();
        channel.reconfigureAnswer = true;
        await container
            .read(serversControllerProvider.notifier)
            .add(decodeServer(id: 'b', json: json ?? xrayIssuedServerJson()));
        container.read(activeTunnelConfigProvider);
        await settled();
      }

      test(
        'stays though another way into the new one answered before',
        () async {
          container.dispose();
          container = ProviderContainer(
            overrides: [
              ...overrides,
              splitDriverProvider.overrideWithValue(FakeSplitDriver()),
              currentNetworkProvider.overrideWith((ref) async => null),
              serverLivenessControllerProvider.overrideWith(_Measured.new),
              channelProbe(),
            ],
          );
          container.read(connectionStateControllerProvider);
          measured().answered(
            const ConnectionVariant(
              serverId: 'b',
              containerName: 'amnezia-awg',
            ),
            const Duration(milliseconds: 30),
          );

          await chooseXray(
            json: twoContainerServerJson(defaultContainer: 'amnezia-xray'),
          );

          expect(asked, 1);
          expect(container.read(activeServerProvider)?.id, 'a');
          expect(channel.reconfiguredWith, isEmpty);
        },
      );

      test('moves unasked where only its other way in is XRay', () async {
        await chooseXray(json: twoContainerServerJson());

        expect(asked, 0);
        expect(container.read(activeServerProvider)?.id, 'b');
      });

      test('stays on the server it is on when the new one is silent', () async {
        await chooseXray();

        expect(asked, 1);
        expect(container.read(activeServerProvider)?.id, 'a');
        expect(channel.reconfiguredWith, isEmpty);
        expect(channel.stopCalls, 0);
        final held = container.read(serverSwitchProbeProvider);
        expect((held?.silent, held?.stayed), ('b', 'a'));
      });

      test('asks only the way in the switch takes', () async {
        answer = const ProbeAnswered(Duration(milliseconds: 40));

        await chooseXray(
          json: xrayIssuedServerJson(
            besides: {ConfigKeys.xdriveConfig: jsonEncode(xrayDocument())},
          ),
        );

        expect(documentsAsked, 1);
        expect(container.read(activeServerProvider)?.id, 'b');
      });

      test('moves once the new one answers', () async {
        answer = const ProbeAnswered(Duration(milliseconds: 40));

        await chooseXray();

        expect(asked, 1);
        expect(container.read(serverSwitchProbeProvider), isNull);
        expect(
          channel.reconfiguredWith.isNotEmpty || channel.switchingStops > 0,
          isTrue,
        );
      });

      test('switched to anyway, it is not asked again', () async {
        await chooseXray();
        channel.reconfiguredWith.clear();
        // The held-back follow ends a turn after it said so.
        await settle();
        expect(container.read(activeServerProvider)?.id, 'a');

        container.read(serverSwitchProbeProvider.notifier).switchAnyway('b');
        await container.read(serversControllerProvider.notifier).activate('b');
        container.read(activeTunnelConfigProvider);
        await settled(heldBack: false);

        expect(asked, 1);
        expect(
          channel.reconfiguredWith.isNotEmpty || channel.switchingStops > 0,
          isTrue,
        );
      });
    });

    group('proxy settings every server would refuse', () {
      var proxy = ProxyProfile.disabled;

      setUp(() {
        proxy = ProxyProfile.disabled;
        container.dispose();
        container = ProviderContainer(
          overrides: [
            ...overrides,
            splitDriverProvider.overrideWithValue(FakeSplitDriver()),
            activeProxyProfileProvider.overrideWith((ref) => proxy),
          ],
        );
        container.read(connectionStateControllerProvider);
      });

      Future<Map<String, Object?>> connectThenBreakProxy() async {
        final first = await useConfig();
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        channel.emitStatus(ConnectionStatus.connected);
        await settle();
        proxy = const ProxyProfile(mode: ProxyMode.loopback);
        container.invalidate(activeProxyProfileProvider);
        return first;
      }

      test('leave the running session up over a reconnect', () async {
        final first = await connectThenBreakProxy();

        await container
            .read(connectionStateControllerProvider.notifier)
            .reconnect();

        expect(channel.stopCalls, 0);
        expect(status(), ConnectionStatus.connected);
        expect(container.read(runningTunnelConfigProvider), first);
        expect(
          container.read(tunnelFailureControllerProvider),
          const ConfigFailure(ConfigFailureReason.proxyIncomplete),
        );
      });

      test('leave it on its server when another is chosen', () async {
        await connectThenBreakProxy();
        channel.reconfigureAnswer = true;

        await container
            .read(serversControllerProvider.notifier)
            .add(
              decodeServer(
                id: 'b',
                json: amneziaServerJson(name: 'Second'),
              ),
            );
        expect(status(), ConnectionStatus.connected);
        await settle();
        await settle();

        expect(channel.stopCalls, 0);
        expect(channel.reconfiguredWith, isEmpty);
        expect(status(), ConnectionStatus.connected);
        expect(container.read(activeServerProvider)?.id, 'a');
        expect(
          container.read(tunnelFailureControllerProvider),
          const ConfigFailure(ConfigFailureReason.proxyIncomplete),
        );
      });

      test('leave it on its protocol when another is chosen', () async {
        await container
            .read(serversControllerProvider.notifier)
            .add(decodeServer(id: 'a', json: twoContainerServerJson()));
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        channel.emitStatus(ConnectionStatus.connected);
        await settle();
        proxy = const ProxyProfile(mode: ProxyMode.loopback);
        container.invalidate(activeProxyProfileProvider);

        await container
            .read(serversControllerProvider.notifier)
            .setDefaultContainer('a', 'amnezia-xray');
        await container
            .read(connectionStateControllerProvider.notifier)
            .followActiveContainer();
        await settle();

        expect(channel.stopCalls, 0);
        expect(status(), ConnectionStatus.connected);
        expect(
          container.read(activeServerProvider)?.defaultContainerName,
          'amnezia-awg',
        );
      });
    });

    test('deleting the active server takes the tunnel down and leaves it '
        'down', () async {
      await useConfig();
      await useConfig(id: 'b', name: 'Second');
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();
      channel.startedWith.clear();

      await container.read(serversControllerProvider.notifier).remove('b');
      await settle();
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();
      await settle();

      expect(channel.startedWith, isEmpty);
      expect(channel.switchingStops, 0);
      expect(status(), ConnectionStatus.disconnected);
    });

    test('two taps in the same frame send one start', () async {
      await useConfig();
      final controller = container.read(
        connectionStateControllerProvider.notifier,
      );

      await Future.wait([controller.connect(), controller.connect()]);

      expect(channel.startedWith, hasLength(1));
      expect(status(), ConnectionStatus.connecting);
    });

    test('switching servers while the tunnel is down starts nothing', () async {
      await useConfig();
      await useConfig(id: 'b', name: 'Second');
      await settle();

      expect(channel.startedWith, isEmpty);
      expect(channel.stopCalls, 0);
    });

    test(
      'a raise still waiting on the old session dies with its controller',
      () async {
        await useConfig();
        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();
        channel.emitStatus(ConnectionStatus.connected);
        await settle();
        channel.startedWith.clear();
        await useConfig(id: 'b', name: 'Second');
        await settle();

        container.dispose();
        await Future<void>.delayed(const Duration(milliseconds: 60));

        expect(channel.startedWith, isEmpty);
      },
    );
  });

  group('the address the tunnel starts on', () {
    test(
      'is the one that answered, while the settings keep the name',
      () async {
        final config = await useConfig();
        chooseEndpoint = (config) => {
          ...config,
          ConfigKeys.answeringAddress: '198.51.100.8',
        };

        await container
            .read(connectionStateControllerProvider.notifier)
            .connect();

        final started = channel.startedWith.single;
        expect(started[ConfigKeys.answeringAddress], '198.51.100.8');
        expect(started[ConfigKeys.hostName], config[ConfigKeys.hostName]);
        expect(container.read(runningTunnelConfigProvider), config);
        expect(
          container.read(tunnelConfigDriftProvider),
          isFalse,
          reason:
              'the address is how this start reached the server, not a setting',
        );
      },
    );

    test('is not asked about while filters hold the machine', () async {
      final config = await useConfig();
      var asked = false;
      chooseEndpoint = (config) {
        asked = true;
        return config;
      };
      container
          .read(killSwitchStateControllerProvider.notifier)
          .report(KillSwitchState.blocking);

      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();

      expect(asked, isFalse);
      expect(channel.startedWith, [config]);
    });
  });

  group('statistics', () {
    test('the rate is the difference between two samples', () async {
      channel.emitStatistics(receivedBytes: 1000, sentBytes: 100);
      await settle();
      expect(
        container
            .read(tunnelStatisticsControllerProvider)
            .receivedBytesPerSecond,
        0,
      );

      channel.emitStatistics(receivedBytes: 4000, sentBytes: 700);
      await settle();
      final statistics = container.read(tunnelStatisticsControllerProvider);
      expect(statistics.receivedBytes, 4000);
      expect(statistics.receivedBytesPerSecond, 3000);
      expect(statistics.sentBytesPerSecond, 600);
    });

    test('the rate is over the time between the samples', () async {
      void read({required int at}) => channel.emitStatistics(
        receivedBytes: at * 1000,
        sentBytes: at * 100,
        sampledAt: Duration(milliseconds: at),
      );

      read(at: 1000);
      await settle();
      read(at: 1500);
      await settle();
      final halfSecond = container.read(tunnelStatisticsControllerProvider);
      read(at: 3500);
      await settle();
      final twoSeconds = container.read(tunnelStatisticsControllerProvider);

      expect(halfSecond.receivedBytesPerSecond, 1000000);
      expect(halfSecond.sentBytesPerSecond, 100000);
      expect(twoSeconds.receivedBytesPerSecond, 1000000);
      expect(twoSeconds.sentBytesPerSecond, 100000);
    });

    test('samples delivered together keep their own times', () async {
      final rates = <int>[];
      container.listen(
        tunnelStatisticsControllerProvider,
        (_, next) => rates.add(next.receivedBytesPerSecond),
      );

      for (final at in [1000, 1250, 3250, 3750]) {
        channel.emitStatistics(
          receivedBytes: at * 1000,
          sentBytes: 0,
          sampledAt: Duration(milliseconds: at),
        );
      }
      await settle();

      expect(rates, [0, 1000000, 1000000, 1000000]);
    });

    test('a sample read no later than the last one starts over', () async {
      final rates = <int>[];
      container.listen(
        tunnelStatisticsControllerProvider,
        (_, next) => rates.add(next.receivedBytesPerSecond),
      );

      for (final (bytes, at) in [
        (1000, 90000),
        (900000, 2000),
        (1900000, 2500),
      ]) {
        channel.emitStatistics(
          receivedBytes: bytes,
          sentBytes: 0,
          sampledAt: Duration(milliseconds: at),
        );
      }
      await settle();

      expect(rates, [0, 0, 2000000]);
    });

    test('a sample without its time is not set against one with', () async {
      channel.emitStatistics(
        receivedBytes: 1000,
        sentBytes: 0,
        sampledAt: const Duration(seconds: 1),
      );
      await settle();
      channel.emitStatistics(receivedBytes: 0, sentBytes: 0);
      await settle();
      channel.emitStatistics(
        receivedBytes: 4000,
        sentBytes: 0,
        sampledAt: const Duration(seconds: 3),
      );
      await settle();

      expect(
        container
            .read(tunnelStatisticsControllerProvider)
            .receivedBytesPerSecond,
        0,
      );
    });

    test('leaving the screen stops asking for samples', () async {
      expect(channel.hasStatisticsListener, isTrue);

      await leaveScreen();
      expect(channel.hasStatisticsListener, isFalse);

      await returnToScreen();
      expect(channel.hasStatisticsListener, isTrue);
    });

    test('the autotune keeps them while hidden and no longer', () async {
      final tuning = container.read(obfuscationTuningActiveProvider.notifier);
      tuning.report(active: true);
      await leaveScreen();
      expect(channel.hasStatisticsListener, isTrue);

      tuning.report(active: false);
      await settle();
      expect(channel.hasStatisticsListener, isFalse);

      await returnToScreen();
      expect(channel.hasStatisticsListener, isTrue);
    });

    test('the notification shade does not stop them', () async {
      await setLifecycleStates(<AppLifecycleState>[
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);

      expect(channel.hasStatisticsListener, isTrue);
    });

    test('coming back does not report a rate over the whole gap', () async {
      channel.emitStatistics(receivedBytes: 1000, sentBytes: 100);
      await settle();

      await leaveScreen();
      await returnToScreen();
      channel.emitStatistics(receivedBytes: 900000, sentBytes: 800000);
      await settle();

      final statistics = container.read(tunnelStatisticsControllerProvider);
      expect(statistics.receivedBytes, 900000);
      expect(statistics.receivedBytesPerSecond, 0);
      expect(statistics.sentBytesPerSecond, 0);
    });

    test('disconnecting clears the counters', () async {
      channel.emitStatistics(receivedBytes: 1000, sentBytes: 100);
      await settle();
      channel.emitStatistics(receivedBytes: 4000, sentBytes: 700);
      await settle();

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();

      final statistics = container.read(tunnelStatisticsControllerProvider);
      expect(statistics.receivedBytes, 0);
      expect(statistics.receivedBytesPerSecond, 0);
    });

    test('the chart waits for the first byte of the session', () async {
      channel.emitStatistics(receivedBytes: 0, sentBytes: 0);
      await settle();
      expect(container.read(trafficHistoryControllerProvider).rates, isEmpty);

      channel.emitStatistics(receivedBytes: 0, sentBytes: 300);
      await settle();
      channel.emitStatistics(receivedBytes: 2000, sentBytes: 600);
      await settle();

      expect(container.read(trafficHistoryControllerProvider).rates, [0, 2000]);
    });

    test('an empty sample in the session is a bar, not a new chart', () async {
      for (final received in [1000, 4000, 0, 5000]) {
        channel.emitStatistics(receivedBytes: received, sentBytes: received);
        await settle();
      }

      expect(container.read(trafficHistoryControllerProvider).rates, [
        0,
        3000,
        0,
        5000,
      ]);
    });

    test('the chart keeps the last minute of samples', () async {
      for (var second = 1; second <= 65; second++) {
        channel.emitStatistics(receivedBytes: second * second, sentBytes: 0);
      }
      await settle();

      final history = container.read(trafficHistoryControllerProvider).rates;
      expect(history, hasLength(TrafficHistoryController.capacity));
      expect(history.first, 6 * 6 - 5 * 5);
      expect(history.last, 65 * 65 - 64 * 64);
    });

    test('the scale steps down after a burst leaves the chart', () async {
      final peaks = <int>[];
      container.listen(
        trafficHistoryControllerProvider,
        (_, next) => peaks.add(next.peak),
      );

      channel.emitStatistics(receivedBytes: 0, sentBytes: 1);
      channel.emitStatistics(receivedBytes: 10000, sentBytes: 1);
      for (var second = 1; second <= 61; second++) {
        channel.emitStatistics(
          receivedBytes: 10000 + second * 100,
          sentBytes: 1,
        );
      }
      await settle();

      expect(peaks[1], 10000);
      expect(peaks.sublist(peaks.length - 3), [10000, 9000, 8100]);
    });

    test('leaving the screen or the session clears the chart', () async {
      channel.emitStatistics(receivedBytes: 1000, sentBytes: 100);
      await settle();
      await leaveScreen();
      expect(container.read(trafficHistoryControllerProvider).rates, isEmpty);

      await returnToScreen();
      channel.emitStatistics(receivedBytes: 4000, sentBytes: 700);
      await settle();
      expect(container.read(trafficHistoryControllerProvider).rates, [0]);

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();
      expect(container.read(trafficHistoryControllerProvider).rates, isEmpty);
    });
  });

  group('session duration', () {
    test('continues from the value reported by the service', () async {
      channel.emitStatus(
        ConnectionStatus.connected,
        connectedFor: const Duration(minutes: 3, seconds: 20),
      );
      await settle();

      expect(
        container.read(connectionDurationControllerProvider),
        const Duration(minutes: 3, seconds: 20),
      );
    });

    test('resets when the tunnel goes down', () async {
      channel.emitStatus(
        ConnectionStatus.connected,
        connectedFor: const Duration(minutes: 1),
      );
      await settle();
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();

      expect(
        container.read(connectionDurationControllerProvider),
        Duration.zero,
      );
    });

    test('comes back from the clock after the screen went away', () async {
      channel.emitStatus(
        ConnectionStatus.connected,
        connectedFor: const Duration(minutes: 3, seconds: 20),
      );
      await settle();

      await leaveScreen();
      await returnToScreen();

      final elapsed = container.read(connectionDurationControllerProvider);
      expect(
        elapsed,
        greaterThanOrEqualTo(const Duration(minutes: 3, seconds: 20)),
      );
      expect(elapsed, lessThan(const Duration(minutes: 3, seconds: 30)));
    });

    test('the pause countdown comes back from the clock too', () async {
      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 5),
      );
      await settle();

      await leaveScreen();
      await returnToScreen();

      final left = container.read(pauseCountdownControllerProvider);
      expect(left.inSeconds, greaterThan(4 * 60 + 30));
      expect(left.inSeconds, lessThanOrEqualTo(5 * 60));

      // A pause left running outlives the test with its tick.
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();
    });

    // A suspended device stops the clock the countdown runs on.
    test('the pause asks the platform what is left on coming back', () async {
      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 5),
      );
      await settle();
      container.read(pauseCountdownControllerProvider);
      final asked = channel.statusRequests;

      await leaveScreen();
      await returnToScreen();

      expect(channel.statusRequests, asked + 1);

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();
    });
  });

  group('what the live tunnel is carrying', () {
    test('nothing has drifted while no tunnel is up', () async {
      await useConfig();

      expect(container.read(runningTunnelConfigProvider), isNull);
      expect(container.read(tunnelConfigDriftProvider), isFalse);
    });

    test('nor right after one is raised', () async {
      await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      await settle();

      expect(container.read(runningTunnelConfigProvider), isNotNull);
      expect(container.read(tunnelConfigDriftProvider), isFalse);
    });

    // Raised by the console or an earlier window: the platform holds its config.
    test('one raised elsewhere is judged by the digest it reports', () async {
      final config = await useConfig();
      channel.emitStatus(
        ConnectionStatus.connected,
        configDigest: tunnelConfigDigest(config),
      );
      await settle();

      expect(container.read(runningTunnelConfigProvider), isNull);
      expect(container.read(tunnelConfigDriftProvider), isFalse);

      await container.read(mtuControllerProvider.notifier).set(1400);
      await settle();

      expect(container.read(tunnelConfigDriftProvider), isTrue);
    });

    test('a setting changed under it has', () async {
      await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      await settle();

      await container.read(mtuControllerProvider.notifier).set(1400);
      await settle();

      expect(container.read(tunnelConfigDriftProvider), isTrue);
    });

    test('and the question closes when the tunnel goes down', () async {
      await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      await settle();
      await container.read(mtuControllerProvider.notifier).set(1400);
      await settle();

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();

      expect(container.read(runningTunnelConfigProvider), isNull);
      expect(container.read(tunnelConfigDriftProvider), isFalse);
    });

    test('a name the session learned has not drifted', () {
      const settled = <String, Object?>{'mtu': '1420'};

      expect(
        tunnelConfigDigest({
          ...settled,
          DpiKeys.autoList: const ['blocked.example'],
        }),
        tunnelConfigDigest({...settled, DpiKeys.autoList: const <String>[]}),
      );
    });

    test('the rungs of other networks have not drifted', () {
      const settled = <String, Object?>{'mtu': '1420'};

      expect(
        tunnelConfigDigest({
          ...settled,
          DpiKeys.networkRungs: const [
            {'transport': 'cellular', 'names': <Object?>[]},
          ],
        }),
        tunnelConfigDigest(settled),
      );
    });

    test('turning the learning off has', () {
      const settled = <String, Object?>{'mtu': '1420'};

      expect(
        tunnelConfigDigest(settled),
        isNot(
          tunnelConfigDigest({...settled, DpiKeys.autoList: const <String>[]}),
        ),
      );
    });

    test('reconnecting carries what the settings say now', () async {
      final first = await useConfig();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      await settle();
      await container.read(mtuControllerProvider.notifier).set(1400);
      await settle();

      final reconnected = container
          .read(connectionStateControllerProvider.notifier)
          .reconnect();
      channel.emitStatus(ConnectionStatus.disconnected);
      await reconnected;

      expect(channel.stopCalls, 1);
      expect(channel.startedWith, hasLength(2));
      expect(channel.startedWith.first, first);
      expect(channel.startedWith.last, isNot(first));
      expect(container.read(tunnelConfigDriftProvider), isFalse);
    });
  });

  group('a selector pinned to the fastest server for the session', () {
    const selector = TrafficSelector(
      id: 'v',
      name: 'V',
      mode: SelectorMode.auto,
      autoPick: SelectorAutoPick.session,
      serverIds: ['b', 'c'],
    );

    void open() {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          ...overrides,
          splitDriverProvider.overrideWithValue(FakeSplitDriver()),
          serverLivenessControllerProvider.overrideWith(_Measured.new),
          standardTrafficPolicyProvider.overrideWith(
            (ref) => TrafficPolicy(
              rulesEnabled: true,
              selectors: const [selector],
              rules: [
                TrafficRule(
                  kind: RuleKind.domain,
                  value: 'video.example',
                  direction: RuleDirection.tunnel,
                  selectorId: 'v',
                ),
              ],
            ),
          ),
        ],
      );
      container.read(connectionStateControllerProvider);
    }

    setUp(open);

    Future<void> threeServers() async {
      final servers = container.read(serversControllerProvider.notifier);
      for (final (id, host) in [
        ('b', 'b.example'),
        ('c', 'c.example'),
        ('a', 'a.example'),
      ]) {
        await servers.add(
          decodeServer(
            id: id,
            json: xrayIssuedServerJson(document: xrayDocument(host: host)),
          ),
        );
      }
      await servers.activate('a');
      await container.read(trafficPolicyControllerProvider.future);
    }

    void answer(
      String id,
      int milliseconds, {
      Duration ago = Duration.zero,
      String container = 'amnezia-xray',
    }) => measured().answered(
      ConnectionVariant(serverId: id, containerName: container),
      Duration(milliseconds: milliseconds),
      ago: ago,
    );

    String? pickOf(Map<String, Object?> config) {
      final document = decodeJsonObject(
        readString(
              readObject(config, VpnProtocol.xray.configDataKey),
              ConfigKeys.config,
            ) ??
            '',
      );
      final picked = readObjectList(
        document ?? const {},
        'outbounds',
      ).where((outbound) => outbound['tag'] == 'sel-v').single;
      return ['b', 'c'].where((id) => '$picked'.contains('$id.example')).single;
    }

    Future<void> connect(ConnectionVariant? variant) async {
      final connection = container.read(
        connectionStateControllerProvider.notifier,
      );
      await (variant == null
          ? connection.connect()
          : connection.raise(variant));
      channel.emitStatus(ConnectionStatus.connected);
      await settle();
    }

    test('weighs the entrance it leads by alone', () async {
      await threeServers();
      answer('b', 8, container: 'amnezia-awg');
      answer('b', 90);
      answer('c', 55);

      await connect(null);

      expect(pickOf(channel.startedWith.last), 'c');
    });

    test('passes by a member it cannot lead to', () async {
      await threeServers();
      await container
          .read(serversControllerProvider.notifier)
          .replace(
            decodeServer(
              id: 'b',
              json: amneziaServerJson(host: 'b.example'),
            ),
          );
      answer('b', 8, container: 'amnezia-awg');

      await connect(null);

      expect(pickOf(channel.startedWith.last), 'c');
    });

    for (final (name, variant) in const [
      ('the active server', null),
      (
        'one way in',
        ConnectionVariant(serverId: 'a', containerName: 'amnezia-xray'),
      ),
    ]) {
      test('keeps it through an edit and picks afresh at the next connection '
          'on $name', () async {
        await threeServers();
        answer('b', 30);
        answer('c', 90);
        await connect(variant);
        expect(pickOf(channel.startedWith.last), 'b');

        answer('b', 400);
        answer('c', 20);
        container.listen(liveReconfigureProvider, (_, _) {});
        container.listen(unsentConfigDigestProvider, (_, _) {});
        channel.reconfigureAnswer = true;
        await container
            .read(ipv6ModeControllerProvider.notifier)
            .select(Ipv6Mode.bypass);
        await settle();
        await settle();
        expect(pickOf(channel.reconfiguredWith.single), 'b');

        channel.emitStatus(ConnectionStatus.disconnected);
        await settle();
        await connect(variant);
        expect(pickOf(channel.startedWith.last), 'c');

        channel.emitStatus(ConnectionStatus.disconnected);
        await settle();
        answer('c', 20, ago: const Duration(minutes: 6));
        answer('b', 400, ago: const Duration(minutes: 6));
        await connect(variant);
        expect(pickOf(channel.startedWith.last), 'b');
      });
    }

    test('is kept by a window opened over the session', () async {
      await threeServers();
      answer('b', 30);
      answer('c', 90);
      await connect(null);
      final raised = channel.startedWith.single;

      open();
      await container.read(serversControllerProvider.future);
      await container.read(trafficPolicyControllerProvider.future);
      answer('b', 400);
      answer('c', 20);
      listenForEdits();
      await reportStanding(raised);

      expect(container.read(tunnelConfigDriftProvider), isFalse);
      expect(channel.reconfiguredWith, isEmpty);
    });
  });

  group('the entrance of a live session', () {
    Server banded(
      ServerPortRange? range, {
      required String id,
      String host = '203.0.113.10',
    }) {
      final json = amneziaServerJson(host: host);
      final container_ =
          (json['containers']! as List<Object?>).first! as Map<String, Object?>;
      if (range != null) {
        container_[storedPatchesKey] = <String, Object?>{
          ServerPatchId.portRange.wireName: encodePortRange(range),
        };
      }
      return decodeServer(id: id, json: json);
    }

    Future<void> useBand(ServerPortRange? range, {String id = 'a'}) async {
      await container
          .read(serversControllerProvider.notifier)
          .replace(banded(range, id: id));
      await settle();
    }

    const ServerPortRange hopping = ServerPortRange(
      ports: PortRange(20000, 20100),
      hopping: PortHopping(enabled: true),
    );

    Future<void> connect() async {
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();
    }

    test('of a way in tried before is not kept with its config', () async {
      await useConfig();
      final configs = [
        for (final port in ['20001', '20002'])
          variantTunnelConfigProvider(
            ConnectionVariant(
              serverId: 'a',
              containerName: 'amnezia-awg',
              endpoint: port,
            ),
          ),
      ];
      for (final config in configs) {
        expect(container.read(config), isA<Success<Map<String, Object?>>>());
      }
      await settle();

      expect([
        for (final config in configs) container.read(config.exists),
      ], everyElement(isFalse));
    });

    test('is drawn from the band of the server it moves to', () async {
      const fixed = ServerPortRange(
        ports: PortRange(30000, 30100),
        selection: PortSelection.fixed,
        fixedPort: 30042,
      );
      final servers = container.read(serversControllerProvider.notifier);
      for (final server in [
        banded(null, id: 'c', host: '203.0.113.12'),
        banded(fixed, id: 'b', host: '203.0.113.11'),
        banded(hopping, id: 'a'),
      ]) {
        await servers.add(server);
      }
      await servers.activate('a');
      await connect();
      channel.reconfigureAnswer = true;

      for (final id in ['b', 'c']) {
        await servers.activate(id);
        container.read(activeTunnelConfigProvider);
        await settle();
        await settle();
      }

      expect(
        [
          for (final config in channel.reconfiguredWith)
            readInt(
              readObject(config, VpnProtocol.awg.configDataKey),
              ConfigKeys.port,
            ),
        ],
        [30042, 55424],
      );
    });

    test('is kept by an edit of a window that opened later', () async {
      await container
          .read(serversControllerProvider.notifier)
          .add(banded(hopping, id: 'a'));
      channel.reconfigureAnswer = true;
      container.listen(liveReconfigureProvider, (_, _) {});
      container.listen(unsentConfigDigestProvider, (_, _) {});
      final stands = switch (container.read(activeTunnelConfigProvider)) {
        Success(:final value) => value,
        _ => fail('the active server produced no tunnel config'),
      };
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(
          serverId: 'a',
          container: 'amnezia-awg',
          variant: 'a|amnezia-awg|20050',
        ),
        configDigest: readString(stands, ConfigKeys.sessionConfigDigest),
      );
      await settle();
      expect(channel.reconfiguredWith, isEmpty);

      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.bypass);
      await settle();
      await settle();

      expect(
        readInt(
          readObject(
            channel.reconfiguredWith.single,
            VpnProtocol.awg.configDataKey,
          ),
          ConfigKeys.port,
        ),
        20050,
      );
    });

    test('drawn for a plain connection is kept by such a window too', () async {
      await container
          .read(serversControllerProvider.notifier)
          .add(banded(hopping, id: 'a'));
      await connect();
      final raised = channel.startedWith.single;
      int? portOf(Map<String, Object?> config) => readInt(
        readObject(config, VpnProtocol.awg.configDataKey),
        ConfigKeys.port,
      );
      container.dispose();
      container = ProviderContainer(
        overrides: [
          ...overrides,
          splitDriverProvider.overrideWithValue(FakeSplitDriver()),
        ],
      );
      container.read(connectionStateControllerProvider);
      await container.read(serversControllerProvider.future);
      await container.read(trafficPolicyControllerProvider.future);
      listenForEdits();
      await reportStanding(raised);
      expect(channel.reconfiguredWith, isEmpty);

      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.bypass);
      await settle();
      await settle();

      expect(portOf(channel.reconfiguredWith.single), portOf(raised));
    });

    test('is left alone until the setting under it moves', () async {
      await useConfig();
      await connect();

      expect(channel.hopPlans, isEmpty);
    });

    test('is told about a cadence turned on under it', () async {
      await useConfig();
      await connect();

      await useBand(hopping);

      expect(channel.hopPlans, hasLength(1));
      expect(channel.hopPlans.single?.ports, const PortRange(20000, 20100));
      expect(channel.hopPlans.single?.minPeriod, PortHopping.defaultMinPeriod);
    });

    test('is told to stop when the switch goes off under it', () async {
      await useConfig();
      await connect();
      await useBand(hopping);
      channel.hopPlans.clear();

      await useBand(const ServerPortRange(ports: PortRange(20000, 20100)));

      expect(channel.hopPlans, [null]);
      expect(channel.stopCalls, 0);
      expect(channel.startedWith, hasLength(1));
    });

    test('moves onto another server with the band the move carries', () async {
      container.listen(connectionStateControllerProvider, (_, _) {});
      await useConfig();
      await connect();
      final answer = channel.reconfigureHeld = Completer<bool>();

      await container
          .read(serversControllerProvider.notifier)
          .add(banded(hopping, id: 'b', host: '203.0.113.20'));
      await settle();
      expect(channel.reconfiguredWith, hasLength(1));
      expect(channel.hopPlans, isEmpty);

      answer.complete(true);
      await settle();
      await settle();

      expect(channel.reconfiguredWith.last[ConfigKeys.portHopping], isNotNull);
      expect(channel.hopPlans, isEmpty);
    });

    test('is said nothing about while nothing is running', () async {
      await useConfig();

      await useBand(hopping);

      expect(channel.hopPlans, isEmpty);
    });

    test('changing does not make the settings look drifted', () async {
      await useConfig();
      await connect();

      await useBand(hopping);

      expect(container.read(tunnelConfigDriftProvider), isFalse);
    });
  });

  group('a sample of the statistics', () {
    test('reaches the screen whole, with the rates added', () async {
      channel.emitStatistics(
        receivedBytes: 4096,
        sentBytes: 2048,
        bypassReceivedBytes: 512,
        bypassSentBytes: 256,
        selectorReceivedBytes: 1536,
        selectorSentBytes: 768,
        nameSource: NameSource.resolver,
        slowFlows: 81,
        unnamedFlows: 3,
        crowdedFlows: 2,
        unsolicitedFlows: 4,
        pastTunnelFailures: const PastTunnelFailures(silent: 9, frozen: 2),
        hopPort: 20007,
        hops: 5,
        hopReverts: 1,
        channels: 2,
        secondChannelMetered: true,
        primaryChannelSentBytes: 2048,
        secondChannelSentBytes: 1024,
        secondChannelFailures: 3,
        secondChannelLastReceived: DateTime.utc(2026, 10, 11),
        channelRebuilds: 4,
        brokenChannels: 1,
        secondChannel: SecondChannelState.using,
        interfaceMtu: 1220,
        soleInterfaceMtu: 1420,
        resolverSpare: 17,
        dpiTreated: 9,
        dpiShort: 3,
        dpiLastShort: 'segment',
        dpiStages: const [
          DpiStage(engine: 'router', path: '4t', mark: 'policy', decided: 2),
        ],
        strictSplit: StrictSplitState.unsupported,
        sampledAt: const Duration(seconds: 7),
      );
      await settle();

      final statistics = container.read(tunnelStatisticsControllerProvider);
      expect(statistics.receivedBytes, 4096);
      expect(statistics.bypassSentBytes, 256);
      expect(statistics.ownReceivedBytes, 2560);
      expect(statistics.ownSentBytes, 1280);
      expect(statistics.nameSource, NameSource.resolver);
      expect(statistics.crowdedFlows, 2);
      expect(statistics.unsolicitedFlows, 4);
      expect(
        statistics.pastTunnelFailures,
        const PastTunnelFailures(silent: 9, frozen: 2),
      );
      expect(statistics.hopPort, 20007);
      expect(statistics.hops, 5);
      expect(statistics.hopReverts, 1);
      expect(statistics.channels, 2);
      expect(statistics.secondChannelMetered, isTrue);
      expect(statistics.primaryChannelSentBytes, 2048);
      expect(statistics.secondChannelSentBytes, 1024);
      expect(statistics.secondChannelFailures, 3);
      expect(statistics.secondChannelLastReceived, DateTime.utc(2026, 10, 11));
      expect(statistics.channelRebuilds, 4);
      expect(statistics.brokenChannels, 1);
      expect(statistics.secondChannel, SecondChannelState.using);
      expect(statistics.interfaceMtu, 1220);
      expect(statistics.soleInterfaceMtu, 1420);
      expect(statistics.resolverSpare, 17);
      expect(statistics.dpiTreated, 9);
      expect(statistics.dpiShort, 3);
      expect(statistics.dpiLastShort, 'segment');
      expect(statistics.dpiStages, const [
        DpiStage(engine: 'router', path: '4t', mark: 'policy', decided: 2),
      ]);
      expect(statistics.strictSplit, StrictSplitState.unsupported);
      expect(statistics.sampledAt, const Duration(seconds: 7));
      expect(
        statistics.receivedBytesPerSecond,
        0,
        reason: 'a rate needs two samples, and this is the first',
      );
    });

    test('the rate is the difference between two of them', () async {
      channel.emitStatistics(receivedBytes: 1000, sentBytes: 500);
      await settle();
      channel.emitStatistics(receivedBytes: 4000, sentBytes: 900);
      await settle();

      final statistics = container.read(tunnelStatisticsControllerProvider);
      expect(statistics.receivedBytesPerSecond, 3000);
      expect(statistics.sentBytesPerSecond, 400);
    });
  });

  group('the second channel of a live session', () {
    Future<void> connect() async {
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();
    }

    Future<void> useMode(DualPathMode mode) async {
      await container.read(dualPathControllerProvider.notifier).select(mode);
      await settle();
    }

    test('rides in the config of every connection', () async {
      await useConfig();
      await connect();

      expect(
        channel.startedWith.single[ConfigKeys.dualPath],
        DualPathMode.handover.wire,
      );
      expect(
        channel.dualPaths,
        isEmpty,
        reason: 'the config it was raised with said the same thing',
      );
    });

    test('is told about a mode changed under it', () async {
      await useConfig();
      await connect();

      await useMode(DualPathMode.always);

      expect(channel.dualPaths, [DualPathMode.always]);
      expect(channel.stopCalls, 0);
      expect(channel.startedWith, hasLength(1));
    });

    test('is said nothing about while nothing is running', () async {
      await useConfig();

      await useMode(DualPathMode.always);

      expect(channel.dualPaths, isEmpty);
    });

    test('moving between the two live modes has not drifted', () async {
      await useConfig();
      await connect();

      await useMode(DualPathMode.always);

      expect(container.read(tunnelConfigDriftProvider), isFalse);
    });

    test('turning it off has', () async {
      await useConfig();
      await connect();

      await useMode(DualPathMode.off);

      expect(container.read(tunnelConfigDriftProvider), isTrue);
    });
  });

  group('whether IPv6 is routed into the tunnel', () {
    test('nothing without a server', () {
      expect(container.read(ipv6EntersTheTunnelProvider), isFalse);
    });

    test('not without an address of its own, whatever the mode', () async {
      await useConfig();

      expect(container.read(ipv6EntersTheTunnelProvider), isFalse);

      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.tunnel);
      await settle();

      expect(
        container.read(ipv6EntersTheTunnelProvider),
        isFalse,
        reason: 'the fixture server issues only IPv4',
      );
    });
  });

  group('the second family in effect', () {
    setUp(() async {
      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.tunnel);
    });

    test('a session the fallback raised on XRay blocks it', () {
      container.read(runningTunnelConfigProvider.notifier).started({
        ConfigKeys.protocol: VpnProtocol.xray.wireName,
        ConfigKeys.ipv6Mode: Ipv6Mode.block.name,
      });

      expect(container.read(ipv6InEffectProvider), (
        mode: Ipv6Mode.block,
        onXray: true,
        ownRoutes: false,
        next: null,
        unread: false,
      ));
    });

    test('a running session with an address carries it', () {
      container.read(runningTunnelConfigProvider.notifier).started({
        ConfigKeys.protocol: VpnProtocol.awg.wireName,
        VpnProtocol.awg.configDataKey: <String, Object?>{
          ConfigKeys.allowedIps: ['0.0.0.0/0', '::/0'],
          ConfigKeys.clientIp: '10.8.1.2/32, fd58:baa6:dead::2/128',
        },
      });

      expect(container.read(ipv6InEffectProvider), (
        mode: Ipv6Mode.tunnel,
        onXray: false,
        ownRoutes: false,
        next: Ipv6Mode.block,
        unread: false,
      ));
    });

    test('a config naming its own routes is read as it is', () async {
      await useConfig();
      container.read(runningTunnelConfigProvider.notifier).started({
        ConfigKeys.protocol: VpnProtocol.awg.wireName,
        VpnProtocol.awg.configDataKey: <String, Object?>{
          ConfigKeys.allowedIps: ['10.0.0.0/8'],
          ConfigKeys.clientIp: '10.8.1.2',
        },
      });

      expect(container.read(ipv6InEffectProvider).mode, Ipv6Mode.bypass);
      expect(container.read(ipv6InEffectProvider).ownRoutes, isTrue);
    });

    Future<void> connectWith(Ipv6Mode mode) async {
      await useConfig();
      await container.read(ipv6ModeControllerProvider.notifier).select(mode);
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();
    }

    Future<void> editLive(Ipv6Mode mode, {required bool taken}) async {
      channel.reconfigureAnswer = taken;
      container.listen(liveReconfigureProvider, (_, _) {});
      container.listen(unsentConfigDigestProvider, (_, _) {});
      await container.read(ipv6ModeControllerProvider.notifier).select(mode);
      await settle();
      await settle();
    }

    for (final (from, to) in [
      (Ipv6Mode.bypass, Ipv6Mode.block),
      (Ipv6Mode.block, Ipv6Mode.bypass),
    ]) {
      test('a refused live edit from ${from.name} to ${to.name} keeps the '
          'mode of the session, the edit waiting', () async {
        await connectWith(from);

        await editLive(to, taken: false);

        expect(channel.reconfiguredWith, hasLength(1));
        expect(container.read(ipv6InEffectProvider).mode, from);
        expect(container.read(ipv6InEffectProvider).next, to);
      });
    }

    test('a live edit the session took is the mode in effect', () async {
      await connectWith(Ipv6Mode.bypass);

      await editLive(Ipv6Mode.block, taken: true);

      expect(container.read(ipv6InEffectProvider).mode, Ipv6Mode.block);
      expect(container.read(ipv6InEffectProvider).next, isNull);
    });

    test('a reconnect after a refused edit carries it', () async {
      await connectWith(Ipv6Mode.bypass);
      await editLive(Ipv6Mode.block, taken: false);

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();

      expect(container.read(ipv6InEffectProvider).mode, Ipv6Mode.block);
      expect(container.read(ipv6InEffectProvider).next, isNull);
    });

    test('an edit the session took after its answer ran out is in effect '
        'once the platform names its digest', () async {
      await connectWith(Ipv6Mode.bypass);
      await editLive(Ipv6Mode.block, taken: false);
      final next = switch (container.read(activeTunnelConfigProvider)) {
        Success(:final value) => value,
        _ => fail('the active server produced no tunnel config'),
      };

      channel.emitStatus(
        ConnectionStatus.connected,
        configDigest: tunnelConfigDigest(next),
      );
      await settle();

      expect(container.read(ipv6InEffectProvider).mode, Ipv6Mode.block);
      expect(container.read(ipv6InEffectProvider).next, isNull);
    });

    test(
      'a session raised past this window is not read as the settings',
      () async {
        await useConfig();

        channel.emitStatus(ConnectionStatus.connected);
        await settle();

        expect(container.read(ipv6InEffectProvider).unread, isTrue);
      },
    );

    test(
      "a session raised past this window is taken at its engine's word",
      () async {
        await useConfig();

        channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(ipv6: Ipv6Mode.tunnel),
        );
        await settle();

        expect(container.read(ipv6InEffectProvider).unread, isFalse);
        expect(container.read(ipv6InEffectProvider).mode, Ipv6Mode.tunnel);
        expect(container.read(ipv6InEffectProvider).next, Ipv6Mode.block);
      },
    );

    test(
      'a session raised past this window under the same config is read',
      () async {
        final config = await useConfig();

        channel.emitStatus(
          ConnectionStatus.connected,
          configDigest: config[ConfigKeys.sessionConfigDigest]! as String,
        );
        await settle();

        expect(container.read(ipv6InEffectProvider).unread, isFalse);
        expect(container.read(ipv6InEffectProvider).mode, Ipv6Mode.block);
      },
    );
  });

  group('a session on a way in other than the chosen one', () {
    const onXray = ConnectionVariant(
      serverId: 'a',
      containerName: 'amnezia-xray',
    );
    const onSecondSet = ConnectionVariant(
      serverId: 'a',
      containerName: 'amnezia-awg',
      secondSet: true,
    );

    Future<void> twoWaysIn() async {
      final server = decodeServer(id: 'a', json: twoContainerServerJson());
      final awg = server.tunnelContainerNamed('amnezia-awg')!;
      await container
          .read(serversControllerProvider.notifier)
          .add(
            server.withContainer(
              awg.copyWith(
                secondObfuscation: const SecondObfuscation(
                  settings: {'Jc': '9', 'Jmin': '16', 'Jmax': '64'},
                  prepared: true,
                ),
              ),
            ),
          );
      channel.reconfigureAnswer = true;
      container.listen(liveReconfigureProvider, (_, _) {});
      container.listen(unsentConfigDigestProvider, (_, _) {});
    }

    Future<void> reportUp({RunningSession? session, String? digest}) async {
      channel.emitStatus(
        ConnectionStatus.connected,
        session: session,
        configDigest: digest,
      );
      await settle();
      await settle();
      await settle();
    }

    test('is not sent back by the window that raised it', () async {
      await twoWaysIn();
      await container
          .read(connectionStateControllerProvider.notifier)
          .raise(onSecondSet);

      await reportUp();

      expect(container.read(tunnelConfigDriftProvider), isTrue);
      expect(channel.reconfiguredWith, isEmpty);
    });

    test('is not sent back by a window that opened later', () async {
      await twoWaysIn();

      await reportUp(
        session: RunningSession(serverId: 'a', container: onXray.containerName),
        digest: 'another',
      );

      expect(container.read(tunnelConfigDriftProvider), isTrue);
      expect(channel.reconfiguredWith, isEmpty);
    });

    test('still takes an edit on the chosen way', () async {
      await twoWaysIn();

      await reportUp(
        session: const RunningSession(serverId: 'a', container: 'amnezia-awg'),
        digest: 'another',
      );

      expect(channel.reconfiguredWith, hasLength(1));
    });
  });

  group('a container a network rule named', () {
    /// The session a rule moved onto XRay from the AmneziaWG of the same
    /// server, as the service tells it.
    Future<void> reportMoved({
      String to = 'amnezia-xray',
      String? from = 'amnezia-awg',
      bool byRule = true,
      String digest = 'raised by the service',
    }) async {
      channel.emitStatus(
        ConnectionStatus.connected,
        session: RunningSession(
          serverId: 'a',
          container: to,
          baseServerId: from == null ? null : 'a',
          baseContainer: from,
          movedByNetwork: byRule,
        ),
        configDigest: digest,
      );
      for (var turn = 0; turn < 4; turn++) {
        await settle();
      }
    }

    String? chosen() =>
        container.read(activeServerProvider)?.defaultContainerName;

    Future<void> connectAtHome() async {
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: twoContainerServerJson()));
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();
    }

    test('is the chosen one there, and the old one back home', () async {
      await connectAtHome();

      await reportMoved();
      expect(chosen(), 'amnezia-xray');
      expect(container.read(sessionOnActiveServerProvider), isTrue);

      await reportMoved(to: 'amnezia-awg', from: null);
      expect(chosen(), 'amnezia-awg');
    });

    test('is not taken for a way in a fallback took', () async {
      await connectAtHome();

      await reportMoved(byRule: false, from: null);

      expect(chosen(), 'amnezia-awg');
    });

    test('carries the very config the window builds for the choice', () async {
      await connectAtHome();
      await container.read(networkServersControllerProvider.future);
      await container
          .read(networkServersControllerProvider.notifier)
          .choose(
            NetworkTransport.cellular,
            serverId: 'a',
            container: 'amnezia-xray',
          );
      Map<String, Object?> active() =>
          switch (container.read(activeTunnelConfigProvider)) {
            Success(:final value) => value,
            _ => fail('the active server produced no tunnel config'),
          };
      final config = switch (active()[ConfigKeys.networkServers]) {
        [{'config': final Map<String, Object?> config}] => config,
        final other => fail('not one server of a network: $other'),
      };

      await reportMoved(digest: '${config[ConfigKeys.sessionConfigDigest]}');

      expect(chosen(), 'amnezia-xray');
      expect(container.read(tunnelConfigDriftProvider), isFalse);
    });

    test('takes an edit along with the container it left', () async {
      await connectAtHome();
      listenForEdits();
      await reportMoved();
      channel.reconfiguredWith.clear();

      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.bypass);
      await settle();
      await settle();

      final sent = channel.reconfiguredWith.last;
      final base = readObject(sent, ConfigKeys.networkBase);
      expect(sent[ConfigKeys.sessionContainer], 'amnezia-xray');
      expect(base[ConfigKeys.sessionServerId], 'a');
      expect(
        readObject(base, 'config')[ConfigKeys.sessionContainer],
        'amnezia-awg',
      );
    });

    test('gives way to another one chosen by hand', () async {
      await connectAtHome();
      await reportMoved();
      channel.reconfigureAnswer = true;

      final servers = container.read(serversControllerProvider.notifier);
      await servers.setDefaultContainer('a', 'amnezia-awg');
      await reportMoved();
      expect(chosen(), 'amnezia-awg');

      await container
          .read(connectionStateControllerProvider.notifier)
          .followActiveContainer();
      expect(
        channel.reconfiguredWith.last[ConfigKeys.sessionContainer],
        'amnezia-awg',
      );
    });
  });

  group('the base a network rule moved the session from', () {
    Future<void> editAwayFrom(String base) async {
      await useConfig();
      await useConfig(id: 'b', name: 'Second');
      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.block);
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(
        ConnectionStatus.connected,
        session: RunningSession(serverId: 'b', baseServerId: base),
      );
      await settle();
      channel.reconfigureAnswer = true;
      container.listen(liveReconfigureProvider, (_, _) {});
      container.listen(unsentConfigDigestProvider, (_, _) {});
      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.bypass);
      await settle();
      await settle();
    }

    test('travels with an edit, built with the new settings', () async {
      await editAwayFrom('a');

      final sent = channel.reconfiguredWith.single;
      final base = sent[ConfigKeys.networkBase]! as Map<String, Object?>;
      final config = base['config']! as Map<String, Object?>;
      expect(base[ConfigKeys.sessionServerId], 'a');
      expect(config[ConfigKeys.sessionServerId], 'a');
      Object? routesOf(Map<String, Object?> config) =>
          (config[VpnProtocol.awg.configDataKey]!
              as Map<String, Object?>)[ConfigKeys.allowedIps];
      expect(routesOf(config), routesOf(sent));
      expect(routesOf(config), isNot(contains('::/0')));
      final active = switch (container.read(activeTunnelConfigProvider)) {
        Success(:final value) => value,
        _ => fail('the active server produced no tunnel config'),
      };
      expect(
        sent[ConfigKeys.sessionConfigDigest],
        active[ConfigKeys.sessionConfigDigest],
        reason: 'the base must not read as drifted settings',
      );
    });

    test('a base no longer listed is left to the session', () async {
      await editAwayFrom('gone');

      expect(
        channel.reconfiguredWith.single,
        isNot(contains(ConfigKeys.networkBase)),
      );
    });

    test('is entered by the container it was left by, until a person chooses '
        'another for it', () async {
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: twoContainerServerJson(defaultContainer: 'amnezia-xray'),
            ),
          );
      String? built() => switch (container.read(
        networkBaseConfigProvider('a', container: 'amnezia-awg'),
      )) {
        Success(:final value) => value[ConfigKeys.sessionContainer] as String?,
        _ => null,
      };
      expect(built(), 'amnezia-awg');

      container
          .read(protocolsChosenAwayProvider.notifier)
          .chose('a', 'amnezia-xray');
      expect(built(), 'amnezia-xray');
    });

    test('a session on its base sends none', () async {
      await editAwayFrom('b');

      expect(
        channel.reconfiguredWith.single,
        isNot(contains(ConfigKeys.networkBase)),
      );
    });

    test('an edit of the base alone travels to the session', () async {
      await editAwayFrom('a');
      container.listen(sessionNetworkBaseProvider, (_, _) {});
      await container
          .read(serversControllerProvider.notifier)
          .rename('a', 'Renamed');
      await settle();

      expect(channel.reconfiguredWith, hasLength(2));
      final sent = channel.reconfiguredWith.last;
      final base = sent[ConfigKeys.networkBase]! as Map<String, Object?>;
      final config = base['config']! as Map<String, Object?>;
      expect(config[ConfigKeys.description], 'Renamed');
      expect(
        sent[ConfigKeys.sessionConfigDigest],
        channel.reconfiguredWith.first[ConfigKeys.sessionConfigDigest],
      );
    });

    test('a base the session refused is no edit left waiting', () async {
      await editAwayFrom('a');
      final running = container.read(runningTunnelConfigProvider);
      container.listen(sessionNetworkBaseProvider, (_, _) {});
      channel.reconfigureAnswer = false;
      await container
          .read(serversControllerProvider.notifier)
          .rename('a', 'Renamed');
      await settle();

      expect(channel.reconfiguredWith, hasLength(2));
      expect(container.read(liveReconfigureProvider), isNull);
      expect(container.read(runningTunnelConfigProvider), same(running));
    });
  });
}
