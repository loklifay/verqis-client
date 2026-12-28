import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/diagnostics/server_speed.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/tunnel_download.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/proxy_providers.dart';
import 'package:verqis_client/features/settings/server_speed_providers.dart';
import 'package:verqis_client/features/traffic/dpi_engine_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/test_stores.dart';
import '../../data/desktop/fake_service.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const Server _server = Server(
  id: 'home',
  name: 'Home',
  hostName: '203.0.113.7',
  containers: [
    ContainerConfig(
      containerName: 'amnezia-awg',
      protocolConfig: AwgProtocolConfig(server: {}, client: {}),
    ),
  ],
  defaultContainerName: 'amnezia-awg',
  credentials: ServerCredentials(userName: 'root', secretData: 'secret'),
);

final class _InstantDownloader implements TunnelDownloader {
  int pulls = 0;

  @override
  Future<SpeedSample?> pull(Uri url, {required Duration limit}) async {
    pulls++;
    return (bytes: 6250000, elapsed: const Duration(seconds: 1));
  }
}

void main() {
  late FakeTunnelChannel channel;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late ServiceClient client;
  late FakeSshSession session;
  late _InstantDownloader downloader;
  late NetworkTransport transport;
  late Duration? Function(int bytes) round;
  late Duration? Function() answer;
  late ProxyProfile profile;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    client = ServiceClient(FakeService().connect);
    await client.statuses.firstWhere((status) => status == ServiceStatus.ready);
    session = FakeSshSession()
      ..containerFiles[containerPathsOf(DockerContainer.awg).config] =
          '[Interface]\nAddress = 10.8.1.1/24\n';
    downloader = _InstantDownloader();
    profile = ProxyProfile.disabled;
    transport = NetworkTransport.wifi;
    // 20 Mbit/s for every round.
    round = (bytes) => Duration(microseconds: bytes * 8 ~/ 20);
    answer = () => const Duration(milliseconds: 25);
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, client: client).overrides,
        ...TestStores().overrides,
        serviceGeoTablesProvider.overrideWithValue(null),
        dpiEngineProvider.overrideWithValue(const UnsupportedDpiEngine()),
        activeServerProvider.overrideWithValue(_server),
        activeProxyProfileProvider.overrideWith((ref) => profile),
        currentNetworkProvider.overrideWith(
          (ref) async => (
            fingerprint: NetworkFingerprint(transport: transport),
            name: null,
            metered: false,
            routerMac: null,
          ),
        ),
        serverSpeedSourcesProvider.overrideWithValue(
          ServerSpeedSources(
            withSession: <T>(server, action) => action(session),
            downloader: downloader,
            upload: (url, bytes, limit) async => round(bytes),
            clock: (url) async => answer(),
            route: (address) async => RouteDirection.tunnel,
          ),
        ),
      ],
    );
  });

  Future<void> open(WidgetTester tester, {bool connected = true}) async {
    // The binding checks pending timers before any [tearDown] runs.
    addTearDown(() async {
      container.dispose();
      await client.dispose();
      await channel.dispose();
      await tester.pump();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    if (connected) {
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pumpAndSettle();
    }
    container.read(routerProvider).go(AppRoutes.serverSpeed);
    await tester.pumpAndSettle();
  }

  /// Takes the session down before its own delayed questions leave timers.
  Future<void> disconnect(WidgetTester tester) async {
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  Future<void> measure(WidgetTester tester) async {
    await tester.tap(find.text(l10n.serverSpeedRun));
    await tester.pumpAndSettle();
  }

  testWidgets('with no tunnel up nothing is dialled', (tester) async {
    await open(tester, connected: false);

    await measure(tester);

    expect(find.text(l10n.serverSpeedNoSession), findsOneWidget);
    expect(session.commands, isEmpty);
  });

  testWidgets('a live session on an own server shows speed and answers', (
    tester,
  ) async {
    await open(tester);

    await measure(tester);

    expect(find.text(l10n.serverSpeedMbps('50')), findsOneWidget);
    expect(find.text(l10n.serverSpeedMbps('20')), findsOneWidget);
    expect(
      find.textContaining(l10n.serverSpeedMilliseconds(25)),
      findsNWidgets(3),
    );
    expect(find.textContaining(l10n.serverSpeedNotSlower), findsNWidgets(2));
    expect(find.text(l10n.serverSpeedSteady), findsOneWidget);
    expect(downloader.pulls, 1);
    expect(
      container.read(serverSpeedControllerProvider)?.text,
      contains('Download'),
    );
    await disconnect(tester);
  });

  testWidgets('answers missing under load are not taken for steady ones', (
    tester,
  ) async {
    answer = () => switch (container.read(serverSpeedControllerProvider)) {
      ServerSpeedRun(phase: ServerSpeedPhase.idle) => const Duration(
        milliseconds: 25,
      ),
      _ => null,
    };
    await open(tester);

    await measure(tester);

    expect(find.text(l10n.serverSpeedLoadUnknown), findsOneWidget);
    expect(find.text(l10n.serverSpeedSteady), findsNothing);
    await disconnect(tester);
  });

  testWidgets('a tunnel up under a proxy turned on is still measured', (
    tester,
  ) async {
    profile = const ProxyProfile(
      mode: ProxyMode.loopback,
      user: 'user',
      password: 'secret',
    );
    await open(tester);

    await measure(tester);

    expect(find.text(l10n.serverSpeedProxy), findsNothing);
    expect(downloader.pulls, 1);
    await disconnect(tester);
  });

  testWidgets('a proxy session under a proxy turned off is not measured', (
    tester,
  ) async {
    await open(tester, connected: false);
    channel.emitStatus(
      ConnectionStatus.connected,
      proxy: const ProxySession(listening: '127.0.0.1:1080'),
    );
    await tester.pumpAndSettle();

    await measure(tester);

    expect(find.text(l10n.serverSpeedProxy), findsOneWidget);
    expect(downloader.pulls, 0);
    await disconnect(tester);
  });

  testWidgets('the upload rounds are drawn, each read out by size and speed', (
    tester,
  ) async {
    await open(tester);

    await measure(tester);

    expect(find.text(l10n.serverSpeedUploadRounds), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp(RegExp.escape(l10n.serverSpeedRoundCounted('16', '20'))),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.serverSpeedRoundsUncountedNote), findsNothing);
    await disconnect(tester);
  });

  testWidgets('a round the server did not count is an empty bar, explained', (
    tester,
  ) async {
    round = (bytes) =>
        bytes > 1024 * 1024 ? null : Duration(microseconds: bytes * 8 ~/ 20);
    await open(tester);

    await measure(tester);

    expect(find.text('—'), findsOneWidget);
    expect(find.text(l10n.serverSpeedRoundsUncountedNote), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp(RegExp.escape(l10n.serverSpeedRoundUncounted('2'))),
      ),
      findsOneWidget,
    );
    await disconnect(tester);
  });

  testWidgets('on mobile data it asks first, and a refusal costs nothing', (
    tester,
  ) async {
    transport = NetworkTransport.cellular;
    await open(tester);

    await measure(tester);

    expect(
      find.text(l10n.serverSpeedCellularBody(serverSpeedMegabytes)),
      findsOneWidget,
    );
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();

    expect(session.commands, isEmpty);
    expect(container.read(serverSpeedControllerProvider), isNull);
    await disconnect(tester);
  });
}
