import 'dart:async';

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
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_row.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';

void main() {
  testWidgets('a profile still being written when the row goes is the one '
      'edited next', (tester) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setBool(profilesEnabledKey, true);
    final writing = Completer<void>();
    final store = InMemorySecureStore()..writesHeldBy = writing.future;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestStores(settingsProfiles: store).overrides,
      ],
    );
    addTearDown(container.dispose);
    Future<void> show(Widget home) => tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: home),
        ),
      ),
    );
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await show(const SettingsProfilesRow());
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.settingsProfileNew));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'Work');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await show(const SizedBox());
    writing.complete();
    await tester.pumpAndSettle();

    final created = container
        .read(settingsProfilesControllerProvider)
        .value
        ?.profiles
        .single;
    expect(created?.name, 'Work');
    expect(container.read(editedProfileIdProvider), created?.id);
  });
}
