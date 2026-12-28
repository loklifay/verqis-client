import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/storage/secure_store.dart';

import '../storage/in_memory_secure_store.dart';

const String _host = '203.0.113.10';
const String _other = '198.51.100.7';
const String _ed25519 = 'ssh-ed25519';
const String _ecdsa = 'ecdsa-sha2-nistp256';
const String _saved = 'SHA256:saved';
const StorageFailure _unreadable = StorageFailure(
  StorageFailureReason.unreadable,
);
const StorageFailure _unwritten = StorageFailure(
  StorageFailureReason.writeFailed,
);

void main() {
  late InMemorySecureStore store;
  late KnownHostsRepository knownHosts;

  setUp(() {
    store = InMemorySecureStore(
      entries: {
        StorageKeys.knownHosts: {
          _host: {_ed25519: _saved},
        },
      },
    );
    knownHosts = KnownHostsRepository(store);
  });

  group('KnownHostsRepository', () {
    test('a host seen before is let in with the key it had', () async {
      expect(await knownHosts.admit(_host, _ed25519, _saved), isTrue);
      expect(store.saves, 0);
    });

    test('a host whose key changed is refused', () async {
      expect(await knownHosts.admit(_host, _ed25519, 'SHA256:other'), isFalse);
      expect(await knownHosts.fingerprintOf(_host), _saved);
    });

    test('a known host showing a type it never showed is refused', () async {
      expect(await knownHosts.admit(_host, _ecdsa, 'SHA256:other'), isFalse);
      expect(await knownHosts.knownTypes(_host), {_ed25519});
    });

    test('the RSA signature algorithms are one key', () async {
      await knownHosts.admit(_other, 'rsa-sha2-512', 'SHA256:rsa');

      expect(await knownHosts.knownTypes(_other), {'ssh-rsa'});
      expect(
        await knownHosts.admit(_other, 'rsa-sha2-256', 'SHA256:rsa'),
        isTrue,
      );
    });

    test('a new host is trusted once its key is kept', () async {
      expect(await knownHosts.admit(_other, _ed25519, 'SHA256:new'), isTrue);

      final reread = KnownHostsRepository(store);
      expect(await reread.fingerprintOf(_other), 'SHA256:new');
      expect(await reread.fingerprintOf(_host), _saved);
    });

    test('a key kept before its type was is matched by fingerprint, '
        'then kept with the type', () async {
      store = InMemorySecureStore(
        entries: {
          StorageKeys.knownHosts: {_host: _saved},
        },
      );
      knownHosts = KnownHostsRepository(store);
      expect(await knownHosts.knownTypes(_host), isEmpty);

      expect(await knownHosts.admit(_host, _ecdsa, _saved), isTrue);

      expect(await KnownHostsRepository(store).knownTypes(_host), {_ecdsa});
    });

    test('a key kept before its type was still refuses another', () async {
      store = InMemorySecureStore(
        entries: {
          StorageKeys.knownHosts: {_host: _saved},
        },
      );
      knownHosts = KnownHostsRepository(store);

      expect(await knownHosts.admit(_host, _ecdsa, 'SHA256:other'), isFalse);
      expect(await knownHosts.fingerprintOf(_host), _saved);
    });

    test('a trusted key joins the types the host already has', () async {
      await knownHosts.trust(
        const HostKeySighting(
          hostName: _host,
          type: _ecdsa,
          fingerprint: 'SHA256:ecdsa',
        ),
      );

      expect(await knownHosts.knownTypes(_host), {_ed25519, _ecdsa});
      expect(await knownHosts.admit(_host, _ed25519, _saved), isTrue);
    });

    test('an unreadable document is not taken for an empty one', () async {
      store.loadFailure = _unreadable;

      await expectLater(
        knownHosts.admit(_host, _ed25519, 'SHA256:other'),
        throwsA(_unreadable),
      );
      expect(store.saves, 0);
    });

    test('a new host is not trusted when its key is not kept', () async {
      store.saveFailure = _unwritten;

      await expectLater(
        knownHosts.admit(_other, _ed25519, 'SHA256:new'),
        throwsA(_unwritten),
      );
    });

    test('a machine at a new address keeps proving its key', () async {
      await knownHosts.carry(from: _host, to: _other);

      expect(await knownHosts.admit(_other, _ed25519, _saved), isTrue);
      expect(await knownHosts.admit(_other, _ed25519, 'SHA256:other'), isFalse);
    });

    test('a key already kept for the new address stays', () async {
      await knownHosts.admit(_other, _ed25519, 'SHA256:new');

      await knownHosts.carry(from: _host, to: _other);

      expect(await knownHosts.fingerprintOf(_other), 'SHA256:new');
    });

    test('a forgotten host takes whatever key it shows next', () async {
      await knownHosts.forget(_host);

      expect(await knownHosts.admit(_host, _ecdsa, 'SHA256:other'), isTrue);
    });
  });

  group('ConfirmingHostKeys', () {
    late ConfirmingHostKeys confirming;

    setUp(() => confirming = ConfirmingHostKeys(knownHosts));

    test('an unknown host waits for a person and keeps nothing', () async {
      await expectLater(
        confirming.admit(_other, 'rsa-sha2-512', 'SHA256:new'),
        throwsA(const SshFailure(SshFailureReason.hostKeyUnconfirmed)),
      );

      expect(
        confirming.sighting,
        const HostKeySighting(
          hostName: _other,
          type: 'ssh-rsa',
          fingerprint: 'SHA256:new',
        ),
      );
      expect(store.saves, 0);
    });

    test('a known host is let in as before', () async {
      expect(await confirming.admit(_host, _ed25519, _saved), isTrue);
      expect(await confirming.admit(_host, _ecdsa, _saved), isFalse);
      expect(confirming.sighting, isNull);
    });

    test('a trusted sighting lets the host in next time', () async {
      await expectLater(
        confirming.admit(_other, _ed25519, 'SHA256:new'),
        throwsA(isA<SshFailure>()),
      );

      if (confirming.sighting case final sighting?) {
        await knownHosts.trust(sighting);
      }

      expect(await confirming.admit(_other, _ed25519, 'SHA256:new'), isTrue);
    });
  });
}
