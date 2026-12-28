import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/tunnel/xray_rejection.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/knock.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:material_ui/material_ui.dart';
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
import '../wait_for.dart';

const GeoSets _empty = GeoSets(countries: [], categories: []);
const GeoSets _full = GeoSets(
  countries: ['ru'],
  categories: ['category-ads-all'],
);

ImportedConfig _routedConfig() {
  final imported = importConfigFromText(jsonEncode(xrayRoutedServerJson()));
  expect(imported, isA<Success<ImportedConfig>>());
  return (imported as Success<ImportedConfig>).value;
}

ImportedConfig _boundedConfig() {
  final json = xrayRoutedServerJson();
  final container = (json['containers']! as List).first as Map<String, Object?>;
  container['keyLimit'] = <String, Object?>{
    'quotaBytes': 53687091200,
    'quotaPeriod': 'month',
    'rateKbits': 20000,
  };
  final imported = importConfigFromText(jsonEncode(json));
  expect(imported, isA<Success<ImportedConfig>>());
  return (imported as Success<ImportedConfig>).value;
}

ImportedConfig _knockingConfig() {
  final imported = importConfigFromText(jsonEncode(amneziaServerJson()));
  expect(imported, isA<Success<ImportedConfig>>());
  final config = (imported as Success<ImportedConfig>).value;
  return ImportedConfig(
    server: config.server.copyWith(
      knock: const ServerKnock(
        entries: [
          KnockEntry(
            host: '198.51.100.9',
            port: 1234,
            transport: KnockTransport.udp,
            payload: '<b 0xdeadbeef>',
          ),
        ],
      ),
    ),
    format: config.format,
  );
}

ImportedConfig _realityConfig(String fingerprint) {
  final imported = importConfigFromText(
    'vless://4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31@vpn.example.org:443'
    '?type=tcp&security=reality&flow=xtls-rprx-vision&fp=$fingerprint'
    '&pbk=kJfn4-MXR3ZR-emfp4VIkfk_fEteZ5k4yTbvcJTHLSg&sid=a1b2#Berlin',
  );
  expect(imported, isA<Success<ImportedConfig>>());
  return (imported as Success<ImportedConfig>).value;
}

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpPreview(
    WidgetTester tester,
    GeoSets sets, {
    ImportedConfig? config,
    bool tablesInstalled = true,
  }) async {
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store).overrides,
        geoSetsProvider.overrideWith((ref) => sets),
        geoTablesMissingProvider.overrideWithValue(!tablesInstalled),
      ],
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    unawaited(
      container
          .read(routerProvider)
          .push(AppRoutes.importPreview, extra: config ?? _routedConfig()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('sets the tables do not carry are named before the config is '
      'stored', (tester) async {
    await pumpPreview(tester, _empty);

    expect(find.text('Sets the tables do not carry'), findsOneWidget);
    expect(
      find.textContaining('geoip:ru, geosite:category-ads-all'),
      findsOneWidget,
    );
  });

  testWidgets('a config that routes by sets says so when there are no tables', (
    tester,
  ) async {
    await pumpPreview(tester, _empty, tablesInstalled: false);

    expect(find.text('Country and category tables'), findsOneWidget);
    expect(find.text('Sets the tables do not carry'), findsNothing);
  });

  testWidgets('the ceiling a config carries is named before it is taken', (
    tester,
  ) async {
    await pumpPreview(tester, _full, config: _boundedConfig());

    expect(find.text('Limits of this key'), findsOneWidget);
    expect(find.text('50 GB a month · 20 Mbit/s'), findsOneWidget);
  });

  testWidgets('a config with no ceiling says nothing about one', (
    tester,
  ) async {
    await pumpPreview(tester, _full);

    expect(find.text('Limits of this key'), findsNothing);
  });

  testWidgets('a REALITY greeting the installed core refuses is named', (
    tester,
  ) async {
    await pumpPreview(tester, _full, config: _realityConfig('hellochrome_120'));

    expect(find.text('Outdated fingerprint'), findsOneWidget);
    expect(find.textContaining('as hellochrome_120.'), findsOneWidget);
  });

  testWidgets('a current REALITY greeting says nothing', (tester) async {
    await pumpPreview(tester, _full, config: _realityConfig('chrome'));

    expect(find.text('Outdated fingerprint'), findsNothing);
  });

  testWidgets('a link that wants the certificate unchecked is named', (
    tester,
  ) async {
    final imported = importConfigFromText(
      'vless://4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31@vpn.example.org:443'
      '?type=tcp&security=tls&allowInsecure=1#Berlin',
    );
    await pumpPreview(
      tester,
      _full,
      config: (imported as Success<ImportedConfig>).value,
    );

    expect(find.text('Certificate check'), findsOneWidget);
  });

  testWidgets('a config whose sets are all known says nothing', (tester) async {
    await pumpPreview(tester, _full);

    expect(find.text('Sets the tables do not carry'), findsNothing);
    expect(find.text('Routed XRay'), findsOneWidget);
  });

  AppButton addButton(WidgetTester tester) =>
      tester.widget<AppButton>(find.widgetWithText(AppButton, 'Add server'));

  testWidgets('a document the core refuses is named and cannot be added', (
    tester,
  ) async {
    channel.xrayRejection = const XrayRejection(
      section: 'outbounds',
      tag: 'proxy',
    );
    await pumpPreview(tester, _full);

    expect(
      find.text(
        'The XRay engine does not accept outbounds (proxy) in this '
        'configuration — a server like this would never connect.',
      ),
      findsOneWidget,
    );
    expect(addButton(tester).onPressed, isNull);
    expect(channel.validatedDocuments, hasLength(1));
  });

  testWidgets('a document the core builds can be added', (tester) async {
    await pumpPreview(tester, _full);

    expect(addButton(tester).onPressed, isNotNull);
  });

  testWidgets('a core that cannot be asked does not hold the import', (
    tester,
  ) async {
    channel.validationFailure = const TunnelFailure(
      TunnelFailureReason.serviceUnavailable,
    );
    await pumpPreview(tester, _full);

    expect(
      find.textContaining('The XRay engine does not accept'),
      findsNothing,
    );
    expect(addButton(tester).onPressed, isNotNull);
  });

  testWidgets('the name and the address are covered with the rest', (
    tester,
  ) async {
    await pumpPreview(tester, _full);
    await container
        .read(privacyControllerProvider.notifier)
        .setEnabled(enabled: true);
    await container
        .read(privacyControllerProvider.notifier)
        .setCategory(PrivacyCategory.names, hidden: true);
    await tester.pumpAndSettle();

    expect(find.text('Routed XRay'), findsNothing);
    expect(find.text('203.0.113.20'), findsNothing);
    expect(find.text('VLESS · REALITY'), findsOneWidget);
  });

  testWidgets('a config that asks for nothing is ready to add', (tester) async {
    await pumpPreview(tester, _full);

    expect(find.text('Ready to add'), findsOneWidget);
  });

  testWidgets('a config with OpenVPN lines says it needs attention', (
    tester,
  ) async {
    final imported = importConfigFromText(jsonEncode(openVpnServerJson()));
    await pumpPreview(
      tester,
      _full,
      config: (imported as Success<ImportedConfig>).value,
    );

    expect(find.text('Needs attention'), findsOneWidget);
    expect(find.text('This configuration contains OpenVPN'), findsOneWidget);
    expect(find.textContaining('up /tmp/pwn.sh'), findsOneWidget);
  });

  Future<ServerKnock?> addKnocking(
    WidgetTester tester, {
    required bool allow,
  }) async {
    await pumpPreview(tester, _full, config: _knockingConfig());
    expect(find.textContaining('198.51.100.9:1234'), findsOneWidget);
    if (allow) {
      await tester.tap(find.text('Allow the knock'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(AppButton, 'Add server'));
    await tester.pumpAndSettle();
    return container
        .read(serversControllerProvider)
        .value
        ?.servers
        .lastOrNull
        ?.knock;
  }

  testWidgets('a knock is stored refused unless it was allowed', (
    tester,
  ) async {
    final knock = await addKnocking(tester, allow: false);

    expect(knock?.entries, hasLength(1));
    expect(knock?.allowed, isFalse);
  });

  testWidgets('a knock allowed on the preview is stored allowed', (
    tester,
  ) async {
    final knock = await addKnocking(tester, allow: true);

    expect(knock?.allowed, isTrue);
  });

  testWidgets('a key added under a live tunnel is chosen only from the toast', (
    tester,
  ) async {
    store = InMemorySecureStore(
      entries: <String, Object?>{
        StorageKeys.serversList: [
          {...amneziaServerJson(name: 'Home'), storedServerIdKey: 'home'},
        ],
        StorageKeys.defaultServerId: 'home',
      },
    );
    await pumpPreview(tester, _full);
    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();

    await tester.tap(find.widgetWithText(AppButton, 'Add server'));
    await waitFor(
      tester,
      () =>
          find.text('Switch to it').evaluate().isNotEmpty &&
          tester.getCenter(find.text('Switch to it')).dy > 0,
      reason: 'the toast offering the new server to slide into the view',
    );

    ServersState servers() => container.read(serversControllerProvider).value!;
    expect(servers().servers, hasLength(2));
    expect(servers().activeServer!.id, 'home');

    await tester.tap(find.text('Switch to it'));
    await waitFor(
      tester,
      () => servers().activeServer!.name == 'Routed XRay',
      reason: 'the added server to become the active one',
    );

    expect(servers().activeServer!.name, 'Routed XRay');

    channel.emitStatus(ConnectionStatus.disconnected);
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  });
}
