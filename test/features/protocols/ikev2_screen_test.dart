import 'dart:typed_data';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/ikev2_import.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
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

/// Answers the certificate check the way the device would.
final class _Ikev2System extends SystemChannelDefaults {
  Ikev2Check answer = Ikev2Check.ok;
  int checks = 0;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<Ikev2Check?> checkIkev2({
    String? bundle,
    String bundlePassword = '',
    String? serverCa,
  }) async {
    checks++;
    return answer;
  }
}

void main() {
  late FakeTunnelChannel channel;
  late FakeFileExchange files;
  late _Ikev2System system;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    files = FakeFileExchange();
    system = _Ikev2System();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        systemChannelProvider.overrideWithValue(system),
        fileExchangeProvider.overrideWithValue(files),
        ...TestStores().overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> open(WidgetTester tester, String route) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(route);
    await tester.pumpAndSettle();
  }

  Finder field(String header) => find.widgetWithText(AppTextField, header);

  Future<void> save(WidgetTester tester, String label) async {
    final button = find.widgetWithText(AppButton, label);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  List<Ikev2ClientConfig?> savedAccesses() => [
    for (final server
        in container.read(serversControllerProvider).value!.servers)
      if (server.defaultContainer?.protocolConfig
          case final Ikev2ProtocolConfig config)
        config.clientConfig,
  ];

  testWidgets('a new server needs an address and a way to sign in', (
    tester,
  ) async {
    await open(tester, AppRoutes.protocolIkev2);

    await save(tester, 'Add');

    expect(find.text('A server address is needed.'), findsOneWidget);
    expect(find.text('The sign-in is not filled in.'), findsOneWidget);
    expect(savedAccesses(), isEmpty);
  });

  testWidgets('a shared key wants an own identity, and then is added', (
    tester,
  ) async {
    await open(tester, AppRoutes.protocolIkev2);
    await tester.enterText(field('Server address'), '203.0.113.5');
    await tester.tap(find.text('Key'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Shared key'), 'shared');

    await save(tester, 'Add');
    expect(find.text('A shared key needs an own identity.'), findsOneWidget);

    await tester.enterText(field('Own identity'), 'phone');
    await save(tester, 'Add');

    final access = savedAccesses().single!;
    expect(access.hostName, '203.0.113.5');
    expect(access.localId, 'phone');
    expect(
      access.auth,
      isA<Ikev2PskAuth>().having((auth) => auth.secret, 'secret', 'shared'),
    );
  });

  testWidgets('a wrong certificate password is said before anything is kept', (
    tester,
  ) async {
    system.answer = Ikev2Check.wrongPassword;
    files.pickedBytes = Uint8List.fromList([0x30, 0x82, 0x01, 0x00]);
    await open(tester, AppRoutes.protocolIkev2);
    await tester.enterText(field('Server address'), 'vpn.example.com');
    await tester.tap(find.text('Choose a file'));
    await tester.pumpAndSettle();

    await save(tester, 'Add');

    expect(system.checks, 1);
    expect(find.text('The certificate password did not fit.'), findsOneWidget);
    expect(savedAccesses(), isEmpty);
  });

  testWidgets('an imported login finishes with the password it lacked', (
    tester,
  ) async {
    await open(tester, '/');
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: 'office',
            json: ikev2ServerJson({
              'hostName': 'vpn.example.com',
              'auth': 'eap',
              'eap_user': 'someone',
            }, name: 'Office'),
          ),
        );
    await open(
      tester,
      '${AppRoutes.protocolIkev2}?id=office&container=amnezia-ipsec',
    );

    expect(
      tester.widget<AppTextField>(field('Login')).controller?.text,
      'someone',
    );
    await tester.enterText(field('Password'), 'secret');
    await save(tester, 'Save');

    expect(
      savedAccesses().single?.auth,
      isA<Ikev2EapAuth>().having((auth) => auth.password, 'password', 'secret'),
    );
  });
}
