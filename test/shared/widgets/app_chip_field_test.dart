import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_chip_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late ProviderContainer container;
  late TextEditingController controller;
  late List<String> submitted;
  late List<String> removed;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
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
    controller = TextEditingController();
    submitted = [];
    removed = [];
  });

  tearDown(() {
    controller.dispose();
    container.dispose();
  });

  Future<void> pumpField(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildAppTheme(palette: AppColors.dark),
          home: Scaffold(
            body: AppChipField(
              chips: const ['100.64.5.0/24'],
              controller: controller,
              privacy: PrivacyCategory.addresses,
              onSubmitted: submitted.add,
              onRemove: removed.add,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('offers the tick only once something is typed', (tester) async {
    await pumpField(tester);

    expect(find.byTooltip(l10n.commonAdd), findsNothing);

    await tester.enterText(find.byType(TextField), '198.18.0.0/15');
    await tester.pump();
    await tester.tap(find.byTooltip(l10n.commonAdd));

    expect(submitted, ['198.18.0.0/15']);
  });

  testWidgets('keeps the focus after Enter for the next entry', (tester) async {
    await pumpField(tester);

    await tester.enterText(find.byType(TextField), '198.18.0.0/15');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(submitted, ['198.18.0.0/15']);
    expect(
      tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus,
      isTrue,
    );
  });

  testWidgets('hands over the chip its cross was pressed on', (tester) async {
    await pumpField(tester);

    await tester.tap(find.byTooltip(l10n.commonDelete));

    expect(removed, ['100.64.5.0/24']);
  });

  testWidgets('covers the chips under the streamer mode', (tester) async {
    await pumpField(tester);
    await container
        .read(privacyControllerProvider.notifier)
        .setEnabled(enabled: true);
    await tester.pump();

    expect(find.text('100.64.5.0/24'), findsNothing);
  });
}
