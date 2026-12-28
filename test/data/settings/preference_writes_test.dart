import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:verqis_client/data/settings/preference_writes.dart';

const String _key = 'test.key';

final class _RefusingStore extends InMemorySharedPreferencesAsync {
  _RefusingStore([super.data = const {}]) : super.withData();

  @override
  Future<bool> setBool(
    String key,
    bool value,
    SharedPreferencesOptions options,
  ) => throw PlatformException(code: 'disk-full');

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) => throw PlatformException(code: 'disk-full');

  @override
  Future<bool> clear(
    ClearPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) => throw PlatformException(code: 'disk-full');
}

Future<SharedPreferencesWithCache> _open() => SharedPreferencesWithCache.create(
  cacheOptions: const SharedPreferencesWithCacheOptions(
    allowList: <String>{_key},
  ),
);

void main() {
  test('a written value is there, and a forgotten one is not', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await _open();

    await preferences.persistStringList(_key, const <String>['a', 'b']);
    expect(preferences.getStringList(_key), <String>['a', 'b']);

    await preferences.forget(_key);
    expect(preferences.containsKey(_key), isFalse);
  });

  test('a store that refuses the write does not throw at the caller', () async {
    SharedPreferencesAsyncPlatform.instance = _RefusingStore();
    final preferences = await _open();

    await expectLater(preferences.persistBool(_key, true), completes);
  });

  test('a write the store refused is said and leaves no trace', () async {
    SharedPreferencesAsyncPlatform.instance = _RefusingStore();
    final preferences = await _open();

    expect(await preferences.keepBool(_key, true), isFalse);
    expect(preferences.getBool(_key), isNull);
  });

  test('a write the store kept is said', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await _open();

    expect(await preferences.keepBool(_key, true), isTrue);
    expect(preferences.getBool(_key), isTrue);
  });

  test('a text the store refused leaves the one it had', () async {
    SharedPreferencesAsyncPlatform.instance = _RefusingStore({_key: 'before'});
    final preferences = await _open();

    expect(await preferences.keepString(_key, 'after'), isFalse);
    expect(preferences.getString(_key), 'before');
  });

  test('a removal the store refused leaves the text there', () async {
    SharedPreferencesAsyncPlatform.instance = _RefusingStore({_key: 'before'});
    final preferences = await _open();

    expect(await preferences.keepRemoved(_key), isFalse);
    expect(preferences.getString(_key), 'before');
  });
}
