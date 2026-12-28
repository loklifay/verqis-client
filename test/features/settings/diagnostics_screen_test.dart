import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/logging/app_logger.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/diagnostics/platform_diagnostics.dart';
import 'package:verqis_client/data/diagnostics/sealed_snapshot.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/names_health_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/diagnostics_providers.dart';
import 'package:verqis_client/features/settings/logging_providers.dart';
import 'package:verqis_client/features/traffic/dpi_engine_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/diagnostics/diagnostics_collector_test.dart'
    show serviceAnswer;
import '../../data/diagnostics/sealed_snapshot_test.dart'
    show testDiagnosticsKeys;
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const Server _server = Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [],
  credentials: ServerCredentials(userName: 'root', secretData: 'secret'),
);

void main() {
  late FakeTunnelChannel channel;
  late FakeFileExchange picker;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late ({List<int> privateKey, List<int> publicKey}) keys;
  late List<String> copied;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    keys = await testDiagnosticsKeys();
  });

  Future<void> build({List<Override> extra = const []}) async {
    container = ProviderContainer(
      overrides: [
        ...TestStores().overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        fileExchangeProvider.overrideWithValue(picker),
        onDesktopHostProvider.overrideWithValue(true),
        // A test has no service to open a pipe to.
        serviceGeoTablesProvider.overrideWithValue(null),
        dpiEngineProvider.overrideWithValue(const UnsupportedDpiEngine()),
        diagnosticsRecipientProvider.overrideWithValue(keys.publicKey),
        ...extra,
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    picker = FakeFileExchange();
    copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    AppLogger.clearRecent();
    await build();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    container.dispose();
    await channel.dispose();
    AppLogger.clearRecent();
  });

  Future<void> pumpSnapshot(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.diagnosticsSnapshot);
    await tester.pumpAndSettle();
  }

  /// What the screen was built from: it shows the same text a section at a
  /// time.
  String preview(WidgetTester tester) =>
      container.read(diagnosticsSnapshotProvider).value?.text ?? '';

  Future<String> opened(String sealed) async =>
      switch (await openDiagnostics(sealed, privateKey: keys.privateKey)) {
        DiagnosticsOpened(:final text) => text,
        final other => fail('the envelope did not open: $other'),
      };

  testWidgets('the snapshot is shown whole', (tester) async {
    channel.platformDiagnostics = parseServiceDiagnostics(serviceAnswer());
    await pumpSnapshot(tester);

    final text = preview(tester);
    expect(text, contains('== Versions =='));
    expect(text, contains('== Network =='));
    expect(text, contains('Adapter         Verqis'));
    expect(find.text('Versions'), findsOneWidget);
    expect(find.text('Network'), findsOneWidget);
  });

  testWidgets('a search opens the sections that match and only those', (
    tester,
  ) async {
    channel.platformDiagnostics = parseServiceDiagnostics(serviceAnswer());
    await pumpSnapshot(tester);
    expect(find.textContaining('Adapter'), findsNothing);

    await tester.enterText(find.byType(TextField), 'adapter');
    await tester.pumpAndSettle();

    expect(find.text('Versions'), findsNothing);
    expect(find.textContaining('Adapter         Verqis'), findsOneWidget);
  });

  testWidgets('a section opens on a tap', (tester) async {
    await pumpSnapshot(tester);

    await tester.tap(find.text('Kill switch'));
    await tester.pumpAndSettle();

    expect(find.textContaining('the service did not answer'), findsWidgets);
  });

  testWidgets('with no service the sections are there and say what is gone', (
    tester,
  ) async {
    await pumpSnapshot(tester);

    final text = preview(tester);
    expect(text, contains('== Kill switch =='));
    expect(text, contains('the service did not answer'));
  });

  testWidgets('saving hands over what was shown, sealed', (tester) async {
    channel.platformDiagnostics = parseServiceDiagnostics(serviceAnswer());
    await pumpSnapshot(tester);
    final text = preview(tester);

    await tester.tap(find.widgetWithText(AppButton, 'Save'));
    await tester.pumpAndSettle();

    final saved = picker.saved.single;
    expect(saved.fileName, 'verqis-diagnostics.txt');
    expect(saved.text, startsWith(envelopeBegin));
    expect(saved.text, isNot(contains('Verqis')));
    expect(await opened(saved.text), text);
  });

  testWidgets('sharing hands over the same envelope', (tester) async {
    channel.platformDiagnostics = parseServiceDiagnostics(serviceAnswer());
    await pumpSnapshot(tester);
    final text = preview(tester);

    await tester.tap(find.widgetWithText(AppButton, l10n.commonShare));
    await tester.pumpAndSettle();

    expect(await opened(picker.sentFiles.single.text), text);
  });

  testWidgets('a snapshot collected again is not sent as the one before', (
    tester,
  ) async {
    final held = <Completer<void>>[];
    container.dispose();
    await build(
      extra: [
        sealedDiagnosticsProvider.overrideWith((ref) async {
          final snapshot = await ref.watch(diagnosticsSnapshotProvider.future);
          final sealed = Completer<void>();
          held.add(sealed);
          await sealed.future;
          return (of: snapshot, envelope: 'sealed ${held.length}');
        }),
      ],
    );
    await pumpSnapshot(tester);
    final save = find.widgetWithText(AppButton, 'Save');
    held.single.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<AppButton>(save).onPressed, isNotNull);

    await tester.tap(find.byTooltip(l10n.diagnosticsRecollect));
    await tester.pumpAndSettle();
    expect(held, hasLength(2));
    expect(tester.widget<AppButton>(save).onPressed, isNull);

    held.last.complete();
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(picker.saved.single.text, 'sealed 2');
  });

  testWidgets('copying hands over the clear text', (tester) async {
    channel.platformDiagnostics = parseServiceDiagnostics(serviceAnswer());
    await pumpSnapshot(tester);

    await tester.tap(find.byTooltip(l10n.commonCopy));
    await tester.pumpAndSettle();

    expect(copied.single, preview(tester));
  });

  testWidgets('under the streamer mode it is covered like everything else', (
    tester,
  ) async {
    await preferences.setBool(privacyEnabledKey, true);
    container.dispose();
    await build();
    channel.platformDiagnostics = parseServiceDiagnostics(serviceAnswer());
    await pumpSnapshot(tester);

    await tester.enterText(find.byType(TextField), 'adapter');
    await tester.pumpAndSettle();
    expect(find.textContaining('Adapter         Verqis'), findsNothing);
    // Still handed over in full: covering is about the screen, not the file.
    await tester.tap(find.widgetWithText(AppButton, 'Save'));
    await tester.pumpAndSettle();
    expect(await opened(picker.saved.single.text), contains('== Versions =='));
  });

  testWidgets('the hub says what stands now and leads to the snapshot', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.diagnostics);
    await tester.pumpAndSettle();

    expect(find.text(l10n.diagnosticsNow), findsOneWidget);
    expect(find.text(l10n.screenServerSpeed), findsOneWidget);

    await tester.tap(find.text(l10n.screenSnapshot));
    await tester.pumpAndSettle();
    expect(
      container.read(routerProvider).state.uri.path,
      AppRoutes.diagnosticsSnapshot,
    );
  });

  group('the resolver in the hub', () {
    Finder well(String detail) => find.ancestor(
      of: find.text(detail),
      matching: find.byType(AppStageWell),
    );
    Finder named(String detail, String title) =>
        find.descendant(of: well(detail), matching: find.text(title));

    /// Set here, asked for by the next session.
    Future<void> open(WidgetTester tester) async {
      await container.read(serversControllerProvider.notifier).add(_server);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setResolvers(primary: '9.9.9.9', secondary: null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 1600);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await tester.pumpAndSettle();
      container.read(routerProvider).go(AppRoutes.diagnostics);
      await tester.pumpAndSettle();
    }

    Future<void> run(WidgetTester tester, Map<String, Object?> config) async {
      container.read(runningTunnelConfigProvider.notifier).started(config);
      await tester.pumpAndSettle();
    }

    testWidgets('is the one a session would ask while none runs', (
      tester,
    ) async {
      await open(tester);

      expect(named(l10n.dnsInUseIdleTitle, '9.9.9.9'), findsOneWidget);
      expect(well(l10n.dnsInUseTitle), findsNothing);
      expect(well(l10n.dnsInUseNextTitle), findsNothing);
    });

    testWidgets('is the session\'s, beside what a reconnect brings', (
      tester,
    ) async {
      await open(tester);

      await run(tester, {ConfigKeys.dns1: '1.1.1.1'});
      expect(named(l10n.dnsInUseTitle, '1.1.1.1'), findsOneWidget);
      expect(named(l10n.dnsInUseNextTitle, '9.9.9.9'), findsOneWidget);

      await run(tester, {ConfigKeys.dns1: '9.9.9.9'});
      expect(named(l10n.dnsInUseTitle, '9.9.9.9'), findsOneWidget);
      expect(well(l10n.dnsInUseNextTitle), findsNothing);
    });

    testWidgets('is the network\'s own where the session leaves it to it', (
      tester,
    ) async {
      await open(tester);

      await run(tester, {
        ConfigKeys.dns1: '9.9.9.9',
        ConfigKeys.systemDns: true,
      });

      expect(
        named(
          l10n.dnsInUseTitle,
          '${l10n.dnsChainNetwork} · ${l10n.dnsChainPastTunnel}',
        ),
        findsOneWidget,
      );
    });

    testWidgets('is said to be unknown for a session raised elsewhere', (
      tester,
    ) async {
      await open(tester);
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await tester.pump();

      expect(find.text(l10n.dnsInUseSessionUnread), findsOneWidget);
      expect(named(l10n.dnsInUseNextTitle, '9.9.9.9'), findsOneWidget);
      expect(well(l10n.dnsInUseTitle), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('the hub warns while names fail and the tunnel carries', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await container.read(serversControllerProvider.notifier).add(_server);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.diagnostics);
    await tester.pumpAndSettle();
    expect(find.text(l10n.diagnosticsNamesFailingTitle), findsNothing);

    channel.emitStatistics(
      receivedBytes: 1000,
      sentBytes: 1000,
      resolverQueries: 10,
    );
    await tester.pump();
    channel.emitStatistics(
      receivedBytes: 5000,
      sentBytes: 3000,
      resolverQueries: 20,
      resolverFailed: 4,
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.diagnosticsNamesFailingTitle), findsOneWidget);
    expect(
      find.text(l10n.diagnosticsNamesFailing(namesWindow.inSeconds, 4, 10)),
      findsOneWidget,
    );
  });

  testWidgets('a source of the log opens the log screen on itself', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.diagnostics);
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.loggingSourceService));
    await tester.pumpAndSettle();

    expect(container.read(routerProvider).state.uri.path, AppRoutes.logging);
    expect(container.read(logSourceControllerProvider), LogSource.service);
  });
}
