import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/traffic/group_target_sheet.dart';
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

  /// The answers given, in order: each press of the button opens the sheet.
  Future<List<GroupTarget<int>?>> pump(
    WidgetTester tester, {
    bool offersOut = true,
  }) async {
    final answers = <GroupTarget<int>?>[];
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => answers.add(
                  await askForGroupTarget<int>(
                    context,
                    groups: const [
                      (group: 1, name: 'Work', icon: null),
                      (group: 2, name: 'Home', icon: null),
                    ],
                    offersOut: offersOut,
                  ),
                ),
                child: const Text('Ask'),
              ),
            ),
          ),
        ),
      ),
    );
    return answers;
  }

  Future<void> ask(WidgetTester tester) async {
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
  }

  testWidgets('each row is an answer of its own, and a dismissal is none', (
    tester,
  ) async {
    final answers = await pump(tester);

    for (final row in ['Home', l10n.splitUngrouped, l10n.splitMoveNewGroup]) {
      await ask(tester);
      await tester.tap(find.text(row));
      await tester.pumpAndSettle();
    }
    await ask(tester);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(answers, [
      isA<IntoGroup<int>>().having((target) => target.group, 'group', 2),
      isA<OutOfGroups<int>>(),
      isA<IntoNewGroup<int>>(),
      isNull,
    ]);
  });

  testWidgets('the way out is offered only where asked for', (tester) async {
    await pump(tester, offersOut: false);
    await ask(tester);

    expect(find.text(l10n.splitUngrouped), findsNothing);
    expect(find.text(l10n.splitMoveNewGroup), findsOneWidget);
  });

  testWidgets('the streamer mode covers the names alone', (tester) async {
    await container
        .read(privacyControllerProvider.notifier)
        .setEnabled(enabled: true);

    await pump(tester);
    await ask(tester);
    expect(find.text('Work'), findsNothing);
    expect(find.text(l10n.splitMoveNewGroup), findsOneWidget);
  });
}
