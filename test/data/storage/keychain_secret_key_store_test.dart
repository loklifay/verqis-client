import 'dart:convert';

import 'package:verqis_client/data/storage/keychain_secret_key_store.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _keychain = MethodChannel(
  'plugins.it_nomads.com/flutter_secure_storage',
);

const List<int> _key = [1, 2, 3, 4];

Map<String, Object?> _status(String state, String reason) => {
  'state': state,
  'reason': reason,
  'entryCount': 1,
  'willDiscardOnNextAccess': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  const KeychainSecretKeyStore store = KeychainSecretKeyStore();

  late List<String> calls;

  void keychain(Future<Object?> Function(MethodCall call) answer) {
    messenger.setMockMethodCallHandler(_keychain, (call) {
      calls.add(call.method);
      return answer(call);
    });
  }

  setUp(() => calls = <String>[]);

  tearDown(() => messenger.setMockMethodCallHandler(_keychain, null));

  test('the key under the name comes back', () async {
    keychain(
      (call) async => call.method == 'read' ? base64.encode(_key) : null,
    );

    expect(
      await store.read(),
      isA<SecretKeyFound>().having((answer) => answer.bytes, 'bytes', _key),
    );
  });

  test('a keychain holding nothing is a first run', () async {
    keychain((call) async => null);

    expect(await store.read(), isA<SecretKeyAbsent>());
    expect(calls, <String>['read', 'checkUpgradeStatus']);
  });

  /// The plugin keeps a marker of what it could not read.
  test('data left without its key material is a loss', () async {
    keychain(
      (call) async => call.method == 'checkUpgradeStatus'
          ? _status('legacyDataUnreadable', 'missingKeyMaterial')
          : null,
    );

    expect(await store.read(), isA<SecretKeyLost>());
  });

  test('data an earlier read discarded is a loss too', () async {
    keychain(
      (call) async => call.method == 'checkUpgradeStatus'
          ? _status('legacyDataDiscarded', 'none')
          : null,
    );

    expect(await store.read(), isA<SecretKeyLost>());
  });

  test('data the plugin would not touch is not an empty keychain', () async {
    keychain(
      (call) async => call.method == 'checkUpgradeStatus'
          ? _status('unknown', 'authenticationRequired')
          : null,
    );

    expect(await store.read(), isA<SecretKeyUnavailable>());
  });

  test('a keychain that will not open is not an empty one', () async {
    keychain((call) async => throw PlatformException(code: 'KeyringLocked'));

    expect(await store.read(), isA<SecretKeyUnavailable>());
  });

  test('a failed read over orphaned data is still a loss', () async {
    keychain(
      (call) async => call.method == 'checkUpgradeStatus'
          ? _status('legacyDataUnreadable', 'missingKeyMaterial')
          : throw PlatformException(code: 'StorageError'),
    );

    expect(await store.read(), isA<SecretKeyLost>());
  });

  test('a platform without the plugin answers the same', () async {
    expect(await store.read(), isA<SecretKeyUnavailable>());
  });

  test('a value that is not a key is a loss', () async {
    keychain((call) async => call.method == 'read' ? '~~~~' : null);

    expect(await store.read(), isA<SecretKeyLost>());
  });

  test('the key is written under the name the original used', () async {
    String? name;
    String? value;
    keychain((call) async {
      if (call.arguments case {
        'key': final String key,
        'value': final String written,
      }) {
        name = key;
        value = written;
      }
      return null;
    });

    expect(await store.write(_key), isTrue);
    expect(name, 'amnezia.storage.key');
    expect(value, base64.encode(_key));
  });

  test('a keychain that refuses the key says so', () async {
    keychain((call) async => throw PlatformException(code: 'StorageError'));

    expect(await store.write(_key), isFalse);
  });
}
