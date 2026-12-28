import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/provider_retry.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/geo/country_names.dart';
import 'package:verqis_client/data/install/patches/outbound_address_patch.dart';
import 'package:verqis_client/data/install/patches/warp_exit_patch.dart';
import 'package:verqis_client/data/traffic/service_availability.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/features/icons/icon_picker.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/servers/service_mark_providers.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/traffic/service_availability_test.dart'
    show refusedAnswer, servedAnswer;
import '../../data/tunnel/fake_tunnel_channel.dart';

Server _server({
  String id = 'a',
  String name = 'Berlin',
  String hostName = '203.0.113.10',
  String? pinned,
  String? chainedTo,
  bool withSsh = true,
  Set<CheckedService>? warp,
}) => Server(
  id: id,
  name: name,
  hostName: hostName,
  containers: [
    ContainerConfig(
      containerName: 'amnezia-awg',
      protocolConfig: const AwgProtocolConfig(server: {}, client: {}),
      multihopExit: chainedTo == null
          ? null
          : MultihopExit(serverId: chainedTo, container: 'amnezia-awg'),
      patches: {
        if (pinned != null)
          ServerPatchId.outboundAddress: {
            OutboundAddressPatch.addressKey: pinned,
          },
      },
    ),
    ContainerConfig(
      containerName: 'amnezia-xray',
      protocolConfig: const XrayProtocolConfig(
        server: <String, Object?>{ConfigKeys.port: '443'},
        client: <String, Object?>{
          ConfigKeys.config: '{"outbounds":[{"protocol":"vless"}]}',
        },
        protocolName: 'xray',
      ),
      patches: {
        if (warp != null)
          ServerPatchId.warpExit: WarpExitPatch.encodeServices(warp),
      },
    ),
  ],
  defaultContainerName: 'amnezia-awg',
  credentials: withSsh
      ? const ServerCredentials(userName: 'root', secretData: 'secret')
      : null,
);

int _checks(FakeSshSession session) =>
    session.commands.where((command) => command.contains('for s in')).length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;
  late List<String> dialled;
  late List<String> asked;
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    session = FakeSshSession();
    dialled = [];
    asked = [];

    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      retry: appProviderRetry,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        serviceAskerProvider.overrideWithValue((url) async {
          asked.add(url.host);
          return url.host == 'claude.ai'
              ? (status: 200, redirect: '', body: 'loc=RU\n')
              : (status: 200, redirect: '', body: 'loc=FI\n"GL":"FI"');
        }),
        flagCountriesProvider.overrideWith((ref) async => ['de', 'fi', 'ru']),
        countryNamesProvider.overrideWith(
          (ref, language) async => const CountryNames(
            names: {'fi': 'Finland'},
            english: {'fi': 'Finland'},
            subregions: {},
            regions: {},
          ),
        ),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          checkHostKey,
        }) async {
          dialled.add(hostName);
          return session;
        }),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> open(
    WidgetTester tester, {
    Server? server,
    List<Server> others = const [],
  }) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(server ?? _server());
    for (final other in others) {
      await container.read(serversControllerProvider.notifier).add(other);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go('${AppRoutes.serverDetails}?id=a');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Where this server is let in'));
    await tester.tap(find.text('Where this server is let in'));
    await tester.pumpAndSettle();
  }

  group('a server with no SSH', () {
    const inTunnel = RouteExplanation(
      engine: RouteEngine.xray,
      verdicts: [
        RouteVerdict(
          direction: RouteDirection.tunnel,
          reason: RouteReason.byDefault,
        ),
      ],
    );

    testWidgets('is asked about only over its own session, when pressed', (
      tester,
    ) async {
      channel.routeAnswer = inTunnel;
      await open(tester, server: _server(withSsh: false));

      expect(find.text('Connect to this server first'), findsOneWidget);
      await tester.tap(find.text('Check through the tunnel'));
      await tester.pumpAndSettle();
      expect(asked, isEmpty);

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await tester.pump();
      expect(find.text('Not checked yet'), findsOneWidget);
      expect(asked, isEmpty);

      await tester.runAsync(() async {
        await container
            .read(tunnelServiceCheckControllerProvider.notifier)
            .run();
      });
      await tester.pump();
      await tester.pump();

      expect(asked, hasLength(7));
      expect(dialled, isEmpty);
      expect(find.text('Region not supported · RU'), findsOneWidget);
      // Gemini named no country, and Claude refuses the one it named.
      expect(find.text('4 of 6 available'), findsOneWidget);

      container.read(routerProvider).go(AppRoutes.servers);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('4 of 6'));
      await tester.pump();
      expect(find.text('Claude: Region not supported'), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('every service gets its verdict and the region it saw', (
    tester,
  ) async {
    session.answer('for s in', stdout: refusedAnswer);
    await open(tester);

    expect(find.text('ChatGPT'), findsOneWidget);
    expect(find.text('Region not supported · RU'), findsNWidgets(2));
    expect(find.text('Available · DE'), findsOneWidget);
    expect(find.text('Region not supported · RUS'), findsOneWidget);
    expect(find.text('Region not supported'), findsNWidgets(2));
    expect(_checks(session), 1);
  });

  testWidgets('the verdict stands at the end of the row, the count on top', (
    tester,
  ) async {
    session.answer('for s in', stdout: refusedAnswer);
    await open(tester);

    expect(find.text('1 of 6 available'), findsOneWidget);
    final verdict = find.text('Available · DE');
    expect(tester.widget<Text>(verdict).textAlign, TextAlign.end);
    expect(
      tester.getTopRight(verdict).dx,
      greaterThan(tester.getTopRight(find.text('Claude')).dx),
    );
  });

  testWidgets('the check runs again only when asked', (tester) async {
    session.answer('for s in', stdout: refusedAnswer);
    await open(tester);

    await tester.tap(find.byTooltip('Check again'));
    await tester.pumpAndSettle();

    expect(_checks(session), 2);
  });

  testWidgets('a server without curl says so', (tester) async {
    session.answer('for s in', stdout: 'nocurl\n');
    await open(tester);

    expect(
      find.text('The server has no curl, so there is nothing to check with.'),
      findsOneWidget,
    );
  });

  testWidgets('a failed session is shown once rather than retried', (
    tester,
  ) async {
    session.failWith('for s in', const SshFailure(SshFailureReason.timeout));
    await open(tester);
    await tester.pump(const Duration(seconds: 10));

    expect(find.text('ChatGPT'), findsNothing);
    expect(_checks(session), 1);
  });

  testWidgets('each pinned address gets answers of its own', (tester) async {
    session.answer(
      'for s in',
      stdout:
          '$refusedAnswer${servedAnswer.replaceAll('-\t', '203.0.113.11\t')}',
    );
    await open(tester, server: _server(pinned: '203.0.113.11'));

    expect(find.textContaining('own route'), findsNWidgets(2));
    expect(find.textContaining('Pinned address: '), findsNWidgets(2));
    expect(find.text('203.0.113.11'), findsOneWidget);
    expect(find.text('Available · DE'), findsOneWidget);
    expect(find.text('Available · FI'), findsNWidgets(4));
    expect(_checks(session), 1);
  });

  testWidgets('a machine with one way out has no headings', (tester) async {
    session.answer('for s in', stdout: refusedAnswer);
    await open(tester);

    expect(find.textContaining('own route'), findsNothing);
  });

  testWidgets('a chain leads to the check of the server it leaves through', (
    tester,
  ) async {
    session.answer('for s in', stdout: refusedAnswer);
    await open(
      tester,
      server: _server(chainedTo: 'b'),
      others: [_server(id: 'b', name: 'Helsinki', hostName: '203.0.113.20')],
    );

    await tester.tap(find.text('Helsinki'));
    await tester.pumpAndSettle();

    expect(_checks(session), 2);
    expect(dialled.last, '203.0.113.20');
  });

  testWidgets('an exit without SSH says there is nothing to check it with', (
    tester,
  ) async {
    session.answer('for s in', stdout: refusedAnswer);
    await open(
      tester,
      server: _server(chainedTo: 'b'),
      others: [_server(id: 'b', name: 'Helsinki', withSsh: false)],
    );

    expect(find.text('Helsinki'), findsOneWidget);
    expect(find.textContaining('nothing to check it with'), findsOneWidget);
  });

  testWidgets('an exit no longer in the app says so', (tester) async {
    session.answer('for s in', stdout: refusedAnswer);
    await open(tester, server: _server(chainedTo: 'gone'));

    expect(
      find.text('The exit server is no longer in the app.'),
      findsOneWidget,
    );
  });

  testWidgets('WARP is a way out of its own, asked in the container', (
    tester,
  ) async {
    session
      ..answer('for s in -;', stdout: refusedAnswer)
      ..answer(
        'for s in warp;',
        stdout: servedAnswer.replaceAll('-\t', 'warp\t'),
      );
    await open(tester, server: _server(warp: {CheckedService.netflix}));

    expect(find.textContaining('own route'), findsNWidgets(2));
    expect(find.text('Through WARP'), findsNWidgets(2));
    expect(find.text('Available · FI'), findsNWidgets(4));
    expect(
      find.text('Send the unavailable services through WARP'),
      findsNothing,
    );
  });

  testWidgets('the refused services are what WARP is first offered', (
    tester,
  ) async {
    session.answer('for s in', stdout: refusedAnswer);
    await open(tester);

    await tester.tap(find.text('Send the unavailable services through WARP'));
    await tester.pumpAndSettle();

    bool chosen(String service) => tester
        .widget<AppCheckboxTile>(find.widgetWithText(AppCheckboxTile, service))
        .value;
    expect(chosen('ChatGPT'), isTrue);
    expect(chosen('Netflix'), isTrue);
    expect(chosen('Claude'), isFalse);
    expect(find.text('Not available from this server'), findsNWidgets(5));
    expect(_checks(session), 1);
  });

  testWidgets(
    'a WARP exit in force names its services and is removed by holding',
    (tester) async {
      session.answer('for s in', stdout: refusedAnswer);
      await open(tester, server: _server(warp: {CheckedService.chatGpt}));
      container
          .read(routerProvider)
          .go('${AppRoutes.warpExit}?id=a&container=amnezia-xray');
      await tester.pumpAndSettle();

      expect(find.text('Through WARP now'), findsOneWidget);
      expect(find.text('ChatGPT'), findsNWidgets(2));
      expect(
        find.widgetWithText(AppHoldButton, 'Turn WARP off'),
        findsOneWidget,
      );
    },
  );

  group('the flag of the country the services named', () {
    const offer = "Set the server's flag: Finland";

    testWidgets('is set by a tap and offered no more', (tester) async {
      session.answer('for s in', stdout: servedAnswer);
      await open(tester);

      await tester.tap(find.text(offer));
      await tester.pumpAndSettle();

      expect(
        container
            .read(serversControllerProvider)
            .value
            ?.servers
            .withId('a')
            ?.icon,
        const FlagIcon('fi'),
      );
      expect(find.text(offer), findsNothing);
    });

    testWidgets('is not offered over an icon the owner chose', (tester) async {
      session.answer('for s in', stdout: servedAnswer);
      await open(
        tester,
        server: _server().copyWith(icon: const PictureIcon('digest')),
      );

      expect(find.text(offer), findsNothing);
    });

    testWidgets('is not offered where the services disagree', (tester) async {
      session.answer('for s in', stdout: refusedAnswer);
      await open(tester);

      expect(find.textContaining("Set the server's flag"), findsNothing);
    });
  });
}
