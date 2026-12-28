import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/dpi_auto_providers.dart';
import 'package:verqis_client/features/traffic/dpi_engine_providers.dart';
import 'package:verqis_client/features/traffic/dpi_names_screen.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late SharedPreferencesWithCache preferences;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        onDesktopHostProvider.overrideWithValue(false),
        dpiEngineProvider.overrideWithValue(const UnsupportedDpiEngine()),
        currentNetworkProvider.overrideWith(
          (ref) async =>
              (fingerprint: _home, name: null, metered: false, routerMac: null),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await container
        .read(dpiBypassEnabledControllerProvider.notifier)
        .set(enabled: true);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.dpiNames);
    await tester.pumpAndSettle();
  }

  Finder nameField() => find.byWidgetPredicate(
    (widget) => widget is AppTextField && widget.header == l10n.dpiNamesField,
  );

  Future<void> add(WidgetTester tester, String text) async {
    await tester.enterText(nameField(), text);
    await tester.tap(find.text(l10n.commonAdd));
    await tester.pumpAndSettle();
  }

  List<String> learnedNames() => [
    for (final learned in container.read(dpiAutoNamesControllerProvider))
      learned.name,
  ];

  group('a name written by hand', () {
    testWidgets('is stored in its canonical form and shown as such', (
      tester,
    ) async {
      await open(tester);

      await add(tester, 'https://Blocked.Example/path');

      expect(container.read(dpiManualNamesControllerProvider), [
        'blocked.example',
      ]);
      expect(find.text('blocked.example'), findsOneWidget);
      expect(find.text(l10n.dpiNamesManual), findsOneWidget);
      expect(
        learnedNames(),
        isEmpty,
        reason: 'what a session learns is reported by it, not typed here',
      );
    });

    testWidgets('that is no name is refused and said so', (tester) async {
      await open(tester);

      await add(tester, 'localhost');

      expect(container.read(dpiManualNamesControllerProvider), isEmpty);
      expect(find.text(l10n.dpiNamesInvalid), findsOneWidget);
    });

    testWidgets('that was learned already is listed once', (tester) async {
      await open(tester);
      await container.read(dpiAutoNamesControllerProvider.notifier).observe(
        const ['blocked.example'],
      );
      await tester.pumpAndSettle();

      await add(tester, 'blocked.example');

      expect(find.text('blocked.example'), findsOneWidget);
    });
  });

  testWidgets('a name learned on another network says so', (tester) async {
    await preferences.setStringList(dpiAutoNamesKey, [
      'abroad.example\t1\t\t\tcellular/-/-',
      'home.example\t1\t\t\t$_home',
    ]);
    container.invalidate(dpiAutoNamesControllerProvider);
    await open(tester);

    expect(find.textContaining(l10n.dpiNamesOtherNetwork), findsOneWidget);
  });

  testWidgets('clearing is held and empties both lists', (tester) async {
    await open(tester);
    await container.read(dpiAutoNamesControllerProvider.notifier).observe(
      const ['learned.example'],
    );
    await add(tester, 'typed.example');

    final clear = find.widgetWithText(AppHoldButton, l10n.dpiAutoClear);
    await tester.ensureVisible(clear);
    await tester.pumpAndSettle();
    await tester.holdToConfirm(clear);
    await tester.pumpAndSettle();

    expect(container.read(dpiAutoNamesControllerProvider), isEmpty);
    expect(container.read(dpiManualNamesControllerProvider), isEmpty);
    expect(find.text(l10n.dpiAutoEmpty), findsOneWidget);
    expect(
      channel.autoBypassClears,
      1,
      reason: 'the running session has to stop writing them too',
    );
  });

  testWidgets('the found ones are forgotten apart from those typed', (
    tester,
  ) async {
    await open(tester);
    final forget = find.widgetWithText(
      AppHoldButton,
      l10n.dpiNamesForgetLearned,
    );
    await container.read(dpiAutoNamesControllerProvider.notifier).observe(
      const ['learned.example', 'both.example'],
    );
    await tester.pumpAndSettle();
    expect(forget, findsNothing);
    await add(tester, 'typed.example');
    await add(tester, 'both.example');

    await tester.ensureVisible(forget);
    await tester.pumpAndSettle();
    await tester.holdToConfirm(forget);
    await tester.pumpAndSettle();

    expect(learnedNames(), isEmpty);
    expect(container.read(dpiManualNamesControllerProvider), [
      'both.example',
      'typed.example',
    ]);
    expect(channel.autoBypassClears, 1);
    expect(forget, findsNothing);
  });

  testWidgets('a name goes at once, and the toast puts it back in place', (
    tester,
  ) async {
    await open(tester);
    await container.read(dpiAutoNamesControllerProvider.notifier).observe(
      const ['first.example', 'second.example'],
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.dpiNamesDelete('first.example')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(learnedNames(), ['second.example']);
    expect(find.widgetWithText(AppListTile, 'first.example'), findsNothing);

    await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(learnedNames(), ['first.example', 'second.example']);
    expect(find.widgetWithText(AppListTile, 'first.example'), findsOneWidget);
  });

  testWidgets('a name written by hand comes back to its place too', (
    tester,
  ) async {
    await open(tester);
    await add(tester, 'older.example');
    await add(tester, 'newer.example');

    await tester.tap(find.byTooltip(l10n.dpiNamesDelete('older.example')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(container.read(dpiManualNamesControllerProvider), ['newer.example']);

    await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(container.read(dpiManualNamesControllerProvider), [
      'newer.example',
      'older.example',
    ]);
  });

  group('under the streamer mode', () {
    Future<void> hide(List<String> categories) async {
      await preferences.setBool(privacyEnabledKey, true);
      await preferences.setStringList(privacyCategoriesKey, categories);
      await preferences.setStringList(privacyKnownCategoriesKey, [
        for (final category in PrivacyCategory.values) category.name,
      ]);
    }

    testWidgets('a name is covered as a rule is', (tester) async {
      await hide(['rules']);
      await open(tester);
      await container.read(dpiAutoNamesControllerProvider.notifier).observe(
        const ['blocked.example'],
      );
      await tester.pumpAndSettle();

      expect(find.text('blocked.example'), findsNothing);
      expect(
        find.byTooltip(l10n.dpiNamesDelete('blocked.example')),
        findsNothing,
      );
      expect(find.byTooltip(l10n.dpiNamesDeleteNumber(1)), findsOneWidget);
    });

    testWidgets('and not as the name of a server', (tester) async {
      await hide(['names', 'addresses']);
      await open(tester);
      await container.read(dpiAutoNamesControllerProvider.notifier).observe(
        const ['blocked.example'],
      );
      await tester.pumpAndSettle();

      expect(
        find.text('blocked.example'),
        findsOneWidget,
        reason: 'a site routed past the tunnel is no machine of the owner',
      );
    });
  });

  testWidgets('shows every name, however many there are', (tester) async {
    await open(tester);
    final names = [for (var index = 0; index < 13; index++) 'n$index.example'];
    await container
        .read(dpiAutoNamesControllerProvider.notifier)
        .observe(names);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('n12.example'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(DpiNamesScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );

    expect(find.text('n12.example'), findsOneWidget);
  });

  testWidgets('a name tried without the bypass says so', (tester) async {
    await open(tester);
    await container.read(dpiAutoNamesControllerProvider.notifier).observe(
      const ['old.example	-1'],
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.dpiNamesPlain), findsOneWidget);
  });

  testWidgets('a name that froze on every set says so', (tester) async {
    await open(tester);
    await container.read(dpiAutoNamesControllerProvider.notifier).observe(
      const [
        'frozen.example\t0\t\t\t\t4t\tsilence\tfrozen',
        'frozen.example\t0\t\t\t\t6t\tsilence',
        'fine.example\t0\t\t\t\t4t\tsilence',
      ],
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining(l10n.dpiNamesFrozen),
      findsOneWidget,
      reason: 'one frozen family is enough to say so, once',
    );
    await tester.tap(find.text(l10n.dpiNamesFrozenTitle));
    await tester.pumpAndSettle();
    expect(find.text(l10n.dpiNamesFrozenHint), findsOneWidget);
  });

  testWidgets('one row a name, and the families only where they differ', (
    tester,
  ) async {
    await open(tester);
    await container.read(dpiAutoNamesControllerProvider.notifier).observe(
      const [
        'split.example\t-1\t\t\t\t4t\tsilence',
        'split.example\t0\t\t\t\t6t\tsilence',
        'same.example\t-1\t\t\t\t4t\tsilence',
        'same.example\t-1\t\t\t\t6t\tsilence',
      ],
    );
    await tester.pumpAndSettle();

    expect(find.text('split.example'), findsOneWidget);
    expect(find.text('same.example'), findsOneWidget);
    expect(
      find.text(l10n.dpiNamesOnFamily('IPv4', l10n.dpiNamesPlain)),
      findsOneWidget,
    );
    expect(
      find.text(l10n.dpiNamesPlain),
      findsOneWidget,
      reason: 'a name written alike on both families says it once',
    );
  });
}

const NetworkFingerprint _home = NetworkFingerprint(
  transport: NetworkTransport.wifi,
  subnet: '192.168.0.0/24',
  gateway: '192.168.0.1',
);
