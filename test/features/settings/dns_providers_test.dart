import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/public_resolvers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/dns_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/desktop/test_service.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

Server _server() => const Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [],
  credentials: ServerCredentials(userName: 'root', secretData: 'secret'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;
  late FakeTunnelChannel channel;
  late ServiceClient client;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    client = ServiceClient(FakeService().connect);
    session = FakeSshSession()
      ..containerFiles[AmneziaDns.forwardFile] =
          '${AmneziaDns.edeLine}\n${AmneziaDns.includeLine}\n'
          '${AmneziaDns.forwardIncludeLine}\n'
      ..containerFiles[AmneziaDns.upstreamFile] = forwardingToCloudflare
      ..answer('-o do-ip6', stdout: 'no\n');
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, client: client).overrides,
        ...TestStores().overrides,
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(
          ({
            required String hostName,
            required credentials,
            checkHostKey,
          }) async => session,
        ),
      ],
    );
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(_server());
  });

  tearDown(() async {
    container.dispose();
    await client.dispose();
    await channel.dispose();
  });

  test('the files are read out before a silent upstream answers', () async {
    final answered = Completer<void>();
    session.hold('unbound-host', answered.future);
    final readings = <AmneziaDnsReading>[];
    container.listen(amneziaDnsReadingProvider('a'), (_, next) {
      if (next.value case final reading?) readings.add(reading);
    });

    await pumpEventQueue();
    expect(readings, hasLength(1));
    expect(readings.single.health, isNull);
    expect(readings.single.forwarding, isA<Success<AmneziaDnsForwarding>>());
    expect(session.isClosed, isFalse);

    answered.complete();
    await pumpEventQueue();
    expect(readings, hasLength(2));
    expect(readings.last.health, isNotNull);
    expect(readings.last.forwarding, same(readings.first.forwarding));
    expect(session.isClosed, isTrue);
  });

  for (final (name, moves) in <(String, void Function(FakeTunnelChannel))>[
    (
      'another server',
      (channel) => channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'b'),
      ),
    ),
    (
      'no session',
      (channel) => channel.emitStatus(ConnectionStatus.disconnected),
    ),
  ]) {
    test('a measurement caught by $name is dropped, late answer '
        'included', () async {
      final answered = Completer<void>();
      channel
        ..resolverAnswer = true
        ..resolverHeld = answered.future;
      container.listen(resolverTimingsControllerProvider, (_, _) {});
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'a'),
      );
      await pumpEventQueue();
      final measured = container
          .read(resolverTimingsControllerProvider.notifier)
          .measure();
      await pumpEventQueue();
      expect(
        container.read(resolverTimingsControllerProvider),
        isA<TimingsRunning>(),
      );

      moves(channel);
      await pumpEventQueue();
      answered.complete();
      await measured;

      expect(channel.resolverQuestions, hasLength(1));
      expect(
        container.read(resolverTimingsControllerProvider),
        isNot(anyOf(isA<TimingsMeasured>(), isA<TimingsRunning>())),
      );
    });
  }

  group('a measurement the channel failed', () {
    const failure = TunnelFailure(TunnelFailureReason.channelMissing);
    final second = publicResolvers[1].primary;

    Future<void> measure() =>
        container.read(resolverTimingsControllerProvider.notifier).measure();

    ResolverTimings timings() =>
        container.read(resolverTimingsControllerProvider);

    setUp(() async {
      channel
        ..resolverAnswer = true
        ..resolverFailures = {second: failure};
      container.listen(resolverTimingsControllerProvider, (_, _) {});
      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'a'),
      );
      await pumpEventQueue();
    });

    test('can be taken again in the same session', () async {
      await measure();
      expect(timings(), isA<TimingsUnavailable>());
      expect(channel.resolverQuestions, hasLength(2));

      channel.resolverFailures = const {};
      await measure();

      expect(timings(), isA<TimingsMeasured>());
    });

    test('says nothing of a session that came after', () async {
      final answered = Completer<void>();
      channel
        ..resolverFailures = {publicResolvers.first.primary: failure}
        ..resolverHeld = answered.future;
      final measured = measure();
      await pumpEventQueue();

      channel.emitStatus(
        ConnectionStatus.connected,
        session: const RunningSession(serverId: 'b'),
      );
      await pumpEventQueue();
      answered.complete();
      await measured;

      expect(
        timings(),
        isNot(anyOf(isA<TimingsUnavailable>(), isA<TimingsRunning>())),
      );
    });
  });

  test('an image is built again with nobody watching', () async {
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(_server());
    rootBundle.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMessageHandler('flutter/assets', (_) async {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return ByteData.sublistView(utf8.encode('FROM scratch\n'));
          });
    addTearDown(() {
      messenger.setMockMessageHandler('flutter/assets', null);
      rootBundle.clear();
    });

    final rebuilt = await container
        .read(dnsControllerProvider.notifier)
        .rebuildAmneziaDnsImage('a');

    expect(rebuilt, isA<Result<void>>());
    expect(session.commands, isNotEmpty);
  });
}
