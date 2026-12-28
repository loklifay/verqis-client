import 'dart:io';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/look_preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  test('a look read again takes what was written under it', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
    addTearDown(container.dispose);
    expect(container.read(themeModeControllerProvider), ThemeMode.system);

    await preferences.setString('appearance.themeMode', 'dark');
    container.read(lookPreferencesProvider.notifier).reread();

    expect(container.read(themeModeControllerProvider), ThemeMode.dark);
  });

  test('a name nobody carries, or none at all, reads as the default', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    const key = 'appearance.themeMode';
    ThemeMode read(ThemeMode fallback) =>
        preferences.named(ThemeMode.values, key, fallback);
    expect(read(ThemeMode.light), ThemeMode.light);
    expect(read(ThemeMode.dark), ThemeMode.dark);

    await preferences.setString(key, 'sepia');
    expect(read(ThemeMode.light), ThemeMode.light);

    await preferences.setString(key, 'dark');
    expect(read(ThemeMode.light), ThemeMode.dark);
  });

  test('the look takes the launcher icon along', () {
    expect(lookPreferenceKeys, contains(appMarkPreferenceKey));
    expect(appPreferenceKeys.containsAll(lookPreferenceKeys), isTrue);
  });

  test('whatever owns a key of the look reads it through the look', () {
    final sources = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          file.path: file.readAsStringSync(),
    };
    String definition(String name) => sources.entries
        .firstWhere(
          (source) => source.value.contains('Set<String> $name = '),
          orElse: () => fail('no file defines $name'),
        )
        .key;
    Iterable<String> spread(String body) =>
        RegExp(r'\.\.\.(\w+PreferenceKeys)')
            .allMatches(body)
            .map((match) => match.group(1)!);
    String bodyOf(String name, String source) {
      final start = source.indexOf('Set<String> $name = ');
      return source.substring(start, source.indexOf('}', start));
    }

    final names = spread(
      bodyOf('lookPreferenceKeys', sources[definition('lookPreferenceKeys')]!),
    ).toList();
    final owners = <String>{};
    while (names.isNotEmpty) {
      final name = names.removeLast();
      final file = definition(name);
      owners.add(file);
      names.addAll(spread(bodyOf(name, sources[file]!)));
    }

    final watching = RegExp(r'\.watch\(\s*sharedPreferencesProvider\s*\)');
    expect(owners, isNotEmpty);
    expect([
      for (final file in owners)
        if (watching.hasMatch(sources[file]!)) file,
    ], isEmpty);
  });
}
