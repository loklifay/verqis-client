import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/settings/preference_stores.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late SharedPreferencesWithCache preferences;
  late PreferenceListStore store;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    store = PreferenceListStore(
      preferences,
      preferenceKey: settingsTilesPreferenceKey,
      entryKey: settingsTilesBackupKey,
    );
  });

  Future<Map<String, Object?>> loaded() async => switch (await store.load()) {
    Success(:final value) => value,
    Failure() => fail('expected a document'),
  };

  test('nothing stored is an empty document', () async {
    expect(await loaded(), isEmpty);
  });

  test('the list goes to the preference and comes back as the entry', () async {
    await store.update(
      (_) => {
        settingsTilesBackupKey: ['link.dns@small'],
      },
    );

    expect(preferences.getStringList(settingsTilesPreferenceKey), [
      'link.dns@small',
    ]);
    expect(await loaded(), {
      settingsTilesBackupKey: ['link.dns@small'],
    });
  });

  test('a document without the entry clears the preference', () async {
    await preferences.setStringList(settingsTilesPreferenceKey, ['x@small']);

    await store.save(const {});

    expect(preferences.getStringList(settingsTilesPreferenceKey), isNull);
  });

  group('the look', () {
    const keys = {'a.bool', 'a.int', 'a.double', 'a.string', 'a.strings'};

    Future<SharedPreferencesWithCache> fresh() async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      return SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(allowList: keys),
      );
    }

    test('every value comes back with its own type', () async {
      final here = await fresh();
      await here.setBool('a.bool', true);
      await here.setInt('a.int', 3);
      await here.setDouble('a.double', 1);
      await here.setString('a.string', 'dark');
      await here.setStringList('a.strings', ['x', 'y']);
      final document = switch (await PreferenceMapStore(
        here,
        keys: keys,
        entryKey: lookBackupKey,
      ).load()) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };

      final there = await fresh();
      await PreferenceMapStore(
        there,
        keys: keys,
        entryKey: lookBackupKey,
      ).save(document);

      expect(there.getBool('a.bool'), isTrue);
      expect(there.getInt('a.int'), 3);
      expect(there.getDouble('a.double'), 1.0);
      expect(there.getString('a.string'), 'dark');
      expect(there.getStringList('a.strings'), ['x', 'y']);
    });

    test('a choice the look does not name goes back to its default', () async {
      final here = await fresh();
      await here.setInt('a.int', 3);

      await PreferenceMapStore(here, keys: keys, entryKey: lookBackupKey).save({
        lookBackupKey: {
          'a.bool': {'bool': false},
        },
      });

      expect(here.getInt('a.int'), isNull);
      expect(here.getBool('a.bool'), isFalse);
    });
  });
}
