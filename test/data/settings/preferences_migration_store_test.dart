import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/data/settings/preferences_migration.dart';
import 'package:verqis_client/data/settings/preferences_migration_store.dart';

void main() {
  final Map<int, PreferencesStep> steps = <int, PreferencesStep>{
    1: (entries) {
      entries['apps.shown'] = entries.remove('apps.showSystem');
      entries['app.languages'] = <String>['ru', 'en'];
    },
  };

  SharedPreferencesAsync storeWith(Map<String, Object> data) {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData(data);
    return SharedPreferencesAsync();
  }

  group('migrating the stored settings', () {
    test('what a step renames, drops and adds reaches the store', () async {
      final store = storeWith(<String, Object>{
        'apps.showSystem': true,
        'app.mtu': 1420,
        storageVersionKey: 1,
      });

      await migrateStoredPreferences(store, target: 2, steps: steps);

      expect(await store.getAll(), <String, Object?>{
        'apps.shown': true,
        'app.languages': <String>['ru', 'en'],
        'app.mtu': 1420,
        storageVersionKey: 2,
      });
    });

    test('a store already at the version is not touched', () async {
      final store = storeWith(<String, Object>{
        'apps.showSystem': true,
        storageVersionKey: 2,
      });

      await migrateStoredPreferences(store, target: 2, steps: steps);

      expect(await store.getAll(), <String, Object?>{
        'apps.showSystem': true,
        storageVersionKey: 2,
      });
    });

    test('a store from before the version is stamped with this one', () async {
      final store = storeWith(<String, Object>{'app.mtu': 1420});

      await migrateStoredPreferences(store);

      expect(await store.getInt(storageVersionKey), preferencesVersion);
      expect(await store.getInt('app.mtu'), 1420);
    });

    test('the version moves only once every change is written', () async {
      final platform = _RefusingStore(<String, Object>{
        storageVersionKey: 1,
        'app.mtu': 1420,
      });
      SharedPreferencesAsyncPlatform.instance = platform;
      final store = SharedPreferencesAsync();
      final lowerMtu = <int, PreferencesStep>{
        1: (entries) => entries['app.mtu'] = 1280,
      };

      await migrateStoredPreferences(store, target: 2, steps: lowerMtu);

      expect(await store.getInt(storageVersionKey), 1);
      expect(await store.getInt('app.mtu'), 1420);

      platform.refused = null;
      await migrateStoredPreferences(store, target: 2, steps: lowerMtu);

      expect(await store.getInt(storageVersionKey), 2);
      expect(await store.getInt('app.mtu'), 1280);
    });
  });
}

final class _RefusingStore extends InMemorySharedPreferencesAsync {
  _RefusingStore(super.data) : super.withData();

  String? refused = 'app.mtu';

  @override
  Future<bool> setInt(String key, int value, SharedPreferencesOptions options) {
    if (key == refused) throw PlatformException(code: 'disk-full');
    return super.setInt(key, value, options);
  }
}
