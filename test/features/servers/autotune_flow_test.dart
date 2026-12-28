import 'dart:async';
import 'dart:io';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/awg_autotune.dart';
import 'package:verqis_client/data/config/awg_conf.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/protocol_codec.dart';
import 'package:verqis_client/data/diagnostics/platform_diagnostics.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/install_foreground.dart';
import 'package:verqis_client/data/install/tunnel_emitter.dart';
import 'package:verqis_client/data/install/tunnel_download.dart';
import 'package:verqis_client/data/share/issued_configs.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/tunnel/platform_logs.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/xray_probe_answers.dart';
import 'package:verqis_client/data/config/awg_tuning_journal.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/data/tunnel/xray_rejection.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/failure_layers.dart';
import 'package:verqis_client/domain/connection/dual_path_mode.dart';
import 'package:verqis_client/domain/connection/live_answer.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:verqis_client/domain/traffic/dns_transport.dart';
import 'package:verqis_client/domain/traffic/resolver_check.dart';
import 'package:verqis_client/domain/traffic/resolver_comparison.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/autotune_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/share/share_providers.dart';
import 'package:verqis_client/domain/settings/port_holder.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';

const String _containerName = 'amnezia-awg2';
const String _ownKey = 'aFbCd3EfGh4IjKlMnOpQrStUvWxYz012345678abcd=';
const String _otherKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _serverKey = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';

/// Reads as 3.1, so it competes against the presets instead of being refused.
const String _serverConf =
    '''
[Interface]
PrivateKey = $_serverKey
Address = 10.8.1.1/24
ListenPort = 55424
Jc = 4
Jmin = 40
Jmax = 70
S1 = 30
S2 = 47
S3 = 20
S4 = 12
H1 = 1
H2 = 2
H3 = 3
H4 = 4
HeaderProtectionKey = MPp5aDTY9YkMw3qsx/V7pgV034uLTiFEMDZcuVoTeUM=
ContentPaddingAddition = 10-100
RekeyAfterTime = 100-120
RandomTrailers = on

[Peer]
PublicKey = $_ownKey
AllowedIPs = 10.8.1.2/32

[Peer]
PublicKey = $_otherKey
AllowedIPs = 10.8.1.3/32
''';

const String _clientConf =
    '''
[Interface]
Address = 10.8.1.2/32
DNS = 1.1.1.1, 1.0.0.1
PrivateKey = $_serverKey
Jc = 4
S1 = 30
H1 = 1

[Peer]
PublicKey = $_serverKey
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = 203.0.113.10:55424
PersistentKeepalive = 25-35
''';

String get _confPath => containerPathsOf(DockerContainer.awg2).config;

Map<String, Object?> _client() => <String, Object?>{
  ConfigKeys.config: _clientConf,
  ConfigKeys.hostName: '203.0.113.10',
  ConfigKeys.port: 55424,
  ConfigKeys.clientIp: '10.8.1.2',
  ConfigKeys.clientPrivKey: _serverKey,
  ConfigKeys.clientPubKey: _ownKey,
  ConfigKeys.serverPubKey: _serverKey,
  ConfigKeys.allowedIps: const ['0.0.0.0/0', '::/0'],
  ConfigKeys.junkPacketCount: '4',
  ConfigKeys.initPacketJunkSize: '30',
  ConfigKeys.initPacketMagicHeader: '1',
};

Server _server() {
  final client = _client();
  return Server(
    id: 'server-1',
    name: 'Test server',
    hostName: '203.0.113.10',
    containers: [
      ContainerConfig(
        containerName: _containerName,
        protocolConfig: AwgProtocolConfig(
          server: const <String, Object?>{
            ConfigKeys.port: '55424',
            ConfigKeys.transportProto: 'udp',
            ConfigKeys.subnetAddress: '10.8.1.0',
            ConfigKeys.subnetCidr: '24',
          },
          client: client,
          clientConfig: decodeWireGuardClient(client),
        ),
      ),
    ],
    defaultContainerName: _containerName,
    credentials: const ServerCredentials(userName: 'root', secretData: 'x'),
  );
}

/// A tunnel that comes up with a handshake the moment it starts and goes down
/// the moment it stops, so the run needs no poking from outside.
final class _AutoTunnelChannel implements TunnelChannel {
  final StreamController<TunnelStatus> _status =
      StreamController<TunnelStatus>.broadcast();
  final StreamController<TunnelStatistics> _statistics =
      StreamController<TunnelStatistics>.broadcast();

  final List<Map<String, Object?>> startedWith = <Map<String, Object?>>[];

  /// Which raises the far end ignores, counted by order.
  Set<int> silentStarts = <int>{};

  int _starts = 0;

  @override
  Future<void> start(Map<String, Object?> config) async {
    startedWith.add(config);
    _status.add(const TunnelStatus(status: ConnectionStatus.connected));
    if (silentStarts.contains(_starts++)) return;
    _statistics.add(TunnelStatistics(lastHandshake: DateTime.now()));
  }

  @override
  Future<void> stop({
    bool openNetwork = false,
    bool switching = false,
    bool interim = false,
  }) async =>
      _status.add(const TunnelStatus(status: ConnectionStatus.disconnected));

  @override
  Stream<TunnelStatus> get status => _status.stream;

  @override
  Stream<TunnelStatistics> get statistics => _statistics.stream;

  Future<void> dispose() async {
    await _status.close();
    await _statistics.close();
  }

  @override
  Future<void> pause(DateTime until, {required bool openNetwork}) async {}

  @override
  Future<void> resumeNow() async {}

  @override
  Future<void> setPortHopping(PortHoppingPlan? plan) async {}

  @override
  Future<void> setDualPath(DualPathMode mode) async {}

  @override
  Future<List<ProbeResult>> probeXray(
    List<String> documents, {
    required Duration timeout,
    bool aroundTunnel = false,
    Future<void>? until,
  }) async => [for (final _ in documents) const ProbeSilence()];

  @override
  Future<void> holdNetworkRules() async {}

  @override
  Future<void> forgetSession() async {}

  @override
  Future<void> forgetServers(Set<String> serverIds) async {}

  @override
  Future<void> hideServerName({required bool hidden}) async {}

  @override
  Future<bool> setNetworkServers(List<Object?> entries) async => false;

  @override
  Future<bool> setServerCircle(List<Object?> entries) async => false;

  @override
  Future<List<InternetAddress>> resolveServer(
    String host,
    List<String> resolvers,
  ) async => throw const TunnelFailure(TunnelFailureReason.channelMissing);

  @override
  Future<List<FreezeVerdict>> checkXrayFreeze(
    List<String> documents, {
    required String host,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async => [for (final _ in documents) FreezeVerdict.unknown];

  @override
  Future<ServerReach> reachServer({
    List<String> doors = const <String>[],
    String? document,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async => const ServerReach();

  @override
  Future<XrayRejection?> validateXray(String document) async => null;

  @override
  Future<void> setTrafficCover(
    TrafficCover? cover,
    List<String> targets,
  ) async {}

  @override
  Future<void> requestStatus() async {}

  @override
  Future<void> setSaveLogs({
    required bool enabled,
    required DateTime? until,
    required int sizeLimit,
  }) async {}

  @override
  bool get boundsLogSize => false;

  @override
  Future<bool> isSavingLogs() async => false;

  @override
  Future<void> forgetAutoBypass() async {}

  @override
  Future<void> forgetAutoBypassName(String name) async {}

  @override
  Future<void> retrySecondChannel() async {}

  @override
  Future<RouteExplanation?> explainRoute(
    String name,
    List<String> addresses, {
    String? app,
  }) async => null;

  @override
  Future<ResolverCheck?> checkResolver(
    String address,
    DnsTransport transport, {
    Future<void>? until,
  }) async => null;

  @override
  Future<bool?> probeResolver(String address, {bool datagram = false}) async =>
      null;

  @override
  Future<List<ProxyAddress>> shareAddresses() async => const [];

  @override
  Future<bool> admitProxyGuest(ProxyInvitation invitation) async => false;

  @override
  Future<bool> revokeProxyGuest(String id) async => false;

  @override
  Future<PortHolder?> portHolder(int port) async => null;

  @override
  Future<List<String>?> recentNames() async => null;

  @override
  Future<ResolverComparison?> compareResolvers(
    String name,
    String tunnelResolver,
  ) async => null;

  @override
  Future<LiveAnswer> reconfigure(Map<String, Object?> config) async =>
      LiveAnswer.unknown;

  @override
  Future<void> forgetAppsLetThrough(Map<String, DateTime> taken) async {}

  @override
  Future<PlatformLogs> logs() async => PlatformLogs.none;

  @override
  Future<void> clearLogs() async {}

  @override
  Future<void> expireLogs(DateTime until) async {}

  @override
  Future<PlatformDiagnostics> diagnostics() async => PlatformDiagnostics.none;
}

final class _FakeDownloader implements TunnelDownloader {
  final List<Uri> pulled = <Uri>[];

  bool Function() isFast = () => false;

  @override
  Future<SpeedSample?> pull(Uri url, {required Duration limit}) async {
    pulled.add(url);
    return (
      bytes: isFast() ? 90000000 : 10000000,
      elapsed: const Duration(seconds: 1),
    );
  }
}

const InstallNotice _notice = InstallNotice(
  title: 'AmneziaWG',
  running: 'Picking a set',
  failed: 'It did not finish',
);

void main() {
  // The statistics controller watches the app lifecycle, which needs a binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  late _AutoTunnelChannel channel;
  late FakeSshSession session;
  late _FakeDownloader downloader;
  late InMemorySecureStore stale;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = _AutoTunnelChannel();
    session = FakeSshSession()..containerFiles[_confPath] = _serverConf;
    downloader = _FakeDownloader();
    stale = InMemorySecureStore();

    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        tunnelDownloaderProvider.overrideWithValue(downloader),
        ...TestStores(staleAccesses: stale).overrides,
        // A silent candidate costs the whole window, twenty seconds at least.
        tuningRiseWindowProvider.overrideWithValue(
          const Duration(milliseconds: 600),
        ),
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
    container.read(connectionStateControllerProvider);
    container.read(tunnelStatisticsControllerProvider);
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(_server());
    // A window of nothing: the order of the steps is under test, not their length.
    await container
        .read(tuningCriteriaControllerProvider.notifier)
        .set(const TuningCriteria(holdWindow: Duration.zero));
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  ObfuscationTuningController tuning() => container.read(
    obfuscationTuningControllerProvider('server-1', _containerName).notifier,
  );

  TuningProgress progress() => container.read(
    obfuscationTuningControllerProvider('server-1', _containerName),
  );

  Map<String, Object?> onServer() =>
      readAwgObfuscation(session.containerFiles[_confPath]!);

  /// Keeps the controller alive, as its screen does in the application.
  void watch() {
    final subscription = container.listen(
      obfuscationTuningControllerProvider('server-1', _containerName),
      (previous, next) {},
    );
    addTearDown(subscription.close);
  }

  /// Stops the run after [after] measured candidates, counted by event because
  /// a whole run takes well under a second.
  Future<void> runAndStopAfter(int after) async {
    var asked = false;
    final subscription = container.listen(
      obfuscationTuningControllerProvider('server-1', _containerName),
      (previous, next) {
        if (asked || next.results.length < after) return;
        asked = true;
        tuning().stop();
      },
    );
    addTearDown(subscription.close);
    await tuning().start(notice: _notice);
    expect(asked, isTrue, reason: 'the run never got far enough to interrupt');
  }

  group('a run that is interrupted', () {
    test('puts back the set that was there, not the best one found', () async {
      watch();
      final original = onServer();
      expect(original[ConfigKeys.junkPacketCount], '4');

      await runAndStopAfter(2);

      expect(onServer(), original);
      expect(progress().isRunning, isFalse);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('marks nobody as waiting for a file', () async {
      watch();

      await runAndStopAfter(2);

      final waiting = await container.read(
        staleAccessesControllerProvider.future,
      );
      expect(
        waiting.holds(
          const IssuedAccess(
            serverId: 'server-1',
            containerName: _containerName,
            clientId: _otherKey,
          ),
        ),
        isFalse,
      );
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('stopping a run that has its winner', () {
    setUp(() {
      Map<String, Object?>? best;
      downloader.isFast = () {
        final now = onServer();
        if (channel.startedWith.length == 2) best = now;
        return '$now' == '$best';
      };
    });

    Future<TuningRun> recorded() async {
      final journal = await container.read(
        tuningJournalControllerProvider.future,
      );
      return journal.of('server-1', _containerName).single;
    }

    test('before it goes on puts the original back', () async {
      watch();
      final original = onServer();
      final loading = Completer<void>();
      const accesses = 'awg show all';
      session.hold(accesses, loading.future);

      final run = tuning().start(notice: _notice);
      while (!session.commands.any((command) => command.contains(accesses))) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      tuning().stop();
      loading.complete();
      await run;

      expect(onServer(), original);
      expect(progress().outcome?.refusal, TuningRefusal.stopped);
      expect(progress().outcome?.winner, isNull);
      final written = await recorded();
      expect(written.refusal, TuningRefusal.stopped);
      expect(written.entries.any((entry) => entry.winner), isFalse);
      final waiting = await container.read(
        staleAccessesControllerProvider.future,
      );
      expect(waiting.isEmpty, isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('while it goes on changes nothing', () async {
      watch();
      var asked = false;
      final subscription = container.listen(
        obfuscationTuningControllerProvider('server-1', _containerName),
        (previous, next) {
          if (next.phase != TuningPhase.applying || asked) return;
          asked = true;
          tuning().stop();
        },
      );
      addTearDown(subscription.close);

      await tuning().start(notice: _notice);

      expect(asked, isTrue);
      final winner = progress().outcome?.winner;
      expect(winner, isNotNull);
      expect(onServer(), winner?.candidate.settings);
      final written = await recorded();
      expect(written.refusal, isNull);
      expect(written.entries.where((entry) => entry.winner), hasLength(1));
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('while a run is going', () {
    test('nothing else is allowed to raise the tunnel', () async {
      watch();
      final seen = <bool>[];
      final subscription = container.listen(
        obfuscationTuningActiveProvider,
        (previous, next) => seen.add(next),
      );
      addTearDown(subscription.close);

      await tuning().start(notice: _notice);

      expect(seen, contains(true), reason: 'the run never took the tunnel');
      expect(container.read(obfuscationTuningActiveProvider), isFalse);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a second run, here or on another server, does not start', () async {
      watch();
      await container
          .read(serversControllerProvider.notifier)
          .add(
            Server(
              id: 'server-2',
              name: 'Other server',
              hostName: '203.0.113.20',
              containers: _server().containers,
              defaultContainerName: _containerName,
              credentials: _server().credentials,
            ),
          );
      final otherSubscription = container.listen(
        obfuscationTuningControllerProvider('server-2', _containerName),
        (previous, next) {},
      );
      addTearDown(otherSubscription.close);
      final preparing = Completer<void>();
      session.hold('docker', preparing.future);

      final first = tuning().start(notice: _notice);
      while (session.commands.isEmpty) {
        await pumpEventQueue();
      }
      await tuning().start(notice: _notice);
      final second = container
          .read(
            obfuscationTuningControllerProvider(
              'server-2',
              _containerName,
            ).notifier,
          )
          .start(notice: _notice);
      preparing.complete();
      await Future.wait([first, second]);

      final ran = container.read(
        obfuscationTuningControllerProvider('server-2', _containerName),
      );
      expect(ran.results, isEmpty);
      expect(ran.failure, isNull);
      expect(
        channel.startedWith.where(
          (config) => '$config'.contains('203.0.113.20'),
        ),
        isEmpty,
      );
      expect(container.read(obfuscationTuningActiveProvider), isFalse);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('the emitter is stood up and taken away again', () async {
      watch();

      await tuning().start(notice: _notice);

      expect(
        session.commands,
        contains(contains('nc -lk -p $tunnelEmitterPort -e ')),
      );
      expect(session.commands.last, contains('rm -rf'));
      expect(downloader.pulled, isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('a run that finishes', () {
    // A settings change must not rebuild the run and wipe its progress.
    test('reads as running and keeps its results to the end', () async {
      watch();
      channel.silentStarts = <int>{0};
      final phases = <TuningPhase>[];
      final subscription = container.listen(
        obfuscationTuningControllerProvider('server-1', _containerName),
        (previous, next) {
          if (next.outcome == null) phases.add(next.phase);
        },
      );
      addTearDown(subscription.close);

      await tuning().start(notice: _notice);

      expect(phases, isNot(contains(TuningPhase.idle)));
      expect(progress().results, isNotEmpty);
      expect(progress().total, greaterThanOrEqualTo(progress().results.length));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('walks past what is silent and applies the winner once', () async {
      watch();
      // The running set is the silent one, so the run has something to prefer.
      channel.silentStarts = <int>{0};

      await tuning().start(notice: _notice);

      // Asserted here: each silent candidate costs the whole handshake threshold.
      final results = progress().results;
      expect(results.length, greaterThan(1));
      expect(results.first.measurement.rose, isFalse);
      expect(
        results.skip(1).any((result) => result.measurement.rose),
        isTrue,
        reason: 'the run stopped at the first candidate that said nothing',
      );

      final outcome = progress().outcome;
      expect(outcome, isNotNull);
      final winner = outcome!.winner;
      if (winner != null) {
        expect(onServer(), winner.candidate.settings);
        final waiting = await container.read(
          staleAccessesControllerProvider.future,
        );
        expect(
          waiting.holds(
            const IssuedAccess(
              serverId: 'server-1',
              containerName: _containerName,
              clientId: _otherKey,
            ),
          ),
          isTrue,
          reason: 'the winner went on through the ordinary rotation',
        );
      } else {
        // Refusing is a result too, and then the server keeps what it had.
        expect(onServer()[ConfigKeys.junkPacketCount], '4');
      }
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('the run is written down, with the network it was made on', () async {
      watch();

      await tuning().start(notice: _notice);

      final journal = await container.read(
        tuningJournalControllerProvider.future,
      );
      final runs = journal.of('server-1', _containerName);
      expect(runs, hasLength(1));
      expect(runs.first.entries, isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
