import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/port_range_codec.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/features/home/live_reconfigure_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/net/https_fetch.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/data/tunnel/xray_probe_answers.dart';
import 'package:verqis_client/domain/connection/connection_fallback.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/connection/handshake_threshold.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/server/fallback_scope.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/obfuscation_handover.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/next_attempt_providers.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/servers/subscription_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/storage/held_store.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// Just past the threshold, and short of the pause that follows a verdict.
const Duration _window = Duration(seconds: 21);

/// Past the growing pause and the previous tunnel's stop, short of the next
/// window.
const Duration _pause = Duration(seconds: 15);

const String _panel = 'https://panel.example/s';

final DateTime _epoch = DateTime.utc(2000);

const NetworkFingerprint _home = NetworkFingerprint(
  transport: NetworkTransport.wifi,
  subnet: '192.168.1.0/24',
  gateway: '192.168.1.1',
);

const NetworkFingerprint _road = NetworkFingerprint(
  transport: NetworkTransport.cellular,
);

HttpsAnswer _offering(List<String> hosts) => (
  body: [
    for (final host in hosts) 'trojan://secret@$host:443?security=tls#$host',
  ].join('\n'),
  headers: const <String, String>{},
  failure: null,
);

/// XRay behind a balancer that picks among [tags], in this order.
Map<String, Object?> _balancerServerJson(List<String> tags) {
  final document = xrayDocument();
  return xrayIssuedServerJson(
    document: {
      ...document,
      'outbounds': [
        if (document['outbounds'] case [final Map<String, Object?> vless])
          for (final tag in tags) {...vless, 'tag': tag},
      ],
      'routing': {
        'balancers': [
          {
            'tag': 'auto',
            'selector': ['cand-'],
            'strategy': {'type': 'leastPing'},
          },
        ],
        'rules': [
          {'network': 'tcp,udp', 'balancerTag': 'auto'},
        ],
      },
    },
  );
}

Server _banded(Server server, ServerPortRange range) {
  final awg = server.tunnelContainerNamed('amnezia-awg');
  if (awg == null) fail('no AmneziaWG container');
  return server.withContainer(
    awg.copyWith(patches: {ServerPatchId.portRange: encodePortRange(range)}),
  );
}

int? _portOf(Map<String, Object?> config) =>
    readInt(readObject(config, VpnProtocol.awg.configDataKey), ConfigKeys.port);

/// By the tag of the branch a probe document leads with.
FreezeVerdict? Function(String document) _byBranch(
  Map<String, FreezeVerdict> verdicts,
) =>
    (document) => switch (jsonDecode(document)) {
      {'outbounds': [{'tag': final String tag}, ...]} => verdicts[tag],
      _ => null,
    };

/// Built inside the test body: a container made in `setUp` hangs a widget test.
final class _Chain {
  _Chain(this.channel, this.container, this.servers);

  final FakeTunnelChannel channel;
  final ProviderContainer container;
  final HeldStore servers;

  /// By host, silent for the rest.
  Map<String, Duration> answers = const {};

  /// What a probe waits on before it answers.
  Future<void>? hold;

  /// By host, ahead of [hold].
  Map<String, Future<void>> holdsByHost = const {};

  int probes = 0;

  NetworkFingerprint? network;

  /// What a look at the network waits on before it answers.
  Future<void>? networkHeld;

  HttpsAnswer offered = _offering(['nl.example.org', 'de.example.org']);

  /// What the provider waits on before it answers.
  Future<void>? offerHeld;

  int fetches = 0;

  Future<HttpsAnswer> fetch() async {
    fetches += 1;
    await offerHeld;
    return offered;
  }

  Future<ProbeResult> probe(ProbeTarget target) async {
    probes += 1;
    await ((target is HandshakeTarget ? holdsByHost[target.host] : null) ??
        hold);
    final time = target is HandshakeTarget ? answers[target.host] : null;
    return time == null ? const ProbeSilence() : ProbeAnswered(time);
  }

  String? get activeId => container.read(activeServerProvider)?.id;

  /// One server per host, the first chosen.
  Future<void> subscribe(
    List<String> hosts,
    SubscriptionPick pick, {
    bool xray = false,
  }) async {
    offered = (
      body: null,
      headers: const <String, String>{},
      failure: HttpsFetchFailure.unreachable,
    );
    final servers = container.read(serversControllerProvider.notifier);
    await servers.settleSubscription(
      ServerGroup(
        id: 'sub',
        name: 'Provider',
        source: SubscriptionSource(url: 'https://panel.example/s', pick: pick),
      ),
      [
        for (final host in hosts)
          decodeServer(
            id: host,
            json: xray
                ? {
                    ...xrayIssuedServerJson(document: xrayDocument(host: host)),
                    'hostName': host,
                  }
                : amneziaServerJson(host: host),
          ),
      ],
    );
    await servers.activate(hosts.first);
  }

  FallbackState get state =>
      container.read(connectionFallbackControllerProvider);

  ConnectionStatus get status =>
      container.read(connectionStateControllerProvider);

  Future<void> connect() =>
      container.read(connectionFallbackControllerProvider.notifier).connect();

  Future<void> disconnectByHand() => container
      .read(connectionFallbackControllerProvider.notifier)
      .disconnect();

  Future<void> pressTheButton() =>
      container.read(connectionFallbackControllerProvider.notifier).toggle();

  Future<void> addServer(String id, Map<String, Object?> json) => container
      .read(serversControllerProvider.notifier)
      .add(decodeServer(id: id, json: json));

  /// Its AmneziaWG container holding a set its server prepared.
  Future<void> addServerWithSecondSet(
    String id,
    Map<String, Object?> json, {
    ServerPortRange? range,
  }) {
    final decoded = decodeServer(id: id, json: json);
    final server = range == null ? decoded : _banded(decoded, range);
    final awg = server.tunnelContainerNamed('amnezia-awg');
    if (awg == null) fail('no AmneziaWG container');
    return container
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
  }

  Future<void> profile(String serverId, String dns) async {
    await container
        .read(profilesEnabledControllerProvider.notifier)
        .set(enabled: true);
    final profiles = container.read(
      settingsProfilesControllerProvider.notifier,
    );
    await container.read(settingsProfilesControllerProvider.future);
    final created = await profiles.create(serverId);
    if (created case Success(:final value)) {
      await profiles.editProfile(
        value.id,
        (profile) => profile.copyWith(dns: SessionDns(primaryDns: dns)),
      );
      await profiles.assignServer(serverId, value.id);
    } else {
      fail('the profile was not created');
    }
  }

  /// `b` entered through `a` first and `c` where that is silent.
  Future<void> addChainWithSpareEntry() async {
    await addServer('a', amneziaServerJson(host: '203.0.113.21'));
    await addServer('c', amneziaServerJson(host: '203.0.113.23'));
    final server = decodeServer(
      id: 'b',
      json: twoContainerServerJson(host: '203.0.113.22'),
    );
    final awg = server.tunnelContainerNamed('amnezia-awg');
    if (awg == null) fail('no AmneziaWG container');
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(
      server.withContainer(
        awg.copyWith(
          clientEntry: const ClientEntry(
            serverId: 'a',
            container: 'amnezia-awg',
          ),
          spareEntry: const ClientEntry(
            serverId: 'c',
            container: 'amnezia-awg',
          ),
        ),
      ),
    );
    await servers.activate('b');
    await scope('b', FallbackScope.server);
  }

  /// The hosts the sessions raised so far entered through, null for straight.
  List<Object?> get entriesRaised => [
    for (final config in channel.startedWith)
      switch (config[ConfigKeys.clientEntry]) {
        final Map<String, Object?> entry => entry[ConfigKeys.hostName],
        _ => null,
      },
  ];

  Future<void> walkOff() => container
      .read(connectionFallbackEnabledControllerProvider.notifier)
      .set(enabled: false);

  /// The way in each raise so far left the platform to take by itself, null
  /// for none.
  List<String?> get sparesLeft => [
    for (final config in channel.startedWith)
      switch (config[ConfigKeys.spareVariant]) {
        {'config': {ConfigKeys.sessionVariant: final String variant}} =>
          variant,
        _ => null,
      },
  ];

  List<int?> get portsRaised => [
    for (final config in channel.startedWith) _portOf(config),
  ];

  List<Object?> get resolversRaised => [
    for (final config in channel.startedWith) config[ConfigKeys.dns1],
  ];

  /// The containers raised so far, in the order they came.
  List<Object?> get containersRaised => [
    for (final config in channel.startedWith)
      config[ConfigKeys.sessionContainer],
  ];

  Future<void> scope(String id, FallbackScope scope) => container
      .read(serversControllerProvider.notifier)
      .setFallbackScope(id, scope);

  /// The servers raised so far, each once, in the order they came.
  Set<Object?> get serversRaised => {
    for (final config in channel.startedWith)
      config[ConfigKeys.sessionServerId],
  };

  void reportSilence() {
    channel.emitStatus(ConnectionStatus.connected);
    channel.emitStatistics(receivedBytes: 0, sentBytes: 2048);
  }

  void reportAnswer() {
    channel.emitStatus(ConnectionStatus.connected);
    channel.emitStatistics(
      receivedBytes: 4096,
      sentBytes: 2048,
      lastHandshake: DateTime.now(),
    );
  }

  /// Past the pause after a verdict, which doubles with every failure.
  Future<void> untilNextRaise(WidgetTester tester) async {
    final raised = channel.startedWith.length;
    for (var second = 0; second < 60; second++) {
      if (channel.startedWith.length > raised) return;
      await tester.pump(const Duration(seconds: 1));
    }
    fail('the next way in was never raised');
  }

  Future<void> runOut(WidgetTester tester) async {
    await addServer('a', twoContainerServerJson());
    await connect();
    await tester.pump();
    for (var attempt = 0; attempt < 3; attempt++) {
      reportSilence();
      await tester.pump();
      await tester.pump(_window);
      await tester.pump(_pause);
    }
    expect(state.phase, FallbackPhase.exhausted);
  }

  Future<void> chooseStrictMode({bool? exhaustionOpens}) async {
    final policy = container.read(trafficPolicyControllerProvider.notifier);
    await container.read(trafficPolicyControllerProvider.future);
    await policy.setKillSwitch(KillSwitchMode.strict);
    if (exhaustionOpens != null) {
      await policy.setExhaustionOpensNetwork(opens: exhaustionOpens);
    }
  }

  /// The first way in stays silent and the second holds.
  Future<ConnectionVariant?> holdTheSecond(WidgetTester tester) async {
    await connect();
    await tester.pump();
    reportSilence();
    await tester.pump();
    await tester.pump(_window);
    await untilNextRaise(tester);
    final held = state.current;
    reportAnswer();
    await tester.pump();
    await tester.pump(_window);
    expect(state.phase, FallbackPhase.idle);
    await disconnectByHand();
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
    return held;
  }

  /// The first way in goes silent under [_home], and the network is lost and
  /// back as [returned] in the pause after it.
  Future<void> loseTheNetworkInThePause(
    WidgetTester tester,
    NetworkFingerprint returned,
  ) async {
    reportSilence();
    await tester.pump();
    await tester.pump(_window);
    channel.emitStatus(
      ConnectionStatus.disconnected,
      network: NetworkReachability.unvalidated,
    );
    await tester.pump();
    await tester.pump(_pause);
    expect(state.phase, FallbackPhase.offline);
    network = returned;
    channel.emitStatus(
      ConnectionStatus.disconnected,
      network: NetworkReachability.validated,
    );
    await untilNextRaise(tester);
  }

  /// A session that answered after [rise] and was held.
  Future<void> holdAfter(WidgetTester tester, Duration rise) async {
    await connect();
    await tester.pump();
    await tester.pump(rise);
    reportAnswer();
    await tester.pump();
    await tester.pump(
      container.read(handshakeThresholdControllerProvider).value,
    );
    expect(state.phase, FallbackPhase.idle);
    await disconnectByHand();
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  }

  List<Duration> get rises =>
      container.read(handshakeThresholdControllerProvider).rises;

  Set<ConnectionVariant> struckOn(NetworkFingerprint network) => container
      .read(variantStrikesControllerProvider)
      .variantsOn(network, DateTime.now());

  Set<String> struckServersOn(NetworkFingerprint network) => container
      .read(variantStrikesControllerProvider)
      .serversOn(network, DateTime.now());

  Future<void> followPanel() async {
    final added = await container
        .read(subscriptionsControllerProvider.notifier)
        .add(_panel);
    expect(added, isA<Success<String>>());
  }

  /// Every way in stays silent until none is left.
  Future<void> walkOut(WidgetTester tester) async {
    for (var attempt = 0; attempt < 12; attempt++) {
      if (state.phase == FallbackPhase.exhausted) return;
      reportSilence();
      await tester.pump();
      await tester.pump(_window);
      await tester.pump(_pause);
    }
    expect(state.phase, FallbackPhase.exhausted);
  }

  void reportFailure() =>
      channel.emitFailure(const TunnelFailure(TunnelFailureReason.startFailed));

  /// From the tile, the widget, the notification, the console or another
  /// client.
  void reportStoppedElsewhere() =>
      channel.emitStatus(ConnectionStatus.disconnected, stopAsked: true);
}

Future<_Chain> _chain({bool? onDesktop}) async {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );
  final channel = FakeTunnelChannel();
  final servers = HeldStore(
    InMemorySecureStore(),
    holds: StoreOperation.update,
  );
  _Chain? chain;
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      tunnelChannelProvider.overrideWithValue(channel),
      if (onDesktop != null) onDesktopHostProvider.overrideWithValue(onDesktop),
      secureStoreProvider.overrideWith((ref) async => servers),
      settingsProfilesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      listChecksStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      trafficPolicyStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      trustedNetworksStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      providerRulesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      receivedProviderRulesStoreProvider.overrideWith(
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
      localCopiesStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      proxyProfileStoreProvider.overrideWith(
        (ref) async => InMemorySecureStore(),
      ),
      probeRunnerProvider.overrideWithValue(
        (target, {until}) =>
            chain?.probe(target) ?? Future.value(const ProbeSilence()),
      ),
      subscriptionFetchProvider.overrideWithValue(
        (url, headers, {required limit, hostHeaders = const {}}) =>
            chain?.fetch() ??
            Future.value((
              body: null,
              headers: const <String, String>{},
              failure: HttpsFetchFailure.unreachable,
            )),
      ),
      currentNetworkProvider.overrideWith((ref) async {
        await chain?.networkHeld;
        final network = chain?.network;
        return network == null
            ? null
            : (
                fingerprint: network,
                name: null,
                metered: false,
                routerMac: null,
              );
      }),
      // The pumped time, as a Stopwatch runs on the machine's own.
      riseClockProvider.overrideWithValue(
        () => TestWidgetsFlutterBinding.instance.clock.now().difference(_epoch),
      ),
    ],
  );
  container.read(connectionStateControllerProvider);
  container.read(connectionFallbackControllerProvider);
  container.read(tunnelStatisticsControllerProvider);
  // The walk is off by default.
  await container
      .read(connectionFallbackEnabledControllerProvider.notifier)
      .set(enabled: true);
  return chain = _Chain(channel, container, servers);
}

/// Disposed in the body: the binding checks pending timers before tear-downs.
Future<void> _withChain(
  Future<void> Function(_Chain chain) body, {
  bool? onDesktop,
}) async {
  final chain = await _chain(onDesktop: onDesktop);
  try {
    await body(chain);
  } finally {
    chain.container.dispose();
    await chain.channel.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the chain', () {
    testWidgets(
      'one way in that works is not a chain at all',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();

        chain.reportAnswer();
        await tester.pump();

        expect(chain.state.isFallingBack, isFalse);
        expect(chain.channel.startedWith, hasLength(1));

        await tester.pump(_window);
        expect(chain.state.phase, FallbackPhase.idle);
      }),
    );

    testWidgets(
      'the second set of a silent container is tried, and kept once it holds',
      (tester) => _withChain((chain) async {
        await chain.addServerWithSecondSet('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        await chain.untilNextRaise(tester);

        expect(chain.state.current?.secondSet, isTrue);
        expect(
          jsonEncode(chain.channel.startedWith.last),
          contains('"Jc":"9"'),
        );

        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        final kept = chain.container
            .read(serversControllerProvider)
            .value
            ?.servers
            .single
            .containers
            .single;
        expect(kept?.protocolConfig.client['Jc'], '9');
        expect(kept?.secondObfuscation?.prepared, isFalse);
        expect(
          chain.container.read(lastGoodVariantControllerProvider).anywhere,
          const ConnectionVariant(serverId: 'a', containerName: 'amnezia-awg'),
        );
      }),
    );

    testWidgets(
      'with the walk off the second set is still tried, and nothing else',
      (tester) => _withChain((chain) async {
        await chain.walkOff();
        await chain.addServerWithSecondSet('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        await chain.untilNextRaise(tester);

        expect(chain.state.current?.secondSet, isTrue);

        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        await tester.pump(_pause);

        expect(chain.containersRaised, ['amnezia-awg', 'amnezia-awg']);
      }),
    );

    for (final (name, range, matches) in <(String, ServerPortRange?, Matcher)>[
      (
        'the port chosen by hand',
        const ServerPortRange(
          ports: PortRange(20000, 20100),
          selection: PortSelection.fixed,
          fixedPort: 20042,
        ),
        equals(20042),
      ),
      (
        'one port drawn from the band',
        const ServerPortRange(ports: PortRange(20000, 20100)),
        inInclusiveRange(20000, 20100),
      ),
      ('the port of the config without a band', null, equals(55424)),
    ]) {
      testWidgets(
        'with the walk off both sets enter by $name',
        (tester) => _withChain((chain) async {
          await chain.walkOff();
          await chain.addServerWithSecondSet(
            'a',
            amneziaServerJson(),
            range: range,
          );
          await chain.connect();
          await tester.pump();
          chain.reportSilence();
          await tester.pump();
          await tester.pump(_window);
          await chain.untilNextRaise(tester);

          final ports = chain.portsRaised;
          expect(ports, hasLength(2));
          expect(ports.toSet().single, matches);
          await chain.disconnectByHand();
        }),
      );
    }

    testWidgets(
      'a silent tunnel is judged and the next way in is tried',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.trying);

        await tester.pump(_window);
        expect(chain.state.phase, FallbackPhase.waiting);
        expect(chain.state.tried.single.failure, VariantFailure.noHandshake);
        expect(chain.state.current?.containerName, 'amnezia-xray');

        await tester.pump(_pause);
        expect(chain.channel.startedWith, hasLength(2));
      }),
    );

    testWidgets(
      'a start held for a network is judged only once the network came',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(
          ConnectionStatus.connecting,
          stage: ConnectingStage.waitingForNetwork,
        );
        await tester.pump();

        await tester.pump(_window * 3);
        expect(chain.state.phase, FallbackPhase.trying);
        expect(chain.state.tried, isEmpty);

        chain.channel.emitStatus(ConnectionStatus.connecting);
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        expect(chain.state.tried.single.failure, VariantFailure.noHandshake);
        await tester.pump(_pause);
      }),
    );

    testWidgets(
      'it walks six ways in and stops at the one that holds',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.addServer(
          'b',
          twoContainerServerJson(host: '203.0.113.20'),
        );
        await chain.scope('b', FallbackScope.list);
        await chain.connect();
        await tester.pump();

        expect(chain.state.total, 6);

        for (var attempt = 0; attempt < 5; attempt++) {
          chain.reportSilence();
          await tester.pump();
          await tester.pump(_window);
          await chain.untilNextRaise(tester);
        }

        expect(chain.state.tried, hasLength(5));
        expect(chain.state.position, 6);
        final held = chain.state.current;

        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(
          chain.container.read(lastGoodVariantControllerProvider).anywhere,
          held,
        );
        expect(chain.container.read(activeServerProvider)?.id, held?.serverId);
      }),
    );

    testWidgets(
      'what held on this network goes first, whatever held elsewhere since',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.network = const NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '192.168.1.0/24',
          gateway: '192.168.1.1',
        );
        final atHome = await chain.holdTheSecond(tester);
        chain.network = const NetworkFingerprint(
          transport: NetworkTransport.cellular,
        );
        final onTheRoad = await chain.holdTheSecond(tester);

        expect(onTheRoad, isNot(atHome));

        chain.network = const NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '192.168.1.0/24',
          gateway: '192.168.1.1',
        );
        await chain.connect();
        await tester.pump();

        expect(chain.state.current, atHome);
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
      }),
    );

    testWidgets(
      'a way in that failed before another held is struck on that network',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        const home = NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '192.168.1.0/24',
          gateway: '192.168.1.1',
        );
        chain.network = home;
        final held = await chain.holdTheSecond(tester);

        final strikes = chain.container.read(variantStrikesControllerProvider);
        final struck = strikes.variantsOn(home, DateTime.now());
        expect(struck, hasLength(1));
        expect(struck, isNot(contains(held)));
        expect(
          strikes.variantsOn(
            const NetworkFingerprint(transport: NetworkTransport.cellular),
            DateTime.now(),
          ),
          isEmpty,
        );
      }),
    );

    testWidgets(
      'a way in that failed on one network is not struck for another',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.network = _home;
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        chain.network = _road;
        await chain.untilNextRaise(tester);
        final held = chain.state.current;
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        final lastGood = chain.container.read(
          lastGoodVariantControllerProvider,
        );
        expect(chain.struckOn(_home), isEmpty);
        expect(chain.struckOn(_road), isEmpty);
        expect(lastGood.byNetwork, {_road: held});
      }),
    );

    testWidgets(
      'a network changed under a way in teaches nothing of either',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.network = _home;
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        chain.network = _road;
        await tester.pump(_window);
        await chain.untilNextRaise(tester);
        chain.reportAnswer();
        await tester.pump();
        chain.network = _home;
        await tester.pump(_window);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.struckOn(_home), isEmpty);
        expect(chain.struckOn(_road), isEmpty);
        expect(
          chain.container.read(lastGoodVariantControllerProvider).byNetwork,
          isEmpty,
        );
      }),
    );

    for (final (name, returned, first) in [
      ('another network puts what held on it first', _road, true),
      ('the same network back leaves the order as it was', _home, false),
    ]) {
      testWidgets(
        name,
        (tester) => _withChain((chain) async {
          await chain.addServer('a', twoContainerServerJson());
          chain.network = _home;
          await chain.connect();
          await tester.pump();
          final ways = chain.state.variants;
          final last = ways.last;
          await chain.container
              .read(lastGoodVariantControllerProvider.notifier)
              .remember(last, network: _road);
          await chain.loseTheNetworkInThePause(tester, returned);

          expect(chain.state.current, first ? last : ways[1]);
          expect(chain.state.position, 2);
          expect(chain.state.variants.toSet(), ways.toSet());
          expect(chain.state.total, ways.length);
          await chain.disconnectByHand();
        }),
      );
    }

    testWidgets(
      'a walk begun with no network takes the order of the one that came',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.network = _home;
        final atHome = await chain.holdTheSecond(tester);
        await chain.container
            .read(lastGoodVariantControllerProvider.notifier)
            .remember(
              const ConnectionVariant(
                serverId: 'a',
                containerName: 'amnezia-awg',
              ),
            );
        chain
          ..network = null
          ..channel.emitStatus(
            ConnectionStatus.disconnected,
            network: NetworkReachability.unvalidated,
          );
        await tester.pump();
        await chain.connect();
        await tester.pump();
        expect(chain.state.phase, FallbackPhase.offline);
        expect(chain.state.current, isNot(atHome));

        chain
          ..network = _home
          ..channel.emitStatus(
            ConnectionStatus.disconnected,
            network: NetworkReachability.validated,
          );
        await chain.untilNextRaise(tester);

        expect(chain.state.current, atHome);
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'a way in silent for ten seconds may be skipped, and is not struck',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.network = _home;
        await chain.connect();
        await tester.pump();
        final skipped = chain.state.current;
        if (skipped == null) fail('nothing is being tried');
        chain.reportSilence();
        await tester.pump(const Duration(seconds: 9));
        expect(chain.state.skippable, isFalse);
        await tester.pump(const Duration(seconds: 1));
        expect(chain.state.skippable, isTrue);

        final walk = chain.container.read(
          connectionFallbackControllerProvider.notifier,
        );
        walk
          ..skip(skipped)
          ..skip(skipped);
        chain.reportAnswer();
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();

        expect(chain.channel.startedWith, hasLength(2));
        expect(chain.state.position, 2);
        expect(chain.state.lastFailure, VariantFailure.skipped);
        expect(chain.state.skippable, isFalse);

        await tester.pump(_window);
        expect(chain.state.phase, FallbackPhase.trying);
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.struckOn(_home), isEmpty);
      }),
    );

    testWidgets(
      'neither the last way in nor one with nothing sent offers the skip',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump(const Duration(seconds: 15));
        expect(chain.state.skippable, isFalse);
        await chain.disconnectByHand();
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();

        await chain.addServer('b', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(ConnectionStatus.connected);
        chain.channel.emitStatistics(receivedBytes: 0, sentBytes: 0);
        await tester.pump(const Duration(seconds: 15));
        expect(chain.state.skippable, isFalse);

        chain.reportSilence();
        await tester.pump();
        expect(chain.state.skippable, isTrue);
        chain.reportAnswer();
        await tester.pump();
        expect(chain.state.skippable, isFalse);
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'a stop from elsewhere after a skip ends the walk',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump(const Duration(seconds: 10));
        final skipped = chain.state.current;
        if (skipped == null) fail('nothing is being tried');
        chain.container
            .read(connectionFallbackControllerProvider.notifier)
            .skip(skipped);
        chain.reportStoppedElsewhere();
        await tester.pump();
        chain.reportStoppedElsewhere();
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
      }),
    );

    testWidgets(
      'nothing is struck where the network could not be read',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.network = null;
        await chain.holdTheSecond(tester);

        expect(
          chain.container.read(variantStrikesControllerProvider).byNetwork,
          isEmpty,
        );
      }),
    );

    for (final (:name, :ownAsked, :answer, :kept, :questions) in const [
      (
        name: 'a selector that answers does not hold a silent way in',
        ownAsked: 1500,
        answer: ProbeSilence() as ProbeResult,
        kept: false,
        questions: 1,
      ),
      (
        name: 'a way in asked only through a selector is kept',
        ownAsked: 0,
        answer: ProbeSilence(),
        kept: true,
        questions: 0,
      ),
      (
        name:
            'a way in that answers its own question beside a selector is kept',
        ownAsked: 1500,
        answer: ProbeAnswered(Duration(milliseconds: 40)),
        kept: true,
        questions: 1,
      ),
    ]) {
      testWidgets(
        name,
        (tester) => _withChain((chain) async {
          chain.channel.xrayAnswer = answer;
          await chain.addServer('b', xrayIssuedServerJson());
          await chain.connect();
          await tester.pump();
          chain.channel.emitStatus(ConnectionStatus.connected);
          chain.channel.emitStatistics(
            receivedBytes: 500,
            sentBytes: 500 + ownAsked,
            selectorReceivedBytes: 500,
            selectorSentBytes: 500,
          );
          await tester.pump();
          await tester.pump(_window);
          await tester.pump();
          await tester.pump(_window);
          await tester.pump();

          expect(chain.channel.xrayProbes, hasLength(questions));
          expect(
            chain.container.read(lastGoodVariantControllerProvider).anywhere,
            kept ? isNotNull : isNull,
          );
          expect(
            chain.state.lastFailure,
            kept ? isNull : VariantFailure.noAnswer,
          );
        }, onDesktop: false),
      );
    }

    testWidgets(
      'an XRay way in that froze past the first kilobytes is not kept',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.channel.freezeVerdict = FreezeVerdict.frozen;
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        await chain.untilNextRaise(tester);

        expect(chain.state.current?.containerName, 'amnezia-xray');

        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        await tester.pump();

        expect(chain.channel.freezeHosts, ['www.gstatic.com']);
        expect(chain.state.lastFailure, VariantFailure.frozen);
        expect(
          chain.container.read(lastGoodVariantControllerProvider).anywhere,
          isNull,
        );
      }),
    );

    testWidgets(
      'the cut way in is asked past the freeze cut as its session dials',
      (tester) => _withChain((chain) async {
        bool isCut(String document) => document.contains('verqisDpi');
        chain.channel.freezeVerdictOf = (document) =>
            isCut(document) ? FreezeVerdict.held : FreezeVerdict.frozen;
        await chain.addServer('b', xrayIssuedServerJson());
        await chain.connect();
        await tester.pump();
        for (var attempt = 0; attempt < 2; attempt++) {
          chain.reportAnswer();
          await tester.pump();
          await tester.pump(_window);
          await tester.pump();
          if (attempt == 0) await chain.untilNextRaise(tester);
        }

        expect(chain.channel.freezeDocuments.map(isCut), [false, true]);
        expect(chain.state.phase, FallbackPhase.idle);
        expect(
          chain.container
              .read(lastGoodVariantControllerProvider)
              .anywhere
              ?.cutHandshake,
          isTrue,
        );
      }, onDesktop: false),
    );

    testWidgets(
      'only XRay is asked past the freeze, and one that holds is kept',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.channel.freezeHosts, isEmpty);
        expect(chain.state.phase, FallbackPhase.idle);

        await chain.disconnectByHand();
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
        await chain.addServer(
          'b',
          twoContainerServerJson(
            host: '203.0.113.20',
            defaultContainer: 'amnezia-xray',
          ),
        );
        await chain.container
            .read(serversControllerProvider.notifier)
            .activate('b');
        await chain.connect();
        await tester.pump();

        expect(chain.state.current?.containerName, 'amnezia-xray');

        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        await tester.pump();

        expect(chain.channel.freezeHosts, ['www.gstatic.com']);
        expect(chain.state.phase, FallbackPhase.idle);
        expect(
          chain.container
              .read(lastGoodVariantControllerProvider)
              .anywhere
              ?.containerName,
          'amnezia-xray',
        );
      }),
    );

    testWidgets(
      'a balancer is kept while any branch holds, whichever is first',
      (tester) => _withChain((chain) async {
        chain.channel.freezeVerdictOf = _byBranch({
          'cand-dead': FreezeVerdict.frozen,
          'cand-alive': FreezeVerdict.held,
        });
        for (final (id, tags) in [
          ('b', ['cand-dead', 'cand-alive']),
          ('c', ['cand-alive', 'cand-dead']),
        ]) {
          await chain.addServer(id, _balancerServerJson(tags));
          await chain.container
              .read(serversControllerProvider.notifier)
              .activate(id);
          await chain.connect();
          await tester.pump();
          chain.reportAnswer();
          await tester.pump();
          await tester.pump(_window);
          await tester.pump();

          expect(chain.state.phase, FallbackPhase.idle, reason: id);
          expect(chain.state.lastFailure, isNull, reason: id);
          expect(
            chain.container
                .read(lastGoodVariantControllerProvider)
                .anywhere
                ?.serverId,
            id,
          );

          await chain.disconnectByHand();
          chain.channel.emitStatus(ConnectionStatus.disconnected);
          await tester.pump();
        }
        expect(chain.channel.freezeHosts, hasLength(2));
      }),
    );

    testWidgets(
      'a balancer whose other branch could not be asked is not called frozen',
      (tester) => _withChain((chain) async {
        chain.channel.freezeVerdictOf = _byBranch({
          'cand-dead': FreezeVerdict.frozen,
          'cand-quiet': FreezeVerdict.unknown,
        });
        await chain.addServer(
          'b',
          _balancerServerJson(['cand-dead', 'cand-quiet']),
        );
        await chain.container
            .read(serversControllerProvider.notifier)
            .activate('b');
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.state.lastFailure, isNull);
      }),
    );

    testWidgets(
      'a balancer every branch of which froze is not kept',
      (tester) => _withChain((chain) async {
        chain.channel.freezeVerdict = FreezeVerdict.frozen;
        await chain.addServer(
          'b',
          _balancerServerJson(['cand-one', 'cand-two']),
        );
        await chain.container
            .read(serversControllerProvider.notifier)
            .activate('b');
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        await tester.pump();

        expect(chain.state.lastFailure, VariantFailure.frozen);
        expect(
          chain.container.read(lastGoodVariantControllerProvider).anywhere,
          isNull,
        );
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'a late freeze verdict of a stopped attempt is not the next one',
      (tester) => _withChain((chain) async {
        await chain.addServer(
          'b',
          twoContainerServerJson(
            host: '203.0.113.20',
            defaultContainer: 'amnezia-xray',
          ),
        );
        chain.channel.holdFreezeChecks = true;
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.channel.heldFreezeChecks, hasLength(1));

        await chain.disconnectByHand();
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
        await chain.connect();
        await tester.pump();
        final again = chain.state.current;
        expect(chain.state.phase, FallbackPhase.trying);

        chain.channel.heldFreezeChecks.first.complete(FreezeVerdict.held);
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.trying);
        expect(chain.state.current, again);
        expect(
          chain.container.read(lastGoodVariantControllerProvider).anywhere,
          isNull,
        );

        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        chain.channel.heldFreezeChecks.last.complete(FreezeVerdict.frozen);
        await tester.pump();

        expect(chain.state.lastFailure, VariantFailure.frozen);
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'a late raise of a stopped walk does not time the next one',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        final first = Completer<void>();
        chain.channel.startHeld = first.future;
        unawaited(chain.connect());
        await tester.pump();
        expect(chain.channel.startedWith, hasLength(1));

        await chain.disconnectByHand();
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
        final second = Completer<void>();
        chain.channel.startHeld = second.future;
        unawaited(chain.connect());
        await tester.pump();
        expect(chain.channel.startedWith, hasLength(2));

        first.complete();
        await tester.pump();
        await tester.pump(_window);
        await tester.pump(_window);

        expect(chain.state.phase, FallbackPhase.trying);
        expect(chain.state.tried, isEmpty);

        second.complete();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.state.lastFailure, isNull);
      }),
    );

    testWidgets(
      'when nothing holds it stops and says so',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();

        for (var attempt = 0; attempt < 3; attempt++) {
          chain.reportSilence();
          await tester.pump();
          await tester.pump(_window);
          await tester.pump(_pause);
        }

        expect(chain.state.phase, FallbackPhase.exhausted);
        expect(chain.state.tried, hasLength(3));
        expect(chain.state.lastFailure, VariantFailure.noAnswer);
        expect(chain.status, ConnectionStatus.failed);
      }),
    );

    testWidgets(
      'a disconnect by hand ends it at once',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.state.phase, FallbackPhase.waiting);

        await chain.disconnectByHand();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'the button between two ways in cancels the walk',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.waiting);

        await chain.pressTheButton();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a disconnect while the last way in goes down raises no next one',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        // Past the pause: the next raise waits for the silent one to go down.
        await tester.pump(const Duration(seconds: 3));

        await chain.disconnectByHand();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a stop from elsewhere before a way in settled ends the walk',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.trying);

        chain.reportStoppedElsewhere();
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.state.tried, isEmpty);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a proxy port this device cannot open ends the walk',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();

        chain.channel.emitFailure(
          const TunnelFailure(TunnelFailureReason.proxyPortUnavailable),
        );
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.state.tried, isEmpty);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'silence in both directions is not a failure',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(ConnectionStatus.connected);
        chain.channel.emitStatistics(receivedBytes: 0, sentBytes: 0);
        await tester.pump();
        await tester.pump(_window);

        expect(chain.state.isFallingBack, isFalse);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'an unvalidated network holds the chain instead of spending it',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          network: NetworkReachability.unvalidated,
        );
        await tester.pump();

        await chain.connect();
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.offline);
        expect(chain.state.tried, isEmpty);
        expect(chain.channel.startedWith, isEmpty);

        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          network: NetworkReachability.validated,
        );
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.trying);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    for (final (platform, stops) in const [
      ('the desktop', 1),
      ('a phone', 0),
    ]) {
      testWidgets(
        'a stop from elsewhere on $platform over a tunnel already down ends '
        'the wait for a network',
        (tester) => _withChain((chain) async {
          await chain.addServer('a', twoContainerServerJson());
          chain.channel.emitStatus(
            ConnectionStatus.disconnected,
            network: NetworkReachability.unvalidated,
          );
          await tester.pump();
          await chain.connect();
          await tester.pump();
          expect(chain.state.phase, FallbackPhase.offline);

          chain.channel.emitStatus(
            ConnectionStatus.disconnected,
            stopAsked: true,
            stops: stops,
            network: NetworkReachability.unvalidated,
          );
          await tester.pump();
          chain.channel.emitStatus(
            ConnectionStatus.disconnected,
            stopAsked: true,
            stops: stops,
            network: NetworkReachability.validated,
          );
          await tester.pump();
          await tester.pump(_pause);

          expect(chain.state.phase, FallbackPhase.idle);
          expect(chain.channel.startedWith, isEmpty);
        }),
      );
    }

    testWidgets(
      'a stop counted after the one the wait asked itself ends the wait',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.unvalidated,
        );
        await tester.pump();
        await tester.pump(_window);
        expect(chain.channel.interimStops, 1);
        for (final (stops, network, phase) in const [
          (0, NetworkReachability.unvalidated, FallbackPhase.offline),
          (1, NetworkReachability.unvalidated, FallbackPhase.idle),
          (1, NetworkReachability.validated, FallbackPhase.idle),
        ]) {
          chain.channel.emitStatus(
            ConnectionStatus.disconnected,
            stopAsked: true,
            stops: stops,
            network: network,
          );
          await tester.pump();
          expect(chain.state.phase, phase);
        }
        await tester.pump(_pause);

        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a way in still coming up after two windows is not kept',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(ConnectionStatus.connecting);
        await tester.pump();
        await tester.pump(_window);
        await tester.pump(_window);

        expect(chain.state.tried.single.failure, VariantFailure.noHandshake);
        expect(
          chain.container.read(lastGoodVariantControllerProvider).anywhere,
          isNull,
        );
        expect(
          chain.container.read(handshakeThresholdControllerProvider).rises,
          isEmpty,
        );
        await tester.pump(_pause);
      }),
    );

    testWidgets(
      'a network lost under a way in is waited for past the stop it asked',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.unvalidated,
        );
        await tester.pump();
        await tester.pump(_window);

        expect(chain.state.phase, FallbackPhase.offline);
        expect(chain.channel.stopCalls, 1);

        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          stopAsked: true,
          network: NetworkReachability.unvalidated,
        );
        await tester.pump();
        expect(chain.state.phase, FallbackPhase.offline);

        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          network: NetworkReachability.validated,
        );
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.trying);
        expect(chain.channel.startedWith, hasLength(2));
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'a stop of a person while the network is waited for ends the walk',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.unvalidated,
        );
        await tester.pump();
        await tester.pump(_window);
        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          stopAsked: true,
          network: NetworkReachability.unvalidated,
        );
        await tester.pump();
        chain.channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.unvalidated,
        );
        await tester.pump();

        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          stopAsked: true,
          network: NetworkReachability.validated,
        );
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'the button while the network is waited for ends the walk',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.unvalidated,
        );
        await tester.pump();
        await tester.pump(_window);
        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          stopAsked: true,
          network: NetworkReachability.unvalidated,
        );
        await tester.pump();

        await chain.pressTheButton();
        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          network: NetworkReachability.validated,
        );
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a way in that flaps does not count as holding',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();

        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();

        expect(chain.state.tried.single.failure, VariantFailure.flapped);
        expect(chain.state.current?.containerName, 'amnezia-xray');
      }),
    );

    testWidgets(
      'a session that failed on its own is answered by another walk',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, hasLength(1));

        chain.reportFailure();
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.channel.startedWith, hasLength(2));
      }),
    );

    testWidgets(
      'only the walk nobody asked for counts down to its next step',
      (tester) => _withChain((chain) async {
        NextAttempt? next() =>
            chain.container.read(walkAttemptControllerProvider);
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        expect(chain.state.phase, FallbackPhase.waiting);
        expect(next(), isNull);

        await tester.pump(_pause);
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        chain.reportFailure();
        await tester.pump();
        expect(next(), isNotNull);

        await chain.container
            .read(connectionFallbackControllerProvider.notifier)
            .giveUp();
        await tester.pump(_pause);
        expect(next(), isNull);
        expect(chain.channel.startedWith, hasLength(2));
        expect(chain.channel.stopCalls, greaterThan(0));
      }),
    );

    testWidgets(
      'a press on the count between two ways in raises the next one at once',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        chain.reportFailure();
        await chain.untilNextRaise(tester);
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        expect(chain.state.phase, FallbackPhase.waiting);
        expect(chain.container.read(walkAttemptControllerProvider), isNotNull);
        final raised = chain.channel.startedWith.length;

        final pressed = chain.container
            .read(connectionFallbackControllerProvider.notifier)
            .retryNow();
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
        await pressed;

        expect(chain.channel.startedWith, hasLength(raised + 1));
        expect(chain.state.position, 2);
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'a tunnel stopped somewhere else is left down',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        chain.reportStoppedElsewhere();
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a session that held is walked again for as long as it fails',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        for (var round = 0; round < 5; round++) {
          chain.reportFailure();
          await tester.pump();
          await chain.untilNextRaise(tester);
        }

        expect(chain.channel.startedWith, hasLength(6));
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'a session that held is not taken down when every way in fails',
      (tester) => _withChain((chain) async {
        await chain.chooseStrictMode();
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        chain.reportFailure();
        await tester.pump();
        await chain.untilNextRaise(tester);
        await chain.walkOut(tester);
        await tester.pump();

        expect(chain.status, isNot(ConnectionStatus.failed));
        expect(chain.channel.openingStops, 0);

        final raised = chain.channel.startedWith.length;
        chain.reportFailure();
        await tester.pump();
        await chain.untilNextRaise(tester);
        expect(chain.channel.startedWith, hasLength(raised + 1));
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'nothing is walked again with automatic reconnection off',
      (tester) => _withChain((chain) async {
        await chain.container
            .read(reconnectControllerProvider.notifier)
            .set(enabled: false);
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        chain.reportFailure();
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    for (final (name, turnOff) in [
      (
        'automatic reconnection',
        (_Chain chain) => chain.container
            .read(reconnectControllerProvider.notifier)
            .set(enabled: false),
      ),
      ('the walk', (_Chain chain) => chain.walkOff()),
    ]) {
      testWidgets(
        '$name switched off before the next walk calls it off',
        (tester) => _withChain((chain) async {
          await chain.addServer('a', amneziaServerJson());
          await chain.connect();
          await tester.pump();
          chain.reportAnswer();
          await tester.pump();
          await tester.pump(_window);

          chain.reportFailure();
          await tester.pump();
          await turnOff(chain);
          await tester.pump(_pause);
          expect(chain.channel.startedWith, hasLength(1));

          await chain.pressTheButton();
          await tester.pump();
          expect(chain.channel.startedWith, hasLength(2));
        }),
      );
    }

    testWidgets(
      'a stop from elsewhere over a failed session calls the next walk off',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        chain.reportFailure();
        await tester.pump();
        chain.reportStoppedElsewhere();
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a stop from elsewhere after a refusal calls the next way in off',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportFailure();
        await tester.pump();
        expect(chain.state.phase, FallbackPhase.waiting);

        chain.reportStoppedElsewhere();
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a walk that never came up is not started again',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();

        for (var attempt = 0; attempt < 3; attempt++) {
          chain.reportSilence();
          await tester.pump();
          await tester.pump(_window);
          await tester.pump(_pause);
        }

        expect(chain.state.phase, FallbackPhase.exhausted);

        await tester.pump(_pause);
        await tester.pump(_pause);

        expect(chain.channel.startedWith, hasLength(3));
      }),
    );

    testWidgets(
      'a session that held is measured',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump(const Duration(seconds: 3));
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.rises, [const Duration(seconds: 3)]);
      }),
    );

    testWidgets(
      'fast answers keep the floor, however long each session is held',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        for (var session = 0; session < 9; session++) {
          await chain.holdAfter(tester, const Duration(seconds: 1));

          expect(
            chain.container.read(handshakeThresholdControllerProvider).value,
            HandshakeThreshold.floor,
          );
        }
      }),
    );

    testWidgets(
      'a slow answer is forgotten after eight fast ones',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.holdAfter(tester, const Duration(seconds: 15));
        expect(
          chain.container.read(handshakeThresholdControllerProvider).value,
          const Duration(seconds: 45),
        );

        for (var session = 0; session < 8; session++) {
          await chain.holdAfter(tester, const Duration(seconds: 1));
        }

        expect(
          chain.container.read(handshakeThresholdControllerProvider).value,
          HandshakeThreshold.floor,
        );
      }),
    );

    testWidgets(
      'a session with nothing to send is held unmeasured',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(ConnectionStatus.connected);
        chain.channel.emitStatistics(receivedBytes: 0, sentBytes: 0);
        await tester.pump();
        await tester.pump(_window);
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.rises, isEmpty);
      }),
    );

    testWidgets(
      'the wait for a network is not a part of the rise',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(
          ConnectionStatus.connecting,
          stage: ConnectingStage.waitingForNetwork,
        );
        await tester.pump();
        await tester.pump(_window);
        chain.channel.emitStatus(ConnectionStatus.connecting);
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.rises, [const Duration(seconds: 2)]);
      }),
    );

    testWidgets(
      'a network changed before the answer leaves the session unmeasured',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        chain.network = _home;
        await chain.connect();
        await tester.pump();
        await tester.pump(const Duration(seconds: 12));
        chain.network = _road;
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.rises, isEmpty);
      }),
    );

    testWidgets(
      'with the walk off a session is measured once it held, hidden or not',
      (tester) => _withChain((chain) async {
        await chain.walkOff();
        await chain.addServer('a', amneziaServerJson());
        chain.container.listen(connectionStateControllerProvider, (_, _) {});
        await chain.connect();
        await tester.pump();
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump(const Duration(seconds: 9));
        expect(chain.channel.hasStatisticsListener, isTrue);
        chain.reportAnswer();
        await tester.pump();
        expect(chain.rises, isEmpty);
        await tester.pump(_window);

        expect(chain.rises, [const Duration(seconds: 9)]);
        expect(chain.channel.hasStatisticsListener, isFalse);
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pump();
      }),
    );

    testWidgets(
      'with the walk off neither a late answer, a session that fell nor one '
      'found up is measured',
      (tester) => _withChain((chain) async {
        await chain.walkOff();
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();
        await tester.pump(_window);
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        expect(chain.rises, isEmpty);
        await chain.disconnectByHand();
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();

        await chain.connect();
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        chain.reportAnswer();
        await tester.pump();
        chain.reportFailure();
        await tester.pump();
        await tester.pump(_window);
        expect(chain.rises, isEmpty);

        chain.channel.startFailure = const TunnelFailure(
          TunnelFailureReason.alreadyRunning,
        );
        await chain.connect();
        await tester.pump(const Duration(seconds: 3));
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        expect(chain.rises, isEmpty);
      }),
    );
  });

  group('with the window hidden', () {
    void report(WidgetTester tester, List<AppLifecycleState> states) =>
        states.forEach(tester.binding.handleAppLifecycleStateChanged);

    testWidgets(
      'an answer keeps the way in, and no more samples are asked for',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.container.listen(connectionStateControllerProvider, (_, _) {});
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();

        report(tester, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
        await tester.pump();
        expect(chain.channel.hasStatisticsListener, isTrue);
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);

        expect(chain.channel.startedWith, hasLength(1));
        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.hasStatisticsListener, isFalse);
        report(tester, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
        await tester.pump();
      }),
    );
  });

  group('the scope of the walk', () {
    testWidgets(
      'stays in the group of the chosen server by default',
      (tester) => _withChain((chain) async {
        await chain.addServer(
          'elsewhere',
          amneziaServerJson(host: '203.0.113.30'),
        );
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.chosen);
        await chain.connect();
        await tester.pump();

        expect(chain.state.total, 2);
        await chain.walkOut(tester);

        expect(chain.serversRaised, {'203.0.113.10', '203.0.113.11'});
      }),
    );

    testWidgets(
      'held to its own ways in, touches no other server',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.chosen);
        await chain.scope('203.0.113.10', FallbackScope.server);
        await chain.connect();
        await tester.pump();

        expect(chain.state.total, 1);
        await chain.walkOut(tester);

        expect(chain.serversRaised, {'203.0.113.10'});
        expect(chain.activeId, '203.0.113.10');
      }),
    );

    testWidgets(
      'a server outside every group walks its own ways in alone',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.addServer(
          'b',
          twoContainerServerJson(host: '203.0.113.20'),
        );
        await chain.connect();
        await tester.pump();

        expect(chain.state.total, 3);
        await chain.walkOut(tester);

        expect(chain.serversRaised, {'b'});
      }),
    );

    testWidgets(
      'held to its own ways in, is not left for a faster server',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        await chain.scope('203.0.113.10', FallbackScope.server);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 80),
          '203.0.113.11': const Duration(milliseconds: 20),
        };

        await chain.connect();
        await tester.pump();

        expect(chain.activeId, '203.0.113.10');
        expect(chain.probes, 0);
      }),
    );
  });

  group('a protocol the rule of a network names', () {
    const mobile = NetworkFingerprint(transport: NetworkTransport.cellular);

    Future<void> onXrayByRule(_Chain chain, {String chosen = 'amnezia-xray'}) {
      chain.network = mobile;
      return chain
          .addServer('a', twoContainerServerJson(defaultContainer: chosen))
          .then((_) => chain.scope('a', FallbackScope.server))
          .then(
            (_) => chain.container
                .read(networkServersControllerProvider.notifier)
                .choose(
                  NetworkTransport.cellular,
                  serverId: 'a',
                  container: 'amnezia-xray',
                ),
          );
    }

    final passed = {
      'network': {'transport': 'cellular'},
      'containers': ['amnezia-xray'],
    };

    /// Past the other ways into XRay.
    Future<void> untilAmneziaWg(WidgetTester tester, _Chain chain) async {
      while (chain.containersRaised.last != 'amnezia-awg') {
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        await chain.untilNextRaise(tester);
      }
    }

    testWidgets(
      'and left silent goes with the next way in, so it is not forced again',
      (tester) => _withChain((chain) async {
        await onXrayByRule(chain);
        await chain.connect();
        await tester.pump();
        expect(chain.containersRaised, ['amnezia-xray']);
        expect(
          chain.channel.startedWith.single,
          isNot(contains(ConfigKeys.passedWays)),
        );

        await untilAmneziaWg(tester, chain);

        expect(chain.channel.startedWith.last[ConfigKeys.passedWays], passed);
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'and taken by the service is the way in left once it goes silent',
      (tester) => _withChain((chain) async {
        await onXrayByRule(chain, chosen: 'amnezia-awg');
        await chain.connect();
        await tester.pump();
        chain.channel.emitStatus(ConnectionStatus.connected);
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        expect(chain.state.phase, FallbackPhase.idle);
        const moved = RunningSession(
          serverId: 'a',
          container: 'amnezia-xray',
          baseServerId: 'a',
          baseContainer: 'amnezia-awg',
          movedByNetwork: true,
        );
        for (final unanswered in [false, true]) {
          chain.channel.emitStatus(
            ConnectionStatus.connected,
            unanswered: unanswered,
            session: moved,
            configDigest: 'raised by the service',
          );
          await tester.pump();
          await tester.pump();
        }
        await chain.untilNextRaise(tester);
        expect(chain.state.leftSilent?.containerName, 'amnezia-xray');

        await untilAmneziaWg(tester, chain);
        expect(chain.channel.startedWith.last[ConfigKeys.passedWays], passed);
        await chain.disconnectByHand();
      }),
    );
  });

  group('the profile of the walk', () {
    const onA = '9.9.9.10';
    const onB = '9.9.9.20';

    Future<void> twoProfiled(_Chain chain) async {
      await chain.addServer('b', twoContainerServerJson(host: '203.0.113.20'));
      await chain.addServer(
        'a',
        // Resolvers of its own would outrank the profile's.
        amneziaServerJson()
          ..remove('dns1')
          ..remove('dns2'),
      );
      await chain.scope('a', FallbackScope.list);
      await chain.profile('a', onA);
      await chain.profile('b', onB);
      chain.container.listen(liveReconfigureProvider, (_, _) {});
      chain.container.listen(unsentConfigDigestProvider, (_, _) {});
      chain.channel.reconfigureAnswer = true;
    }

    Future<void> staySilent(
      WidgetTester tester,
      _Chain chain,
      String serverId,
    ) async {
      chain.channel.emitStatus(
        ConnectionStatus.connected,
        session: RunningSession(serverId: serverId),
      );
      chain.channel.emitStatistics(receivedBytes: 0, sentBytes: 2048);
      await tester.pump();
      await tester.pump(_window);
      await chain.untilNextRaise(tester);
    }

    testWidgets(
      'stays with the server it set out from, the choice moved or not',
      (tester) => _withChain((chain) async {
        await twoProfiled(chain);
        await chain.connect();
        await tester.pump();
        await staySilent(tester, chain, 'a');
        await staySilent(tester, chain, 'b');

        expect(chain.activeId, 'b');
        expect(
          [
            for (final config in chain.channel.startedWith)
              config[ConfigKeys.sessionServerId],
          ],
          ['a', 'b', 'b'],
        );
        expect(chain.resolversRaised, [onA, onA, onA]);
        expect(chain.channel.reconfiguredWith, isEmpty);
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'is the one an edit of the session it settled on is built under',
      (tester) => _withChain((chain) async {
        await twoProfiled(chain);
        await chain.connect();
        await tester.pump();
        await staySilent(tester, chain, 'a');
        chain.channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: 'b'),
        );
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        expect(chain.state.phase, FallbackPhase.idle);

        await chain.container
            .read(ipv6ModeControllerProvider.notifier)
            .select(Ipv6Mode.bypass);
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump(const Duration(milliseconds: 1));

        expect(chain.channel.reconfiguredWith.single[ConfigKeys.dns1], onA);
      }),
    );

    testWidgets(
      'is the one the screens show until a disconnect, with its owner named',
      (tester) => _withChain((chain) async {
        await twoProfiled(chain);
        final shown = <String?>[];
        chain.container
          ..listen(
            activeTrafficPolicyProvider,
            (_, policy) => shown.add(policy.primaryDns),
          )
          ..listen(foreignSettingsOwnerProvider, (_, _) {});
        await chain.connect();
        await tester.pump();
        await staySilent(tester, chain, 'a');
        chain.channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: 'b'),
        );
        chain.channel.emitStatistics(receivedBytes: 0, sentBytes: 2048);
        await tester.pump();
        expect(chain.activeId, 'b');
        shown.clear();
        chain.channel.emitStatus(
          ConnectionStatus.connected,
          network: NetworkReachability.unvalidated,
          session: const RunningSession(serverId: 'b'),
        );
        await tester.pump();
        await tester.pump(_window);
        expect(chain.state.phase, FallbackPhase.offline);
        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          network: NetworkReachability.unvalidated,
          stopAsked: true,
        );
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.offline);
        expect(shown, isEmpty);
        expect(
          chain.container.read(activeTrafficPolicyProvider).primaryDns,
          onA,
        );
        expect(chain.container.read(foreignSettingsOwnerProvider)?.id, 'a');

        await chain.disconnectByHand();
        await tester.pump();

        expect(
          chain.container.read(activeTrafficPolicyProvider).primaryDns,
          onB,
        );
        expect(chain.container.read(foreignSettingsOwnerProvider), isNull);
      }),
    );

    testWidgets(
      'gives way to the one of the server a person connects',
      (tester) => _withChain((chain) async {
        await twoProfiled(chain);
        await chain.connect();
        await tester.pump();
        await staySilent(tester, chain, 'a');
        chain.channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(serverId: 'b'),
        );
        await tester.pump();
        await chain.disconnectByHand();
        chain.reportStoppedElsewhere();
        await tester.pump();
        expect(chain.activeId, 'b');

        await chain.connect();
        await tester.pump();

        expect(chain.resolversRaised.last, onB);
        await chain.disconnectByHand();
      }),
    );
  });

  group('a chain with a second entry', () {
    for (final enabled in [true, false]) {
      testWidgets(
        'takes it when the first is silent and never goes straight, '
        'the walk ${enabled ? 'on' : 'off'}',
        (tester) => _withChain((chain) async {
          if (!enabled) await chain.walkOff();
          await chain.addChainWithSpareEntry();
          await chain.connect();
          await tester.pump();

          await chain.walkOut(tester);

          expect(chain.entriesRaised, ['203.0.113.21', '203.0.113.23']);
          expect(chain.serversRaised, {'b'});
        }),
      );
    }
  });

  group('the spare way left to the phone', () {
    testWidgets(
      'is the next one into the server, once for every connect',
      (tester) => _withChain(onDesktop: false, (chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.addServer('z', amneziaServerJson());
        await chain.container
            .read(serversControllerProvider.notifier)
            .activate('a');
        await chain.scope('a', FallbackScope.list);
        await chain.connect();
        await tester.pump();
        chain.reportSilence();
        await tester.pump();
        await tester.pump(_window);
        await chain.untilNextRaise(tester);

        expect(chain.sparesLeft, ['a|amnezia-xray|', 'a|amnezia-xray||cut']);
        expect(
          chain.container.read(runningTunnelConfigProvider),
          isNot(contains(ConfigKeys.spareVariant)),
        );

        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        chain.channel.emitStatus(ConnectionStatus.connected, unanswered: true);
        await chain.untilNextRaise(tester);
        expect(chain.sparesLeft.last, isNull);
      }),
    );

    testWidgets(
      'is none on the desktop, and none without the walk or the reconnection',
      (tester) async {
        Future<List<String?>> left({
          bool onDesktop = false,
          bool walk = true,
          bool reconnect = true,
        }) async {
          var spares = <String?>[];
          await _withChain(onDesktop: onDesktop, (chain) async {
            await chain.addServer('a', twoContainerServerJson());
            if (!walk) await chain.walkOff();
            await chain.container
                .read(reconnectControllerProvider.notifier)
                .set(enabled: reconnect);
            await chain.connect();
            await tester.pump();
            spares = chain.sparesLeft;
          });
          return spares;
        }

        expect(await left(onDesktop: true), [null]);
        expect(await left(walk: false), [null]);
        expect(await left(reconnect: false), [null]);
      },
    );

    testWidgets(
      'is the second entry of a chain with the walk off too',
      (tester) => _withChain(onDesktop: false, (chain) async {
        await chain.walkOff();
        await chain.addChainWithSpareEntry();
        await chain.connect();
        await tester.pump();

        expect(chain.sparesLeft, ['b|amnezia-awg||spare']);
        expect(chain.channel.startedWith.single[ConfigKeys.spareVariant], {
          'config': containsPair(
            ConfigKeys.clientEntry,
            containsPair(ConfigKeys.hostName, '203.0.113.23'),
          ),
          'through': 'c',
        });
      }),
    );

    for (final (name, entrances, comesBack) in [
      ('another port of the band', 1, false),
      ('the port of the config', 2, false),
      ('its first port once it came back', 1, true),
    ]) {
      testWidgets(
        'taken by the phone, an edit finds the session on $name',
        (tester) => _withChain(onDesktop: false, (chain) async {
          const band = ServerPortRange(ports: PortRange(20000, 20100));
          final servers = chain.container.read(
            serversControllerProvider.notifier,
          );
          await chain.addServer('b', amneziaServerJson(host: '203.0.113.20'));
          final unresolved = amneziaServerJson()
            ..remove('dns1')
            ..remove('dns2');
          await servers.add(
            _banded(decodeServer(id: 'a', json: unresolved), band),
          );
          await chain.profile('a', '9.9.9.10');
          await chain.profile('b', '9.9.9.20');
          await servers.activate('b');
          await chain.scope('b', FallbackScope.list);
          chain.channel.reconfigureAnswer = true;
          chain.container.listen(liveReconfigureProvider, (_, _) {});
          chain.container.listen(unsentConfigDigestProvider, (_, _) {});
          await chain.connect();
          await tester.pump();
          for (var raise = 0; raise < entrances; raise++) {
            chain.reportSilence();
            await tester.pump();
            await tester.pump(_window);
            await chain.untilNextRaise(tester);
          }

          final left = chain.channel.startedWith.last;
          final spare = readObject(
            readObject(left, ConfigKeys.spareVariant),
            'config',
          );
          expect(_portOf(spare), isNot(_portOf(left)));
          for (final config in [left, spare, if (comesBack) left]) {
            chain.channel.emitStatus(
              ConnectionStatus.connected,
              session: RunningSession(
                serverId: readString(config, ConfigKeys.sessionServerId),
                container: readString(config, ConfigKeys.sessionContainer),
                variant: readString(config, ConfigKeys.sessionVariant),
              ),
              configDigest: readString(config, ConfigKeys.sessionConfigDigest),
            );
            await tester.pump(const Duration(milliseconds: 1));
          }
          expect(chain.channel.reconfiguredWith, isEmpty);
          await chain.container
              .read(ipv6ModeControllerProvider.notifier)
              .select(Ipv6Mode.bypass);
          await tester.pump(const Duration(milliseconds: 1));
          await tester.pump(const Duration(milliseconds: 1));

          final sent = chain.channel.reconfiguredWith.single;
          expect(_portOf(sent), _portOf(comesBack ? left : spare));
          expect(sent[ConfigKeys.dns1], '9.9.9.20');
          await chain.disconnectByHand();
        }),
      );
    }

    testWidgets(
      'taken by the phone is the one left when it goes silent too',
      (tester) => _withChain(onDesktop: false, (chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.channel.emitStatus(
          ConnectionStatus.connected,
          session: const RunningSession(
            serverId: 'a',
            container: 'amnezia-xray',
            variant: 'a|amnezia-xray|',
          ),
          configDigest: 'another',
        );
        await tester.pump();

        chain.channel.emitStatus(
          ConnectionStatus.connected,
          unanswered: true,
          session: const RunningSession(
            serverId: 'a',
            container: 'amnezia-xray',
            variant: 'a|amnezia-xray|',
          ),
          configDigest: 'another',
        );
        await tester.pump();
        await tester.pump();

        expect(chain.state.leftSilent?.containerName, 'amnezia-xray');
        expect(chain.state.current?.containerName, 'amnezia-awg');
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump(_window);
      }),
    );
  });

  group('a server silent after the service reconnected it', () {
    Future<void> settle(_Chain chain, WidgetTester tester) async {
      chain.reportAnswer();
      await tester.pump();
      await tester.pump(_window);
    }

    Future<void> reportUnanswered(
      _Chain chain,
      WidgetTester tester, {
      ConnectionStatus status = ConnectionStatus.connected,
    }) async {
      chain.channel.emitStatus(status, unanswered: true);
      await tester.pump();
    }

    /// Once the tunnel was asked down, which is when a raise waits for it.
    Future<void> reportDown(_Chain chain, WidgetTester tester) async {
      for (var turn = 0; turn < 10 && chain.channel.stopCalls == 0; turn++) {
        await tester.pump();
      }
      chain.channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }

    testWidgets(
      'gives way to the next fastest one the last measure answered',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
          '203.0.113.12',
        ], SubscriptionPick.fastest);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 50),
          '203.0.113.11': const Duration(milliseconds: 20),
          '203.0.113.12': const Duration(milliseconds: 30),
        };
        // Listened to as the home screen does, or it sleeps through the switch.
        chain.container.listen(connectionStateControllerProvider, (_, _) {});
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        final measured = chain.probes;

        await reportUnanswered(chain, tester);
        await reportDown(chain, tester);

        expect(chain.activeId, '203.0.113.12');
        expect(chain.probes, measured);
        expect(chain.channel.startedWith, hasLength(2));

        await settle(chain, tester);
      }),
    );

    for (final measured in [true, false]) {
      testWidgets(
        'is kept with reconnecting off, ${measured ? 'after' : 'without'} '
        'a fresh measure',
        (tester) => _withChain((chain) async {
          await chain.subscribe([
            '203.0.113.10',
            '203.0.113.11',
          ], SubscriptionPick.fastest);
          chain.answers = {
            '203.0.113.10': const Duration(milliseconds: 20),
            '203.0.113.11': const Duration(milliseconds: 30),
          };
          chain.container.listen(connectionStateControllerProvider, (_, _) {});
          await chain.connect();
          await tester.pump();
          await settle(chain, tester);
          await chain.container
              .read(reconnectControllerProvider.notifier)
              .set(enabled: false);
          if (!measured) {
            chain.container.invalidate(serverLivenessControllerProvider);
          }
          final probes = chain.probes;

          await reportUnanswered(chain, tester);
          await tester.pump(const Duration(seconds: 1));

          expect(chain.channel.stopCalls, 0);
          expect(chain.probes, probes);
          expect(chain.activeId, '203.0.113.10');
        }),
      );
    }

    testWidgets(
      'answers from another network neither replace nor strike it',
      (tester) => _withChain((chain) async {
        chain.network = _home;
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 20),
          '203.0.113.11': const Duration(milliseconds: 30),
        };
        chain.container.listen(connectionStateControllerProvider, (_, _) {});
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);

        chain
          ..network = _road
          ..answers = const {};
        await reportUnanswered(chain, tester);
        await reportDown(chain, tester);

        expect(chain.struckServersOn(_road), isEmpty);
        expect(chain.activeId, '203.0.113.10');
        await settle(chain, tester);
      }),
    );

    testWidgets(
      'a network left during the measure is measured on again, once',
      (tester) => _withChain((chain) async {
        chain.network = _home;
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 20),
          '203.0.113.11': const Duration(milliseconds: 30),
        };
        chain.container.listen(connectionStateControllerProvider, (_, _) {});
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        chain.container.invalidate(serverLivenessControllerProvider);
        final probes = chain.probes;
        final release = Completer<void>();
        chain.hold = release.future;

        await reportUnanswered(chain, tester);
        for (var turn = 0; turn < 10 && chain.probes == probes; turn++) {
          chain.channel.emitStatus(ConnectionStatus.disconnected);
          await tester.pump(const Duration(milliseconds: 100));
        }
        chain.network = _road;
        release.complete();
        for (var turn = 0; turn < 5; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }

        expect(chain.probes, probes + 2);
        expect(chain.struckServersOn(_road), isEmpty);
        expect(chain.struckServersOn(_home), isEmpty);
        expect(chain.activeId, '203.0.113.11');
        await settle(chain, tester);
      }),
    );

    testWidgets(
      'gives way as well while the desktop service still reconnects it',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 20),
          '203.0.113.11': const Duration(milliseconds: 30),
        };
        chain.container.listen(connectionStateControllerProvider, (_, _) {});
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);

        await reportUnanswered(
          chain,
          tester,
          status: ConnectionStatus.connecting,
        );
        await reportDown(chain, tester);

        expect(chain.activeId, '203.0.113.11');

        await settle(chain, tester);
      }),
    );

    testWidgets(
      'a silence while the screens sleep is not lost to the answer after it',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
          '203.0.113.12',
        ], SubscriptionPick.fastest);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 50),
          '203.0.113.11': const Duration(milliseconds: 20),
          '203.0.113.12': const Duration(milliseconds: 30),
        };
        chain.container.listen(connectionStateControllerProvider, (_, _) {});
        final screens = chain.container.listen(
          connectionFallbackControllerProvider,
          (_, _) {},
        );
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);

        screens.pause();
        await reportUnanswered(chain, tester);
        chain.channel.emitStatus(ConnectionStatus.connected);
        await reportDown(chain, tester);
        screens.resume();

        expect(chain.activeId, '203.0.113.12');
        expect(chain.channel.startedWith, hasLength(2));

        await settle(chain, tester);
      }),
    );

    testWidgets(
      'a server the person chose is left to the service',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.chosen);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);

        await reportUnanswered(chain, tester);
        await reportDown(chain, tester);

        expect(chain.activeId, '203.0.113.10');
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a server the person chose leaves the silent way in for its others',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        final silent = chain.container
            .read(lastGoodVariantControllerProvider)
            .anywhere
            ?.containerName;
        expect(silent, isNotNull);

        await reportUnanswered(chain, tester);
        expect(chain.state.variants.last.containerName, silent);
        expect(chain.state.leftSilent?.containerName, silent);
        expect(chain.state.isFallingBack, isTrue);
        await reportDown(chain, tester);

        expect(chain.channel.startedWith, hasLength(2));
        expect(chain.state.current?.containerName, isNot(silent));
        expect(chain.activeId, 'a');

        await settle(chain, tester);
      }),
    );

    testWidgets(
      'a server with one way in is left to the service',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);

        await reportUnanswered(chain, tester);
        await tester.pump(_pause);

        expect(chain.channel.startedWith, hasLength(1));
        expect(chain.state.phase, FallbackPhase.idle);
      }),
    );

    testWidgets(
      'with the walk off a silent way in still tries its second set',
      (tester) => _withChain((chain) async {
        await chain.walkOff();
        await chain.addServerWithSecondSet('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);

        await reportUnanswered(chain, tester);
        await reportDown(chain, tester);

        expect(chain.state.current?.secondSet, isTrue);
        expect(chain.containersRaised, ['amnezia-awg', 'amnezia-awg']);
        await settle(chain, tester);
      }),
    );

    testWidgets(
      'with the walk off a silent way in is left to the service',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        await chain.container
            .read(connectionFallbackEnabledControllerProvider.notifier)
            .set(enabled: false);

        await reportUnanswered(chain, tester);
        await tester.pump(_pause);

        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'walks off a silent way in three times until a person acts',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);

        for (var walk = 0; walk < 3; walk++) {
          await reportUnanswered(chain, tester);
          await reportDown(chain, tester);
          await settle(chain, tester);
        }
        expect(chain.channel.startedWith, hasLength(4));

        await reportUnanswered(chain, tester);
        await tester.pump(_pause);
        expect(chain.channel.startedWith, hasLength(4));

        await chain.disconnectByHand();
        await reportDown(chain, tester);
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        await reportUnanswered(chain, tester);
        await reportDown(chain, tester);
        expect(chain.channel.startedWith, hasLength(6));

        await settle(chain, tester);
      }),
    );

    testWidgets(
      'with no fresh measure the tunnel goes down to measure the rest',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.chosen);
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        await chain.container
            .read(subscriptionsControllerProvider.notifier)
            .setPick('sub', SubscriptionPick.fastest);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};

        await reportUnanswered(chain, tester);
        await reportDown(chain, tester);

        expect(chain.activeId, '203.0.113.11');
        expect(chain.channel.stopCalls, 1);
        expect(chain.channel.startedWith, hasLength(2));
      }),
    );

    testWidgets(
      'a server left for its silence while another answered is struck',
      (tester) => _withChain((chain) async {
        const home = NetworkFingerprint(
          transport: NetworkTransport.wifi,
          subnet: '192.168.1.0/24',
          gateway: '192.168.1.1',
        );
        chain.network = home;
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.chosen);
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        await chain.container
            .read(subscriptionsControllerProvider.notifier)
            .setPick('sub', SubscriptionPick.fastest);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};

        await reportUnanswered(chain, tester);
        await reportDown(chain, tester);

        expect(
          chain.container
              .read(variantStrikesControllerProvider)
              .serversOn(home, DateTime.now()),
          {'203.0.113.10'},
        );
      }),
    );

    testWidgets(
      'a stop from another client while it measures leaves the tunnel down',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.chosen);
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        await chain.container
            .read(subscriptionsControllerProvider.notifier)
            .setPick('sub', SubscriptionPick.fastest);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};
        final release = Completer<void>();
        chain.hold = release.future;

        await reportUnanswered(chain, tester);
        await reportDown(chain, tester);
        expect(chain.channel.interimStops, 1);
        chain.channel.emitStatus(ConnectionStatus.disconnected, stops: 1);
        await tester.pump();
        release.complete();
        for (var turn = 0; turn < 10; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }

        expect(chain.activeId, '203.0.113.10');
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'a stop from another client while the next server is stored leaves '
      'the tunnel down',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.chosen);
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        await chain.container
            .read(subscriptionsControllerProvider.notifier)
            .setPick('sub', SubscriptionPick.fastest);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};
        final release = Completer<void>();
        chain.servers.held = release.future;

        await reportUnanswered(chain, tester);
        await reportDown(chain, tester);
        for (var turn = 0; turn < 3; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(chain.channel.interimStops, 1);
        chain.channel.emitStatus(ConnectionStatus.disconnected, stops: 1);
        await tester.pump();
        release.complete();
        for (var turn = 0; turn < 10; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }

        expect(chain.activeId, '203.0.113.11');
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'XRay all through is measured past the tunnel, which stays up',
      (tester) => _withChain((chain) async {
        await chain.subscribe(
          ['203.0.113.10', '203.0.113.11'],
          SubscriptionPick.chosen,
          xray: true,
        );
        await chain.connect();
        await tester.pump();
        await settle(chain, tester);
        await chain.container
            .read(subscriptionsControllerProvider.notifier)
            .setPick('sub', SubscriptionPick.fastest);
        final stopsWhenAsked = <int>[];
        chain.channel.xrayAnswerOf = (document) {
          stopsWhenAsked.add(chain.channel.stopCalls);
          return document.contains('203.0.113.11')
              ? const ProbeAnswered(Duration(milliseconds: 60), exchanges: 3)
              : const ProbeSilence();
        };

        await reportUnanswered(chain, tester);
        for (var turn = 0; turn < 10; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }

        expect(chain.activeId, '203.0.113.11');
        expect(stopsWhenAsked, isNotEmpty);
        expect(
          stopsWhenAsked,
          everyElement(0),
          reason: 'measured under the session',
        );
        expect(chain.channel.xrayAroundTunnel.last, isTrue);

        await settle(chain, tester);
      }),
    );
  });

  group('a subscription connecting its fastest server', () {
    const home = NetworkFingerprint(
      transport: NetworkTransport.wifi,
      subnet: '192.168.1.0/24',
      gateway: '192.168.1.1',
    );

    testWidgets(
      'passes over a server struck on this network',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        chain.network = home;
        await chain.container
            .read(variantStrikesControllerProvider.notifier)
            .strike(home, servers: ['203.0.113.11']);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 80),
          '203.0.113.11': const Duration(milliseconds: 20),
        };

        await chain.connect();
        await tester.pump();

        expect(chain.activeId, '203.0.113.10');
      }),
    );

    testWidgets(
      'takes a struck server when no other answered',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        chain.network = home;
        await chain.container
            .read(variantStrikesControllerProvider.notifier)
            .strike(home, servers: ['203.0.113.11']);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};

        await chain.connect();
        await tester.pump();

        expect(chain.activeId, '203.0.113.11');
      }),
    );

    testWidgets(
      'measures its servers and raises the fastest',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
          '203.0.113.12',
        ], SubscriptionPick.fastest);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 80),
          '203.0.113.11': const Duration(milliseconds: 20),
        };

        await chain.connect();
        await tester.pump();

        expect(chain.activeId, '203.0.113.11');
        expect(chain.state.phase, FallbackPhase.trying);
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'connects on the first answers rather than waiting for the rest',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
          '203.0.113.12',
        ], SubscriptionPick.fastest);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 50),
          '203.0.113.11': const Duration(milliseconds: 20),
        };
        chain.holdsByHost = {'203.0.113.12': Completer<void>().future};

        final connecting = chain.connect();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await connecting;
        await tester.pump();

        expect(chain.activeId, '203.0.113.11');
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'keeps the chosen one when it is about as fast',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        chain.answers = {
          '203.0.113.10': const Duration(milliseconds: 22),
          '203.0.113.11': const Duration(milliseconds: 20),
        };

        await chain.connect();
        await tester.pump();

        expect(chain.activeId, '203.0.113.10');
      }),
    );

    testWidgets(
      'a fresh measure is not asked again',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};
        await chain.container
            .read(serverLivenessControllerProvider.notifier)
            .refresh(force: true, only: {'203.0.113.10', '203.0.113.11'});
        final measured = chain.probes;

        await chain.connect();
        await tester.pump();

        expect(chain.probes, measured);
        expect(chain.activeId, '203.0.113.11');
      }),
    );

    testWidgets(
      'stopped while measuring, it raises nothing',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};
        final release = Completer<void>();
        chain.hold = release.future;

        final connecting = chain.connect();
        await tester.pump();
        expect(chain.state.phase, FallbackPhase.picking);
        expect(chain.status, ConnectionStatus.disconnected);

        await chain.pressTheButton();
        release.complete();
        await connecting;
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, isEmpty);
        expect(chain.activeId, '203.0.113.10');
      }),
    );

    testWidgets(
      'stopped from the console while measuring, it raises nothing',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.fastest);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};
        void stoppedInAll(int stops) => chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          stopAsked: true,
          stops: stops,
        );
        final release = Completer<void>();
        chain.hold = release.future;
        final connecting = chain.connect();
        await tester.pump();
        stoppedInAll(3);
        await tester.pump();
        expect(chain.state.phase, FallbackPhase.picking);

        stoppedInAll(4);
        await tester.pump();
        release.complete();
        for (var turn = 0; turn < 3; turn++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await connecting;

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, isEmpty);
        expect(chain.activeId, '203.0.113.10');
      }),
    );

    testWidgets(
      'stopped from the console before the first way in, it raises nothing',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        chain.channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
        final release = Completer<void>();
        chain.networkHeld = release.future;
        final connecting = chain.connect();
        await tester.pump();

        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          stopAsked: true,
          stops: 1,
        );
        await tester.pump();
        release.complete();
        await connecting;
        await tester.pump();

        expect(chain.channel.startedWith, isEmpty);
      }),
    );

    testWidgets(
      'stopped while measuring, it asks no further server',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          for (var host = 10; host < 16; host++) '203.0.113.$host',
        ], SubscriptionPick.fastest);
        final release = Completer<void>();
        chain.hold = release.future;

        final connecting = chain.connect();
        await tester.pump();
        final asked = chain.probes;
        expect(asked, lessThan(6));

        await chain.pressTheButton();
        release.complete();
        await connecting;
        await tester.pump();

        expect(chain.probes, asked);
        expect(
          chain.container.read(serverLivenessControllerProvider).running,
          isFalse,
        );
      }),
    );

    testWidgets(
      'stopped while the network is read, it raises nothing',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', twoContainerServerJson());
        final release = Completer<void>();
        chain.networkHeld = release.future;

        final connecting = chain.connect();
        await tester.pump();
        await chain.disconnectByHand();
        chain.networkHeld = null;
        release.complete();
        await connecting;
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, isEmpty);

        await chain.connect();
        await tester.pump();
        expect(chain.channel.startedWith, hasLength(1));
      }),
    );

    testWidgets(
      'the chosen one is raised without measuring',
      (tester) => _withChain((chain) async {
        await chain.subscribe([
          '203.0.113.10',
          '203.0.113.11',
        ], SubscriptionPick.chosen);
        chain.answers = {'203.0.113.11': const Duration(milliseconds: 20)};

        await chain.connect();
        await tester.pump();

        expect(chain.probes, 0);
        expect(chain.activeId, '203.0.113.10');
      }),
    );
  });

  group('running out under the strict mode', () {
    testWidgets(
      'opens the network by default',
      (tester) => _withChain((chain) async {
        await chain.chooseStrictMode();
        await chain.runOut(tester);

        expect(chain.channel.openingStops, 1);
      }),
    );

    testWidgets(
      'leaves it closed when the setting says so',
      (tester) => _withChain((chain) async {
        await chain.chooseStrictMode(exhaustionOpens: false);
        await chain.runOut(tester);

        expect(chain.channel.openingStops, 0);
      }),
    );

    testWidgets(
      'has nothing to lift without the strict mode',
      (tester) => _withChain((chain) async {
        await chain.runOut(tester);

        expect(chain.channel.openingStops, 0);
      }),
    );

    testWidgets(
      'the lifted mode is heard over the failure',
      (tester) => _withChain((chain) async {
        await chain.chooseStrictMode();
        await chain.runOut(tester);

        chain.channel.emitStatus(
          ConnectionStatus.disconnected,
          killSwitchLifted: true,
        );
        await tester.pump();

        expect(chain.status, ConnectionStatus.failed);
        expect(
          chain.container.read(killSwitchLiftedControllerProvider),
          isTrue,
        );
      }),
    );
  });

  group('a walk that ran out on a subscription', () {
    testWidgets(
      'asks it again and walks the servers it added',
      (tester) => _withChain((chain) async {
        await chain.followPanel();
        final release = Completer<void>();
        chain.offerHeld = release.future;
        await chain.connect();
        await tester.pump();
        await chain.walkOut(tester);

        expect(chain.state.refetch, SubscriptionRefetch.asking);
        expect(chain.fetches, 2);

        final raised = chain.channel.startedWith.length;
        final walked = chain.state.total;
        final failed = chain.activeId;
        chain.offered = _offering([
          'nl.example.org',
          'de.example.org',
          'fr.example.org',
        ]);
        release.complete();
        await tester.pump();
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.trying);
        expect(chain.state.total, greaterThan(walked));
        final servers = chain.container
            .read(serversControllerProvider)
            .value
            ?.servers;
        expect(
          servers?.withId(chain.state.current?.serverId ?? '')?.hostName,
          'fr.example.org',
        );
        expect(
          {for (final way in chain.state.variants) way.serverId}.elementAt(1),
          failed,
        );
        expect(chain.channel.startedWith, hasLength(raised + 1));
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'its own stop does not read as one from elsewhere',
      (tester) => _withChain((chain) async {
        await chain.followPanel();
        await chain.connect();
        await tester.pump();
        for (var way = 0; way < 12; way++) {
          chain.reportSilence();
          await tester.pump();
          await tester.pump(_window);
          if (chain.state.phase == FallbackPhase.exhausted) break;
          await chain.untilNextRaise(tester);
        }
        chain.reportStoppedElsewhere();
        await tester.pump();
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.exhausted);
        expect(chain.fetches, 2);
      }),
    );

    testWidgets(
      'nothing new leaves it run out and says so',
      (tester) => _withChain((chain) async {
        await chain.followPanel();
        await chain.connect();
        await tester.pump();
        await chain.walkOut(tester);
        await tester.pump();
        final raised = chain.channel.startedWith.length;

        await tester.pump(const Duration(minutes: 1));

        expect(chain.fetches, 2);
        expect(chain.state.phase, FallbackPhase.exhausted);
        expect(chain.state.refetch, SubscriptionRefetch.nothingNew);
        expect(chain.channel.startedWith, hasLength(raised));
      }),
    );

    testWidgets(
      'an update that failed says so',
      (tester) => _withChain((chain) async {
        await chain.followPanel();
        chain.offered = (
          body: null,
          headers: const <String, String>{},
          failure: HttpsFetchFailure.unreachable,
        );
        await chain.connect();
        await tester.pump();
        await chain.walkOut(tester);
        await tester.pump();

        expect(chain.state.phase, FallbackPhase.exhausted);
        expect(chain.state.refetch, SubscriptionRefetch.failed);
      }),
    );

    testWidgets(
      'it is asked once in five minutes',
      (tester) => _withChain((chain) async {
        await chain.followPanel();
        await chain.connect();
        await tester.pump();
        await chain.walkOut(tester);
        await tester.pump();
        expect(chain.fetches, 2);

        await chain.connect();
        await tester.pump();
        await chain.walkOut(tester);
        await tester.pump();

        expect(chain.fetches, 2);
        expect(chain.state.refetch, isNull);

        await tester.pump(const Duration(minutes: 5));
        await chain.connect();
        await tester.pump();
        await chain.walkOut(tester);
        await tester.pump();

        expect(chain.fetches, 3);
      }),
    );

    testWidgets(
      'a disconnect while it is asked raises nothing',
      (tester) => _withChain((chain) async {
        await chain.followPanel();
        final release = Completer<void>();
        chain.offerHeld = release.future;
        await chain.connect();
        await tester.pump();
        await chain.walkOut(tester);
        final raised = chain.channel.startedWith.length;

        await chain.disconnectByHand();
        chain.offered = _offering([
          'nl.example.org',
          'de.example.org',
          'fr.example.org',
        ]);
        release.complete();
        await tester.pump();
        await tester.pump(_pause);

        expect(chain.state.phase, FallbackPhase.idle);
        expect(chain.channel.startedWith, hasLength(raised));
      }),
    );

    testWidgets(
      'a session that held and fell walks again without asking it',
      (tester) => _withChain((chain) async {
        await chain.followPanel();
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();
        await tester.pump(_window);
        await tester.pump();
        expect(chain.state.phase, FallbackPhase.idle);

        chain.reportFailure();
        await chain.untilNextRaise(tester);
        await tester.pump();
        await chain.walkOut(tester);

        expect(chain.fetches, 1);
        expect(chain.state.refetch, isNull);

        final raised = chain.channel.startedWith.length;
        chain.reportFailure();
        await tester.pump();
        await chain.untilNextRaise(tester);
        expect(chain.channel.startedWith, hasLength(raised + 1));
        await chain.disconnectByHand();
      }),
    );

    testWidgets(
      'a server outside any subscription asks nothing',
      (tester) => _withChain((chain) async {
        await chain.runOut(tester);
        await tester.pump();

        expect(chain.fetches, 0);
        expect(chain.state.refetch, isNull);
      }),
    );
  });

  group('forgetting the session for a reset', () {
    testWidgets(
      'stops the tunnel and asks the platform to drop its copy',
      (tester) => _withChain((chain) async {
        await chain.addServer('a', amneziaServerJson());
        await chain.connect();
        await tester.pump();
        chain.reportAnswer();
        await tester.pump();

        final forgotten = await chain.container
            .read(connectionFallbackControllerProvider.notifier)
            .forgetSession();

        expect(forgotten, isTrue);
        expect(chain.channel.stopCalls, 1);
        expect(chain.channel.sessionsForgotten, 1);
      }),
    );

    testWidgets(
      'answers false when the platform kept it',
      (tester) => _withChain((chain) async {
        chain.channel.forgetFailure = const TunnelFailure(
          TunnelFailureReason.serviceUnavailable,
        );

        final forgotten = await chain.container
            .read(connectionFallbackControllerProvider.notifier)
            .forgetSession();

        expect(forgotten, isFalse);
      }),
    );
  });
}
