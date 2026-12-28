import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/platform/user_check.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/protection/protection_providers.dart';
import 'package:verqis_client/features/settings/proxy_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final class _FakeSystemChannel extends SystemChannelDefaults {
  UserCheck answer = UserCheck.confirmed;
  int asked = 0;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> userCheckSupported() async => true;

  @override
  Future<UserCheck> checkUser(String reason) async {
    asked++;
    return answer;
  }
}

void main() {
  late _FakeSystemChannel system;
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  Future<void> pump(
    WidgetTester tester, {
    bool app = false,
    bool secrets = false,
    UserCheck answer = UserCheck.confirmed,
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setBool(protectionAppKey, app);
    await preferences.setBool(protectionSecretsKey, secrets);
    system = _FakeSystemChannel()..answer = answer;
    channel = FakeTunnelChannel();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        systemChannelProvider.overrideWithValue(system),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
      ],
    );
    addTearDown(() async {
      container.dispose();
      await channel.dispose();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String route) async {
    container.read(routerProvider).go(route);
    await tester.pumpAndSettle();
  }

  void hideAndShow(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  group('the locked app', () {
    testWidgets('opens once the person is recognised', (tester) async {
      await pump(tester, app: true);

      expect(system.asked, 1);
      expect(find.text('Locked'), findsNothing);
    });

    testWidgets('stays covered after a refusal and asks again by a tap', (
      tester,
    ) async {
      await pump(tester, app: true, answer: UserCheck.refused);
      expect(find.text('Locked'), findsOneWidget);

      system.answer = UserCheck.confirmed;
      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();

      expect(find.text('Locked'), findsNothing);
      expect(system.asked, 2);
    });

    testWidgets('does not shut out a device whose screen lock is gone', (
      tester,
    ) async {
      await pump(tester, app: true, answer: UserCheck.unavailable);

      expect(find.text('Locked'), findsNothing);
    });

    testWidgets('tells whether the VPN is up without a check', (tester) async {
      await pump(tester, app: true, answer: UserCheck.refused);
      expect(find.text('Disconnected'), findsWidgets);

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.textContaining('Connected · '), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('fits a phone on its side', (tester) async {
      await pump(tester, app: true, answer: UserCheck.refused);
      tester.view.physicalSize = const Size(640, 320);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Unlock'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('is not locked by a moment out of sight', (tester) async {
      await pump(tester, app: true);

      hideAndShow(tester);
      await tester.pumpAndSettle();

      expect(find.text('Locked'), findsNothing);
      expect(system.asked, 1);
    });

    testWidgets('asks nothing while the protection is off', (tester) async {
      await pump(tester);

      expect(system.asked, 0);
      expect(find.text('Locked'), findsNothing);
    });
  });

  group('a screen with secrets', () {
    testWidgets('shows nothing until the person is recognised', (tester) async {
      await pump(tester, secrets: true, answer: UserCheck.refused);
      await go(tester, AppRoutes.proxy);

      expect(find.text('Locked'), findsOneWidget);
      expect(find.byType(ProxyScreen), findsNothing);

      system.answer = UserCheck.confirmed;
      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();

      expect(find.byType(ProxyScreen), findsOneWidget);
    });

    testWidgets('opens on the check of a moment ago', (tester) async {
      await pump(tester, secrets: true);
      await go(tester, AppRoutes.proxy);
      await go(tester, AppRoutes.tunnelConfig);

      expect(system.asked, 1);
      expect(find.text('Locked'), findsNothing);
    });
  });

  testWidgets('a stranger cannot switch the protection off', (tester) async {
    await pump(tester, secrets: true, answer: UserCheck.refused);

    await container
        .read(protectionControllerProvider.notifier)
        .setSecrets(enabled: false, reason: 'reason');

    expect(container.read(protectionControllerProvider).secrets, isTrue);
  });
}
