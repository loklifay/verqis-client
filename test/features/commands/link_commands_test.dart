import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/platform/fake_import_channel.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

/// `Home` active and `Office` beside it.
Map<String, Object?> _servers() => <String, Object?>{
  StorageKeys.serversList: <Object?>[
    amneziaServerJson(name: 'Home')..[storedServerIdKey] = 'home',
    amneziaServerJson(name: 'Office')..[storedServerIdKey] = 'office',
  ],
  StorageKeys.defaultServerId: 'home',
};

void main() {
  late FakeTunnelChannel channel;
  late FakeImportChannel imports;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    imports = FakeImportChannel();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(
          servers: InMemorySecureStore(entries: _servers()),
          localCopies: InMemorySecureStore(),
        ).overrides,
        importChannelProvider.overrideWithValue(imports),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await imports.dispose();
    await channel.dispose();
  });

  /// Frames only, `pumpAndSettle` runs the clock past a toast.
  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(
    WidgetTester tester,
    String link, {
    String? source,
    bool trusted = false,
  }) async {
    imports.emit(link, source: source, trusted: trusted);
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> answer(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(of: find.byType(AppDialog), matching: find.text(label)),
    );
    await settle(tester);
  }

  /// An answer about danger fires only once held.
  Future<void> hold(WidgetTester tester, String label) async {
    await tester.holdToConfirm(find.widgetWithText(AppHoldButton, label));
    await settle(tester);
  }

  group('a verqis:// command link', () {
    testWidgets('disconnects only once it is confirmed', (tester) async {
      await pumpApp(tester);
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();

      await open(tester, 'verqis://disconnect');
      expect(find.text('Disconnect VPN?'), findsOneWidget);
      expect(channel.stopCalls, 0);

      await hold(tester, 'Disconnect');

      expect(find.text('Disconnect VPN?'), findsNothing);
      expect(channel.stopCalls, 1);
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle(tester);
    });

    testWidgets('leaves the tunnel alone when the question is turned down', (
      tester,
    ) async {
      await pumpApp(tester);
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();

      await open(tester, 'verqis://toggle');
      expect(find.text('Disconnect VPN?'), findsOneWidget);
      await answer(tester, 'Cancel');

      expect(channel.stopCalls, 0);
      expect(channel.networkRulesHeld, 0);
      channel.emitStatus(ConnectionStatus.disconnected);
      await settle(tester);
    });

    testWidgets('asks nothing while commands from links are off', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(linkActionsControllerProvider.notifier)
          .set(enabled: false);

      await open(tester, 'verqis://connect');

      expect(find.byType(AppDialog), findsNothing);
      expect(
        find.text(
          'A link asked for a command, but commands from links are off',
        ),
        findsOneWidget,
      );
      expect(channel.startedWith, isEmpty);
    });

    testWidgets('switches to the server it names once confirmed', (
      tester,
    ) async {
      await pumpApp(tester);

      await open(tester, 'verqis://server/office');
      expect(find.text('Switch server?'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.text('Office'),
        ),
        findsOneWidget,
      );
      await hold(tester, 'Switch');

      expect(container.read(activeServerProvider)?.id, 'office');
    });

    testWidgets('names who opened it in the question', (tester) async {
      await pumpApp(tester);

      await open(
        tester,
        'verqis://connect',
        source: 'Notes (com.example.notes)',
      );

      expect(find.text('Connect VPN?'), findsOneWidget);
      expect(
        find.textContaining('Opened from: Notes (com.example.notes)'),
        findsOneWidget,
      );
      await answer(tester, 'Cancel');
    });

    testWidgets('from the app\'s own shortcut switches without asking', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(linkActionsControllerProvider.notifier)
          .set(enabled: false);

      await open(tester, 'verqis://server/office', trusted: true);

      expect(find.byType(AppDialog), findsNothing);
      expect(container.read(activeServerProvider)?.id, 'office');
    });

    testWidgets('opens the server list without asking', (tester) async {
      await pumpApp(tester);

      await open(tester, 'verqis://servers');

      expect(find.byType(AppDialog), findsNothing);
      expect(container.read(routerProvider).state.uri.path, AppRoutes.servers);
    });

    testWidgets('names a server this device does not have', (tester) async {
      await pumpApp(tester);

      await open(tester, 'verqis://server/elsewhere');

      expect(find.byType(AppDialog), findsNothing);
      expect(
        find.text('The server in the link is not on this device'),
        findsOneWidget,
      );
      expect(container.read(activeServerProvider)?.id, 'home');
    });

    testWidgets('names the sections it resets before resetting them', (
      tester,
    ) async {
      await pumpApp(tester);

      await open(tester, 'verqis://reset?sections=rules,dns');
      expect(find.text('Reset settings?'), findsOneWidget);
      expect(
        find.textContaining('Traffic rules, DNS settings'),
        findsOneWidget,
      );
      await hold(tester, 'Reset');

      expect(find.text('Settings reset'), findsOneWidget);
    });

    testWidgets('that does not make a command is a message, not an import', (
      tester,
    ) async {
      await pumpApp(tester);

      await open(tester, 'verqis://reset?sections=everything');

      expect(find.byType(AppDialog), findsNothing);
      expect(
        find.text('The command in the link could not be read'),
        findsOneWidget,
      );
      expect(find.text('The configuration could not be read.'), findsNothing);
    });
  });
}
