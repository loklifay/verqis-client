import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/storage/dpapi_secret_key_store.dart';
import 'package:verqis_client/data/storage/secure_store.dart';

void main() {
  group('DpapiSecretKeyStore', () {
    late Directory directory;

    setUp(
      () => directory = Directory.systemTemp.createTempSync('verqis_dpapi'),
    );
    tearDown(() => directory.deleteSync(recursive: true));

    test('a written key reads back and leaves no staged file', () async {
      final store = DpapiSecretKeyStore(directory);
      final key = List<int>.generate(32, (index) => index);

      expect(await store.write(key), isTrue);

      expect(
        await store.read(),
        isA<SecretKeyFound>().having((found) => found.bytes, 'bytes', key),
      );
      expect(
        directory.listSync().map((entity) => entity.path),
        everyElement(isNot(endsWith('.part'))),
      );
    }, skip: !Platform.isWindows);

    test('a deleted key reads as absent', () async {
      final store = DpapiSecretKeyStore(directory);
      await store.write(const <int>[1, 2, 3]);

      await store.delete();

      expect(await store.read(), isA<SecretKeyAbsent>());
    }, skip: !Platform.isWindows);

    test('a key is not written over a store that would not open', () async {
      final store = DpapiSecretKeyStore(directory);
      final first = List<int>.generate(32, (index) => index);
      await store.write(first);
      final file = File('${directory.path}/flutter_secure_storage.dat');
      final kept = file.readAsBytesSync();
      const unreadable = <int>[1, 2, 3, 4];
      file.writeAsBytesSync(unreadable);

      expect(await store.write(List<int>.filled(32, 7)), isFalse);
      expect(file.readAsBytesSync(), unreadable);

      file.writeAsBytesSync(kept);
      expect(
        await store.read(),
        isA<SecretKeyFound>().having((found) => found.bytes, 'bytes', first),
      );
    }, skip: !Platform.isWindows);

    test('a store this user cannot open reads as unavailable', () async {
      File('${directory.path}/flutter_secure_storage.dat')
          .writeAsBytesSync(const <int>[1, 2, 3, 4]);

      expect(
        await DpapiSecretKeyStore(directory).read(),
        isA<SecretKeyUnavailable>(),
      );
    }, skip: !Platform.isWindows);
  });
}
