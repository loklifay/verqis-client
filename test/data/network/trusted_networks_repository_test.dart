import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/network/trusted_networks_codec.dart';
import 'package:verqis_client/data/network/trusted_networks_repository.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/in_memory_secure_store.dart';

const NetworkFingerprint _home = NetworkFingerprint(
  transport: NetworkTransport.wifi,
  subnet: '192.168.1.0/24',
  gateway: '192.168.1.1',
);

const List<NetworkServerRule> _servers = [
  NetworkServerRule(
    transport: NetworkTransport.cellular,
    serverId: 'm',
    container: 'amnezia-xray',
  ),
  NetworkServerRule(
    transport: NetworkTransport.wifi,
    fingerprint: _home,
    serverId: 'h',
  ),
];

Future<Result<NetworkRules>> _saveServers(TrustedNetworksRepository into) =>
    into.change((rules) => (trusted: rules.trusted, servers: _servers));

Future<Result<NetworkRules>> _trustHome(TrustedNetworksRepository into) =>
    into.change(
      (rules) => (
        trusted: const [TrustedNetwork(fingerprint: _home)],
        servers: rules.servers,
      ),
    );

void main() {
  test('a server for a network reads back as itself', () {
    final document = <String, Object?>{
      NetworkKeys.servers: encodeNetworkServers(_servers),
    };

    expect(decodeNetworkServers(document), _servers);
  });

  test(
    'a rule stored before containers were named leaves it to the server',
    () {
      final rule = decodeNetworkServers({
        NetworkKeys.servers: [
          {NetworkKeys.transport: 'wifi', NetworkKeys.serverId: 'h'},
        ],
      }).single;

      expect((rule.serverId, rule.container), ('h', null));
    },
  );

  test('saving the trusted networks keeps the servers of networks', () async {
    final repository = TrustedNetworksRepository(InMemorySecureStore());
    await _saveServers(repository);

    await _trustHome(repository);

    final stored = switch (await repository.loadAll()) {
      Success(:final value) => value,
      Failure(:final failure) => fail('nothing was read: $failure'),
    };
    expect(stored.trusted.single.fingerprint, _home);
    expect(stored.servers, _servers);
  });

  test('two saves at once both land', () async {
    final repository = TrustedNetworksRepository(InMemorySecureStore());

    await Future.wait([_saveServers(repository), _trustHome(repository)]);

    final stored = switch (await repository.loadAll()) {
      Success(:final value) => value,
      Failure(:final failure) => fail('nothing was read: $failure'),
    };
    expect(stored.trusted, hasLength(1));
    expect(stored.servers, _servers);
  });
}
