import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_fallback.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/fallback_notice.dart';
import 'package:verqis_client/features/home/home_cause_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// Just past the threshold: the window runs out and nothing else does.
const Duration _window = Duration(seconds: 21);

void main() {
  late FakeTunnelChannel channel;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
  });

  tearDown(() async => channel.dispose());

  /// Built in the test body: a container made outside it hangs a widget test.
  Future<ProviderContainer> start(
    WidgetTester tester, {
    FallbackState? fallback,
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
        if (fallback != null)
          connectionFallbackControllerProvider.overrideWith(
            () => _Fallback(fallback),
          ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pump();
    await container
        .read(connectionFallbackEnabledControllerProvider.notifier)
        .set(enabled: true);
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: 'a',
            json: twoContainerServerJson(name: 'Berlin'),
          ),
        );
    await tester.pump();
    return container;
  }

  void reportSilence() {
    channel.emitStatus(ConnectionStatus.connected);
    channel.emitStatistics(receivedBytes: 0, sentBytes: 2048);
  }

  testWidgets('a first attempt that works says nothing about a chain', (
    tester,
  ) async {
    final container = await start(tester);
    await container
        .read(connectionFallbackControllerProvider.notifier)
        .connect();
    await tester.pump();
    channel.emitStatus(ConnectionStatus.connected);
    channel.emitStatistics(
      receivedBytes: 4096,
      sentBytes: 2048,
      lastHandshake: DateTime.now(),
    );
    await tester.pump();

    expect(find.textContaining('Way in'), findsNothing);
    container.dispose();
  });

  testWidgets('a silent first way in is skipped by a press and named', (
    tester,
  ) async {
    final container = await start(tester);
    await container
        .read(connectionFallbackControllerProvider.notifier)
        .connect();
    await tester.pump();
    reportSilence();
    await tester.pump();
    expect(find.text('Skip'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.ensureVisible(find.text('Skip'));
    await tester.tap(find.text('Skip'));
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
    await tester.pump();

    expect(find.text('Skip'), findsNothing);
    expect(find.text('Berlin · AmneziaWG: skipped'), findsOneWidget);
    expect(channel.startedWith, hasLength(2));
    container.dispose();
  });

  testWidgets('a way in that did not work is named, and so is the reason', (
    tester,
  ) async {
    final container = await start(tester);
    await container
        .read(connectionFallbackControllerProvider.notifier)
        .connect();
    await tester.pump();
    reportSilence();
    await tester.pump();
    await tester.pump(_window);

    expect(find.text('Pause before the next attempt...'), findsOneWidget);
    expect(find.text('Berlin · AmneziaWG: no handshake'), findsOneWidget);
    container.dispose();
  });

  testWidgets('a way in that did not work keeps its server name covered', (
    tester,
  ) async {
    final container = await start(tester);
    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setEnabled(enabled: true);
    await privacy.setCategories({PrivacyCategory.subscriptionServerNames});
    await container
        .read(connectionFallbackControllerProvider.notifier)
        .connect();
    await tester.pump();
    reportSilence();
    await tester.pump();
    await tester.pump(_window);

    expect(find.text('Berlin · AmneziaWG: no handshake'), findsOneWidget);

    await privacy.setCategory(PrivacyCategory.names, hidden: true);
    await tester.pump();

    expect(find.textContaining('Berlin'), findsNothing);
    expect(find.text('AmneziaWG: no handshake'), findsOneWidget);
    container.dispose();
  });

  testWidgets('the entrances of one server are told apart with its name '
      'covered', (tester) async {
    final container = await start(
      tester,
      fallback: FallbackState(
        phase: FallbackPhase.exhausted,
        tried: [
          for (final entrance in XrayEntrance.values)
            TriedVariant(
              ConnectionVariant(
                serverId: 'a',
                containerName: 'amnezia-xray',
                entrance: entrance,
              ),
              VariantFailure.noAnswer,
            ),
        ],
      ),
    );
    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setEnabled(enabled: true);
    await privacy.setCategory(PrivacyCategory.names, hidden: true);
    await tester.pump();

    for (final label in [
      'VLESS · REALITY',
      'VLESS · REALITY · MASQUE',
      'VLESS · REALITY · XDRIVE',
    ]) {
      expect(find.text('$label: nothing came back'), findsOneWidget);
    }
    container.dispose();
  });

  testWidgets('the entrances of one container on other ports are told apart', (
    tester,
  ) async {
    final container = await start(
      tester,
      fallback: FallbackState(
        phase: FallbackPhase.exhausted,
        tried: [
          for (final endpoint in ['40001', '40002', null])
            TriedVariant(
              ConnectionVariant(
                serverId: 'a',
                containerName: 'amnezia-awg',
                endpoint: endpoint,
              ),
              VariantFailure.noHandshake,
            ),
        ],
      ),
    );

    for (final label in [
      'Berlin · AmneziaWG · port 40001',
      'Berlin · AmneziaWG · port 40002',
      'Berlin · AmneziaWG',
    ]) {
      expect(find.text('$label: no handshake'), findsOneWidget);
    }
    container.dispose();
  });

  testWidgets('a chain that ran out says so instead of the platform error', (
    tester,
  ) async {
    final container = await start(tester);
    await container
        .read(connectionFallbackControllerProvider.notifier)
        .connect();
    await tester.pump();

    for (var attempt = 0; attempt < 3; attempt++) {
      reportSilence();
      await tester.pump();
      await tester.pump(_window);
      await tester.pump(const Duration(seconds: 15));
    }

    expect(find.text('None of the ways in worked'), findsOneWidget);
    expect(find.text('Berlin · AmneziaWG: no handshake'), findsOneWidget);
    expect(
      find.text('Berlin · VLESS · REALITY: nothing came back'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Berlin · VLESS · REALITY · handshake in pieces: nothing came back',
      ),
      findsOneWidget,
    );
    container.dispose();
  });

  Future<void> runOut(WidgetTester tester, ProviderContainer container) async {
    await container
        .read(connectionFallbackControllerProvider.notifier)
        .connect();
    await tester.pump();
    for (var attempt = 0; attempt < 3; attempt++) {
      reportSilence();
      await tester.pump();
      await tester.pump(_window);
      await tester.pump(const Duration(seconds: 15));
    }
  }

  testWidgets('a chain that ran out says the network was left open', (
    tester,
  ) async {
    final container = await start(tester);
    await runOut(tester, container);

    channel.emitStatus(ConnectionStatus.disconnected, killSwitchLifted: true);
    await tester.pump();

    expect(
      find.text(
        'The network is open without protection until the next connection',
      ),
      findsOneWidget,
    );
    container.dispose();
  });

  testWidgets('a chain that ran out says the network stays closed', (
    tester,
  ) async {
    final container = await start(tester);
    await runOut(tester, container);

    channel.emitStatus(
      ConnectionStatus.disconnected,
      killSwitch: KillSwitchState.blocking,
    );
    await tester.pump();

    expect(find.text('Traffic outside the tunnel is blocked'), findsOneWidget);
    container.dispose();
  });

  testWidgets('a way in that went silent is named while its others are tried', (
    tester,
  ) async {
    final container = await start(tester);
    await container
        .read(connectionFallbackControllerProvider.notifier)
        .connect();
    await tester.pump();
    channel.emitStatus(ConnectionStatus.connected);
    channel.emitStatistics(
      receivedBytes: 4096,
      sentBytes: 2048,
      lastHandshake: DateTime.now(),
    );
    await tester.pump();
    await tester.pump(_window);

    channel.emitStatus(ConnectionStatus.connected, unanswered: true);
    for (var turn = 0; turn < 5; turn++) {
      await tester.pump();
    }

    expect(find.text('Berlin · AmneziaWG: stopped answering'), findsOneWidget);
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump(const Duration(seconds: 5));
    container.dispose();
  });

  group('a chain that ran out on a subscription', () {
    Future<void> pumpNotice(WidgetTester tester, SubscriptionRefetch refetch) =>
        tester.pumpWidget(
          ProviderScope(
            overrides: [
              tunnelChannelProvider.overrideWithValue(channel),
              connectionFallbackControllerProvider.overrideWith(
                () => _Fallback(
                  FallbackState(
                    phase: FallbackPhase.exhausted,
                    refetch: refetch,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: buildAppTheme(palette: AppColors.light),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: FallbackNotice()),
            ),
          ),
        );

    testWidgets('says the subscription is being updated', (tester) async {
      await pumpNotice(tester, SubscriptionRefetch.asking);

      expect(find.text('None of the ways in worked'), findsOneWidget);
      expect(find.text('Updating the subscription...'), findsOneWidget);
    });

    testWidgets('says it brought no new servers', (tester) async {
      await pumpNotice(tester, SubscriptionRefetch.nothingNew);

      expect(
        find.text('The subscription was updated, no new servers'),
        findsOneWidget,
      );
    });

    testWidgets('says it could not be updated', (tester) async {
      await pumpNotice(tester, SubscriptionRefetch.failed);

      expect(
        find.text('The subscription could not be updated'),
        findsOneWidget,
      );
    });
  });

  group('a server that went silent on its only way in', () {
    Future<void> pumpAdvice(WidgetTester tester, Server server) =>
        tester.pumpWidget(
          ProviderScope(
            overrides: [
              homeCauseControllerProvider.overrideWith(
                () => _Cause(HomeWarning.unanswered),
              ),
              connectionFallbackControllerProvider.overrideWith(
                _IdleFallback.new,
              ),
              activeServerProvider.overrideWithValue(server),
            ],
            child: MaterialApp(
              theme: buildAppTheme(palette: AppColors.light),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const Scaffold(body: OneWayInAdvice()),
            ),
          ),
        );

    testWidgets('is offered a second one', (tester) async {
      await pumpAdvice(
        tester,
        decodeServer(id: 'a', json: amneziaAdminServerJson()),
      );

      expect(find.textContaining('This server has one way in'), findsOneWidget);
      expect(find.text('Add a spare entrance'), findsOneWidget);
    });

    testWidgets('is offered nothing when nobody here can add one', (
      tester,
    ) async {
      await pumpAdvice(
        tester,
        decodeServer(id: 'a', json: amneziaServerJson()),
      );

      expect(find.textContaining('This server has one way in'), findsNothing);
    });
  });
}

class _Cause extends HomeCauseController {
  _Cause(this.cause);

  final HomeWarning? cause;

  @override
  HomeWarning? build() => cause;
}

class _Fallback extends ConnectionFallbackController {
  _Fallback(this.fallback);

  final FallbackState fallback;

  @override
  FallbackState build() => fallback;
}

class _IdleFallback extends ConnectionFallbackController {
  @override
  FallbackState build() => FallbackState.idle;
}
