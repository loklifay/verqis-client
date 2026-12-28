import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/qr_chunks.dart';
import 'package:verqis_client/data/config/qt_compression.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/platform/fake_qr_scanner.dart';
import '../../data/platform/qr_fixtures.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late FakeQrScanner scanner;
  late FakeFileExchange exchange;
  late InMemorySecureStore store;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    scanner = FakeQrScanner();
    exchange = FakeFileExchange();
    store = InMemorySecureStore();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store).overrides,
        qrScannerProvider.overrideWithValue(scanner),
        fileExchangeProvider.overrideWithValue(exchange),
        geoSetsProvider.overrideWith(
          (ref) => const GeoSets(
            countries: ['ru'],
            categories: ['category-ads-all'],
          ),
        ),
        geoTablesMissingProvider.overrideWithValue(false),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> openScanner(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.importQr);
    await tester.pumpAndSettle();
  }

  /// Real asynchrony the test clock does not turn: waits for what it produces.
  Future<void> pickPicture(WidgetTester tester, Finder until) async {
    await tester.runAsync(() async {
      await tester.tap(find.text('Choose a picture'));
      for (
        var attempt = 0;
        attempt < 100 && until.evaluate().isEmpty;
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pump();
  }

  Future<void> scan(WidgetTester tester, String code) async {
    scanner.scan(code);
    await tester.pumpAndSettle();
  }

  /// Encoded by the writing half, so reading is checked against writing.
  List<String> series() {
    final codes = encodeQrChunks(
      qCompress(
        utf8.encode(jsonEncode(openVpnBundleServerJson(certificateLines: 7))),
      ),
    );
    expect(codes, hasLength(3));
    return codes;
  }

  testWidgets('a shuffled series is collected and previewed', (tester) async {
    final codes = series();
    await openScanner(tester);

    await scan(tester, codes[2]);
    expect(find.text('Collected 1 of 3 codes'), findsOneWidget);

    await scan(tester, codes[0]);
    expect(find.text('Collected 2 of 3 codes'), findsOneWidget);

    await scan(tester, codes[1]);
    expect(find.text('OpenVPN bundle'), findsOneWidget);
    expect(find.text('Collected 3 of 3 codes'), findsNothing);
  });

  testWidgets('the same code twice does not move the progress', (tester) async {
    final codes = series();
    await openScanner(tester);

    await scan(tester, codes[1]);
    await scan(tester, codes[1]);

    expect(find.text('Collected 1 of 3 codes'), findsOneWidget);
  });

  testWidgets('a code that is not part of the series is ignored', (
    tester,
  ) async {
    final codes = series();
    await openScanner(tester);

    await scan(tester, codes[0]);
    await scan(tester, 'a photo of something else');
    expect(find.text('Collected 1 of 3 codes'), findsOneWidget);

    await scan(tester, codes[1]);
    await scan(tester, codes[2]);

    expect(find.text('OpenVPN bundle'), findsOneWidget);
  });

  testWidgets('the light is offered only once the camera reports one', (
    tester,
  ) async {
    await openScanner(tester);
    expect(find.byTooltip('Turn on the flashlight'), findsNothing);

    scanner.torchOn.value = false;
    await tester.pump();
    expect(find.byTooltip('Turn on the flashlight'), findsOneWidget);

    await tester.tap(find.byTooltip('Turn on the flashlight'));
    await tester.pump();

    expect(find.byTooltip('Turn off the flashlight'), findsOneWidget);
    expect(scanner.torchOn.value, isTrue);
  });

  testWidgets('a camera that did not open asks to be tried again', (
    tester,
  ) async {
    await openScanner(tester);
    scanner.failed.value = true;
    await tester.pump();
    expect(find.text('The camera is unavailable'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pump();

    expect(scanner.retries, 1);
    expect(find.text('The camera is unavailable'), findsNothing);
  });

  testWidgets('a camera that did not open takes the light away', (
    tester,
  ) async {
    await openScanner(tester);
    scanner.torchOn.value = false;
    await tester.pump();
    expect(find.byTooltip('Turn on the flashlight'), findsOneWidget);

    scanner.failed.value = true;
    await tester.pump();
    await tester.pump();

    expect(find.byTooltip('Turn on the flashlight'), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();

    expect(find.byTooltip('Turn on the flashlight'), findsOneWidget);
  });

  testWidgets('a config photographed as a code opens the preview', (
    tester,
  ) async {
    final codes = encodeQrChunks(
      qCompress(
        utf8.encode(jsonEncode(amneziaAdminServerJson(name: 'С картинки'))),
      ),
    );
    expect(codes, hasLength(1));
    exchange.pickedPictures = [
      await tester.runAsync(() => qrPng(codes.single)) ?? Uint8List(0),
    ];

    await openScanner(tester);
    scanner.failed.value = true;
    await tester.pump();

    await pickPicture(tester, find.text('С картинки'));
    await tester.pumpAndSettle();

    expect(find.text('С картинки'), findsOneWidget);
  });

  testWidgets('a series of pictures is read one picture at a time', (
    tester,
  ) async {
    final codes = series();
    exchange.pickedPictures = [
      for (final code in [codes[2], codes[0], codes[1]])
        await tester.runAsync(() => qrPng(code, scale: 4)) ?? Uint8List(0),
    ];
    await openScanner(tester);
    scanner.failed.value = true;
    await tester.pump();

    await pickPicture(tester, find.text('OpenVPN bundle'));
    await tester.pumpAndSettle();

    expect(find.text('OpenVPN bundle'), findsWidgets);
    expect(exchange.seriesHeld, greaterThanOrEqualTo(2));
  });

  testWidgets('a picture without a code says so', (tester) async {
    exchange.pickedPictures = [
      Uint8List.fromList(utf8.encode('not a picture at all')),
    ];
    await openScanner(tester);
    scanner.failed.value = true;
    await tester.pump();

    await pickPicture(tester, find.text('No QR code on the chosen pictures'));

    expect(find.text('No QR code on the chosen pictures'), findsOneWidget);
  });

  testWidgets('one picture out of a series reports what is missing', (
    tester,
  ) async {
    final codes = series();
    exchange.pickedPictures = [
      await tester.runAsync(() => qrPng(codes.first, scale: 4)) ?? Uint8List(0),
    ];
    await openScanner(tester);
    scanner.failed.value = true;
    await tester.pump();

    await pickPicture(tester, find.text('Collected 1 of 3 codes'));

    expect(find.text('Collected 1 of 3 codes'), findsOneWidget);
  });

  testWidgets('a config that fits into one code needs no progress', (
    tester,
  ) async {
    final codes = encodeQrChunks(
      qCompress(
        utf8.encode(jsonEncode(amneziaAdminServerJson(name: 'Один код'))),
      ),
    );
    expect(codes, hasLength(1));
    await openScanner(tester);

    await scan(tester, codes.single);

    expect(find.text('Один код'), findsOneWidget);
    expect(find.textContaining('Collected'), findsNothing);
  });
}
