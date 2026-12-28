import 'dart:io';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/share/lan_key_receiver.dart';
import 'package:verqis_client/features/import/import_preview_screen.dart';
import 'package:verqis_client/features/import/lan_import_providers.dart';
import 'package:verqis_client/shared/widgets/qr_codes_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/platform/television_system_channel.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final class _FakeInbox implements LanKeyInbox {
  _FakeInbox(this.address, this.onKey);

  final InternetAddress address;
  final Future<bool> Function(String text) onKey;
  bool closed = false;

  @override
  Uri get link =>
      Uri(scheme: 'http', host: address.address, port: 8421, path: '/token');

  @override
  Future<void> close() async => closed = true;
}

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late List<InternetAddress> addresses;
  late List<_FakeInbox> opened;

  Future<void> build({bool television = false}) async {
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
        lanAddressFinderProvider.overrideWithValue(() async => addresses),
        // The asset itself is checked by lan_page_test.dart.
        lanPageTemplateProvider.overrideWith((ref) async => '{{title}}'),
        lanKeyInboxOpenerProvider.overrideWithValue(({
          required address,
          required page,
          required onKey,
        }) async {
          final inbox = _FakeInbox(address, onKey);
          opened.add(inbox);
          return inbox;
        }),
        if (television)
          systemChannelProvider.overrideWithValue(
            const TelevisionSystemChannel(),
          ),
      ],
    );
    await container.read(deviceTraitsControllerProvider.notifier).load();
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    addresses = [InternetAddress('192.168.1.20')];
    opened = [];
    await build();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> go(WidgetTester tester, String route) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 540);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(route);
    await tester.pumpAndSettle();
  }

  Future<void> leave(WidgetTester tester) async {
    container.read(routerProvider).go(AppRoutes.home);
    await tester.pumpAndSettle();
  }

  testWidgets('shows the code for the address and stops with the screen', (
    tester,
  ) async {
    await go(tester, AppRoutes.importLan);

    expect(find.byType(QrCodesView), findsOneWidget);
    expect(
      find.textContaining('http://192.168.1.20:8421/token'),
      findsOneWidget,
    );
    expect(find.text('Another address'), findsNothing);
    // The desktop service keeps it reachable while the machine is invisible.
    expect(container.read(lanOpenPortsProvider), {8421});

    await leave(tester);

    expect(opened.single.closed, isTrue);
    expect(container.read(lanOpenPortsProvider), isEmpty);
  });

  testWidgets('a key from the phone lands on the preview', (tester) async {
    await go(tester, AppRoutes.importLan);

    final taken = await tester.runAsync(() => opened.single.onKey(awgConf));
    await tester.pumpAndSettle();

    expect(taken, isTrue);
    expect(find.byType(ImportPreviewScreen), findsOneWidget);
    expect(container.read(lanOpenPortsProvider), isEmpty);

    await leave(tester);
  });

  testWidgets('something that is not a key leaves the code up', (tester) async {
    await go(tester, AppRoutes.importLan);

    final taken = await tester.runAsync(() => opened.single.onKey('hello'));
    await tester.pumpAndSettle();

    expect(taken, isFalse);
    expect(find.byType(QrCodesView), findsOneWidget);
    expect(opened.single.closed, isFalse);

    await leave(tester);
  });

  testWidgets('another address moves the listener there', (tester) async {
    addresses = [InternetAddress('192.168.1.20'), InternetAddress('10.0.0.7')];
    await go(tester, AppRoutes.importLan);

    await tester.ensureVisible(find.text('Another address'));
    await tester.tap(find.text('Another address'));
    await tester.pumpAndSettle();

    expect(opened.map((inbox) => inbox.address.address), [
      '192.168.1.20',
      '10.0.0.7',
    ]);
    expect(opened.first.closed, isTrue);
    expect(find.textContaining('http://10.0.0.7:8421/token'), findsOneWidget);

    await leave(tester);
  });

  testWidgets('closes on its own after a while and opens again', (
    tester,
  ) async {
    await go(tester, AppRoutes.importLan);

    await tester.pump(lanImportLifetime);
    await tester.pumpAndSettle();

    expect(find.text('Receiving has closed.'), findsOneWidget);
    expect(opened.single.closed, isTrue);

    await tester.tap(find.text('Open again'));
    await tester.pumpAndSettle();

    expect(opened, hasLength(2));
    expect(find.byType(QrCodesView), findsOneWidget);

    await leave(tester);
  });

  testWidgets('without a local network says so and opens nothing', (
    tester,
  ) async {
    addresses = [];
    await go(tester, AppRoutes.importLan);

    expect(
      find.text('No local network. Connect to Wi-Fi or Ethernet.'),
      findsOneWidget,
    );
    expect(opened, isEmpty);
  });

  testWidgets('a television is offered the phone and not what it lacks', (
    tester,
  ) async {
    container.dispose();
    await build(television: true);
    await go(tester, AppRoutes.setupSource);

    expect(find.text('From a phone over the network'), findsOneWidget);
    expect(find.text('Scan a QR code'), findsNothing);
    expect(find.text('QR code from a picture'), findsNothing);
    expect(find.text('Open a file'), findsNothing);
  });
}
