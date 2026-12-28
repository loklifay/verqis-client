import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/appearance_screen.dart';
import 'package:verqis_client/features/settings/settings_screen.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../data/desktop/test_service.dart';
import '../data/storage/test_stores.dart';
import '../data/config/config_fixtures.dart';
import '../data/tunnel/fake_tunnel_channel.dart';

/// Every screen that opens without a server answering over SSH.
const List<String> _screens = <String>[
  '/',
  '/servers',
  '/servers/details?id=a',
  '/settings',
  '/settings/appearance',
  '/settings/application',
  '/settings/application/hotkeys',
  '/settings/external-control',
  '/settings/connection',
  '/settings/dns',
  '/settings/split-tunneling',
  '/settings/split-tunneling/sites',
  '/settings/split-tunneling/sites/countries',
  '/settings/split-tunneling/apps',
  '/settings/dpi',
  '/settings/kill-switch',
  '/settings/trusted-networks',
  '/settings/trusted-networks/names',
  '/settings/privacy',
  '/settings/proxy',
  '/settings/diagnostics',
  '/settings/diagnostics/logs',
  '/settings/diagnostics/config',
  '/settings/diagnostics/speed',
  '/settings/backup',
  '/settings/about',
  '/settings/about/licences',
  '/share',
  '/share/key-rules',
  '/import/text-key',
  '/import/preview',
  '/protocols/awg',
  '/awg-generator',
  '/protocols/wireguard',
  '/protocols/xray',
  '/intro',
  '/setup',
  '/setup/credentials',
  '/setup/protocols',
  '/setup/protocol-settings',
];

/// [androidTapTargetGuideline], except that a selectable read-only value is
/// not counted as a control.
class _TapTargets extends MinimumTapTargetGuideline {
  const _TapTargets()
    : super(
        size: const Size(48, 48),
        link: 'https://support.google.com/accessibility/android/answer/7101858?hl=en',
      );

  @override
  bool shouldSkipNode(SemanticsNode node) {
    final SemanticsData data = node.getSemanticsData();
    if (data.flagsCollection.isTextField && data.flagsCollection.isReadOnly) {
      return true;
    }
    return super.shouldSkipNode(node);
  }
}

Future<ProviderContainer> _container(FakeTunnelChannel channel) async {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );
  return ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      ...TestService(channel: channel).overrides,
      ...TestStores().overrides,
      probeRunnerProvider.overrideWithValue(
        (target, {until}) async => const ProbeSilence(),
      ),
    ],
  );
}

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  setUp(() async {
    channel = FakeTunnelChannel();
    container = await _container(channel);
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    double textScale = 1,
    bool reduceMotion = false,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: reduceMotion,
          ),
          child: const VerqisApp(),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> addServer() => container
      .read(serversControllerProvider.notifier)
      .add(decodeServer(id: 'a', json: amneziaServerJson()));

  testWidgets('a 200% system font does not overflow the main screens', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    await pumpApp(tester, textScale: 2);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byIcon(AppIcons.settings).first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text('Appearance'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(find.text('Appearance'));
    await tester.pump();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    expect(find.byType(AppearanceScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every screen keeps its tap targets at 48 dp and names them', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    // Disposed by hand: the binding checks live handles before tear-downs run.
    final handle = tester.ensureSemantics();

    await pumpApp(tester);
    await addServer();
    await tester.pumpAndSettle();

    for (final String screen in _screens) {
      container.read(routerProvider).go(screen);
      // Counted frames: a screen waiting on the platform keeps a spinner.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull, reason: screen);
      await expectLater(
        tester,
        meetsGuideline(const _TapTargets()),
        reason: screen,
      );
      await expectLater(
        tester,
        meetsGuideline(labeledTapTargetGuideline),
        reason: screen,
      );
    }

    handle.dispose();
  });

  testWidgets('reduced motion makes the connection transitions immediate', (
    tester,
  ) async {
    await pumpApp(tester, reduceMotion: true);
    await addServer();
    await tester.pump();
    container.read(connectionStateControllerProvider);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Connected'), findsOneWidget);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
