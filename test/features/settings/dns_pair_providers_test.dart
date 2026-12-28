import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/traffic/dns_transport_effect.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/resolver_check.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/dns_pair_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const ObservedNetwork _home = (
  fingerprint: NetworkFingerprint(
    transport: NetworkTransport.wifi,
    subnet: '192.168.0.0/24',
    gateway: '192.168.0.1',
  ),
  name: null,
  metered: false,
  routerMac: null,
);

const ObservedNetwork _cafe = (
  fingerprint: NetworkFingerprint(
    transport: NetworkTransport.wifi,
    subnet: '10.0.0.0/24',
    gateway: '10.0.0.1',
  ),
  name: null,
  metered: false,
  routerMac: null,
);

const ResolverCheck _answers = ResolverCheck(
  first: Duration(milliseconds: 84),
  repeat: Duration(milliseconds: 19),
);

const ResolverCheck _foreign = ResolverCheck(
  failedAt: ResolverStage.certificate,
  failure: ResolverStageFailure.name,
  issuedTo: 'dns.example.net',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late ObservedNetwork network;

  Future<void> start({bool onDesktop = true}) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    network = _home;
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        onDesktopHostProvider.overrideWithValue(onDesktop),
        currentNetworkProvider.overrideWith((ref) async => network),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await channel.dispose();
    });
    await container.read(trafficPolicyControllerProvider.future);
    await container.read(serversControllerProvider.future);
    container
      ..listen(resolverPairDraftProvider, (_, _) {})
      ..listen(pendingResolverPairProvider, (_, _) {})
      ..listen(resolverPairCheckProvider, (_, _) {});
  }

  TrafficPolicyController policies() =>
      container.read(trafficPolicyControllerProvider.notifier);

  void type(String primary, String secondary) => container
      .read(resolverPairDraftProvider.notifier)
      .type(primary: primary, secondary: secondary);

  PendingResolverPair? pending() => container.read(pendingResolverPairProvider);

  ResolverPairReading? reading() => container.read(resolverPairCheckProvider);

  Future<void> check() =>
      container.read(resolverPairCheckProvider.notifier).check();

  Future<void> connect({String serverId = 'a'}) async {
    channel.emitStatus(
      ConnectionStatus.connected,
      session: RunningSession(serverId: serverId),
    );
    await pumpEventQueue();
  }

  group('the pending pair', () {
    test('is there only while it departs from the stored one', () async {
      await start();
      await policies().setResolvers(primary: '9.9.9.9');

      type('9.9.9.9', ' ');
      expect(pending(), isNull);

      type('9.9.9.9', '192.0.2.53');
      expect(pending()?.addresses, ['9.9.9.9', '192.0.2.53']);

      type('9.9.9', '192.0.2.53');
      expect(pending()?.primaryInvalid, isTrue);
      expect(pending()?.addresses, isEmpty);
    });

    test(
      'an empty place is asked at the default a session would take',
      () async {
        await start();

        type('192.0.2.53', '');

        expect(pending()?.secondary, isNull);
        expect(pending()?.addresses, ['192.0.2.53', '1.0.0.1']);
      },
    );

    test('goes out plain where the session would drop the transport', () async {
      await start(onDesktop: false);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            const Server(
              id: 'a',
              name: 'Berlin',
              hostName: '203.0.113.10',
              containers: [],
            ),
          );
      await policies().setDnsTransport(DnsTransport.https);

      type('192.0.2.53', '');
      expect(pending()?.transport, DnsTransport.https);

      type('10.8.1.1', '');
      expect(
        pending()?.transport,
        DnsTransport.plain,
        reason: 'no certificate names a private address',
      );
    });

    for (final (name, server, acting) in [
      (
        'a server with no DNS of its own',
        const Server(id: 'a', name: 'a', hostName: 'a', containers: []),
        ['192.0.2.53', '198.51.100.53'],
      ),
      (
        'a key that names its resolver',
        const Server(
          id: 'a',
          name: 'a',
          hostName: 'a',
          containers: [],
          dns1: '8.8.8.8',
        ),
        ['8.8.8.8'],
      ),
      (
        'AmneziaDNS on the server',
        withAmneziaDnsService(
          const Server(id: 'a', name: 'a', hostName: 'a', containers: []),
        ),
        [AmneziaDns.address, '198.51.100.53'],
      ),
    ]) {
      test('says what acts with $name', () async {
        await start();
        await container.read(serversControllerProvider.notifier).add(server);

        type('192.0.2.53', '198.51.100.53');

        expect(pending()?.acting, acting);
      });
    }
  });

  test('the phone checks no pair over DNS-over-QUIC', () async {
    await start(onDesktop: false);

    expect(container.read(quicPairCheckedProvider), isFalse);
  });

  for (final checksQuic in [true, false]) {
    test('a service ${checksQuic ? 'with' : 'older than'} a QUIC client says '
        'so once it has answered', () async {
      final channel = FakeTunnelChannel();
      final client = ServiceClient(FakeService(quicCheck: checksQuic).connect);
      final container = ProviderContainer(
        overrides: [
          ...TestService(channel: channel, client: client).overrides,
          onDesktopHostProvider.overrideWithValue(true),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await client.dispose();
        await channel.dispose();
      });
      final checked = container.listen(quicPairCheckedProvider, (_, _) {});

      await client.probe();
      container.invalidate(desktopServiceStatusProvider);
      await container.read(desktopServiceStatusProvider.future);
      await container.pump();

      expect(checked.read(), checksQuic);
    });
  }

  group('the check', () {
    test('asks both over the chosen transport and stores nothing', () async {
      await start();
      await policies().setDnsTransport(DnsTransport.https);
      channel.resolverChecks = {
        '192.0.2.53': _answers,
        '198.51.100.53': _foreign,
      };
      await connect();
      type('192.0.2.53', '198.51.100.53');

      await check();

      expect(channel.checkQuestions, [
        ('192.0.2.53', DnsTransport.https),
        ('198.51.100.53', DnsTransport.https),
      ]);
      expect(reading()?.answers, channel.resolverChecks);
      expect(reading()?.answering, 1);
      expect(reading()?.silent, ['198.51.100.53']);
      expect(reading()?.serverId, 'a');
      expect(reading()?.network, NetworkTransport.wifi);
      final policy = container.read(trafficPolicyControllerProvider).value;
      expect(policy?.primaryDns, isNull);
      expect(policy?.secondaryDns, isNull);
    });

    test('an address the session cannot ask is no silent one', () async {
      await start();
      await connect();
      type('192.0.2.53', '');

      await check();

      expect(reading()?.running, isFalse);
      expect(reading()?.answers, {'192.0.2.53': null, '1.0.0.1': null});
      expect(reading()?.silent, isEmpty);
    });

    for (final (name, moves) in <(String, FutureOr<void> Function())>[
      ('another server', () => connect(serverId: 'b')),
      (
        'the end of the session',
        () => channel.emitStatus(ConnectionStatus.disconnected),
      ),
      ('another pair', () => type('192.0.2.54', '')),
      (
        'another transport',
        () async {
          await policies().setDnsTransport(DnsTransport.tls);
        },
      ),
    ]) {
      test('is ended by $name, its late answer included', () async {
        await start();
        final held = Completer<void>();
        channel
          ..resolverChecks = {'192.0.2.53': _answers}
          ..checkHeld = held.future;
        await connect();
        type('192.0.2.53', '');
        final checked = check();
        await pumpEventQueue();
        expect(reading()?.asking, '192.0.2.53');

        await moves();
        await pumpEventQueue();
        held.complete();
        await checked;

        expect(channel.checkQuestions, hasLength(1));
        expect(reading(), isNull);
      });
    }

    test('a reading taken across two networks is dropped', () async {
      await start();
      final held = Completer<void>();
      channel
        ..resolverChecks = {'192.0.2.53': _answers, '1.0.0.1': _answers}
        ..checkHeld = held.future;
      await connect();
      type('192.0.2.53', '');
      final checked = check();
      await pumpEventQueue();

      network = _cafe;
      held.complete();
      await checked;

      expect(reading(), isNull);
    });

    test('a late answer of the network before does not replace the reading of '
        'this one', () async {
      await start();
      final atHome = Completer<void>();
      channel
        ..resolverChecks = {'192.0.2.53': _foreign, '1.0.0.1': _foreign}
        ..checkHeld = atHome.future;
      await connect();
      type('192.0.2.53', '');
      final before = check();
      await pumpEventQueue();

      network = _cafe;
      container
          .read(networkReachabilityControllerProvider.notifier)
          .report(NetworkReachability.unvalidated);
      await pumpEventQueue();
      expect(reading(), isNull);

      channel
        ..resolverChecks = {'192.0.2.53': _answers, '1.0.0.1': _answers}
        ..checkHeld = null;
      await check();
      expect(reading()?.answering, 2);
      final asked = channel.checkQuestions.length;

      atHome.complete();
      await before;

      expect(reading()?.answering, 2);
      expect(channel.checkQuestions, hasLength(asked));
    });

    test('a finished reading goes once the network is another', () async {
      await start();
      channel.resolverChecks = {'192.0.2.53': _answers, '1.0.0.1': _answers};
      await connect();
      type('192.0.2.53', '');
      await check();
      final reachability = container.read(
        networkReachabilityControllerProvider.notifier,
      )..report(NetworkReachability.unvalidated);
      await pumpEventQueue();
      expect(reading()?.answering, 2);

      network = _cafe;
      reachability.report(NetworkReachability.validated);
      await pumpEventQueue();

      expect(reading(), isNull);
    });
  });

  group('another transport', () {
    Future<ResolverPairReading?> tried(DnsTransport transport) async {
      final provider = transportCheckProvider(transport);
      container.listen(provider, (_, _) {});
      await container.read(provider.notifier).check();
      return container.read(provider);
    }

    test('is asked at the resolvers in effect, and the choice stays', () async {
      await start();
      await policies().setResolvers(
        primary: '192.0.2.53',
        secondary: '198.51.100.53',
      );
      channel.resolverChecks = {
        '192.0.2.53': _answers,
        '198.51.100.53': _foreign,
      };
      await connect();

      final reading = await tried(DnsTransport.tls);

      expect(channel.checkQuestions, [
        ('192.0.2.53', DnsTransport.tls),
        ('198.51.100.53', DnsTransport.tls),
      ]);
      expect(reading?.answering, 1);
      expect(
        container.read(trafficPolicyControllerProvider).value?.dnsTransport,
        DnsTransport.plain,
      );
    });

    test(
      'is asked at the resolver a key names, unless it is private',
      () async {
        await start();
        final servers = container.read(serversControllerProvider.notifier);
        await servers.add(
          const Server(
            id: 'a',
            name: 'Berlin',
            hostName: '203.0.113.10',
            containers: [],
            dns1: '192.0.2.99',
          ),
        );
        await servers.add(
          const Server(
            id: 'b',
            name: 'Home',
            hostName: '203.0.113.11',
            containers: [],
            dns1: '10.0.0.53',
          ),
        );
        await connect();

        await servers.activate('a');
        await tried(DnsTransport.https);
        expect(channel.checkQuestions.single, (
          '192.0.2.99',
          DnsTransport.https,
        ));

        await servers.activate('b');
        await pumpEventQueue();
        expect(await tried(DnsTransport.https), isNull);
        expect(channel.checkQuestions, hasLength(1));
        expect(
          container.read(transportTrialProvider(DnsTransport.https)).unfit,
          DnsTransportEffect.privateResolver,
        );
        await tried(DnsTransport.plain);
        expect(channel.checkQuestions.last, ('10.0.0.53', DnsTransport.plain));
      },
    );

    test('does not fit a session on the resolvers of the network', () async {
      await start();
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      await policies().setSystemDns(enabled: true);

      for (final transport in DnsTransport.values) {
        expect(
          container.read(transportTrialProvider(transport)).unfit,
          DnsTransportEffect.systemDns,
        );
      }
    });

    test('loses its reading with the network', () async {
      await start();
      await connect();
      await tried(DnsTransport.tls);

      network = _cafe;
      container
          .read(networkReachabilityControllerProvider.notifier)
          .report(NetworkReachability.unvalidated);
      await pumpEventQueue();

      expect(container.read(transportCheckProvider(DnsTransport.tls)), isNull);
    });
  });
}
