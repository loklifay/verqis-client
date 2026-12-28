import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/host_capabilities.dart'
    as capabilities;
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/preference_reader.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/profile_policy.dart';
import 'package:verqis_client/data/traffic/rule_translation.dart';
import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/data/traffic/dpi_engine_plan.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/data/tunnel/tunnel_session.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/domain/traffic/dpi_auto_name.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';

import '../config/config_fixtures.dart';
import '../storage/in_memory_secure_store.dart';

/// Every setting off its default, since a default both sides write proves nothing.
const Map<String, Object?> _settings = <String, Object?>{
  mtuKey: 1280,
  reconnectKey: false,
  localNetworkKey: true,
  ipv6Key: 'tunnel',
  quietNotificationKey: true,
  notificationPingKey: false,
  notificationPingSecondsKey: 30,
  notificationSessionTimeKey: true,
  lockScreenNotificationKey: true,
  dualPathKey: 'always',
  ruleFlowConditionsKey: true,
  dpiBypassEverythingKey: true,
  dpiAutoLearnKey: false,
  dpiAutoStrategyKey: true,
  dpiClimbOrderKey: '[{"tls": {"split": ["1"]}}]',
  dpiManualNamesKey: <String>['blocked.example'],
  dpiEngineArgumentsKey: <String>['--payload=tls_client_hello'],
  privacyEnabledKey: true,
  privacyCategoriesKey: <String>['notification'],
  privacyKnownCategoriesKey: <String>['notification'],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferencesWithCache preferences;
  late InMemorySecureStore store;
  late ProviderContainer container;

  final server = decodeServer(id: 'home', json: amneziaServerJson());

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    for (final entry in _settings.entries) {
      await switch (entry.value) {
        final bool value => preferences.setBool(entry.key, value),
        final int value => preferences.setInt(entry.key, value),
        final List<String> value => preferences.setStringList(entry.key, value),
        final Object value => preferences.setString(entry.key, '$value'),
        null => Future<void>.value(),
      };
    }
    store = InMemorySecureStore();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        secureStoreProvider.overrideWith((ref) async => store),
        listChecksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trafficPolicyStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
      ],
    );
  });

  tearDown(() => container.dispose());

  /// What the window builds, straight out of the providers.
  Map<String, Object?> fromProviders() {
    final built = container.read(
      Provider<Result<Map<String, Object?>>>(
        (ref) => tunnelConfigOf(ref, server),
      ),
    );
    return switch (built) {
      Success(:final value) => value,
      Failure(:final failure) => fail(
        'the window refused the config: $failure',
      ),
    };
  }

  /// What the console binary builds, straight out of the document.
  Map<String, Object?> fromDocument() {
    final built =
        TunnelSessionSettings.fromPreferences(
          now: DateTime(2026, 9, 30),
          const MapPreferences(_settings),
          policy: TrafficPolicy.empty,
          trustedNetworks: const [],
          proxy: ProxyProfile.disabled,
          onDesktop: capabilities.onDesktopHost,
          routesNames: capabilities.nameRoutingSupported,
          networkRulesInService: capabilities.networkRulesInService,
          appEngineReady: false,
          dpiEngineReady: false,
          geoSetsReady: true,
        ).configFor(
          server,
          servers: <Server>[server],
          profile: null,
          fromSource: false,
        );
    return switch (built) {
      Success(:final value) => value,
      Failure(:final failure) => fail(
        'the console refused the config: $failure',
      ),
    };
  }

  test('the window and the console raise the same session', () {
    expect(fromDocument(), fromProviders());
  });

  test('an Android session carries the parts of the notification as '
      'stored', () {
    final built = TunnelSessionSettings.fromPreferences(
      now: DateTime(2026, 9, 30),
      const MapPreferences(_settings),
      policy: TrafficPolicy.empty,
      trustedNetworks: const [],
      proxy: ProxyProfile.disabled,
      onDesktop: false,
      routesNames: false,
      networkRulesInService: false,
      appEngineReady: false,
      dpiEngineReady: false,
      geoSetsReady: true,
    ).configFor(server, profile: null, fromSource: false);

    final parts =
        (built as Success<Map<String, Object?>>).value[ConfigKeys
                .notificationParts]!
            as Map<String, Object?>;
    expect(parts['ping'], isFalse);
    expect(parts['pingSeconds'], 30);
    expect(parts['sessionTime'], isTrue);
    expect(parts['speed'], isTrue);
  });

  group('a session that names a country needs the tables', () {
    TunnelSessionSettings settings({
      required bool? installed,
      GeoSets geoSets = GeoSets.empty,
    }) => TunnelSessionSettings.fromPreferences(
      now: DateTime(2026, 9, 30),
      const MapPreferences(_settings),
      policy: TrafficPolicy(
        rules: <TrafficRule>[
          TrafficRule(
            kind: RuleKind.geoip,
            value: 'ru',
            direction: RuleDirection.bypass,
          ),
        ],
        rulesEnabled: true,
      ),
      trustedNetworks: const [],
      proxy: ProxyProfile.disabled,
      onDesktop: true,
      routesNames: true,
      networkRulesInService: true,
      appEngineReady: false,
      dpiEngineReady: false,
      geoSetsReady: installed,
      geoSets: geoSets,
    );

    test('and is refused in words when they are not there', () {
      final built = settings(installed: false)
          .configFor(server, profile: null, fromSource: false);

      expect(
        (built as Failure<Map<String, Object?>>).failure,
        const ConfigFailure(ConfigFailureReason.geoTablesMissing),
      );
    });

    test('and is refused by name when the tables lack it', () {
      final built = settings(
        installed: true,
        geoSets: const GeoSets(countries: ['de'], categories: ['google']),
      ).configFor(server, profile: null, fromSource: false);

      expect(
        (built as Failure<Map<String, Object?>>).failure,
        isA<ConfigFailure>()
            .having(
              (f) => f.reason,
              'reason',
              ConfigFailureReason.geoSetUnknown,
            )
            .having((f) => f.detail, 'detail', 'ru'),
      );
    });

    test('and is raised when they are', () {
      expect(
        settings(installed: true)
            .configFor(server, profile: null, fromSource: false),
        isA<Success<Map<String, Object?>>>(),
      );
    });

    test('and so does the accepted set of its subscription', () {
      final unruled = TunnelSessionSettings.fromPreferences(
        now: DateTime(2026, 9, 30),
        const MapPreferences(_settings),
        policy: TrafficPolicy.empty,
        trustedNetworks: const [],
        proxy: ProxyProfile.disabled,
        onDesktop: true,
        routesNames: true,
        networkRulesInService: true,
        appEngineReady: false,
        dpiEngineReady: false,
        geoSetsReady: false,
      );

      expect(
        unruled.configFor(server, profile: null, fromSource: true),
        isA<Success<Map<String, Object?>>>(),
      );
      expect(
        (unruled.configFor(
          server,
          profile: null,
          fromSource: true,
          providerRules: const [
            TrafficRule(
              kind: RuleKind.geoip,
              value: 'ru',
              direction: RuleDirection.bypass,
            ),
          ],
        ) as Failure<Map<String, Object?>>).failure,
        const ConfigFailure(ConfigFailureReason.geoTablesMissing),
      );
    });

    test('and is not refused while nothing is known about them', () {
      expect(
        settings(installed: null)
            .configFor(server, profile: null, fromSource: false),
        isA<Success<Map<String, Object?>>>(),
      );
    });
  });

  test('with the advanced rules off a rule held to a protocol stays home', () {
    final held = TrafficRule(
      kind: RuleKind.zone,
      value: 'youtube.com',
      direction: RuleDirection.block,
      flow: FlowCondition.of(network: RuleNetwork.udp),
    );
    const plain = TrafficRule(
      kind: RuleKind.zone,
      value: 'example.ru',
      direction: RuleDirection.bypass,
    );
    final rules = SessionRules(rulesEnabled: true, rules: [held, plain]);
    final profile = SettingsProfile(id: 'p1', name: 'Abroad', rules: rules);

    String sent(
      Map<String, Object?> stored, {
      required Server server,
      required bool onDesktop,
      required SettingsProfile? profile,
    }) {
      final built = TunnelSessionSettings.fromPreferences(
        now: DateTime(2026, 12, 12),
        MapPreferences(stored),
        policy: profile == null
            ? TrafficPolicy.of(session: SessionPolicy(rules: rules))
            : TrafficPolicy.empty,
        trustedNetworks: const [],
        proxy: ProxyProfile.disabled,
        onDesktop: onDesktop,
        routesNames: true,
        networkRulesInService: false,
        appEngineReady: false,
        dpiEngineReady: false,
        geoSetsReady: true,
      ).configFor(server, profile: profile, fromSource: false);
      return jsonEncode((built as Success<Map<String, Object?>>).value);
    }

    for (final server in [
      server,
      decodeServer(id: 'x', json: xrayIssuedServerJson()),
    ]) {
      for (final onDesktop in [false, true]) {
        for (final profile in [null, profile]) {
          final off = sent(
            const {},
            server: server,
            onDesktop: onDesktop,
            profile: profile,
          );
          final on = sent(
            const {ruleFlowConditionsKey: true},
            server: server,
            onDesktop: onDesktop,
            profile: profile,
          );

          expect(
            off,
            allOf(contains('example.ru'), isNot(contains('youtube'))),
          );
          expect(on, allOf(contains('example.ru'), contains('youtube.com')));
        }
      }
    }
  });

  group('a zone asked of a resolver of the local network', () {
    const zone = ResolverRule(
      kind: RuleKind.zone,
      value: 'corp.example',
      resolver: '10.0.0.53',
    );
    final xray = decodeServer(id: 'x', json: xrayIssuedServerJson());

    /// The directions the session gives the zone.
    Set<String> directions(
      Server server, {
      List<ResolverRule> resolverRules = const [zone],
      List<TrafficRule> rules = const [],
      bool rulesEnabled = true,
      bool onDesktop = true,
      SettingsProfile? profile,
      List<TrafficRule> providerRules = const [],
    }) {
      final built =
          TunnelSessionSettings.fromPreferences(
            now: DateTime(2026, 12, 12),
            const MapPreferences({}),
            policy: TrafficPolicy(
              rulesEnabled: rulesEnabled,
              rules: rules,
              resolverRules: resolverRules,
            ),
            trustedNetworks: const [],
            proxy: ProxyProfile.disabled,
            onDesktop: onDesktop,
            routesNames: true,
            networkRulesInService: false,
            appEngineReady: false,
            dpiEngineReady: false,
            geoSetsReady: true,
          ).configFor(
            server,
            profile: profile,
            fromSource: false,
            providerRules: providerRules,
          );
      final config = (built as Success<Map<String, Object?>>).value;
      return {
        for (final rule in [
          ...?config[SplitTunnelKeys.domainRules] as List<Object?>?,
        ])
          if (rule case {
            'value': 'corp.example',
            'direction': final String direction,
          })
            direction,
        for (final match in RegExp(
          r'amnezia:zone:(\w+)',
        ).allMatches(jsonEncode(config)))
          match.group(1)!,
      };
    }

    const own = TrafficRule(
      kind: RuleKind.zone,
      value: 'corp.example',
      direction: RuleDirection.tunnel,
    );

    test('goes past the tunnel while the rule acts', () {
      for (final server in [server, xray]) {
        expect(directions(server), {'bypass'});
        expect(directions(server, resolverRules: const []), isEmpty);
        expect(
          directions(server, resolverRules: [zone.copyWith(enabled: false)]),
          isEmpty,
        );
        expect(directions(server, rulesEnabled: false), isEmpty);
      }
    });

    test('goes where a rule of its own sends it', () {
      for (final server in [server, xray]) {
        expect(
          directions(server, rules: const [own]),
          isNot(contains('bypass')),
        );
      }
    });

    test('goes past the tunnel on a phone as well', () {
      for (final server in [server, xray]) {
        expect(directions(server, onDesktop: false), {'bypass'});
      }
    });

    test('is not brought into force by the rules of a subscription', () {
      expect(
        directions(
          server,
          rulesEnabled: false,
          providerRules: const [
            TrafficRule(
              kind: RuleKind.zone,
              value: 'other.example',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
        isEmpty,
      );
    });

    test('follows the DNS of one profile under the rules of another', () {
      const dns = SettingsProfile(
        id: 'p1',
        name: 'Office',
        dns: SessionDns(resolverRules: [zone]),
      );
      const ruled = SettingsProfile(
        id: 'p2',
        name: 'Abroad',
        rules: SessionRules(rulesEnabled: true, rules: [own]),
      );

      expect(directions(server, resolverRules: const [], profile: dns), {
        'bypass',
      });
      expect(directions(server, profile: ruled), isNot(contains('bypass')));
    });
  });

  test('a name that climbed a day ago goes out a rung lower', () {
    final climbed = DateTime(2026, 9, 29);
    final settings = TunnelSessionSettings.fromPreferences(
      now: climbed.add(const Duration(days: 1)),
      MapPreferences(<String, Object?>{
        dpiBypassEnabledKey: true,
        dpiAutoNamesKey: <String>[
          'blocked.example	2	${climbed.millisecondsSinceEpoch}			4t',
        ],
      }),
      policy: TrafficPolicy.empty,
      trustedNetworks: const [],
      proxy: ProxyProfile.disabled,
      onDesktop: false,
      routesNames: true,
      networkRulesInService: false,
      appEngineReady: false,
      dpiEngineReady: false,
      geoSetsReady: true,
    );

    expect(settings.autoBypassNames, [
      const DpiAutoName('blocked.example', rung: 1, path: '4t'),
    ]);
  });

  group('names resolved on the device', () {
    final until = DateTime(2026, 9, 30, 12);

    Map<String, Object?> configAt(DateTime now, Server server) {
      final built = TunnelSessionSettings.fromPreferences(
        now: now,
        const MapPreferences(<String, Object?>{}),
        policy: TrafficPolicy.empty,
        trustedNetworks: const [],
        proxy: ProxyProfile.disabled,
        onDesktop: false,
        routesNames: true,
        networkRulesInService: false,
        appEngineReady: false,
        dpiEngineReady: false,
        geoSetsReady: true,
      ).configFor(server, profile: null, fromSource: false);
      return switch (built) {
        Success(:final value) => value,
        Failure(:final failure) => fail('the config was refused: $failure'),
      };
    }

    Object? strategyAt(DateTime now) {
      final xray = decodeServer(
        id: 'xray',
        json: xrayIssuedServerJson(),
      ).copyWith(namesOnDeviceUntil: until);
      final data =
          configAt(now, xray)['xray_config_data']! as Map<String, Object?>;
      final document =
          jsonDecode(data['config']! as String) as Map<String, Object?>;
      return ((document['outbounds']! as List).first
          as Map<String, Object?>)['targetStrategy'];
    }

    test('give an XRay server addresses while they hold', () {
      expect(strategyAt(until.subtract(const Duration(hours: 1))), 'UseIPv4v6');
    });

    test('run out by themselves, with nothing written', () {
      expect(strategyAt(until.add(const Duration(hours: 1))), isNull);
    });

    test('change nothing for AmneziaWG', () {
      final now = until.subtract(const Duration(hours: 1));

      expect(
        configAt(now, server.copyWith(namesOnDeviceUntil: until)),
        configAt(now, server),
      );
    });
  });

  test('an empty document reads as the defaults the providers hold', () {
    final settings = TunnelSessionSettings.fromPreferences(
      now: DateTime(2026, 9, 30),
      const MapPreferences(<String, Object?>{}),
      policy: TrafficPolicy.empty,
      trustedNetworks: const [],
      proxy: ProxyProfile.disabled,
      onDesktop: true,
      routesNames: true,
      networkRulesInService: true,
      appEngineReady: false,
      dpiEngineReady: false,
      geoSetsReady: true,
    );

    expect(settings.mtu, isNull);
    expect(settings.reconnectOnNetworkChange, isTrue);
    expect(settings.dpiStrategy, DpiStrategy.none);
    expect(settings.autoBypassNames, isNull);
    expect(settings.dpiClimb, isEmpty);
  });

  group('a set that fakes a stream', () {
    const faking = '{"tls": {"split": ["-1"], "fake": true}}';
    const cutting = '{"tls": {"split": ["1"]}}';

    TunnelSessionSettings built({required bool accepted}) =>
        TunnelSessionSettings.fromPreferences(
          now: DateTime(2026, 11, 6),
          MapPreferences(<String, Object?>{
            dpiBypassEnabledKey: true,
            dpiAutoStrategyKey: true,
            dpiStrategyKey: faking,
            dpiClimbOrderKey: '[$faking, $cutting]',
            if (accepted) experimentalAcceptedKey: <String>['dpiFakeStream'],
          }),
          policy: TrafficPolicy.empty,
          trustedNetworks: const [],
          proxy: ProxyProfile.disabled,
          onDesktop: false,
          routesNames: true,
          networkRulesInService: false,
          appEngineReady: false,
          dpiEngineReady: false,
          geoSetsReady: true,
        );

    test('is written without the fake, in its place, before its price is '
        'accepted', () {
      final settings = built(accepted: false);

      expect(settings.dpiClimb.map((strategy) => strategy.fakesStream), [
        false,
        false,
      ]);
      expect(settings.dpiClimb.map((strategy) => strategy.tls.split), [
        ['-1'],
        ['1'],
      ], reason: 'a learned rung is a place on the climb');
      expect(settings.dpiStrategy.fakesStream, isFalse);
      expect(settings.dpiStrategy.tls.split, ['-1']);
    });

    test('is written for a service without the fake on either platform, the '
        'cuts and the datagrams left', () {
      for (final onDesktop in [false, true]) {
        for (final accepted in [false, true]) {
          final built =
              TunnelSessionSettings.fromPreferences(
                now: DateTime(2026, 12, 20),
                MapPreferences(<String, Object?>{
                  dpiBypassEnabledKey: true,
                  dpiServicesKey: <String>['youtube'],
                  if (accepted)
                    experimentalAcceptedKey: <String>['dpiFakeStream'],
                }),
                policy: TrafficPolicy.empty,
                trustedNetworks: const [],
                proxy: ProxyProfile.disabled,
                onDesktop: onDesktop,
                routesNames: true,
                networkRulesInService: false,
                appEngineReady: false,
                dpiEngineReady: onDesktop,
                geoSetsReady: true,
              ).configFor(
                decodeServer(id: 'a', json: amneziaServerJson()),
                fromSource: false,
                profile: null,
              );

          final config = switch (built) {
            Success(:final value) => value,
            Failure(:final failure) => throw failure,
          };
          final written = onDesktop
              ? readObjectList(
                  readObject(config, DpiEngineKeys.plan),
                  DpiEngineKeys.profiles,
                ).single[DpiEngineKeys.strategy]
              : readObject(config, DpiKeys.strategies)['youtube'];
          final strategy = decodeDpiStrategy(written! as Map<String, Object?>);
          expect(strategy.fakesStream, accepted, reason: 'desktop $onDesktop');
          expect(strategy.tls.split, ['-1']);
          expect(strategy.datagram?.repeats, 2);
        }
      }
    });

    test('is climbed to and written once it is', () {
      final settings = built(accepted: true);

      expect(settings.dpiClimb, hasLength(2));
      expect(settings.dpiStrategy.fakesStream, isTrue);
    });
  });

  group('a server given a profile', () {
    const profiles = SettingsProfiles(
      profiles: [
        SettingsProfile(
          id: 'p1',
          name: 'Work',
          dns: SessionDns(tunnelOnlyDns: true),
          network: SessionNetwork(mtu: 1300),
        ),
      ],
      servers: {'home': 'p1'},
    );

    ProviderContainer withProfiles(InMemorySecureStore profileStore) {
      unawaited(preferences.setBool(profilesEnabledKey, true));
      final profiled = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          secureStoreProvider.overrideWith((ref) async => store),
          listChecksStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(),
          ),
          trafficPolicyStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(),
          ),
          settingsProfilesStoreProvider.overrideWith(
            (ref) async => profileStore,
          ),
        ],
      );
      addTearDown(profiled.dispose);
      return profiled;
    }

    Result<Map<String, Object?>> windowBuilds(ProviderContainer profiled) =>
        profiled.read(
          Provider<Result<Map<String, Object?>>>(
            (ref) => tunnelConfigOf(ref, server),
          ),
        );

    test(
      'the window and the console raise it under the profile alike',
      () async {
        final standard = fromProviders();
        final profiled = withProfiles(
          InMemorySecureStore(entries: storedProfilesDocument(profiles)),
        );
        await profiled.read(settingsProfilesControllerProvider.future);

        final window = windowBuilds(profiled);
        final console =
            TunnelSessionSettings.fromPreferences(
              now: DateTime(2026, 9, 30),
              const MapPreferences(_settings),
              policy: TrafficPolicy.empty,
              trustedNetworks: const [],
              proxy: ProxyProfile.disabled,
              onDesktop: capabilities.onDesktopHost,
              routesNames: capabilities.nameRoutingSupported,
              networkRulesInService: capabilities.networkRulesInService,
              appEngineReady: false,
              dpiEngineReady: false,
              geoSetsReady: true,
            ).configFor(
              server,
              servers: <Server>[server],
              profile: sessionProfile(profiles, ServerCatalog.empty, server),
              fromSource: false,
            );

        final raised = (window as Success<Map<String, Object?>>).value;
        expect(raised, (console as Success<Map<String, Object?>>).value);
        expect(raised, isNot(standard));
        expect(raised['tunnelOnlyDns'], isTrue);
        expect(jsonEncode(raised), contains('"mtu":"1300"'));
      },
    );

    test('a profile document that does not read refuses the session', () async {
      final profiled = withProfiles(
        InMemorySecureStore(
          loadFailure: const StorageFailure(StorageFailureReason.unreadable),
        ),
      );
      await profiled.read(settingsProfilesControllerProvider.future);

      expect(
        windowBuilds(profiled),
        isA<Failure<Map<String, Object?>>>().having(
          (failure) => failure.failure,
          'failure',
          isA<StorageFailure>(),
        ),
      );
    });
  });
}
