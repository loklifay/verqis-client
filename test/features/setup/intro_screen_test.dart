import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/features/servers/server_labels.dart';
import 'package:verqis_client/features/setup/install_labels.dart';
import 'package:verqis_client/features/setup/intro_screen.dart';
import 'package:verqis_client/features/setup/setup_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openIntro(WidgetTester tester) async {
    await pumpApp(tester);
    container.read(routerProvider).go(AppRoutes.intro);
    await tester.pumpAndSettle();
  }

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
  }

  group('is reached', () {
    testWidgets('from the welcome of an empty install', (tester) async {
      await pumpApp(tester);

      await tester.tap(find.text('How it works'));
      await tester.pumpAndSettle();

      expect(find.text('Your own VPN'), findsOneWidget);
    });

    testWidgets('from About', (tester) async {
      await pumpApp(tester);
      container.read(routerProvider).go(AppRoutes.about);
      await tester.pumpAndSettle();

      await tester.tap(find.text('How it works'));
      await tester.pumpAndSettle();

      expect(find.text('Your own VPN'), findsOneWidget);
    });
  });

  testWidgets('Next turns the pages up to the two ways in', (tester) async {
    await openIntro(tester);

    expect(find.text('Back'), findsNothing);
    await next(tester);
    expect(find.text('A server of your own'), findsOneWidget);
    await next(tester);
    await next(tester);

    expect(find.text('Where to get a machine'), findsOneWidget);
    expect(find.text('Deploy a server'), findsOneWidget);
    expect(find.text('I have a configuration'), findsOneWidget);
    expect(find.text('Next'), findsNothing);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();

    expect(find.text('Protocols'), findsOneWidget);
  });

  testWidgets('a swipe turns the page and the position follows', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await openIntro(tester);

    expect(find.bySemanticsLabel('Page 1 of 4'), findsOneWidget);
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await tester.pumpAndSettle();

    expect(find.text('A server of your own'), findsOneWidget);
    expect(find.bySemanticsLabel('Page 2 of 4'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the protocols read as they do in the setup', (tester) async {
    await openIntro(tester);
    await next(tester);
    await next(tester);

    final l10n = AppLocalizations.of(tester.element(find.byType(IntroScreen)));
    for (final installable in installableContainers) {
      expect(
        find.text(protocolName(installable.protocol, l10n)),
        findsOneWidget,
      );
      final pitch = protocolPitch(installable.protocol, l10n);
      if (pitch != null) expect(find.text(pitch), findsOneWidget);
    }
  });

  /// Reduced motion makes every transition zero, which a driven scroll refuses.
  testWidgets('turns a page with reduced motion', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await openIntro(tester);

    await tester.tap(find.text('Next'));
    await tester.pump();

    expect(find.text('A server of your own'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every page fits a narrow phone at double text size', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openIntro(tester);

    for (var page = 1; page < 4; page++) {
      await next(tester);
    }

    expect(find.text('Deploy a server'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
