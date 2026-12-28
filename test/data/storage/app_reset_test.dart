import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/storage/app_reset.dart';
import 'package:verqis_client/data/storage/encrypted_file_store.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'in_memory_secure_store.dart';

const String _key = 'appearance.themeMode';

void main() {
  late Directory directory;
  late SharedPreferencesWithCache preferences;
  late InMemorySecretKeyStore secretKey;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    directory = await Directory.systemTemp.createTemp('amnezia-reset');
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: <String>{_key},
      ),
    );
    secretKey = InMemorySecretKeyStore(const [1, 2, 3]);
  });

  tearDown(() async {
    if (directory.existsSync()) await directory.delete(recursive: true);
  });

  AppReset resetOf(
    List<File> documents, {
    List<File> files = const [],
    SharedPreferencesWithCache? settings,
  }) => AppReset(
    documents: documents,
    files: files,
    secretKey: secretKey,
    preferences: settings ?? preferences,
  );

  List<File> written(List<String> names) => [
    for (final name in names)
      File('${directory.path}${Platform.pathSeparator}$name')
        ..writeAsStringSync('ciphertext'),
  ];

  List<String> left(List<File> files) => [
    for (final file in files)
      if (file.existsSync()) file.path,
  ];

  test('every document, the other files, the key and the preferences '
      'go', () async {
    final documents = written(const ['servers.json', 'policy.json']);
    final files = written(const ['wallpaper.bin', 'verqis-app.log']);
    await preferences.setString(_key, 'dark');

    expect(await resetOf(documents, files: files).run(), isTrue);

    expect(left([...documents, ...files]), isEmpty);
    expect(preferences.getString(_key), isNull);
    expect(secretKey.key, isNull);
  });

  test('a document that is not there is not a failure', () async {
    final missing = File('${directory.path}${Platform.pathSeparator}gone.json');

    expect(await resetOf([missing]).run(), isTrue);

    expect(secretKey.key, isNull);
  });

  test('a file that stayed behind is reported while the rest goes, and a '
      'second run removes it', () async {
    final [first, last] = written(const ['servers.json', 'policy.json']);
    final stuck = _StuckFile(first);
    final files = written(const ['wallpaper.bin']);
    await preferences.setString(_key, 'dark');

    expect(await resetOf([stuck, last], files: files).run(), isFalse);
    expect(left([stuck, last, ...files]), [stuck.path]);
    expect(preferences.getString(_key), isNull);
    expect(secretKey.key, isNull);

    stuck.refuses = false;

    expect(await resetOf([stuck, last], files: files).run(), isTrue);
    expect(left([stuck]), isEmpty);
  });

  test('a key that stayed behind is reported while the rest goes, and a '
      'second run removes it', () async {
    final documents = written(const ['servers.json']);
    await preferences.setString(_key, 'dark');
    secretKey.keeps = false;

    expect(await resetOf(documents).run(), isFalse);
    expect(left(documents), isEmpty);
    expect(preferences.getString(_key), isNull);
    expect(secretKey.key, isNotNull);

    secretKey.keeps = true;

    expect(await resetOf(documents).run(), isTrue);
    expect(secretKey.key, isNull);
  });

  test('preferences that stayed behind are reported while the rest goes, and '
      'a second run clears them', () async {
    final documents = written(const ['servers.json']);
    await preferences.setString(_key, 'dark');
    var refuses = true;
    final stuck = _StuckPreferences(preferences, refuses: () => refuses);

    expect(await resetOf(documents, settings: stuck).run(), isFalse);
    expect(left(documents), isEmpty);
    expect(preferences.getString(_key), 'dark');
    expect(secretKey.key, isNull);

    refuses = false;

    expect(await resetOf(documents, settings: stuck).run(), isTrue);
    expect(preferences.getString(_key), isNull);
  });

  test(
    'a write under way when the reset starts is wiped with the rest',
    () async {
      final document = File(
        '${directory.path}${Platform.pathSeparator}servers.json',
      );
      secretKey.key = null;
      final keys = _HeldKeys(secretKey);
      final store = EncryptedFileStore(keys, document);
      await store.save(const {'Servers/defaultServerId': 'a'});
      final held = Completer<void>();
      keys.held = held.future;
      final write = store.save(const {'Servers/defaultServerId': 'b'});
      await pumpEventQueue();

      final reset = resetOf([document]).run();
      await pumpEventQueue();
      held.complete();

      expect(await write, isA<Success<void>>());
      expect(await reset, isTrue);
      expect(document.existsSync(), isFalse);
      expect(secretKey.key, isNull);
    },
  );
}

/// Its reads wait on [held] before they answer.
final class _HeldKeys implements SecretKeyStore {
  _HeldKeys(this._keys);

  final SecretKeyStore _keys;
  Future<void>? held;

  @override
  Future<SecretKeyAnswer> read() async {
    await held;
    return _keys.read();
  }

  @override
  Future<bool> write(List<int> key) => _keys.write(key);

  @override
  Future<bool> delete() => _keys.delete();
}

/// A document the system will not let go of, as one held open elsewhere.
final class _StuckFile implements File {
  _StuckFile(this._file);

  final File _file;
  bool refuses = true;

  @override
  String get path => _file.path;

  @override
  Directory get parent => _file.parent;

  @override
  bool existsSync() => _file.existsSync();

  @override
  Future<File> delete({bool recursive = false}) async {
    if (refuses) throw FileSystemException('Refused', path);
    await _file.delete();
    return this;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Preferences the system will not write to.
final class _StuckPreferences implements SharedPreferencesWithCache {
  const _StuckPreferences(this._preferences, {required this._refuses});

  final SharedPreferencesWithCache _preferences;
  final bool Function() _refuses;

  @override
  Future<void> clear() async {
    if (_refuses()) throw PlatformException(code: 'refused');
    await _preferences.clear();
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
