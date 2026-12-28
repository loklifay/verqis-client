import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/file_paths.dart';
import 'package:verqis_client/data/storage/libsecret_key_store.dart';
import 'package:verqis_client/data/storage/secure_store.dart';

/// The item as the Secret Service holds it, without one.
final class _FakeItem implements SecretServiceItem {
  String? value;
  bool answers = true;

  @override
  Future<String?> lookup() async {
    if (!answers) throw const SecretServiceFailure('no session bus');
    return value;
  }

  @override
  Future<void> store(String value) async {
    if (!answers) throw const SecretServiceFailure('no session bus');
    this.value = value;
  }
}

void main() {
  late Directory directory;
  late _FakeItem item;
  late LibsecretKeyStore keys;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('verqis-keys');
    item = _FakeItem();
    keys = LibsecretKeyStore(directory, item: item);
  });

  tearDown(() => directory.deleteSync(recursive: true));

  test('reads the key the window stored', () async {
    item.value = jsonEncode({
      'amnezia.storage.key': base64.encode([1, 2, 3]),
    });

    final answer = await keys.read();

    expect(answer, isA<SecretKeyFound>());
    expect((answer as SecretKeyFound).bytes, [1, 2, 3]);
  });

  test('an empty item over no documents is a first start', () async {
    File(pathIn(directory.path, 'shared_preferences.json'))
        .writeAsStringSync('{}');

    expect(await keys.read(), isA<SecretKeyAbsent>());
  });

  test('an empty item over documents is a keyring that did not say', () async {
    File(pathIn(directory.path, 'verqis_storage.json'))
        .writeAsStringSync('sealed');

    expect(await keys.read(), isA<SecretKeyUnavailable>());
  });

  test('a service that does not answer is not an empty one', () async {
    item.answers = false;

    expect(await keys.read(), isA<SecretKeyUnavailable>());
    expect(await keys.write([1]), isFalse);
  });

  test('writing keeps what else the plugin stored', () async {
    item.value = jsonEncode({'other': 'kept'});

    expect(await keys.write([4, 5]), isTrue);

    expect(jsonDecode(item.value!), {
      'other': 'kept',
      'amnezia.storage.key': base64.encode([4, 5]),
    });
  });

  test('a value that is not a key is lost, not absent', () async {
    item.value = jsonEncode({'amnezia.storage.key': '%%%'});

    expect(await keys.read(), isA<SecretKeyLost>());
  });
}
