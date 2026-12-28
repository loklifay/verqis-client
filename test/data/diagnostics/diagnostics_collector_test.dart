import 'dart:convert';

import 'package:verqis_client/core/logging/app_logger.dart';
import 'package:verqis_client/data/diagnostics/diagnostics_collector.dart';
import 'package:verqis_client/data/diagnostics/network_check.dart';
import 'package:verqis_client/data/diagnostics/platform_diagnostics.dart';
import 'package:verqis_client/data/traffic/dpi_engine_status.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/tunnel/platform_logs.dart';
import 'package:verqis_client/data/tunnel/tunnel_status_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/connection_fallback.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';
import 'package:verqis_client/domain/connection/dual_path_mode.dart';
import 'package:verqis_client/domain/diagnostics/diagnostics_snapshot.dart';
import 'package:verqis_client/domain/diagnostics/install_run.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/dpi_service.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the service answers with a tunnel up.
Map<String, Object?> serviceAnswer() => <String, Object?>{
  'service': <String, Object?>{
    'release': '20261206-120000',
    'protocol': 9,
    'os': 'Windows 10.0.26200',
    'startType': 'automatic',
    'uptimeMillis': 3600000,
  },
  'tunnel': <String, Object?>{
    'state': 'connected',
    'protocol': 'awg',
    'sessionMillis': 90000,
    'adapter': 'Verqis',
    'mtu': 1420,
  },
  'killSwitch': <String, Object?>{
    'mode': 'strict',
    'state': 'blocking',
    'filters': 24,
    'session': false,
    'persistent': true,
    'permitted': 2,
  },
  'dns': <String, Object?>{
    'guard': 'active',
    'nameRouting': 'active',
    'resolvers': <String>['10.8.1.1', '1.1.1.1'],
    'queries': 42,
    'routes': 3,
  },
  'splitTunnel': <String, Object?>{
    'installed': true,
    'active': true,
    'mode': 'exclude',
    'chosen': 3,
    'tracked': 2,
  },
  'failures': <String, Object?>{
    'total': 2,
    'kept': <Map<String, Object?>>[
      <String, Object?>{
        'atMillis': 1788017981000,
        'scope': 'killswitch',
        'kind': 'filters.refused',
      },
      <String, Object?>{
        'atMillis': 1788018002000,
        'scope': 'panic',
        'kind': 'the tunnel',
      },
    ],
  },
  'network': <String, Object?>{
    'connectivity': 'validated',
    'interfaces': <Object?>[
      <String, Object?>{
        'name': 'Verqis',
        'description': 'Wintun Userspace Tunnel',
        'state': 'up',
        'mtu': 1420,
        'addresses': <String>['10.8.1.2/32'],
        'resolvers': <String>['10.8.1.1'],
      },
    ],
    'routes': <Object?>[
      <String, Object?>{
        'destination': '0.0.0.0/0',
        'nextHop': '192.168.1.1',
        'interface': 'Wi-Fi',
        'metric': 25,
      },
    ],
  },
};

Server server(String id, VpnProtocol protocol) => Server(
  id: id,
  name: 'Home',
  hostName: '203.0.113.7',
  containers: [
    ContainerConfig(
      containerName: protocol == VpnProtocol.xray
          ? 'amnezia-xray'
          : 'amnezia-awg',
      protocolConfig: protocol == VpnProtocol.xray
          ? const XrayProtocolConfig(
              server: <String, Object?>{},
              client: <String, Object?>{},
              protocolName: 'xray',
              clientConfig: XrayClientConfig(nativeConfig: '{}'),
            )
          : const AwgProtocolConfig(
              server: <String, Object?>{},
              client: <String, Object?>{},
              clientConfig: WireGuardClientConfig(
                hostName: '203.0.113.7',
                port: 55424,
                clientIp: '10.8.1.2',
                clientPrivateKey: 'private',
                serverPublicKey: 'public',
              ),
            ),
    ),
  ],
);

const String _accessKey = 'ssh-ed25519 AAAAkeyblob verqis@Test';

/// Any key at all: what is read out of it is only that the secret is one.
const String _privateKey =
    '-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n'
    '-----END OPENSSH PRIVATE KEY-----\n';

Server _reachedBy(String id, {required String secret, String? accessKey}) {
  final plain = server(id, VpnProtocol.awg);
  return Server(
    id: plain.id,
    name: plain.name,
    hostName: plain.hostName,
    containers: plain.containers,
    credentials: ServerCredentials(userName: 'root', secretData: secret),
    accessKey: accessKey,
  );
}

DiagnosticsInput input({
  PlatformDiagnostics? platform,
  TrafficPolicy policy = TrafficPolicy.empty,
  List<Server> servers = const [],
  String appLog = '',
  String platformLog = '',
  String systemLog = '',
  bool logsRead = true,
  bool cutOlder = false,
  bool onDesktop = true,
  bool loggingEnabled = true,
  DateTime? loggingSince,
  FallbackState fallback = FallbackState.idle,
  bool fallbackEnabled = false,
  ConnectionVariant? lastGood,
  DateTime? lastHandshake,
  int hopPort = 0,
  int hops = 0,
  int hopReverts = 0,
  int hopRejected = 0,
  PostQuantumState postQuantum = PostQuantumState.off,
  int resolverQueries = 0,
  int? resolverServerFailures,
  int? resolverRefusals,
  int resolverSpare = 0,
  int namesFailingEpisodes = 0,
  int dpiTreated = 0,
  int dpiShort = 0,
  String dpiLastShort = '',
  List<DpiStage> dpiStages = const [],
  Map<String, int> appBlockRefused = const {},
  int strictSplitRefused = 0,
  PastTunnelFailures pastTunnelFailures = PastTunnelFailures.none,
  int sentBytes = 0,
  int receivedBytes = 0,
  int bypassSentBytes = 0,
  int bypassReceivedBytes = 0,
  int interfaceMtu = 0,
  DualPathMode dualPath = DualPathMode.off,
  int secondChannelSentBytes = 0,
  int secondChannelFailures = 0,
  DateTime? secondChannelLastReceived,
  int channelRebuilds = 0,
  int brokenChannels = 0,
  Duration secondChannelHeld = Duration.zero,
  bool bypassLocalNetwork = false,
  Ipv6Mode ipv6 = Ipv6Mode.block,
  GeoTablesManifest? geoTables,
  List<String> geoChosen = const <String>[],
  Set<String> geoCountriesInUse = const <String>{},
  Set<String> geoCategoriesInUse = const <String>{},
  ({String geoip, String geosite})? geoInService,
  List<UnexpectedFailure> unexpectedFailures = const <UnexpectedFailure>[],
  int unexpectedFailureCount = 0,
  NetworkCheck? networkCheck,
  DpiDiagnostics dpi = const DpiDiagnostics(),
  List<InstallRun>? manualInstalls,
  TunnelStatistics? sample,
}) => DiagnosticsInput(
  collectedAt: DateTime.utc(2026, 8, 29, 15, 40, 12),
  appVersion: '0.1.0',
  appAbi: 'windows_x64',
  system: 'windows 10.0.26200',
  locale: 'ru',
  platform: platform ?? PlatformDiagnostics.none,
  platformAbsence: 'the service did not answer',
  policy: policy,
  servers: servers,
  activeServer: servers.isEmpty ? null : servers.first,
  onDesktop: onDesktop,
  loggingEnabled: loggingEnabled,
  loggingSince: loggingSince,
  appLog: appLog,
  platformLogs: logsRead
      ? PlatformLogs(own: platformLog, system: systemLog, cutOlder: cutOlder)
      : null,
  requestedMtu: 1380,
  dualPath: dualPath,
  namesFailingEpisodes: namesFailingEpisodes,
  fallback: fallback,
  fallbackEnabled: fallbackEnabled,
  lastGood: lastGood,
  bypassLocalNetwork: bypassLocalNetwork,
  ipv6: ipv6,
  geoTables: geoTables,
  geoChosen: geoChosen,
  geoCountriesInUse: geoCountriesInUse,
  geoCategoriesInUse: geoCategoriesInUse,
  geoInService: geoInService,
  unexpectedFailures: unexpectedFailures,
  unexpectedFailureCount: unexpectedFailureCount,
  networkCheck: networkCheck,
  dpi: dpi,
  manualInstalls: manualInstalls,
  sample:
      sample ??
      TunnelStatistics(
        lastHandshake: lastHandshake,
        hopPort: hopPort,
        hops: hops,
        hopReverts: hopReverts,
        hopRejected: hopRejected,
        postQuantum: postQuantum,
        resolverQueries: resolverQueries,
        resolverServerFailures: resolverServerFailures,
        resolverRefusals: resolverRefusals,
        resolverSpare: resolverSpare,
        dpiTreated: dpiTreated,
        dpiShort: dpiShort,
        dpiLastShort: dpiLastShort,
        dpiStages: dpiStages,
        appBlockRefused: appBlockRefused,
        strictSplitRefused: strictSplitRefused,
        pastTunnelFailures: pastTunnelFailures,
        sentBytes: sentBytes,
        receivedBytes: receivedBytes,
        bypassSentBytes: bypassSentBytes,
        bypassReceivedBytes: bypassReceivedBytes,
        secondChannelSentBytes: secondChannelSentBytes,
        secondChannelFailures: secondChannelFailures,
        secondChannelLastReceived: secondChannelLastReceived,
        channelRebuilds: channelRebuilds,
        brokenChannels: brokenChannels,
        secondChannelHeld: secondChannelHeld,
        interfaceMtu: interfaceMtu,
      ),
);

/// Tables as a device holds them: cut down, with the release remembered whole.
GeoTablesManifest _tables() => GeoTablesManifest(
  downloadedAt: DateTime.utc(2026, 9, 20, 8),
  geoipRelease: '202609050329',
  geositeRelease: '20260914091725',
  geoipDigest: 'a' * 64,
  geositeDigest: 'b' * 64,
  archiveDigest: 'c' * 64,
  geoipBytes: 854920,
  geositeBytes: 4096,
  archiveBytes: 670965,
  sets: const GeoSets(
    countries: <String>['private', 'ru'],
    categories: <String>['category-ads-all', 'google'],
    carriedCategories: <String>['category-ads-all'],
    availableCountries: <String>['private', 'ru', 'us'],
    prefixes: <String, int>{'private': 18, 'ru': 22739, 'us': 40000},
  ),
);

void _geoGroup() {
  group('the geo tables', () {
    test('a device with none says so and still names what is wanted', () {
      final text = buildDiagnostics(
        input(
          geoChosen: const <String>['private', 'ru'],
          geoCategoriesInUse: const <String>{'google'},
        ),
      ).text;

      expect(text, contains('none downloaded'));
      expect(text, contains('geosite:google'));
    });

    test('what is installed is told apart from what the release offers', () {
      final text = buildDiagnostics(input(geoTables: _tables())).text;

      expect(text, contains('2 of 3 offered'));
      expect(text, contains('1 of 2 offered'));
      expect(text, contains('2026-09-20 08:00:00 UTC'));
      expect(text, contains('854920 geoip'));
    });

    test('what is waiting is named, and what it waits for', () {
      final text = buildDiagnostics(
        input(
          geoTables: _tables(),
          geoChosen: const <String>['private', 'ru', 'us'],
          geoCategoriesInUse: const <String>{'google'},
        ),
      ).text;

      expect(text, contains('Awaiting a download us'));
      expect(text, contains('Awaiting a rebuild google'));
    });

    test('the copy the service holds is beside the one this device has', () {
      final text = buildDiagnostics(
        input(
          geoTables: _tables(),
          geoInService: (geoip: 'a' * 64, geosite: 'd' * 64),
        ),
      ).text;

      expect(text, contains('${'a' * 16} geoip, ${'d' * 16} geosite'));
    });
  });
}

String _long(int lines) =>
    [for (var line = 0; line < lines; line++) 'line $line'].join('\n');

/// One line a second from 10:00:00 UTC on, stamped as Android's tunnel log or,
/// with [year], as the service's.
String _stamped(int seconds, {bool year = false}) => [
  for (var second = 0; second < seconds; second++)
    '${year ? '2026-' : ''}${_clock(second)}${year ? '' : 'Z'} second $second',
].join('\n');

String _clock(int second) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '10-30 10:${two(second ~/ 60)}:${two(second % 60)}.000';
}

const String _warned =
    '2026-10-30 10:14:38.015 [warning] dns: The resolver did not answer';

void main() {
  _geoGroup();

  test('every section is present and in the order it is written', () {
    final snapshot = buildDiagnostics(input());

    expect(
      snapshot.sections.map((section) => section.topic),
      DiagnosticsTopic.values,
      reason: 'two snapshots are compared with diff, so the order is fixed',
    );
  });

  test(
    'a machine with no service keeps every section and says what is gone',
    () {
      final text = buildDiagnostics(input()).text;

      for (final topic in DiagnosticsTopic.values) {
        expect(text, contains('== ${topic.title} =='), reason: topic.name);
      }
      expect(
        'the service did not answer'.allMatches(text).length,
        9,
        reason: 'each section the service fills has to say why it is empty',
      );
      expect(text, contains('Application     0.1.0'));
      expect(text, contains('Application ABI windows_x64'));
      expect(text, contains('System          windows 10.0.26200'));
    },
  );

  test('the service half lands in the sections it belongs to', () {
    final text = buildDiagnostics(
      input(platform: parseServiceDiagnostics(serviceAnswer())),
    ).text;

    expect(text, isNot(contains('the service did not answer')));
    expect(text, contains('Service         20261206-120000'));
    expect(text, contains('Start type      automatic'));
    expect(text, contains('Adapter         Verqis'));
    expect(text, contains('Adapter MTU     1420'));
    expect(text, contains('Filter count    24'));
    expect(text, contains('Held by         persistent objects'));
    expect(text, contains('Verqis'));
    expect(text, contains('0.0.0.0/0'));
  });

  test('the entrance is named only for a session that moves it', () {
    final still = buildDiagnostics(input()).text;

    expect(still, isNot(contains('Entrance')));
    expect(still, isNot(contains('Hops')));

    final hopping = buildDiagnostics(
      input(hopPort: 20043, hops: 7, hopReverts: 1, hopRejected: 2),
    ).text;

    expect(hopping, contains('Entrance        20043'));
    expect(
      hopping,
      contains('Hops            7, 1 taken back, 2 entrances struck off'),
    );
  });

  test('the post-quantum exchange is named only for a session that asked', () {
    expect(buildDiagnostics(input()).text, isNot(contains('Post-quantum')));
  });

  test('the second channel says what it heard and what it refused', () {
    final text = buildDiagnostics(
      input(
        dualPath: DualPathMode.always,
        secondChannelSentBytes: 4096,
        secondChannelFailures: 2,
        secondChannelLastReceived: DateTime.utc(2026, 8, 29, 15, 38, 42),
      ),
    ).text;

    expect(text, contains('Second heard    00:01:30 ago'));
    expect(text, contains('Second refused  2 sends'));
  });

  test('a link raised again is said whether or not a second one is in use', () {
    expect(buildDiagnostics(input()).text, isNot(contains('Links raised')));
    expect(
      buildDiagnostics(input(channelRebuilds: 4, brokenChannels: 1)).text,
      contains('Links raised    4 times, 1 given up on'),
    );
  });

  test('the second channel says how long it was held and what it shows', () {
    final text = buildDiagnostics(
      input(
        dualPath: DualPathMode.handover,
        secondChannelSentBytes: 4096,
        secondChannelHeld: const Duration(minutes: 12),
      ),
    ).text;

    expect(text, contains('Second held     00:12:00'));
    expect(
      text,
      contains('Second shows    sending (datagrams, before decryption)'),
    );
    for (final (heardAgo, shows) in [
      (const Duration(seconds: 3), 'answered'),
      (const Duration(minutes: 9), 'sending'),
    ]) {
      expect(
        buildDiagnostics(
          input(
            dualPath: DualPathMode.handover,
            secondChannelSentBytes: 4096,
            secondChannelLastReceived: DateTime.utc(
              2026,
              8,
              29,
              15,
              40,
              12,
            ).subtract(heardAgo),
          ),
        ).text,
        contains('Second shows    $shows '),
        reason: '$heardAgo',
      );
    }
  });

  test('the names and packages of a sample stay out of the snapshot', () {
    const sample = TunnelStatistics(
      autoBypassNames: ['blocked.example'],
      appBlockRefused: {'org.hidden': 3},
    );

    final text = buildDiagnostics(input(sample: sample, onDesktop: false)).text;

    expect(text, isNot(contains('blocked.example')));
    expect(text, isNot(contains('org.hidden')));
  });

  test('a second channel that heard nothing says so and refused none', () {
    final text = buildDiagnostics(
      input(dualPath: DualPathMode.always, secondChannelSentBytes: 4096),
    ).text;

    expect(text, contains('Second heard    nothing yet'));
    expect(text, isNot(contains('Second refused')));

    final fellBack = buildDiagnostics(
      input(postQuantum: PostQuantumState.fallback),
    ).text;
    expect(fellBack, contains('Post-quantum    fallback'));
  });

  test('our resolver is reported only where one answered', () {
    expect(buildDiagnostics(input()).text, isNot(contains('Resolver ')));
    expect(
      buildDiagnostics(input(resolverQueries: 412, resolverSpare: 17)).text,
      contains(
        'Resolver        412 answered, 0 past the tunnel, 0 unanswered, '
        'unknown SERVFAIL, unknown REFUSED, 17 by a spare',
      ),
    );
    expect(
      buildDiagnostics(
        input(
          resolverQueries: 412,
          resolverServerFailures: 2,
          resolverRefusals: 0,
        ),
      ).text,
      contains('0 unanswered, 2 SERVFAIL, 0 REFUSED, 0 by a spare'),
    );
  });

  test('names that failed while the tunnel carried are counted', () {
    expect(buildDiagnostics(input()).text, isNot(contains('Names failing')));
    expect(
      buildDiagnostics(input(namesFailingEpisodes: 2)).text,
      contains('Names failing   2 times while the tunnel carried'),
    );
  });

  test('the handshakes the bypass treated say what they got', () {
    expect(buildDiagnostics(input()).text, isNot(contains('Handshakes')));
    expect(
      buildDiagnostics(
        input(dpiTreated: 9, dpiShort: 3, dpiLastShort: 'segment'),
      ).text,
      contains(
        'Handshakes      9 treated, 3 short of the strategy, last: segment',
      ),
    );
  });

  test('what became of the flows the bypass wrote is a line a stage', () {
    expect(buildDiagnostics(input()).text, isNot(contains('Stage ')));
    expect(
      buildDiagnostics(
        input(
          dpiStages: const [
            DpiStage(
              engine: 'router',
              path: '4t',
              mark: 'a1b2c3d4e5f6',
              decided: 12,
              treated: 11,
              short: {'segment': 1},
              answered: 9,
              silent: 1,
              frozen: 1,
            ),
            DpiStage(engine: 'router', path: '6u', mark: 'policy', decided: 3),
          ],
        ),
      ).text,
      allOf(
        contains(
          'Stage           router 4t a1b2c3d4e5f6: 12 decided, 0 unopened, '
          '11 treated, 1 short (segment 1), 9 answered, 1 silent, 0 reset, '
          '1 frozen, 0 injected',
        ),
        contains(
          'Stage           router 6u policy: 3 decided, 0 unopened, '
          '0 treated, 0 short, 0 answered, 0 silent, 0 reset, '
          '0 frozen, 0 injected',
        ),
      ),
    );
  });

  test('a rung of the climb is named by its set, not its mark', () {
    const records = DpiStrategy(tls: DpiStream(records: ['midsld']));
    expect(
      buildDiagnostics(
        input(
          dpi: const DpiDiagnostics(
            climbMarks: [
              (mark: '000000000000', strategy: DpiStrategy.none),
              (mark: 'a1b2c3d4e5f6', strategy: records),
            ],
          ),
          dpiStages: const [
            DpiStage(engine: 'router', path: '4t', mark: 'a1b2c3d4e5f6'),
          ],
        ),
      ).text,
      contains('Stage           router 4t custom on rung 2: 0 decided'),
    );
  });

  test('only the service, which counts no stages, says so', () {
    const enabled = DpiDiagnostics(enabled: true);
    expect(
      buildDiagnostics(input(dpi: enabled)).text,
      contains('Stages          not reported by the service'),
    );
    for (final protocol in [VpnProtocol.awg, VpnProtocol.xray]) {
      expect(
        buildDiagnostics(
          input(
            dpi: enabled,
            onDesktop: false,
            servers: [server('a', protocol)],
          ),
        ).text,
        isNot(contains('not reported')),
        reason: '$protocol on Android',
      );
    }
  });

  test('no site or address the flows went to reaches the snapshot through '
      'the stages', () {
    const hostile = ['blocked.example', '198.51.100.7', '2001:db8::7'];
    final sample = parseTunnelStatistics({
      'dpiStages': jsonEncode([
        {'engine': 'router', 'path': '4t', 'mark': 'policy', 'decided': 1},
        for (final word in hostile) ...[
          {'engine': word, 'path': '4t', 'mark': 'policy', 'decided': 1},
          {'engine': 'router', 'path': word, 'mark': 'policy', 'decided': 1},
          {'engine': 'router', 'path': '4t', 'mark': word, 'decided': 1},
          {
            'engine': 'router',
            'path': '4t',
            'mark': 'policy',
            'short': {word: 1},
            word: 1,
          },
        ],
      ]),
    });

    final text = buildDiagnostics(input(sample: sample)).text;
    expect(text, contains('Stage           router 4t policy: 1 decided'));
    for (final word in hostile) {
      expect(text, isNot(contains(word)));
    }
  });

  test('the age of the handshake says whether the far end is still there', () {
    final collected = DateTime.utc(2026, 8, 29, 15, 40, 12);

    expect(
      buildDiagnostics(input()).text,
      contains('Last handshake  none completed'),
    );
    expect(
      buildDiagnostics(
        input(lastHandshake: collected.subtract(const Duration(seconds: 14))),
      ).text,
      contains('Last handshake  00:00:14 ago'),
    );

    final stale = buildDiagnostics(
      input(lastHandshake: collected.subtract(const Duration(minutes: 11))),
    ).text;
    expect(
      stale,
      contains('Last handshake  00:11:00 ago, the peer has stopped answering'),
    );
  });

  test('an engine that keeps no handshakes is not reported without one', () {
    expect(
      buildDiagnostics(input(servers: [server('a', VpnProtocol.xray)])).text,
      isNot(contains('Last handshake')),
    );
    expect(
      buildDiagnostics(input(servers: [server('a', VpnProtocol.awg)])).text,
      contains('Last handshake  none completed'),
    );
  });

  test('the volumes say which way the traffic of the session went', () {
    final text = buildDiagnostics(
      input(
        receivedBytes: 4096,
        sentBytes: 2048,
        bypassReceivedBytes: 1048576,
        bypassSentBytes: 524288,
        interfaceMtu: 1428,
      ),
    ).text;

    expect(text, contains('Traffic         4096 in, 2048 out'));
    expect(text, contains('Past the tunnel 1048576 in, 524288 out'));
    expect(text, contains('Interface MTU   1428'));
  });

  test('a session that carried nothing says so rather than staying silent', () {
    final text = buildDiagnostics(input()).text;

    expect(text, contains('Traffic         0 in, 0 out'));
    expect(text, isNot(contains('Past the tunnel')));
    expect(text, isNot(contains('Interface MTU')));
  });

  test('the network section carries what this host chose', () {
    final text = buildDiagnostics(
      input(bypassLocalNetwork: true, ipv6: Ipv6Mode.bypass),
    ).text;

    expect(text, contains('Local network   on'));
    expect(text, contains('IPv6            bypass'));
  });

  test('the kill switch says both the mode and what went in', () {
    final text = buildDiagnostics(
      input(
        platform: parseServiceDiagnostics(serviceAnswer()),
        policy: TrafficPolicy(killSwitch: KillSwitchMode.strict),
      ),
    ).text;

    final section = text.split('== Kill switch ==')[1].split('==')[0];
    expect(section, contains('Mode            strict'));
    expect(section, contains('Filters         blocking'));
  });

  test('a refused app is its place in the list, never its package', () {
    final policy = TrafficPolicy(
      appsEnabled: true,
      appPackages: ['org.mozilla.firefox'],
      blockedAppPackages: ['com.example.game', 'com.example.puzzle'],
    );
    final text = buildDiagnostics(
      input(
        policy: policy,
        onDesktop: false,
        appBlockRefused: const {'com.example.puzzle': 312},
        strictSplitRefused: 7,
      ),
    ).text;

    expect(text, contains('Blocked apps    #1 0, #2 312 refused'));
    expect(text, contains('Strict split    7 refused'));
    expect(text, isNot(contains('com.example')));
    expect(
      buildDiagnostics(input(policy: policy)).text,
      isNot(contains('Blocked apps')),
    );
  });

  test('the strict split is told of only where a list splits', () {
    final text = buildDiagnostics(
      input(
        policy: TrafficPolicy(appsEnabled: true, appsMode: AppsMode.onlyListed),
        onDesktop: false,
      ),
    ).text;

    expect(text, isNot(contains('Strict split')));
  });

  test('the policy is counted and never quoted', () {
    final policy = TrafficPolicy(
      rulesEnabled: true,
      rules: [
        const TrafficRule(
          kind: RuleKind.domain,
          value: 'bank.example',
          direction: RuleDirection.bypass,
        ),
        const TrafficRule(
          kind: RuleKind.ip,
          value: '198.51.100.0/24',
          direction: RuleDirection.tunnel,
        ),
        const TrafficRule(
          kind: RuleKind.geoip,
          value: 'ru',
          direction: RuleDirection.tunnel,
          enabled: false,
        ),
      ],
    );
    final text = buildDiagnostics(input(policy: policy)).text;

    expect(text, contains('Rules acting    2'));
    expect(text, contains('Rules total     3'));
    expect(text, contains('By direction    tunnel 1, bypass 1'));
    expect(text, contains('By kind         ip 1, domain 1'));
    expect(text, isNot(contains('bank.example')));
    expect(text, isNot(contains('198.51.100.0')));
    expect(text, contains('Stand-in names  off'));

    final onXray = buildDiagnostics(
      input(policy: policy, servers: [server('a', VpnProtocol.xray)]),
    ).text;
    expect(onXray, contains('Stand-in names  1'));

    final switchedOff = buildDiagnostics(
      input(policy: policy.copyWith(rulesEnabled: false)),
    ).text;
    expect(switchedOff, contains('Rules acting    none'));
    expect(switchedOff, contains('Rules total     3'));
  });

  test('the bypass says what it is set to and counts its names', () {
    final text = buildDiagnostics(
      input(
        dpi: DpiDiagnostics(
          enabled: true,
          strategy: DpiPreset.fake.strategy,
          services: const {DpiService.discord, DpiService.youtube},
          learnedNames: 12,
          manualNames: 3,
          engine: const DpiEngineStatus(
            component: DpiComponent.installed,
            version: '0.9.1',
          ),
        ),
      ),
    ).text;

    final section = text.split('== DPI bypass ==')[1].split('==')[0];
    expect(section, contains('Bypass          on'));
    expect(section, contains('Strategy        fake'));
    expect(section, contains('Services        youtube, discord'));
    expect(section, contains('Learned names   12'));
    expect(section, contains('Manual names    3'));
    expect(section, contains('Component       installed 0.9.1'));
    expect(section, isNot(contains('Failed flows')));
  });

  test('names learned on another network are counted apart', () {
    final text = buildDiagnostics(
      input(dpi: const DpiDiagnostics(learnedNames: 12, learnedElsewhere: 5)),
    ).text;

    expect(text, contains('Learned names   12, 5 on another network'));
  });

  test('flows that failed past the tunnel are counted by how they failed', () {
    final text = buildDiagnostics(
      input(
        pastTunnelFailures: const PastTunnelFailures(
          unopened: 6,
          reset: 5,
          silent: 9,
          frozen: 2,
          injected: 1,
        ),
      ),
    ).text;

    final section = text.split('== DPI bypass ==')[1].split('==')[0];
    expect(
      section,
      contains(
        'Failed flows    6 never opened, 5 closed unanswered, 9 silent, '
        '2 frozen, 1 answered by another',
      ),
    );
  });

  test(
    'a strategy edited by hand is custom, and only a service has a component',
    () {
      final text = buildDiagnostics(
        input(
          onDesktop: false,
          dpi: const DpiDiagnostics(
            strategy: DpiStrategy(tls: DpiStream(split: ['2'])),
          ),
        ),
      ).text;

      final section = text.split('== DPI bypass ==')[1].split('==')[0];
      expect(section, contains('Bypass          off'));
      expect(section, contains('Strategy        custom'));
      expect(section, contains('Services        none'));
      expect(section, isNot(contains('Component')));
    },
  );

  test('the rules a config arrived under are counted on their own', () {
    final issued = server('a', VpnProtocol.awg);
    final text = buildDiagnostics(
      input(
        servers: [
          issued.withContainer(
            issued.containers.single.copyWith(
              keyBoundRules: const KeyBoundRules(
                issuedBy: 'Office',
                rules: [
                  TrafficRule(
                    kind: RuleKind.zone,
                    value: 'ru',
                    direction: RuleDirection.bypass,
                  ),
                ],
                apps: ['com.example.bank'],
              ),
            ),
          ),
        ],
      ),
    ).text;

    expect(text, contains('Key rules       1'));
    expect(text, contains('Key apps        1'));
    expect(text, isNot(contains('com.example.bank')));
    expect(text, isNot(contains('Office')));
  });

  test('servers are counted by protocol and never by address', () {
    final text = buildDiagnostics(
      input(
        servers: [
          server('a', VpnProtocol.awg),
          server('b', VpnProtocol.awg),
          server('c', VpnProtocol.xray),
        ],
      ),
    ).text;

    expect(text, contains('Servers         3'));
    expect(text, contains('Containers      awg 2, xray 1'));
    expect(text, contains('Active protocol awg'));
    expect(text, isNot(contains('203.0.113.7')));
    expect(text, isNot(contains('Home')));
  });

  test('what opens each server is named, and no key of it is', () {
    final text = buildDiagnostics(
      input(
        servers: [
          _reachedBy('a', secret: 'the password'),
          _reachedBy('b', secret: _privateKey, accessKey: _accessKey),
          _reachedBy('c', secret: _privateKey),
          server('d', VpnProtocol.awg),
        ],
      ),
    ).text;

    expect(text, contains('SSH access      issued 1, pasted 1, password 1'));
    expect(text, contains('  #1  password'));
    expect(text, contains('  #2  own key'));
    expect(text, contains('  #3  pasted key'));
    expect(text, contains('  #4  no SSH access'));
    expect(text, isNot(contains('AAAAkeyblob')));
    expect(text, isNot(contains('SHA256:')));
  });

  test('nothing that could identify or unlock anything is collected', () {
    final secretive = Server(
      id: 'a',
      name: 'Home',
      hostName: '203.0.113.7',
      credentials: const ServerCredentials(
        userName: 'root',
        secretData: 'correct-horse-battery-staple',
      ),
      dns1: '10.8.1.1',
      containers: [
        const ContainerConfig(
          containerName: 'amnezia-awg',
          protocolConfig: AwgProtocolConfig(
            server: <String, Object?>{'port': '55424'},
            client: <String, Object?>{},
            clientConfig: WireGuardClientConfig(
              hostName: '203.0.113.7',
              port: 55424,
              clientIp: '10.8.1.2',
              clientPrivateKey: 'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=',
              serverPublicKey: 'xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=',
              presharedKey: 'FpCyhws9cxwWoV4xELtfJvjJN+zQVRPISllRWgeopVE=',
            ),
          ),
        ),
      ],
    );
    final text = buildDiagnostics(input(servers: [secretive])).text;

    for (final secret in <String>[
      'correct-horse-battery-staple',
      'yAnz5TF',
      'xTIBA5rboUvnH4htodjb6e697QjLERt1NAB4mZqp8Dg=',
      'FpCyhws9cxwWoV4xELtfJvjJN+zQVRPISllRWgeopVE=',
      '203.0.113.7',
      'root',
    ]) {
      expect(text, isNot(contains(secret)), reason: secret);
    }
  });

  test(
    'a platform that has no such thing says so, not that nobody answered',
    () {
      final text = buildDiagnostics(
        input(platform: parseAndroidDiagnostics(const <String, Object?>{})),
      ).text;

      final split = text.split('== Split tunneling ==')[1].split('==')[0];
      expect(split, contains('no such thing on this platform'));
      expect(split, isNot(contains('the service did not answer')));
      expect(
        buildDiagnostics(input()).text,
        contains('the service did not answer'),
      );
    },
  );

  test('a chain that gave up names every way in and why it did not work', () {
    const first = ConnectionVariant(
      serverId: 'a',
      containerName: 'amnezia-awg',
    );
    const second = ConnectionVariant(
      serverId: 'b',
      containerName: 'amnezia-xray',
    );
    final text = buildDiagnostics(
      input(
        servers: [server('a', VpnProtocol.awg), server('b', VpnProtocol.xray)],
        fallbackEnabled: true,
        fallback: const FallbackState(
          phase: FallbackPhase.exhausted,
          variants: [first, second],
          attempt: 1,
          tried: [
            TriedVariant(first, VariantFailure.noHandshake),
            TriedVariant(second, VariantFailure.noAnswer),
          ],
        ),
      ),
    ).text;

    final section = text.split('== Connection attempts ==')[1].split('==')[0];
    expect(section, contains('Chain           on'));
    expect(section, contains('Outcome         none of 2 ways in held'));
    expect(section, contains('server 1, awg'));
    expect(section, contains('no handshake completed'));
    expect(section, contains('server 2, xray'));
    expect(section, contains('nothing came back'));
    expect(section, isNot(contains('Home')));
    expect(section, isNot(contains('203.0.113.7')));
    expect(section, isNot(contains('Subscription')));
  });

  test('a subscription asked again after the chain ran out says what came', () {
    String sectionOf(SubscriptionRefetch refetch) => buildDiagnostics(
      input(
        fallbackEnabled: true,
        fallback: FallbackState(
          phase: FallbackPhase.exhausted,
          refetch: refetch,
        ),
      ),
    ).text.split('== Connection attempts ==')[1].split('==')[0];

    expect(
      sectionOf(SubscriptionRefetch.asking),
      contains('Subscription    asked again, no answer yet'),
    );
    expect(
      sectionOf(SubscriptionRefetch.nothingNew),
      contains('Subscription    asked again, no new servers came'),
    );
    expect(
      sectionOf(SubscriptionRefetch.failed),
      contains('Subscription    asked again, the update failed'),
    );
  });

  test('recent sessions name a server by its place and say how each ended', () {
    final text = buildDiagnostics(
      input(
        servers: [server('a', VpnProtocol.awg), server('b', VpnProtocol.xray)],
        platform: parseServiceDiagnostics(<String, Object?>{
          'sessions': <Map<String, Object?>>[
            <String, Object?>{
              'serverId': 'b',
              'container': 'amnezia-xray',
              'protocol': 'xray',
              'startedMillis': 1788017000000,
              'durationMillis': 4000,
              'end': 'failed',
              'failure': 'adapter_failed',
            },
            <String, Object?>{
              'container': 'amnezia-awg',
              'startedMillis': 1788017050000,
              'durationMillis': 2000,
              'end': 'failed',
              'failure': 'start_failed',
              'failureStage': 'engine_exited',
              'engineExit': 9,
            },
            <String, Object?>{
              'container': 'amnezia-awg',
              'startedMillis': 1788017060000,
              'durationMillis': 1000,
              'end': 'failed',
              'failure': 'start_failed',
              'failureStage': 'engine',
              'systemError': 1072,
            },
            <String, Object?>{
              'serverId': 'gone',
              'container': 'amnezia-awg',
              'startedMillis': 1788017100000,
              'durationMillis': 61000,
              'connected': true,
              'receivedBytes': 4096,
              'sentBytes': 1024,
              'end': 'switched',
            },
            <String, Object?>{
              'protocol': 'awg',
              'startedMillis': 1788017200000,
              'durationMillis': 3723000,
              'connected': true,
              'stages': <Map<String, Object?>>[
                <String, Object?>{'name': 'network', 'afterMillis': 12300},
                <String, Object?>{'name': 'answered', 'afterMillis': 13456},
              ],
            },
          ],
        }),
      ),
    ).text;

    final section = text.split('== Recent sessions ==')[1].split('==')[0];
    expect(section.trim().split('\n'), [
      '2026-08-29 15:23:20 UTC  server 2, xray               00:00:04  '
          '0 in, 0 out  failed: adapter_failed, never came up',
      '2026-08-29 15:24:10 UTC  not raised by a window, awg  00:00:02  '
          '0 in, 0 out  failed: start_failed at engine_exited, engine exit 9, '
          'never came up',
      '2026-08-29 15:24:20 UTC  not raised by a window, awg  00:00:01  '
          '0 in, 0 out  failed: start_failed at engine, system error 1072, '
          'never came up',
      '2026-08-29 15:25:00 UTC  a server that is gone, awg   00:01:01  '
          '4096 in, 1024 out  stopped for another server',
      '2026-08-29 15:26:40 UTC  not raised by a window, awg  01:02:03  '
          '0 in, 0 out  running',
      '  network there at 12.300 s, first answer at 13.456 s',
    ]);
    expect(section, isNot(contains('Home')));
    expect(section, isNot(contains('203.0.113.7')));
  });

  test('a service that keeps no sessions is told from one that held none', () {
    final older = buildDiagnostics(
      input(platform: parseServiceDiagnostics(serviceAnswer())),
    ).text;
    expect(older, contains('== Recent sessions ==\nnot kept by this service'));

    final idle = buildDiagnostics(
      input(
        platform: parseServiceDiagnostics(<String, Object?>{
          ...serviceAnswer(),
          'sessions': <Object?>[],
        }),
      ),
    ).text;
    expect(
      idle,
      contains('== Recent sessions ==\nnone since the service started'),
    );

    final android = buildDiagnostics(
      input(
        onDesktop: false,
        platform: parseAndroidDiagnostics(const <String, Object?>{}),
      ),
    ).text;
    expect(
      android,
      contains(
        '== Recent sessions ==\nno tunnel process is running to keep them',
      ),
    );
  });

  test('a chain that never ran says so instead of standing empty', () {
    final text = buildDiagnostics(input()).text;

    expect(text, contains('== Connection attempts =='));
    expect(text, contains('no chain has run since the application started'));
    expect(text, contains('Last worked     nothing yet'));
    expect(text, contains('Handshake limit 00:00:20, nothing measured yet'));
  });

  test('a network check that never ran says so instead of standing empty', () {
    final text = buildDiagnostics(input()).text;

    expect(text, contains('== Network check =='));
    expect(text, contains('not run since the application started'));
  });

  test('the last network check rides in its own section', () {
    final text = buildDiagnostics(
      input(
        networkCheck: NetworkCheck(
          startedAt: DateTime.utc(2026, 8, 29, 15, 39),
          lists: const [],
          server: ServerCheck.answering,
          exit: ExitCheck.pastTunnel,
          names: NamesCheck.resolve,
          route: const RouteNotAsked(),
        ),
      ),
    ).text;

    expect(text, contains('Checked         2026-08-29 15:39:00 UTC'));
    expect(text, contains('Exit            past the tunnel'));
  });

  test('the way in that worked last time is named the same careful way', () {
    final text = buildDiagnostics(
      input(
        servers: [server('a', VpnProtocol.awg), server('b', VpnProtocol.xray)],
        lastGood: const ConnectionVariant(
          serverId: 'b',
          containerName: 'amnezia-xray',
        ),
      ),
    ).text;

    expect(text, contains('Last worked     server 2, xray'));
  });

  test('a way in with its handshake cut says so', () {
    final text = buildDiagnostics(
      input(
        servers: [server('a', VpnProtocol.xray)],
        lastGood: const ConnectionVariant(
          serverId: 'a',
          containerName: 'amnezia-xray',
          cutHandshake: true,
        ),
      ),
    ).text;

    expect(text, contains('Last worked     server 1, xray, handshake cut'));
  });

  test('a long log rides as its tail and says how much was left out', () {
    final text = buildDiagnostics(input(appLog: _long(500))).text;

    expect(text, contains('Application log, last 400 of 500 lines'));
    expect(text, contains('line 499'));
    expect(text, isNot(contains('line 0')));
  });

  test('a log with nothing to say hands its room to the one that has', () {
    final alone = buildDiagnostics(input(appLog: _long(500))).text;
    expect(alone, contains('Application log, last 400 of 500 lines'));

    final both = buildDiagnostics(
      input(appLog: _long(500), platformLog: _long(500)),
    ).text;
    expect(both, contains('Application log, last 200 of 500 lines'));
    expect(both, contains('Service log, last 200 of 500 lines'));
  });

  test('a short log gives back what it does not need', () {
    final text = buildDiagnostics(
      input(appLog: 'the only line', platformLog: _long(500)),
    ).text;

    expect(text, contains('Application log, 1 line'));
    expect(text, contains('Service log, last 399 of 500 lines'));
  });

  test('on Android the system buffer is a log of its own', () {
    final text = buildDiagnostics(
      input(
        onDesktop: false,
        platformLog: 'the router is up',
        systemLog: _long(500),
      ),
    ).text;

    expect(text, contains('Tunnel log, 1 line'));
    expect(text, contains('the router is up'));
    expect(text, contains('System log, last 399 of 500 lines'));
  });

  test('the desktop has no system log to speak of', () {
    final text = buildDiagnostics(input(platformLog: 'service is up')).text;

    expect(text, contains('Service log, 1 line'));
    expect(text, isNot(contains('System log')));
  });

  test('the platform around the last warning rides beside its tail', () {
    final text = buildDiagnostics(
      input(
        onDesktop: false,
        appLog: '$_warned\n2026-10-30 10:40:00.000 [info] connection: up',
        platformLog: _stamped(3600),
      ),
    ).text;

    expect(
      text,
      contains(
        'Tunnel log around the warning at 2026-10-30 10:14:38.015, 150 lines',
      ),
    );
    // Three quarters of the room go to what led up to it.
    expect(text, isNot(contains('10:12:46.000Z')));
    expect(text, contains('10:12:47.000Z'));
    expect(text, contains('10:14:38.000Z'));
    expect(text, contains('10:15:16.000Z'));
    expect(text, isNot(contains('10:15:17.000Z')));
    expect(text, contains('Tunnel log, last '));
  });

  test('a warning the tail still carries is not written twice', () {
    final text = buildDiagnostics(
      input(appLog: _warned, platformLog: _stamped(900, year: true)),
    ).text;

    expect(text, isNot(contains('around the warning')));
    expect(text, contains('Service log, last 399 of 900 lines'));
  });

  test('a log that kept nothing from the warning says so', () {
    final text = buildDiagnostics(
      input(
        appLog: _warned,
        platformLog: '2026-10-30 10:40:00.000 the service is up',
      ),
    ).text;

    expect(
      text,
      contains(
        'Service log: nothing from around the warning at '
        '2026-10-30 10:14:38.015',
      ),
    );
  });

  test('a log that was never kept says so instead of arriving empty', () {
    final text = buildDiagnostics(input(loggingEnabled: false)).text;

    expect(text, contains('Logging         off'));
    expect(text, contains('Application log: not kept, logging is off'));
    expect(text, contains('Service log: not kept, logging is off'));
  });

  test('a log nobody wrote to is empty', () {
    final text = buildDiagnostics(input()).text;

    expect(text, contains('Application log: empty'));
    expect(text, contains('Service log: empty'));
  });

  test('a log the platform did not hand over is not called empty', () {
    final text = buildDiagnostics(
      input(onDesktop: false, appLog: 'the only line', logsRead: false),
    ).text;

    expect(text, contains('Application log, 1 line'));
    expect(text, contains('Tunnel log: could not be read'));
    expect(text, contains('System log: could not be read'));
  });

  test('a log cut to its size says that it starts later', () {
    final text = buildDiagnostics(
      input(
        onDesktop: false,
        platformLog: 'the router is up',
        systemLog: 'a runtime line',
        cutOlder: true,
      ),
    ).text;

    expect(
      text,
      contains('Tunnel log, 1 line, older ones dropped for the size limit\n'),
    );
    expect(text, contains('System log, 1 line\n'));
  });

  test('a log that is on says since when, so an empty one can be read', () {
    final since = DateTime.utc(2026, 8, 29, 15, 39, 50);

    final on = buildDiagnostics(input(loggingSince: since)).text;
    expect(on, contains('Logging         on since 2026-08-29 15:39:50 UTC'));

    final off = buildDiagnostics(
      input(loggingEnabled: false, loggingSince: since),
    ).text;
    expect(off, contains('Logging         off'));
  });

  test('a run of one message rides as its last line and how many it was', () {
    const insets = 'W InsetsSource: Has no intersection';
    final text = buildDiagnostics(
      input(
        onDesktop: false,
        systemLog: [
          '11-27 19:51:15.084 27764 27764 $insets',
          '11-27 19:51:15.084 27764 27764 $insets',
          '11-27 19:51:15.488 27764 27764 $insets',
          '11-27 19:51:15.521 27764 27764 E perfctl: FPSGO',
          '11-27 19:51:15.613 27764 27764 $insets',
          'Dump assets',
          'Dump assets',
        ].join('\n'),
      ),
    ).text;

    expect(text, contains('System log, 4 lines'));
    expect(text, contains('11-27 19:51:15.488 27764 27764 $insets x3'));
    expect(text, isNot(contains('19:51:15.084')));
    expect(text, contains('11-27 19:51:15.613 27764 27764 $insets\n'));
    expect(text, contains('Dump assets x2'));
  });

  test('a burst of warnings keeps its ends, an error burst stays whole', () {
    final text = buildDiagnostics(
      input(
        onDesktop: false,
        systemLog: [
          for (var line = 0; line < 30; line++)
            '11-27 19:51:15.791 27764 27764 W MiResource: Dump <$line>',
          for (var line = 0; line < 30; line++)
            '11-27 19:51:16.002 27764 27764 E AndroidRuntime: at <$line>',
        ].join('\n'),
      ),
    ).text;

    expect(text, contains('Dump <9>'));
    expect(text, isNot(contains('Dump <10>')));
    expect(text, contains('… 15 lines of MiResource left out'));
    expect(text, isNot(contains('Dump <24>')));
    expect(text, contains('Dump <25>'));
    expect(text, contains('Dump <29>'));
    expect(text, contains('at <17>'));
    expect(text, contains('System log, 46 lines'));
  });

  test('a run that broke nothing says so instead of standing empty', () {
    final text = buildDiagnostics(input()).text;

    expect(text, contains('== Unexpected failures =='));
    expect(text, contains('Application: none'));
  });

  test('every unexpected failure is named with when and where', () {
    final text = buildDiagnostics(
      input(
        unexpectedFailures: <UnexpectedFailure>[
          (
            at: DateTime.utc(2026, 8, 29, 15, 39, 4),
            scope: 'tunnel',
            failure: 'TunnelFailure.engineStopped',
          ),
          (
            at: DateTime.utc(2026, 8, 29, 15, 39, 58),
            scope: 'storage',
            failure: 'StorageFailure.writeFailed',
          ),
        ],
        unexpectedFailureCount: 2,
      ),
    ).text;

    expect(text, contains('Application, 2 since it started'));
    expect(
      text,
      contains(
        '2026-08-29 15:39:04 UTC  tunnel       '
        'TunnelFailure.engineStopped',
      ),
    );
    expect(
      text,
      contains(
        '2026-08-29 15:39:58 UTC  storage      '
        'StorageFailure.writeFailed',
      ),
    );
  });

  test('a list that wrapped says the rows are its tail', () {
    final text = buildDiagnostics(
      input(
        unexpectedFailures: <UnexpectedFailure>[
          for (var failure = 0; failure < 50; failure++)
            (
              at: DateTime.utc(2026, 8, 29, 15, 39, 4),
              scope: 'tunnel',
              failure: 'TunnelFailure.startFailed',
            ),
        ],
        unexpectedFailureCount: 63,
      ),
    ).text;

    expect(
      text,
      contains('Application, 63 since it started, the last 50 kept'),
    );
  });

  test('the service brings its own failures and its own count', () {
    final text = buildDiagnostics(
      input(
        platform: parseServiceDiagnostics(serviceAnswer()),
        unexpectedFailureCount: 0,
      ),
    ).text;

    expect(text, contains('Application: none'));
    expect(text, contains('Service, 2 since it started'));
    expect(
      text,
      contains('2026-08-29 15:39:41 UTC  killswitch   filters.refused'),
    );
  });

  test('setups by hand come before what the service read', () {
    final text = buildDiagnostics(
      input(
        manualInstalls: [
          InstallRun(
            started: DateTime.utc(2026, 12, 10, 9, 7, 11),
            action: 'Install',
            version: '26.12.801',
            result: '0x0',
          ),
        ],
      ),
    ).text;

    expect(
      text,
      contains(
        '== Crashes and installs ==\n'
        'Setups by hand  1 kept\n'
        '  2026-12-10 09:07:11 UTC  Install 26.12.801: done\n'
        'the service did not answer',
      ),
    );
  });

  test('a platform that keeps no setup logs by hand says nothing of them', () {
    final text = buildDiagnostics(input()).text;

    expect(text, isNot(contains('Setups by hand')));
  });

  test('a service that did not answer says so in this section too', () {
    final text = buildDiagnostics(input()).text;

    expect(text, contains('Service: the service did not answer'));
  });
}
