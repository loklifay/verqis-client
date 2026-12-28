import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/domain/traffic/bypass_suggestion.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/bypass_suggestion_sheet.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

BypassCandidate _candidate(String name) => (
  app: InstalledApp(
    packageName: name.toLowerCase(),
    name: name,
    hasIcon: false,
    isLaunchable: true,
    isSystem: false,
  ),
  signals: {BypassSignal.domesticPackage},
  apps: {name.toLowerCase()},
);

void main() {
  testWidgets('taking the last app out of «only these» is told of first', (
    tester,
  ) async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          editedTrafficPolicyProvider.overrideWithValue(
            TrafficPolicy(
              appsEnabled: true,
              appsMode: AppsMode.onlyListed,
              appPackages: const ['bank', 'post'],
            ),
          ),
          bypassCandidatesProvider.overrideWith(
            (ref) async => [_candidate('Bank'), _candidate('Post')],
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showBypassSuggestionSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bank'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.appBypassEmptiesList), findsNothing);

    await tester.tap(find.text('Post'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.appBypassEmptiesList), findsOneWidget);
  });
}
