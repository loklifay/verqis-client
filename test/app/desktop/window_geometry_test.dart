import 'dart:ui';

import 'package:verqis_client/app/desktop/window_geometry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

final class _CountingStore extends InMemorySharedPreferencesAsync {
  _CountingStore() : super.empty();

  final List<String> written = [];

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) {
    written.add(key);
    return super.setString(key, value, options);
  }

  @override
  Future<bool> setBool(
    String key,
    bool value,
    SharedPreferencesOptions options,
  ) {
    written.add(key);
    return super.setBool(key, value, options);
  }
}

void main() {
  late _CountingStore store;
  late WindowGeometry geometry;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance = store = _CountingStore();
    geometry = WindowGeometry(
      await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: <String>{windowFrameKey, windowMaximizedKey},
        ),
      ),
    );
  });

  test('nothing is remembered until the window moves', () {
    expect(geometry.read(), isNull);
  });

  test('a written window comes back the same', () async {
    await geometry.write(const Rect.fromLTWH(120, 40, 1000, 700));

    expect(geometry.read(), const Rect.fromLTWH(120, 40, 1000, 700));
  });

  test('a stored value that no longer parses is no value at all', () async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: <String>{windowFrameKey},
      ),
    );
    for (final stored in <String>['', 'x,y,w,h', '1,2,3', '1,2,3,4,5']) {
      await preferences.setString(windowFrameKey, stored);

      expect(
        WindowGeometry(preferences).read(),
        isNull,
        reason: 'kept $stored',
      );
    }
  });

  test('the maximized window is remembered without its bounds', () async {
    await geometry.write(const Rect.fromLTWH(120, 40, 1000, 700));
    await geometry.writeMaximized(maximized: true);

    expect(geometry.readMaximized(), isTrue);
    expect(geometry.read(), const Rect.fromLTWH(120, 40, 1000, 700));
  });

  test('only what changed is written', () async {
    const frame = Rect.fromLTWH(120, 40, 1000, 700);
    await geometry.writeMaximized(maximized: false);
    await geometry.write(frame);
    expect(store.written, [windowFrameKey]);

    await geometry.writeMaximized(maximized: false);
    await geometry.write(frame);
    expect(store.written, [windowFrameKey]);

    await geometry.writeMaximized(maximized: true);
    await geometry.write(frame);
    expect(store.written, [windowFrameKey, windowMaximizedKey]);
  });

  test('a window that was never maximized says so', () {
    expect(geometry.readMaximized(), isFalse);
  });

  test('an unusable size is ignored', () async {
    await geometry.write(const Rect.fromLTWH(0, 0, 40, 30));

    expect(geometry.read(), isNull);
  });

  test('a frame is kept in whole pixels', () async {
    await geometry.write(const Rect.fromLTWH(120.4, 39.6, 1000.2, 699.8));

    expect(geometry.read(), const Rect.fromLTWH(120, 40, 1000, 700));
  });
}
