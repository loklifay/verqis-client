import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/xray_probe_answers.dart';
import 'package:verqis_client/domain/connection/connection_fallback.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/connection/failure_layers.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/failure_look_providers.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String _host = '203.0.113.20';
const ServerGreeting _cutByName = ServerGreeting(
  own: GreetingAnswer.cut,
  other: GreetingAnswer.stranger,
  keyless: GreetingAnswer.cut,
);

Server _server(Map<String, Object?> json, {bool owned = false}) => decodeServer(
  id: 'a',
  json: {
    ...json,
    if (owned) ...{'userName': 'root', 'password': 'secret', 'port': 2222},
  },
);

final class _Walk extends ConnectionFallbackController {
  _Walk(this._state);

  final FallbackState _state;

  @override
  FallbackState build() => _state;
}

void main() {
  group('failureAdviceFor', () {
    final both = twoContainerServerJson(host: _host);

    FailureAdvice? advice(
      FailureCause cause,
      Server server, {
      String container = 'amnezia-xray',
    }) => failureAdviceFor(cause, server: server, containerName: container);

    test(
      'the owner is led to the setting that names the site and the port',
      () {
        final server = _server(xrayIssuedServerJson(), owned: true);

        for (final cause in [
          FailureCause.siteNameCut,
          FailureCause.handshakeCut,
          FailureCause.siteUnfit,
          FailureCause.portBlocked,
          FailureCause.portClosed,
        ]) {
          expect(advice(cause, server), isA<OpenXraySettings>());
        }
      },
    );

    test('anybody else is offered the other protocol of the same server', () {
      expect(
        advice(FailureCause.siteNameCut, _server(both)),
        isA<SwitchProtocol>().having(
          (it) => it.container.containerName,
          'container',
          'amnezia-awg',
        ),
      );
      expect(
        advice(
          FailureCause.entranceSilent,
          _server(both),
          container: 'amnezia-awg',
        ),
        isA<SwitchProtocol>().having(
          (it) => it.container.containerName,
          'container',
          'amnezia-xray',
        ),
      );
    });

    test('a silent AmneziaWG alone on its owner gets a second entrance', () {
      final server = _server(amneziaServerJson(host: _host), owned: true);

      expect(
        advice(
          FailureCause.entranceSilent,
          server,
          container: server.containers.first.containerName,
        ),
        isA<AddSecondEntrance>(),
      );
    });

    test('what only a person can help with leads nowhere', () {
      final server = _server(xrayIssuedServerJson());

      expect(advice(FailureCause.keyRefused, server), isNull);
      expect(advice(FailureCause.siteNameCut, server), isNull);
      expect(advice(FailureCause.nameMissing, server), isNull);
      expect(advice(FailureCause.none, server), isA<ConnectAgain>());
    });
  });

  group('the look on the home screen', () {
    late FakeTunnelChannel channel;

    setUp(() {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      channel = FakeTunnelChannel()
        ..xrayAnswer = const ProbeSilence()
        ..doors = {'$_host:443': ServerDoor.open}
        ..greeting = _cutByName;
    });

    tearDown(() async => channel.dispose());

    /// Built in the test body: a container made outside it hangs a widget test.
    Future<ProviderContainer> start(
      WidgetTester tester,
      Server server, {
      FallbackState walk = FallbackState.idle,
    }) async {
      final preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          ...TestService(channel: channel).overrides,
          ...TestStores().overrides,
          connectionFallbackControllerProvider.overrideWith(() => _Walk(walk)),
          probeRunnerProvider.overrideWithValue(
            (target, {until}) async => const ProbeSilence(),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await tester.pump();
      await container.read(serversControllerProvider.notifier).add(server);
      await tester.pump();
      return container;
    }

    Future<void> fail(WidgetTester tester) async {
      channel.emitStatus(ConnectionStatus.failed);
      await tester.pumpAndSettle();
    }

    Future<void> ask(WidgetTester tester) async {
      await tester.tap(find.text('Find out why'));
      await tester.pumpAndSettle();
    }

    testWidgets('is offered after a failure alone', (tester) async {
      final container = await start(tester, _server(xrayIssuedServerJson()));

      expect(find.text('Find out why'), findsNothing);
      await fail(tester);
      expect(find.text('Find out why'), findsOneWidget);

      channel.emitStatus(ConnectionStatus.connecting);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Find out why'), findsNothing);
      container.dispose();
    });

    testWidgets('names the layer that breaks and the way out of it', (
      tester,
    ) async {
      final container = await start(
        tester,
        _server(xrayIssuedServerJson(), owned: true),
      );
      await fail(tester);

      await ask(tester);

      expect(find.text('The network cuts the site name'), findsOneWidget);
      expect(find.text('Port 443'), findsOneWidget);
      expect(find.text('Breaks off'), findsOneWidget);
      expect(find.text('Handshake under another name'), findsOneWidget);
      expect(find.text('Open XRay settings'), findsOneWidget);
      container.dispose();
    });

    testWidgets('a site that no longer fits is not blamed on the network', (
      tester,
    ) async {
      channel.greeting = const ServerGreeting(
        own: GreetingAnswer.cut,
        other: GreetingAnswer.stranger,
        keyless: GreetingAnswer.stranger,
      );
      final container = await start(tester, _server(xrayIssuedServerJson()));
      await fail(tester);

      await ask(tester);

      expect(find.text('The REALITY site does not fit'), findsOneWidget);
      expect(find.text('Handshake without the key'), findsOneWidget);
      container.dispose();
    });

    testWidgets('a shut port leaves out the steps past it', (tester) async {
      channel.doors = {'$_host:443': ServerDoor.refused};
      final container = await start(tester, _server(xrayIssuedServerJson()));
      await fail(tester);

      await ask(tester);

      expect(find.text('Port 443 is closed'), findsOneWidget);
      expect(find.text('Handshake'), findsNothing);
      expect(find.text('Checking...'), findsNothing);
      container.dispose();
    });

    testWidgets('AmneziaWG is told against XRay of the same machine', (
      tester,
    ) async {
      final container = await start(
        tester,
        _server(twoContainerServerJson(host: _host)),
      );
      await fail(tester);

      await ask(tester);

      expect(find.text('AmneziaWG does not answer'), findsOneWidget);
      expect(find.text('Another port of the server'), findsOneWidget);
      expect(find.text('Connect through VLESS · REALITY'), findsOneWidget);
      container.dispose();
    });

    testWidgets('a second look replaces the first', (tester) async {
      final container = await start(tester, _server(xrayIssuedServerJson()));
      await fail(tester);
      await ask(tester);

      channel
        ..xrayAnswer = const ProbeAnswered(Duration(milliseconds: 60))
        ..freezeVerdict = FreezeVerdict.held;
      await tester.ensureVisible(find.text('Check again'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();

      expect(find.text('The server answers now'), findsOneWidget);
      expect(find.text('The network cuts the site name'), findsNothing);
      container.dispose();
    });

    testWidgets('of the ways a walk tried the one over TCP is looked at', (
      tester,
    ) async {
      const xray = ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-xray',
      );
      final container = await start(
        tester,
        _server(twoContainerServerJson(host: _host)),
        walk: const FallbackState(
          phase: FallbackPhase.exhausted,
          tried: [
            TriedVariant(
              ConnectionVariant(serverId: 'a', containerName: 'amnezia-awg'),
              VariantFailure.noHandshake,
            ),
            TriedVariant(xray, VariantFailure.noAnswer),
          ],
        ),
      );

      expect(container.read(failureLookTargetProvider), xray);
      expect(find.text('Find out why'), findsOneWidget);
      container.dispose();
    });

    testWidgets('a live AmneziaWG session is not looked past', (tester) async {
      final container = await start(
        tester,
        _server(twoContainerServerJson(host: _host)),
      );
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();

      expect(container.read(failureLookTargetProvider), isNull);
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
      container.dispose();
    });

    testWidgets('a platform that cannot look says so', (tester) async {
      channel
        ..reachFailure = const TunnelFailure(TunnelFailureReason.channelMissing)
        ..xrayFailure = const TunnelFailure(TunnelFailureReason.channelMissing);
      final container = await start(tester, _server(xrayIssuedServerJson()));
      await fail(tester);

      await ask(tester);

      expect(find.text('The check did not work'), findsOneWidget);
      container.dispose();
    });
  });
}
