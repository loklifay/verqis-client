import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/subscription/device_identity.dart';

import '../storage/in_memory_secure_store.dart';

Future<List<int>> _secretOf(InMemorySecureStore store) async =>
    switch (await loadDeviceSecret(store)) {
      Success(:final value) => value,
      Failure(:final failure) => fail('no secret: $failure'),
    };

void main() {
  group('the device a subscription may name', () {
    test('keeps the secret it minted once', () async {
      final store = InMemorySecureStore();

      final first = await _secretOf(store);
      final second = await _secretOf(store);

      expect(first, hasLength(32));
      expect(second, first);
      expect(store.saves, 1);
    });

    test('is one id per provider, whatever token its address carries', () {
      final identity = DeviceIdentity(
        secret: List<int>.filled(32, 7),
        system: 'Android',
        release: '16',
      );

      final one = identity.headersFor(Uri.parse('https://panel.example/a'));
      final again = identity.headersFor(Uri.parse('https://PANEL.example/b'));
      final other = identity.headersFor(Uri.parse('https://other.example/a'));

      expect(one['x-hwid'], hasLength(32));
      expect(again['x-hwid'], one['x-hwid']);
      expect(other['x-hwid'], isNot(one['x-hwid']));
      expect(one['x-device-id'], one['x-hwid']);
      expect(one['x-device-os'], 'Android');
      expect(one['x-ver-os'], '16');
    });

    test('leaves a release it does not know unsaid', () {
      final identity = DeviceIdentity(
        secret: List<int>.filled(32, 7),
        system: 'Linux',
      );

      expect(
        identity.headersFor(Uri.parse('https://panel.example')),
        isNot(contains('x-ver-os')),
      );
    });
  });
}
