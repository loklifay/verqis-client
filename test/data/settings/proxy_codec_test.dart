import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/settings/proxy_codec.dart';
import 'package:verqis_client/data/settings/proxy_repository.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';

import '../storage/in_memory_secure_store.dart';

void main() {
  group('the proxy profile on disk', () {
    test('survives a round trip whole', () {
      const profile = ProxyProfile(
        mode: ProxyMode.share,
        port: 1081,
        user: 'someone',
        password: 'secret',
        rulesApply: false,
      );

      expect(decodeProxyProfile(encodeProxyProfile(profile)), profile);
    });

    test('reads an empty document as a session that raises an adapter', () {
      expect(decodeProxyProfile(const {}), ProxyProfile.disabled);
    });

    test('takes a missing rules switch for the default', () {
      expect(decodeProxyProfile(const {'mode': 'loopback'}).rulesApply, isTrue);
    });

    test('refuses a port outside the range and keeps the offered one', () {
      final profile = decodeProxyProfile(const {
        'mode': 'loopback',
        'port': 70000,
      });

      expect(profile.port, defaultProxyPort);
    });

    test('is kept in its own document', () async {
      final store = InMemorySecureStore();
      final repository = ProxyRepository(InMemorySecureStore());

      await ProxyRepository(store).save(
        const ProxyProfile(mode: ProxyMode.loopback, user: 'a', password: 'b'),
      );
      final loaded = await ProxyRepository(store).load();

      expect(loaded, isA<Success<ProxyProfile>>());
      expect((loaded as Success<ProxyProfile>).value.user, 'a');
      expect(
        await repository.load(),
        isA<Success<ProxyProfile>>().having(
          (result) => result.value,
          'value',
          ProxyProfile.disabled,
        ),
      );
    });
  });

  group('the block the config carries', () {
    test('is absent for a session that raises an adapter', () {
      expect(proxyConfigBlock(ProxyProfile.disabled), isNull);
    });

    test('carries the mode, the port and the credentials', () {
      final block = proxyConfigBlock(
        const ProxyProfile(
          mode: ProxyMode.share,
          port: 1080,
          user: 'someone',
          password: 'secret',
        ),
      );

      expect(block, <String, Object?>{
        'mode': 'share',
        'port': 1080,
        'user': 'someone',
        'password': 'secret',
        'rules': true,
      });
    });
  });

  group('what a running session reports', () {
    test('is nothing for a session that raised an adapter', () {
      expect(decodeProxySession(null), ProxySession.none);
      expect(decodeProxySession(const {'listening': ''}), ProxySession.none);
    });

    test('is the address as it was bound', () {
      final session = decodeProxySession(const {'listening': '127.0.0.1:1080'});

      expect(session.running, isTrue);
      expect(session.address, '127.0.0.1:1080');
    });

    test('names this machine on its network in the sharing mode', () {
      final session = decodeProxySession(const {
        'listening': '0.0.0.0:1080',
        'shared': true,
        'reachable': '192.168.1.14',
      });

      expect(session.address, '192.168.1.14:1080');
    });

    test('brackets an IPv6 address of this machine before the port', () {
      final session = decodeProxySession(const {
        'listening': '0.0.0.0:1080',
        'shared': true,
        'reachable': 'fd00::14',
      });

      expect(session.address, '[fd00::14]:1080');
    });

    test('names each network it stands on, and a chosen one while it stands '
        'there', () {
      final session = decodeProxySession(const {
        'listening': '0.0.0.0:1080',
        'shared': true,
        'reachable': '192.168.1.14',
        'addresses': [
          {'address': '192.168.1.14', 'transport': 'wifi'},
          {'address': '10.0.0.20', 'transport': 'ethernet'},
          {'address': '10.9.0.2', 'transport': 'satellite'},
          {'address': '10.7.0.2'},
        ],
      });

      expect(session.addresses, const [
        ProxyAddress(address: '192.168.1.14', transport: NetworkTransport.wifi),
        ProxyAddress(
          address: '10.0.0.20',
          transport: NetworkTransport.ethernet,
        ),
        ProxyAddress(address: '10.9.0.2', transport: NetworkTransport.other),
      ]);
      expect(session.addressVia('10.0.0.20'), '10.0.0.20:1080');
      expect(session.addressVia('172.16.0.4'), '192.168.1.14:1080');
      expect(session.addressVia(null), '192.168.1.14:1080');
    });

    test('falls back to the bound address where nothing answered', () {
      final session = decodeProxySession(const {
        'listening': '0.0.0.0:1080',
        'shared': true,
      });

      expect(session.address, '0.0.0.0:1080');
    });

    test('counts the clients where the engine does, and not otherwise', () {
      expect(
        decodeProxySession(const {'listening': '0.0.0.0:1080', 'clients': 2})
            .clients,
        2,
      );
      expect(
        decodeProxySession(const {'listening': '0.0.0.0:1080'}).clients,
        isNull,
      );
      expect(
        decodeProxySession(const {'listening': '0.0.0.0:1080', 'clients': -1})
            .clients,
        isNull,
      );
    });
  });
}
