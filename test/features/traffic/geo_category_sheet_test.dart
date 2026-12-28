import 'dart:async';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/features/traffic/geo_category_sheet.dart';
import 'package:verqis_client/features/traffic/geo_tables_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

const List<GeoSiteEntry> _video = [
  (match: GeoSiteMatch.zone, value: 'video.example'),
  (match: GeoSiteMatch.name, value: 'cdn.example'),
  (match: GeoSiteMatch.plain, value: 'videohost'),
];

void main() {
  late AppLocalizations l10n;

  Future<void> open(WidgetTester tester, List<GeoSiteEntry>? entries) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          geoCategoryEntriesProvider.overrideWith((ref, code) async => entries),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    unawaited(showGeoCategorySheet(context, 'video')),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a category shows what it holds and is searched through', (
    tester,
  ) async {
    await open(tester, _video);

    expect(find.text('cdn.example'), findsOneWidget);
    expect(find.text(l10n.geoCategoryKeyword), findsOneWidget);
    expect(find.text(l10n.ruleListNames(3)), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'video');
    await tester.pumpAndSettle();
    expect(find.text('video.example'), findsOneWidget);
    expect(find.text('cdn.example'), findsNothing);

    await tester.enterText(find.byType(TextField), 'absent');
    await tester.pumpAndSettle();
    expect(find.text(l10n.ruleListNothingFound), findsOneWidget);
  });

  testWidgets('a category without its table says so', (tester) async {
    await open(tester, null);

    expect(find.text(l10n.geoCategoryEmpty), findsOneWidget);
  });
}
