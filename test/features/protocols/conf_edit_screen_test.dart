import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/private_cover.dart';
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

  Server imported() => switch (importConfigFromText(awgConf)) {
    Success(:final value) => value.server,
    Failure(:final failure) => fail('expected a server, got $failure'),
  };

  Future<void> open(
    WidgetTester tester, {
    double textScale = 1,
    Size size = const Size(1200, 1600),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: const VerqisApp(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await container.read(serversControllerProvider.notifier).add(imported());
    container
        .read(routerProvider)
        .go(_routeOf(container, AppRoutes.awgConf, VpnProtocol.awg));
    await tester.pumpAndSettle();
  }

  Server stored() =>
      container.read(serversControllerProvider).value!.servers.first;

  Finder field() => find.byType(AppTextField);

  /// A frame first: the button wakes up only once the text has changed.
  Future<void> save(WidgetTester tester) async {
    await tester.pump();
    await tester.tap(find.widgetWithText(AppButton, 'Save'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the file as it was imported', (tester) async {
    await open(tester);

    expect(find.text(awgConf.trim()), findsOneWidget);
  });

  testWidgets('the streamer mode covers the private key', (tester) async {
    await open(tester);
    expect(find.byType(PrivateCover), findsNothing);

    await container
        .read(privacyControllerProvider.notifier)
        .setEnabled(enabled: true);
    await tester.pumpAndSettle();

    expect(find.byType(PrivateCover), findsOneWidget);
  });

  testWidgets('save is offered only once the text changed', (tester) async {
    await open(tester);

    final button = find.widgetWithText(AppButton, 'Save');
    expect(tester.widget<AppButton>(button).onPressed, isNull);

    await tester.enterText(field(), awgConf.replaceAll('Jc = 4', 'Jc = 6'));
    await tester.pump();
    expect(tester.widget<AppButton>(button).onPressed, isNotNull);
  });

  testWidgets('a saved text becomes the config', (tester) async {
    await open(tester);

    await tester.enterText(field(), awgConf.replaceAll('Jc = 4', 'Jc = 6'));
    await save(tester);

    expect(stored().defaultContainer!.protocolConfig.client['Jc'], '6');
  });

  testWidgets('a text that cannot be read is not saved', (tester) async {
    await open(tester);

    await tester.enterText(field(), '[Interface]\n');
    await save(tester);

    expect(find.textContaining('could not be read'), findsOneWidget);
    expect(importedConfOf(stored().defaultContainer!), awgConf.trim());
  });

  testWidgets('a raised tunnel is raised again without asking', (tester) async {
    await open(tester);
    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();

    await tester.enterText(field(), awgConf.replaceAll('Jc = 4', 'Jc = 6'));
    await tester.pump();
    await tester.tap(find.widgetWithText(AppButton, 'Save'));
    await tester.pump();
    await tester.pump();

    expect(channel.stopCalls, 1);
    expect(find.text('Reconnect'), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
    await tester.pump();

    expect(channel.startedWith.single.toString(), contains('Jc: 6'));
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pumpAndSettle();
  });

  testWidgets('a narrow screen at twice the font does not overflow', (
    tester,
  ) async {
    await open(tester, textScale: 2, size: const Size(360, 800));

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.widgetWithText(AppButton, 'Save'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tunnel that is down stays down', (tester) async {
    await open(tester);

    await tester.enterText(field(), awgConf.replaceAll('Jc = 4', 'Jc = 6'));
    await save(tester);

    expect(channel.startedWith, isEmpty);
  });
}
