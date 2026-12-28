import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/data/tunnel/tunnel_config_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/dpi_engine_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late List<String> copied;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  void build() {
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        // Reaching for the real support directory leaves a retry timer behind.
        serviceGeoTablesProvider.overrideWithValue(null),
        dpiEngineProvider.overrideWithValue(const UnsupportedDpiEngine()),
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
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
    build();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  /// Written on another isolate, which a fake clock never lets arrive.
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (
      var attempt = 0;
      attempt < 200 && finder.evaluate().isEmpty;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, {bool withServer = true}) async {
    await pumpApp(tester);
    if (withServer) {
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
    }
    container.read(routerProvider).go(AppRoutes.tunnelConfig);
    await tester.pumpAndSettle();
    await waitFor(
      tester,
      withServer
          ? find.textContaining('"hostName"')
          : find.text(l10n.homeNoServer),
    );
  }

  Future<String> copy(WidgetTester tester) async {
    await tester.tap(find.byTooltip(l10n.commonCopy));
    await tester.pumpAndSettle();
    return copied.single;
  }

  testWidgets('with no tunnel up it shows what the next connection sends', (
    tester,
  ) async {
    await open(tester);

    expect(find.text(l10n.tunnelConfigNext), findsOneWidget);
    expect(find.textContaining('"awg_config_data"'), findsOneWidget);
    expect(find.text(l10n.tunnelConfigSecretsHidden), findsOneWidget);
  });

  /// The panel builds only the lines in view, so the copy is what is read.
  testWidgets('the copied document carries no key', (tester) async {
    await open(tester);

    final text = await copy(tester);

    expect(text, contains('"client_priv_key": "<redacted>"'));
    expect(text, contains('"hostName": "203.0.113.10"'));
    expect(text, isNot(contains(clientPrivateKey)));
    expect(text, isNot(contains(presharedKey)));
  });

  testWidgets('with a tunnel up it shows what the tunnel was raised with', (
    tester,
  ) async {
    await open(tester);
    container.read(runningTunnelConfigProvider.notifier).started({
      'protocol': 'awg',
      'awg_config_data': {'client_priv_key': clientPrivateKey, 'mtu': '1280'},
    });
    await waitFor(tester, find.text(l10n.tunnelConfigRunning));

    expect(find.text(l10n.tunnelConfigRunning), findsOneWidget);
    expect(await copy(tester), isNot(contains('dns1')));
    expect(copied.single, contains('"mtu": "1280"'));
  });

  testWidgets('a tunnel this window did not raise is not passed off as down', (
    tester,
  ) async {
    await open(tester);
    channel.emitStatus(ConnectionStatus.connecting);
    await waitFor(tester, find.text(l10n.tunnelConfigRaisedElsewhere));

    expect(find.text(l10n.tunnelConfigNext), findsNothing);

    channel.emitStatus(ConnectionStatus.disconnected);
    await waitFor(tester, find.text(l10n.tunnelConfigNext));
  });

  Map<String, Object?> activeConfig() =>
      switch (container.read(activeTunnelConfigProvider)) {
        Success(:final value) => value,
        _ => fail('the active server builds no config'),
      };

  testWidgets(
    'settings moved under a live tunnel show both configs and the lines between',
    (tester) async {
      await open(tester);
      container
          .read(runningTunnelConfigProvider.notifier)
          .started(activeConfig());
      await container.read(mtuControllerProvider.notifier).set(1280);
      await waitFor(tester, find.text(l10n.tunnelConfigViewChanges));

      expect(find.text(l10n.tunnelConfigRunning), findsOneWidget);

      await tester.tap(find.text(l10n.tunnelConfigViewChanges));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.tunnelConfigChangesTitle));
      await tester.pumpAndSettle();
      expect(find.text(l10n.tunnelConfigChangesNote), findsOneWidget);
      expect(find.textContaining('"mtu": "1280"'), findsOneWidget);
      expect(await copy(tester), contains('+    "mtu": "1280",'));

      await tester.tap(find.text(l10n.tunnelConfigViewNext));
      await tester.pumpAndSettle();
      expect(find.text(l10n.tunnelConfigChangedTitle), findsOneWidget);
    },
  );

  testWidgets('a change only in what is hidden says so', (tester) async {
    await open(tester);
    final active = activeConfig();
    final hidden = {
      ...active,
      'awg_config_data': {
        ...active['awg_config_data']! as Map<String, Object?>,
        'client_priv_key': serverPublicKey,
      },
    };
    final running = {
      ...hidden,
      ConfigKeys.sessionConfigDigest: tunnelConfigDigest(hidden),
    };
    container.read(runningTunnelConfigProvider.notifier).started(running);
    await waitFor(tester, find.text(l10n.tunnelConfigViewChanges));

    await tester.tap(find.text(l10n.tunnelConfigViewChanges));
    await tester.pumpAndSettle();

    expect(find.text(l10n.tunnelConfigChangesHidden), findsOneWidget);
  });

  testWidgets('with no server it says so', (tester) async {
    await open(tester, withServer: false);

    expect(find.text(l10n.homeNoServer), findsOneWidget);
    expect(find.text(l10n.tunnelConfigNext), findsNothing);
  });

  testWidgets('under the streamer mode it is covered like a config', (
    tester,
  ) async {
    await preferences.setBool(privacyEnabledKey, true);
    container.dispose();
    build();
    await open(tester);

    expect(find.text(l10n.privacyHoldToShow), findsOneWidget);
  });

  testWidgets('the diagnostics screen leads here', (tester) async {
    await pumpApp(tester);
    container.read(routerProvider).go(AppRoutes.diagnostics);
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.screenTunnelConfig));
    await tester.pumpAndSettle();

    expect(
      container.read(routerProvider).state.uri.path,
      AppRoutes.tunnelConfig,
    );
  });
}
