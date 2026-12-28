import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/features/home/home_stage.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/connect_button.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/home_screen.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/appearance_screen.dart';
import 'package:verqis_client/features/settings/settings_screen.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../data/desktop/test_service.dart';
import '../data/storage/test_stores.dart';
import '../data/config/config_fixtures.dart';
import '../data/storage/in_memory_secure_store.dart';
import '../data/tunnel/fake_tunnel_channel.dart';

Future<ProviderContainer> _container(
  FakeTunnelChannel channel,
  InMemorySecureStore store,
) async {
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );
  return ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      ...TestService(channel: channel).overrides,
      ...TestStores(servers: store).overrides,
    ],
  );
}

AppColors _paletteOf(WidgetTester tester) =>
    tester.element(find.byType(HomeScreen)).colors;

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    container = await _container(channel, store);
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pump();
  }

  Future<void> selectTheme(WidgetTester tester, ThemeMode mode) async {
    await container.read(themeModeControllerProvider.notifier).select(mode);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('theme', () {
    testWidgets('switches between the light and the dark palette', (
      tester,
    ) async {
      await pumpApp(tester);

      await selectTheme(tester, ThemeMode.dark);
      expect(_paletteOf(tester).background, AppColors.dark.background);
      expect(_paletteOf(tester).textPrimary, AppColors.dark.textPrimary);

      await selectTheme(tester, ThemeMode.light);
      expect(_paletteOf(tester).background, AppColors.light.background);
      expect(_paletteOf(tester).textPrimary, AppColors.light.textPrimary);
    });

    testWidgets('the choice survives a restart of the widget tree', (
      tester,
    ) async {
      await pumpApp(tester);
      await selectTheme(tester, ThemeMode.light);

      final restored = await _container(
        FakeTunnelChannel(),
        InMemorySecureStore(),
      );
      addTearDown(restored.dispose);
      expect(restored.read(themeModeControllerProvider), ThemeMode.light);
    });
  });

  group('navigation', () {
    testWidgets('settings lead to appearance and a preset changes the accent', (
      tester,
    ) async {
      await pumpApp(tester);

      await tester.tap(find.byIcon(AppIcons.settings).first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Appearance'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(SettingsScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(find.text('Appearance'));
      await tester.pump();
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();

      final before = tester
          .element(find.byType(AppearanceScreen))
          .colors
          .accent;
      await tester.ensureVisible(find.byTooltip('Blue'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Blue'));
      await tester.pumpAndSettle();

      expect(container.read(accentControllerProvider).saturation, isNonZero);
      expect(
        tester.element(find.byType(AppearanceScreen)).colors.accent,
        isNot(before),
      );
    });

    Finder playedRing() => find.descendant(
      of: find.byType(HomeStage),
      matching: find.byType(ConnectButton),
    );

    Future<void> openPlacement(WidgetTester tester) async {
      await tester.tap(find.byIcon(AppIcons.settings).first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Appearance'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(SettingsScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(find.text('Appearance'));
      await tester.pump();
      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      final place = find.text('Place on the home screen');
      await tester.ensureVisible(place);
      await tester.pumpAndSettle();
      await tester.tap(place);
      await tester.pumpAndSettle();
    }

    Future<void> holdAndApply(WidgetTester tester, double by) async {
      final gesture = await tester.startGesture(tester.getCenter(playedRing()));
      await tester.pump(const Duration(seconds: 1));
      await gesture.moveBy(Offset(0, by));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
    }

    /// Whole percent: a slider stepped in hundredths overshoots its maximum.
    testWidgets('the button position holds at the ends of its range', (
      tester,
    ) async {
      await pumpApp(tester);

      await openPlacement(tester);
      await holdAndApply(tester, 800);
      expect(
        container.read(connectButtonOffsetControllerProvider),
        ConnectButtonOffsetController.maximum,
      );

      await tester.tap(find.text('Place on the home screen'));
      await tester.pumpAndSettle();
      await holdAndApply(tester, -800);
      expect(
        container.read(connectButtonOffsetControllerProvider),
        ConnectButtonOffsetController.minimum,
      );
    });

    testWidgets('the connected position is placed on its own', (tester) async {
      // Tall enough that the traffic leaves the raised ring room to move.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 900);
      addTearDown(tester.view.reset);
      await pumpApp(tester);

      await openPlacement(tester);
      await tester.tap(find.byTooltip('Connected'));
      await tester.pumpAndSettle();
      await holdAndApply(tester, 800);

      expect(
        container.read(connectedButtonOffsetControllerProvider),
        ConnectButtonOffsetController.maximum,
      );
      expect(
        container.read(connectButtonOffsetControllerProvider),
        ConnectButtonOffsetController.fallback,
        reason: 'the other position is left where it stood',
      );
    });
  });

  group('connection', () {
    testWidgets('the button drives the tunnel and follows it back', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      await tester.pump();

      await tester.tap(find.byType(ConnectButton));
      await tester.pump();
      expect(channel.startedWith, hasLength(1));
      expect(
        container.read(connectionStateControllerProvider),
        ConnectionStatus.connecting,
      );

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      expect(
        container.read(connectionStateControllerProvider),
        ConnectionStatus.connected,
      );

      await tester.tap(find.byType(ConnectButton));
      await tester.pump();
      expect(channel.stopCalls, 1);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
      expect(
        container.read(connectionStateControllerProvider),
        ConnectionStatus.disconnected,
      );
    });

    testWidgets('a tunnel failure is explained by a toast', (tester) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      channel.startFailure = const TunnelFailure(
        TunnelFailureReason.startFailed,
      );
      await tester.pump();

      await tester.tap(find.byType(ConnectButton));
      await tester.pump();

      expect(
        container.read(connectionStateControllerProvider),
        ConnectionStatus.failed,
      );
      // Once in the toast and once under the button.
      expect(find.text('The tunnel could not be started.'), findsNWidgets(2));
    });

    testWidgets('with nothing to connect to the button is not offered', (
      tester,
    ) async {
      await pumpApp(tester);

      expect(find.byType(ConnectButton), findsNothing);
      expect(find.text('Nowhere to connect yet'), findsOneWidget);
      expect(find.text('Deploy a server'), findsOneWidget);
    });
  });

  group('layout', () {
    testWidgets('the sidebar appears above the desktop breakpoint', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.reset);

      await pumpApp(tester);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
    });

    testWidgets('a window under 1100 px keeps the sidebar as icons', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 900);
      addTearDown(tester.view.reset);

      await pumpApp(tester);

      expect(find.text('Home'), findsNothing);
      expect(find.byIcon(AppIcons.iconHome), findsOneWidget);
      expect(find.byIcon(AppIcons.settings), findsOneWidget);
      expect(
        find.byTooltip('Expand the panel'),
        findsNothing,
        reason: 'the width decides here, so there is nothing to choose',
      );
    });

    testWidgets('the panel folds into its icons and back out', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.reset);

      await pumpApp(tester);
      expect(find.text('Home'), findsOneWidget);

      await tester.tap(find.byTooltip('Collapse the panel'));
      await tester.pumpAndSettle();

      expect(find.text('Home'), findsNothing);
      expect(find.byIcon(AppIcons.iconHome), findsOneWidget);

      await tester.tap(find.byTooltip('Expand the panel'));
      await tester.pumpAndSettle();

      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('a short window on its side navigates from a rail', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 400);
      addTearDown(tester.view.reset);

      await pumpApp(tester);

      expect(find.byTooltip('Home'), findsOneWidget);
      expect(find.text('Home'), findsNothing);
    });

    testWidgets('the navigation bar steps aside for the keyboard', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(500, 900);
      addTearDown(tester.view.reset);

      await pumpApp(tester);
      expect(find.byIcon(AppIcons.share), findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();

      expect(find.byIcon(AppIcons.share), findsNothing);
    });

    testWidgets('the narrow layout carries the same three places', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(500, 900);
      addTearDown(tester.view.reset);

      await pumpApp(tester);

      expect(find.byIcon(AppIcons.iconHome), findsOneWidget);
      expect(find.byIcon(AppIcons.share), findsOneWidget);

      await tester.tap(find.byIcon(AppIcons.settings));
      await tester.pumpAndSettle();

      expect(find.text('Appearance'), findsOneWidget);
    });

    testWidgets('a narrow window falls back to the mobile layout', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(720, 900);
      addTearDown(tester.view.reset);

      await pumpApp(tester);
      expect(find.text('Home'), findsNothing);
    });
  });
}
