import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/rule_preview.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

void main() {
  late AppLocalizations l10n;
  late ProviderContainer container;

  const rule = TrafficRule(
    kind: RuleKind.zone,
    value: 'example.com',
    direction: RuleDirection.bypassDpi,
  );

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
  });

  tearDown(() => container.dispose());

  Future<void> pump(WidgetTester tester, {String? note}) => tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: RulePreview(rule: rule, note: note),
        ),
      ),
    ),
  );

  testWidgets('the direction is named as the bypass switch leaves it', (
    tester,
  ) async {
    final bypass = container.read(dpiBypassEnabledControllerProvider.notifier);
    await bypass.set(enabled: true);
    await pump(tester);
    expect(find.textContaining(l10n.ruleDirectionBypassDpi), findsOneWidget);

    await bypass.set(enabled: false);
    await tester.pump();
    expect(find.textContaining(l10n.ruleDirectionBypassDpi), findsNothing);
    expect(find.textContaining(l10n.ruleDirectionBypass), findsOneWidget);
  });

  testWidgets('the streamer mode covers the value and leaves the warning', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byType(Text), findsNWidgets(2));

    await pump(tester, note: 'A warning');
    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('A warning'), findsOneWidget);

    await container
        .read(privacyControllerProvider.notifier)
        .setEnabled(enabled: true);
    await tester.pump();
    expect(find.text('example.com'), findsNothing);
    expect(find.text('A warning'), findsOneWidget);
  });
}
