import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/logging/app_logger.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/features/settings/logging_stage.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/setting_anchor.dart';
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

void main() {
  late FakeTunnelChannel channel;
  late FakeFileExchange picker;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> build({bool desktop = true}) async {
    container = ProviderContainer(
      overrides: [
        ...TestStores().overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        fileExchangeProvider.overrideWithValue(picker),
        onDesktopHostProvider.overrideWithValue(desktop),
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    picker = FakeFileExchange();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    AppLogger.clearRecent();
    AppLogger.enabled = true;
    await build();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
    AppLogger.clearRecent();
  });

  Future<void> pumpStage(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.diagnostics);
    await tester.pumpAndSettle();
  }

  Future<void> keepLogs() async {
    await preferences.setBool(loggingEnabledKey, true);
    await build();
  }

  testWidgets('the end date is the status once the switch is on', (
    tester,
  ) async {
    await pumpStage(tester);
    await tester.tap(find.byType(AppSwitch).first);
    await tester.pumpAndSettle();

    expect(
      find.text(_onUntil(tester, l10n, container.read(loggingUntilProvider))),
      findsOneWidget,
    );
  });

  testWidgets('the lifetime is chosen from the status with the log still off', (
    tester,
  ) async {
    await pumpStage(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(LoggingStage),
        matching: find.byType(AppStatusLine),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.loggingLifetimeDay));
    await tester.pumpAndSettle();

    expect(
      container.read(loggingLifetimeControllerProvider),
      LoggingLifetime.day,
    );
    expect(find.text(l10n.loggingLifetimeWeek), findsNothing);
    expect(container.read(loggingEnabledControllerProvider), isFalse);

    await tester.tap(find.byType(AppSwitch).first);
    await tester.pumpAndSettle();
    final until = container.read(loggingUntilProvider);
    expect(
      until?.difference(DateTime.now()).inMinutes,
      closeTo(Duration.minutesPerDay, 1),
    );
  });

  testWidgets('a log with no end date says so and tells no deadline', (
    tester,
  ) async {
    await keepLogs();
    await pumpStage(tester);

    await tester.tap(
      find.text(_onUntil(tester, l10n, container.read(loggingUntilProvider))),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.loggingLifetimeUnlimited));
    await tester.pumpAndSettle();

    expect(find.text(l10n.loggingOnUnlimited), findsOneWidget);
    expect(channel.savingLogs, isTrue);
    expect(channel.savingLogsUntil, isNull);
  });

  testWidgets("the service's fixed ring offers no size limit", (tester) async {
    await keepLogs();
    await pumpStage(tester);

    await tester.tap(
      find.text(_onUntil(tester, l10n, container.read(loggingUntilProvider))),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(l10n.loggingSizeTitle), findsNothing);
  });

  testWidgets('a tunnel that keeps a file shows how much of its bound is used '
      'and takes another', (tester) async {
    channel
      ..boundsLogSize = true
      ..logText = 'a' * 3000;
    await preferences.setBool(loggingEnabledKey, true);
    container.dispose();
    await build(desktop: false);
    await pumpStage(tester);
    container.read(routerProvider).go(AppRoutes.logging);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.loggingSourceTunnel));
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.diagnostics);
    await tester.pumpAndSettle();
    expect(find.text(l10n.loggingSizeUsed('2.9 KB', '2 MB')), findsOneWidget);

    await tester.tap(
      find.text(_onUntil(tester, l10n, container.read(loggingUntilProvider))),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        '${l10n.loggingSizeTitle} · ${l10n.loggingSizeUsed('2.9 KB', '2 MB')}',
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('512 KB'));
    await tester.tap(find.text('512 KB'));
    await tester.pumpAndSettle();

    expect(channel.savingLogsLimit, 512 * 1024);
    expect(
      find.textContaining(
        '${l10n.loggingSizeTitle} · ${l10n.loggingSizeUsed('2.9 KB', '512 KB')}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a link to the lifetime or the size limit lights the stage', (
    tester,
  ) async {
    channel.boundsLogSize = true;
    container.dispose();
    await build(desktop: false);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();

    for (final link in [
      SettingLink.diagnosticsLoggingLifetime,
      SettingLink.diagnosticsLoggingSizeLimit,
    ]) {
      container.read(routerProvider).go(link.location);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final glow = find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is SettingAnchor && widget.link == link,
        ),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.position == DecorationPosition.foreground,
        ),
      );
      final decoration = tester.widget<DecoratedBox>(glow.first).decoration;
      expect(
        decoration is BoxDecoration ? decoration.color?.a : null,
        greaterThan(0),
        reason: link.id,
      );
      expect(
        find.descendant(of: glow.first, matching: find.byType(AppStage)),
        findsOneWidget,
        reason: link.id,
      );
      await tester.pumpAndSettle();
      container.read(routerProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('nothing is written down until the switch is turned on', (
    tester,
  ) async {
    await pumpStage(tester);

    expect(
      container.read(loggingEnabledControllerProvider),
      isFalse,
      reason: 'a fresh install kept a log nobody asked for',
    );
    expect(AppLogger.enabled, isFalse);
    expect(find.text(l10n.loggingOffDesktop), findsOneWidget);
  });

  testWidgets('the switch says since when the log is kept', (tester) async {
    await preferences.setBool(loggingEnabledKey, false);
    container.dispose();
    await build();
    await pumpStage(tester);

    expect(
      find.text(l10n.loggingOffDesktop),
      findsOneWidget,
      reason: 'a date in the future under a switch that is off reads as a bug',
    );

    await tester.tap(find.byType(AppSwitch).first);
    await tester.pumpAndSettle();

    final until = container.read(loggingUntilProvider);
    expect(until, isNotNull);
    expect(find.text(_onUntil(tester, l10n, until)), findsOneWidget);
  });

  testWidgets('the desktop says the service keeps a record of its own', (
    tester,
  ) async {
    await pumpStage(tester);

    expect(find.text(l10n.loggingOffDesktop), findsOneWidget);
    expect(find.text(l10n.loggingOff), findsNothing);
  });

  testWidgets('a phone has no second record to say anything about', (
    tester,
  ) async {
    container.dispose();
    await build(desktop: false);
    await pumpStage(tester);

    expect(find.text(l10n.loggingOff), findsOneWidget);
  });

  testWidgets('a stamp left behind by the switch is not believed', (
    tester,
  ) async {
    await preferences.setBool(loggingEnabledKey, false);
    await preferences.setString(
      loggingSinceKey,
      DateTime.now().toIso8601String(),
    );
    container.dispose();
    await build();
    await pumpStage(tester);

    expect(container.read(loggingSinceProvider), isNull);
    expect(find.text(l10n.loggingOffDesktop), findsOneWidget);
  });
}

/// What the stage says, worded as the screen words it.
String _onUntil(WidgetTester tester, AppLocalizations l10n, DateTime? until) {
  if (until == null) return '';
  final context = tester.element(find.byType(LoggingStage));
  final material = MaterialLocalizations.of(context);
  final local = until.toLocal();
  return l10n.loggingOnUntil(
    material.formatShortMonthDay(local),
    material.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    ),
  );
}
