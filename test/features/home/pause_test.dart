import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/pause_control.dart';
import 'package:verqis_client/features/settings/background_work_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late InMemorySecureStore policyStore;
  late ProviderContainer container;
  final List<String?> haptics = [];
  var backgroundWorkAllowed = true;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    policyStore = InMemorySecureStore();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store, trafficPolicy: policyStore).overrides,
        onDesktopHostProvider.overrideWithValue(true),
        nameRoutingProvider.overrideWithValue(false),
        hostResolverProvider.overrideWithValue(
          (host) async => const <String>[],
        ),
        // The test host has nothing to buzz with.
        hapticsSupportedProvider.overrideWithValue(true),
        backgroundWorkAllowedProvider.overrideWith(
          (ref) async => backgroundWorkAllowed,
        ),
      ],
    );
    haptics.clear();
    backgroundWorkAllowed = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add(call.arguments as String?);
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    container.dispose();
    await channel.dispose();
  });

  /// Read in the body, since the zone of [setUp] is never turned by a widget test.
  ConnectionStateController tunnel() =>
      container.read(connectionStateControllerProvider.notifier);

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<void> useStrictKillSwitch({bool? opensNetwork}) async {
    final policy = container.read(trafficPolicyControllerProvider.notifier);
    await policy.setKillSwitch(KillSwitchMode.strict);
    if (opensNetwork != null) {
      await policy.setPauseOpensNetwork(opens: opensNetwork);
    }
  }

  group('asking for a pause', () {
    test('sends the moment the pause ends, not how long it lasts', () async {
      final before = DateTime.now();
      final result = await tunnel().pause(const Duration(minutes: 15));

      expect(result, isA<Success<void>>());
      expect(channel.paused, hasLength(1));
      final until = channel.paused.single.until;
      expect(until.isAfter(before.add(const Duration(minutes: 14))), isTrue);
      expect(until.isBefore(before.add(const Duration(minutes: 16))), isTrue);
    });

    test('leaves the network open where nothing would close it', () async {
      await tunnel().pause(const Duration(minutes: 5));

      expect(channel.paused.single.openNetwork, isTrue);
    });

    test('carries the answer of the strict mode', () async {
      await useStrictKillSwitch(opensNetwork: false);
      await tunnel().pause(const Duration(minutes: 5));

      expect(channel.paused.single.openNetwork, isFalse);

      await useStrictKillSwitch(opensNetwork: true);
      await tunnel().pause(const Duration(minutes: 5));

      expect(channel.paused.last.openNetwork, isTrue);
    });

    test(
      'a refusal comes back as a failure and not as a broken tunnel',
      () async {
        channel.pauseFailure = const TunnelFailure(
          TunnelFailureReason.pauseUnavailable,
        );

        final result = await tunnel().pause(const Duration(minutes: 5));

        expect(result, isA<Failure<void>>());
        expect(
          container.read(connectionStateControllerProvider),
          ConnectionStatus.disconnected,
        );
      },
    );

    // The side holding the timer raises the session it took down.
    test('ending it early asks the platform to come back', () async {
      await tunnel().resumeNow();

      expect(channel.pauseResumes, 1);
      expect(channel.startedWith, isEmpty);
    });
  });

  group('the moment the platform reports', () {
    test('reaches the countdown and leaves the status disconnected', () async {
      tunnel();
      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 5),
      );
      await settle();

      expect(
        container.read(pausedUntilControllerProvider)?.left,
        greaterThan(const Duration(minutes: 4)),
      );
      expect(
        container.read(connectionStateControllerProvider),
        ConnectionStatus.disconnected,
      );
      final left = container.read(pauseCountdownControllerProvider);
      expect(left.inSeconds, greaterThan(4 * 60));
      expect(left.inSeconds, lessThanOrEqualTo(5 * 60));

      // The countdown ticks once a second and would outlive the test.
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();
    });

    test(
      'each status sets the countdown to what the platform has left',
      () async {
        tunnel();
        channel.emitStatus(
          ConnectionStatus.disconnected,
          pauseLeft: const Duration(minutes: 5),
        );
        await settle();
        channel.emitStatus(
          ConnectionStatus.disconnected,
          pauseLeft: const Duration(minutes: 2),
        );
        await settle();

        final left = container.read(pauseCountdownControllerProvider);
        expect(left.inSeconds, greaterThan(110));
        expect(left.inSeconds, lessThanOrEqualTo(2 * 60));

        channel.emitStatus(ConnectionStatus.disconnected);
        await settle();
      },
    );

    test('a pause that ended takes the countdown with it', () async {
      tunnel();
      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 5),
      );
      await settle();
      expect(
        container.read(pausedUntilControllerProvider)?.left,
        greaterThan(const Duration(minutes: 4)),
      );

      channel.emitStatus(ConnectionStatus.connected);
      await settle();

      expect(container.read(pausedUntilControllerProvider), isNull);
      expect(container.read(pauseCountdownControllerProvider), Duration.zero);

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();
    });

    test('the always-on VPN of the system rides the same status', () async {
      tunnel();
      channel.emitStatus(
        ConnectionStatus.connected,
        systemAlwaysOn: true,
        systemLockdown: false,
      );
      await settle();

      expect(container.read(systemAlwaysOnControllerProvider), (
        alwaysOn: true,
        lockdown: false,
      ));

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle();

      expect(container.read(systemAlwaysOnControllerProvider), (
        alwaysOn: null,
        lockdown: null,
      ));
    });
  });

  group('the screen', () {
    Future<void> pumpApp(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(720, 1100);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await tester.pump();
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'Berlin'),
            ),
          );
      await tester.pump();
    }

    /// One frame carries the status in, the next starts the fold, a timed one ends
    /// it.
    Future<void> settleFold(WidgetTester tester) async {
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> raiseTunnel(WidgetTester tester) async {
      channel.emitStatus(ConnectionStatus.connected);
      await settleFold(tester);
    }

    testWidgets('offers a pause only while the tunnel is up', (tester) async {
      await pumpApp(tester);
      expect(find.byType(PauseControl), findsOneWidget);
      expect(find.text('Pause'), findsNothing);

      await raiseTunnel(tester);
      expect(find.text('Pause'), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('draws the countdown and what the network is doing', (
      tester,
    ) async {
      await useStrictKillSwitch(opensNetwork: true);
      await pumpApp(tester);

      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 5, seconds: 3),
      );
      await settleFold(tester);

      expect(find.text('Paused · network open'), findsOneWidget);
      expect(find.text('05:02'), findsOneWidget);
      expect(find.text('Return now'), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('asks to run in the background while a pause runs', (
      tester,
    ) async {
      backgroundWorkAllowed = false;
      await pumpApp(tester);
      await raiseTunnel(tester);

      expect(find.text('Allow background work'), findsNothing);

      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 5),
      );
      await settleFold(tester);

      expect(find.text('Allow background work'), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('says nothing about the background once it is allowed', (
      tester,
    ) async {
      await pumpApp(tester);
      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 5),
      );
      await settleFold(tester);

      expect(find.text('Return now'), findsOneWidget);
      expect(find.text('Allow background work'), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('says the network is closed when that is the answer', (
      tester,
    ) async {
      await useStrictKillSwitch(opensNetwork: false);
      await pumpApp(tester);

      channel.emitStatus(
        ConnectionStatus.disconnected,
        killSwitch: KillSwitchState.blocking,
        pauseLeft: const Duration(minutes: 2),
      );
      await tester.pump();

      expect(find.text('Paused · network closed'), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('says the network is open when the service opened it', (
      tester,
    ) async {
      await useStrictKillSwitch(opensNetwork: false);
      await pumpApp(tester);

      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: const Duration(minutes: 2),
      );
      await tester.pump();

      expect(find.text('Paused · network open'), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('explains itself under the always-on VPN of the system', (
      tester,
    ) async {
      await pumpApp(tester);
      channel.emitStatus(ConnectionStatus.connected, systemAlwaysOn: true);
      await settleFold(tester);

      expect(find.text('Pause'), findsNothing);
      expect(
        find.text(
          'Pausing does not work while the system keeps this VPN always on',
        ),
        findsOneWidget,
      );

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('pauses for the length the wheels open on', (tester) async {
      await pumpApp(tester);
      await raiseTunnel(tester);

      final before = DateTime.now();
      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();

      expect(find.text('hr'), findsOneWidget);
      expect(find.text('min'), findsOneWidget);
      expect(find.text('sec'), findsOneWidget);

      await tester.tap(find.text('Start the pause'));
      await tester.pumpAndSettle();

      final until = channel.paused.single.until;
      expect(
        until.isAfter(before.add(defaultPause - const Duration(minutes: 1))),
        isTrue,
      );
      expect(
        until.isBefore(before.add(defaultPause + const Duration(minutes: 1))),
        isTrue,
      );

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('asks about the kill switch at the first pause', (
      tester,
    ) async {
      await useStrictKillSwitch();
      await pumpApp(tester);
      await raiseTunnel(tester);

      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start the pause'));
      await tester.pumpAndSettle();

      expect(find.text('The kill switch during a pause'), findsOneWidget);
      expect(channel.paused, isEmpty);

      await tester.tap(find.text('Keep it closed'));
      await tester.pumpAndSettle();

      expect(channel.paused.single.openNetwork, isFalse);
      expect(
        container.read(activeTrafficPolicyProvider).pauseOpensNetwork,
        isFalse,
      );

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    group('an answer the disk refuses', () {
      Future<void> answer(WidgetTester tester, String choice) async {
        await useStrictKillSwitch();
        policyStore.saveFailure = const StorageFailure(
          StorageFailureReason.writeFailed,
        );
        await pumpApp(tester);
        await raiseTunnel(tester);

        await tester.tap(find.text('Pause'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Start the pause'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(choice));
        // Not settled: the toast would have run out by then.
        await tester.pump();
        await tester.pump();
      }

      testWidgets('still keeps the network closed when that was chosen', (
        tester,
      ) async {
        await answer(tester, 'Keep it closed');

        expect(channel.paused.single.openNetwork, isFalse);
        expect(
          container.read(activeTrafficPolicyProvider).pauseOpensNetwork,
          isNull,
        );
        expect(
          container
              .read(toastQueueProvider)
              .visible
              .map((toast) => toast.title),
          [
            'The answer was not saved: the question will come again at the '
                'next pause',
          ],
        );

        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
      });

      testWidgets('still opens it when that was chosen', (tester) async {
        await answer(tester, 'Open the network');

        expect(channel.paused.single.openNetwork, isTrue);
        expect(
          container.read(activeTrafficPolicyProvider).pauseOpensNetwork,
          isNull,
        );

        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
      });
    });

    testWidgets('a dismissed question pauses nothing and keeps nothing', (
      tester,
    ) async {
      await useStrictKillSwitch();
      await pumpApp(tester);
      await raiseTunnel(tester);

      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start the pause'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      expect(find.text('The kill switch during a pause'), findsNothing);
      expect(channel.paused, isEmpty);
      expect(
        container.read(activeTrafficPolicyProvider).pauseOpensNetwork,
        isNull,
      );

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('the command and the pause that lands are both felt', (
      tester,
    ) async {
      await pumpApp(tester);
      await raiseTunnel(tester);
      haptics.clear();

      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start the pause'));
      await tester.pumpAndSettle();

      expect(haptics, ['HapticFeedbackType.lightImpact']);

      channel.emitStatus(
        ConnectionStatus.disconnected,
        pauseLeft: defaultPause,
      );
      await settleFold(tester);

      expect(haptics, [
        'HapticFeedbackType.lightImpact',
        'HapticFeedbackType.mediumImpact',
      ]);

      await tester.tap(find.text('Return now'));
      await tester.pump();

      expect(haptics.last, 'HapticFeedbackType.lightImpact');
      expect(channel.pauseResumes, 1);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('asks once and remembers the answer', (tester) async {
      await useStrictKillSwitch(opensNetwork: true);
      await pumpApp(tester);
      await raiseTunnel(tester);

      await tester.tap(find.text('Pause'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start the pause'));
      await tester.pumpAndSettle();

      expect(find.text('The kill switch during a pause'), findsNothing);
      expect(channel.paused.single.openNetwork, isTrue);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    group('behind a captive portal', () {
      testWidgets('opens the network for five minutes, asking nothing', (
        tester,
      ) async {
        await useStrictKillSwitch(opensNetwork: false);
        await pumpApp(tester);
        channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.portal,
        );
        await settleFold(tester);
        await tester.pump(const Duration(seconds: 5));

        final before = DateTime.now();
        // Pumped, since the connecting ring never settles.
        await tester.tap(find.text('Open the network for 5 minutes'));
        await tester.pump();

        expect(find.text('The kill switch during a pause'), findsNothing);
        final pause = channel.paused.single;
        expect(pause.openNetwork, isTrue);
        expect(
          pause.until.isAfter(before.add(const Duration(minutes: 4))),
          isTrue,
        );
        expect(
          pause.until.isBefore(before.add(const Duration(minutes: 6))),
          isTrue,
        );

        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
      });

      testWidgets('is offered after a failure only under the strict mode', (
        tester,
      ) async {
        await pumpApp(tester);
        channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.portal,
        );
        await tester.pump();
        channel.emitFailure(
          const TunnelFailure(TunnelFailureReason.handshakeTimeout),
        );
        await settleFold(tester);
        await tester.pump(const Duration(seconds: 5));

        expect(
          find.text('The network asks you to sign in through a browser'),
          findsWidgets,
        );
        expect(find.text('Open the network for 5 minutes'), findsNothing);

        await useStrictKillSwitch();
        await settleFold(tester);

        expect(find.text('Open the network for 5 minutes'), findsOneWidget);

        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
      });

      testWidgets('taken after a failure counts down and can be ended', (
        tester,
      ) async {
        await useStrictKillSwitch();
        await pumpApp(tester);
        channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.portal,
        );
        await tester.pump();
        channel.emitFailure(
          const TunnelFailure(TunnelFailureReason.handshakeTimeout),
        );
        await settleFold(tester);
        await tester.pump(const Duration(seconds: 5));
        await tester.tap(find.text('Open the network for 5 minutes'));
        await tester.pump();

        channel.emitStatus(
          ConnectionStatus.disconnected,
          network: NetworkReachability.portal,
          pauseLeft: const Duration(minutes: 5),
        );
        await settleFold(tester);

        expect(find.text('Paused · network open'), findsOneWidget);
        expect(find.text('Open the network for 5 minutes'), findsNothing);

        await tester.tap(find.text('Return now'));
        await tester.pump();
        expect(channel.pauseResumes, 1);

        channel.emitStatus(ConnectionStatus.disconnected);
        await settleFold(tester);
        expect(find.text('Return now'), findsNothing);
      });

      testWidgets('is not offered where the network answers', (tester) async {
        await pumpApp(tester);
        channel.emitStatus(
          ConnectionStatus.connecting,
          network: NetworkReachability.unvalidated,
        );
        await settleFold(tester);
        await tester.pump(const Duration(seconds: 5));

        expect(find.text('Open the network for 5 minutes'), findsNothing);

        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump();
      });
    });
  });
}
