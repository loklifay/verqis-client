import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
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

/// The route the server card opens for the first container of [protocol].
String _routeOf(
  ProviderContainer container,
  String path,
  VpnProtocol protocol,
) {
  final server = container.read(serversControllerProvider).value!.servers.last;
  final held = server.containers.firstWhere(
    (entry) => entry.container?.protocol == protocol,
  );
  return '$path?id=${server.id}&container=${held.containerName}';
}

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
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
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> open(WidgetTester tester, {Server? server}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    await container
        .read(serversControllerProvider.notifier)
        .add(server ?? decodeServer(id: 'a', json: amneziaServerJson()));
    container
        .read(routerProvider)
        .go(_routeOf(container, AppRoutes.protocolAwg, VpnProtocol.awg));
    await tester.pumpAndSettle();
  }

  ContainerConfig stored() => container
      .read(serversControllerProvider)
      .value!
      .servers
      .first
      .containers
      .first;

  Map<String, Object?> client() => stored().protocolConfig.client;

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(AppButton, 'Apply'));
    await tester.pumpAndSettle();
  }

  Finder keepAliveField() => find.ancestor(
    of: find.text('Keepalive, seconds'),
    matching: find.byType(AppTextField),
  );

  testWidgets('a range typed in is kept', (tester) async {
    await open(tester);

    await tester.enterText(keepAliveField(), '25-35');
    await save(tester);

    expect(client()[ConfigKeys.persistentKeepAlive], '25-35');
  });

  testWidgets('a keepalive the engine would refuse is not saved', (
    tester,
  ) async {
    await open(tester);
    final before = client()[ConfigKeys.persistentKeepAlive];

    await tester.enterText(keepAliveField(), '25 - 35');
    await save(tester);

    expect(find.textContaining('65535'), findsOneWidget);
    expect(client()[ConfigKeys.persistentKeepAlive], before);
  });

  testWidgets('saving keeps what the container holds besides its config', (
    tester,
  ) async {
    final server = decodeServer(id: 'a', json: amneziaServerJson());
    await open(
      tester,
      server: server.withContainer(
        server.containers.single.withPatch(ServerPatchId.bbr),
      ),
    );

    await tester.enterText(keepAliveField(), '30');
    await save(tester);

    expect(stored().hasPatch(ServerPatchId.bbr), isTrue);
  });

  group('an imported file', () {
    Server imported() => switch (importConfigFromText(awgConf)) {
      Success(:final value) => value.server,
      Failure(:final failure) => fail('expected a server, got $failure'),
    };

    testWidgets('is offered for editing', (tester) async {
      await open(tester, server: imported());
      expect(find.text('Edit config'), findsOneWidget);
    });

    testWidgets('an issued config has no file to edit', (tester) async {
      await open(tester);
      expect(find.text('Edit config'), findsNothing);
    });

    testWidgets('takes a saved keepalive into its text too', (tester) async {
      await open(tester, server: imported());

      await tester.enterText(keepAliveField(), '40');
      await save(tester);

      expect(client()[ConfigKeys.config], contains('PersistentKeepalive = 40'));
    });
  });
}
