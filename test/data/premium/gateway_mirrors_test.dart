import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/premium/gateway_identity.dart';
import 'package:verqis_client/data/premium/gateway_mirrors.dart';

import '../storage/in_memory_secure_store.dart';
import 'fake_gateway_transport.dart';

/// `endpoints.json` as the storages served it: opens only under the gateway's
/// production key.
const String _servedList =
    'sDrVtp2CSkbN3zJ3x/gKO0jqJVshAJzfyNoBXpN4iX/FG278wzH1XinXJEKpgUqPx1/hTooPB'
    't+VYJpgNpPkUvB7L1ofYBqCAV6t4u+UJCVR7ZMTSZ1Nv/ApeosMIAlKJUw9QrobFsUo8ANXwB'
    'icVlZESd3RTd6n1T6DDIf7505EEbxVFB6SegpZOv68L03QefCP6QJ8ue/oBKvrM/e2RN0PRsM'
    '+Zm/lQoSU/PhnDRVG6sxjdFGzMmmk0oe6TprL94G+U6RL8eDzoiaHUlNTuxaLHODO/Cl4NZzm'
    'xWDklnWYN1s/iIpiS2o4j7oodFGgrnUI1i+o1DEygEIWEjdkZr+t1o7RNFR7wH/ORYV6/WDfk'
    'Jiw6NP2iGFSeZ/ydS6SegmzdSJq3ddJ6oH/IfYTOXHQzXkpjfVpKQXqo/8od84=';

/// A list sealed as the storages seal theirs.
String _sealed(List<Object?> entries) {
  final digest = SHA512Digest().process(
    Uint8List.fromList(utf8.encode(_identity.publicKeyPem.trim())),
  );
  final cipher =
      PaddedBlockCipherImpl(PKCS7Padding(), CBCBlockCipher(AESEngine()))..init(
        true,
        PaddedBlockCipherParameters<CipherParameters, CipherParameters>(
          ParametersWithIV<KeyParameter>(
            KeyParameter(Uint8List.sublistView(digest, 0, 32)),
            Uint8List.sublistView(digest, 32, 48),
          ),
          null,
        ),
      );
  return base64.encode(
    cipher.process(Uint8List.fromList(utf8.encode(jsonEncode(entries)))),
  );
}

final GatewayIdentity _identity = GatewayIdentity(
  publicKeyPem: testGatewayIdentity.publicKeyPem,
  storages: const ['https://one.example/list/', 'https://two.example/list/'],
);

void main() {
  group('openMirrorList', () {
    test(
      'opens the list the storages serve',
      () {
        final mirrors = openMirrorList(
          _servedList,
          GatewayIdentity.built?.publicKeyPem ?? '',
        );

        expect(mirrors, hasLength(6));
        expect(mirrors?.every((mirror) => mirror.scheme == 'https'), isTrue);
      },
      skip: GatewayIdentity.built == null
          ? 'the build was given no gateway identity'
          : false,
    );

    test('takes only https addresses, each ending in a slash', () {
      final mirrors = openMirrorList(
        _sealed([
          'https://a.example/',
          'https://b.example/base',
          'http://plain.example/',
          'not an address',
          7,
        ]),
        _identity.publicKeyPem,
      );

      expect(mirrors, [
        Uri.parse('https://a.example/'),
        Uri.parse('https://b.example/base/'),
      ]);
    });

    test('is null for what was not sealed with the gateway key', () {
      expect(
        openMirrorList(
          base64.encode(utf8.encode('["x"]')),
          _identity.publicKeyPem,
        ),
        isNull,
      );
      expect(
        openMirrorList('not base64 at all', _identity.publicKeyPem),
        isNull,
      );
    });
  });

  test('a service names its own list first, unpadded Base64URL', () {
    expect(mirrorListNames(service: 'amnezia-premium', country: 'RU'), [
      '${base64Url.encode(utf8.encode('endpoints-amnezia-premium-RU')).replaceAll('=', '')}.json',
      'endpoints.json',
    ]);
    expect(mirrorListNames(), ['endpoints.json']);
  });

  group('StoredGatewayMirrors', () {
    test('the service list wins, and is kept with its time', () async {
      final store = InMemorySecureStore();
      final asked = <Uri>[];
      final mirrors = StoredGatewayMirrors(
        () async => store,
        identity: _identity,
        fetch: (url, _) async {
          asked.add(url);
          return url.path.endsWith('endpoints.json')
              ? _sealed(['https://shared.example/'])
              : _sealed(['https://own.example/']);
        },
        health: (_, _) async => true,
        now: () => DateTime.utc(2026, 10, 15, 12),
      );

      final found = await mirrors.candidates(
        service: 'amnezia-premium',
        country: 'RU',
      );

      expect(found, [Uri.parse('https://own.example/')]);
      expect(asked.any((url) => url.path.endsWith('endpoints.json')), isFalse);
      final kept = switch (await store.load()) {
        Success(:final value) => jsonEncode(value),
        Failure() => fail('not kept'),
      };
      expect(kept, contains('"at"'));
    });

    test('a fresh list is not asked for again', () async {
      final store = InMemorySecureStore();
      var fetches = 0;
      var now = DateTime.utc(2026, 10, 15, 12);
      final mirrors = StoredGatewayMirrors(
        () async => store,
        identity: _identity,
        fetch: (_, _) async {
          fetches++;
          return _sealed(['https://a.example/']);
        },
        health: (_, _) async => true,
        now: () => now,
      );

      await mirrors.candidates();
      final first = fetches;
      now = now.add(const Duration(hours: 1));
      await mirrors.candidates();
      expect(fetches, first);

      now = now.add(listFreshFor);
      await mirrors.candidates();
      expect(fetches, greaterThan(first));
    });

    test('a kept list of any age serves when no storage answers', () async {
      final store = InMemorySecureStore();
      var reachable = true;
      var now = DateTime.utc(2026, 10, 15, 12);
      final mirrors = StoredGatewayMirrors(
        () async => store,
        identity: _identity,
        fetch: (_, _) async =>
            reachable ? _sealed(['https://kept.example/']) : null,
        health: (_, _) async => false,
        now: () => now,
      );
      await mirrors.candidates();

      reachable = false;
      now = now.add(const Duration(days: 30));

      expect(await mirrors.candidates(), [Uri.parse('https://kept.example/')]);
    });

    test('mirrors that answer their health check come first', () async {
      final mirrors = StoredGatewayMirrors(
        () async => InMemorySecureStore(),
        identity: _identity,
        fetch: (_, _) async =>
            _sealed(['https://silent.example/', 'https://alive.example/']),
        health: (url, _) async => url.host == 'alive.example',
      );

      expect(await mirrors.candidates(), [
        Uri.parse('https://alive.example/'),
        Uri.parse('https://silent.example/'),
      ]);
    });

    test('the address that answered is remembered', () async {
      final store = InMemorySecureStore();
      final mirrors = StoredGatewayMirrors(
        () async => store,
        identity: _identity,
      );

      await mirrors.prefer(Uri.parse('https://alive.example/'));

      expect(
        await StoredGatewayMirrors(
          () async => store,
          identity: _identity,
        ).preferred(),
        Uri.parse('https://alive.example/'),
      );
    });

    test('a build given no storages finds no list, at once', () async {
      final mirrors = StoredGatewayMirrors(
        () async => InMemorySecureStore(),
        identity: GatewayIdentity(
          publicKeyPem: _identity.publicKeyPem,
          storages: const [],
        ),
      );

      expect(
        await mirrors.candidates().timeout(const Duration(seconds: 1)),
        isEmpty,
      );
    });

    test('a storage whose fetch breaks counts as silent', () async {
      final mirrors = StoredGatewayMirrors(
        () async => InMemorySecureStore(),
        identity: _identity,
        fetch: (url, _) async => url.host == 'one.example'
            ? throw const SocketException('reset')
            : null,
        health: (_, _) async => true,
      );

      expect(
        await mirrors.candidates().timeout(const Duration(seconds: 1)),
        isEmpty,
      );
    });

    test('a stale list serves at once and is renewed behind it', () async {
      final store = InMemorySecureStore();
      var now = DateTime.utc(2026, 10, 15, 12);
      var served = 'https://old.example/';
      final mirrors = StoredGatewayMirrors(
        () async => store,
        identity: _identity,
        fetch: (_, _) async => _sealed([served]),
        health: (_, _) async => true,
        now: () => now,
      );
      await mirrors.candidates();

      now = now.add(listFreshFor);
      served = 'https://new.example/';

      expect(await mirrors.candidates(), [Uri.parse('https://old.example/')]);
      await pumpEventQueue();
      expect(await mirrors.candidates(), [Uri.parse('https://new.example/')]);
    });

    test('the first mirror alive is enough to go on', () async {
      final slow = Completer<bool>();
      final mirrors = StoredGatewayMirrors(
        () async => InMemorySecureStore(),
        identity: _identity,
        fetch: (_, _) async =>
            _sealed(['https://slow.example/', 'https://alive.example/']),
        health: (url, _) =>
            url.host == 'alive.example' ? Future.value(true) : slow.future,
      );

      expect(await mirrors.candidates().timeout(const Duration(seconds: 1)), [
        Uri.parse('https://alive.example/'),
        Uri.parse('https://slow.example/'),
      ]);
      slow.complete(false);
    });

    test('a route is forgotten only while it is still the one kept', () async {
      final store = InMemorySecureStore();
      final mirrors = StoredGatewayMirrors(
        () async => store,
        identity: _identity,
      );
      await mirrors.prefer(Uri.parse('https://new.example/'));

      await mirrors.forget(Uri.parse('https://old.example/'));
      expect(await mirrors.preferred(), Uri.parse('https://new.example/'));

      await mirrors.forget(Uri.parse('https://new.example/'));
      expect(await mirrors.preferred(), isNull);
    });

    test(
      'a route remembered while a list is fetched survives its save',
      () async {
        final store = InMemorySecureStore();
        final list = Completer<String?>();
        final mirrors = StoredGatewayMirrors(
          () async => store,
          identity: _identity,
          fetch: (_, _) => list.future,
          health: (_, _) async => true,
        );

        final found = mirrors.candidates();
        await pumpEventQueue();
        await mirrors.prefer(Uri.parse('https://alive.example/'));
        list.complete(_sealed(['https://a.example/']));
        await found;

        expect(await mirrors.preferred(), Uri.parse('https://alive.example/'));
      },
    );
  });
}
