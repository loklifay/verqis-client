import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/licenses/third_party_notices.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/shared/widgets/app_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

List<LicenseLine> documentOf(List<(List<String>, String)> licences) =>
    <LicenseLine>[
      for (final (List<String> components, String text) in licences) ...[
        LicenseHeading(components),
        for (final LicenseParagraph paragraph in LicenseEntryWithLineBreaks(
          components,
          text,
        ).paragraphs)
          LicenseBody(paragraph),
      ],
    ];

void main() {
  late FakeTunnelChannel channel;
  late FakeFileExchange exchange;
  late ProviderContainer container;

  final document = documentOf(<(List<String>, String)>[
    (
      <String>[applicationComponent, 'Server scripts'],
      'GNU GENERAL PUBLIC LICENSE',
    ),
    (<String>['wintun'], 'Prebuilt Binaries License'),
  ]);

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    exchange = FakeFileExchange();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        ...TestStores().overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, status: null).overrides,
        fileExchangeProvider.overrideWithValue(exchange),
        // The host may run the real service, and a call to it outlives the test.
        licenseDocumentProvider.overrideWith((ref) async => document),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.licences);
    await tester.pumpAndSettle();
  }

  testWidgets('the licence text is on the screen, not behind a tap', (
    tester,
  ) async {
    await pump(tester);

    expect(find.textContaining(applicationComponent), findsOneWidget);
    expect(find.textContaining('GNU GENERAL PUBLIC LICENSE'), findsOneWidget);
  });

  testWidgets('every component a licence covers is named above it', (
    tester,
  ) async {
    await pump(tester);

    expect(find.textContaining('Server scripts'), findsOneWidget);
  });

  testWidgets('the next licence follows in the same scroll', (tester) async {
    await pump(tester);

    await tester.scrollUntilVisible(
      find.textContaining('Prebuilt Binaries License'),
      200,
      scrollable: find.byType(Scrollable).last,
    );

    expect(find.textContaining('Prebuilt Binaries License'), findsOneWidget);
  });

  testWidgets('the document scrolls across a wide window and reads in the '
      'column', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 1000);
    addTearDown(tester.view.reset);
    await pump(tester);

    final screen = tester.getRect(find.byType(AppScreen).last);
    expect(tester.getSize(find.byType(Scrollable).last).width, screen.width);
    expect(
      tester.getRect(find.textContaining('$applicationComponent\n')).left,
      greaterThanOrEqualTo(
        screen.left + (screen.width - AppScreen.defaultContentWidth) / 2,
      ),
    );
  });

  testWidgets('the whole document is handed over as a file', (tester) async {
    await pump(tester);

    await tester.tap(find.byTooltip('Save to a file'));
    await tester.pump();

    // Joined in another isolate, which a fake clock never lets finish.
    await tester.runAsync(() async {
      for (
        var attempt = 0;
        attempt < 200 && exchange.saved.isEmpty;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();

    expect(exchange.saved, hasLength(1));
    expect(exchange.saved.single.fileName, 'verqis-licences.txt');
    expect(exchange.saved.single.text, contains(applicationComponent));
    expect(exchange.saved.single.text, contains('Prebuilt Binaries License'));
  });
}
