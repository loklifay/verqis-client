import 'package:verqis_client/data/config/multihop_codec.dart';
import 'package:verqis_client/data/install/protocol_dependents.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

const WireGuardClientConfig _client = WireGuardClientConfig(
  hostName: '203.0.113.10',
  port: 55424,
  clientIp: '10.8.1.2',
  clientPrivateKey: 'client-key',
  serverPublicKey: 'server-key',
);

ContainerConfig _awg(String name) => ContainerConfig(
  containerName: name,
  protocolConfig: const AwgProtocolConfig(
    server: {},
    client: {},
    clientConfig: _client,
  ),
);

Server _server(String id, List<ContainerConfig> containers) => Server(
  id: id,
  name: 'Server $id',
  hostName: '203.0.113.10',
  containers: containers,
  defaultContainerName: containers.first.containerName,
);

const NetworkServerRule _wifiToHome = NetworkServerRule(
  transport: NetworkTransport.wifi,
  serverId: 'home',
);

void main() {
  final home = _server('home', [_awg('amnezia-awg2'), _awg('verqis-awg-alt')]);

  List<ProtocolDependent> dependentsOfHome(
    String containerName, {
    Server? server,
    List<Server> others = const [],
    List<NetworkServerRule> networkRules = const [],
  }) {
    final subject = server ?? home;
    return dependentsOf(
      server: subject,
      container: subject.tunnelContainerNamed(containerName)!,
      servers: [subject, ...others],
      networkRules: networkRules,
    );
  }

  group('a protocol nothing names', () {
    test('has no dependents', () {
      expect(
        dependentsOfHome(
          'amnezia-awg2',
          others: [
            _server('other', [_awg('amnezia-awg2')]),
          ],
        ),
        isEmpty,
      );
    });

    test('a neighbour of the same name on another server is not it', () {
      final other = _server('other', [
        _awg('amnezia-awg2').copyWith(
          clientEntry: const ClientEntry(
            serverId: 'elsewhere',
            container: 'amnezia-awg2',
          ),
        ),
      ]);

      expect(dependentsOfHome('amnezia-awg2', others: [other]), isEmpty);
    });
  });

  group('a protocol another server chains through', () {
    test('is the exit of a chain kept on the entry patch', () {
      final entry = _server('entry', [
        _awg('amnezia-awg2').withPatch(
          ServerPatchId.multihop,
          encodeMultihop(
            const MultihopLink(
              exitServerId: 'home',
              exitContainer: 'verqis-awg-alt',
              exitClientId: 'link-key',
              address: '10.8.2.9',
              config: '[Interface]',
            ),
          ),
        ),
      ]);

      final dependents = dependentsOfHome('verqis-awg-alt', others: [entry]);

      expect(dependents.single, isA<ChainExitDependent>());
      expect((dependents.single as ChainExitDependent).entry.id, 'entry');
      expect(dependentsOfHome('amnezia-awg2', others: [entry]), isEmpty);
    });

    test('is the exit of an XRay chain kept on the container', () {
      final entry = _server('entry', [
        _awg('amnezia-xray').copyWith(
          multihopExit: const MultihopExit(
            serverId: 'home',
            container: 'amnezia-awg2',
          ),
        ),
      ]);

      expect(
        dependentsOfHome('amnezia-awg2', others: [entry]).single,
        isA<ChainExitDependent>(),
      );
    });

    test('is the first hop of a chain the client builds', () {
      final exit = _server('exit', [
        _awg('amnezia-awg2').copyWith(
          clientEntry: const ClientEntry(
            serverId: 'home',
            container: 'amnezia-awg2',
          ),
        ),
      ]);

      final dependents = dependentsOfHome('amnezia-awg2', others: [exit]);

      expect(dependents.single, isA<ClientEntryDependent>());
      expect((dependents.single as ClientEntryDependent).server.id, 'exit');
    });

    test('is the spare first hop of such a chain', () {
      final exit = _server('exit', [
        _awg('amnezia-awg2').copyWith(
          clientEntry: const ClientEntry(
            serverId: 'elsewhere',
            container: 'amnezia-awg2',
          ),
          spareEntry: const ClientEntry(
            serverId: 'home',
            container: 'amnezia-awg2',
          ),
        ),
      ]);

      expect(
        dependentsOfHome('amnezia-awg2', others: [exit]).single,
        isA<ClientEntryDependent>(),
      );
    });
  });

  group('a protocol with a chain of its own', () {
    Server chainedTo(String exitServerId) => _server('home', [
      _awg('amnezia-awg2').withPatch(
        ServerPatchId.multihop,
        encodeMultihop(
          MultihopLink(
            exitServerId: exitServerId,
            exitContainer: 'amnezia-awg2',
            exitClientId: 'link-key',
            address: '10.8.2.9',
            config: '[Interface]',
          ),
        ),
      ),
    ]);

    test('waits until the chain is broken and its access revoked', () {
      final exit = _server('exit', [_awg('amnezia-awg2')]);

      final dependents = dependentsOfHome(
        'amnezia-awg2',
        server: chainedTo('exit'),
        others: [exit],
      );

      expect(dependents.single, isA<ChainOutDependent>());
      expect((dependents.single as ChainOutDependent).exit.id, 'exit');
    });

    test('to an exit already deleted here holds nothing back', () {
      expect(
        dependentsOfHome('amnezia-awg2', server: chainedTo('gone')),
        isEmpty,
      );
    });
  });

  group('a server a network is given', () {
    test('keeps its last protocol that connects', () {
      final single = _server('home', [_awg('amnezia-awg2')]);

      expect(
        dependentsOfHome(
          'amnezia-awg2',
          server: single,
          networkRules: [_wifiToHome],
        ).single,
        isA<NetworkRuleDependent>(),
      );
    });

    test('gives up one of two', () {
      expect(
        dependentsOfHome('amnezia-awg2', networkRules: [_wifiToHome]),
        isEmpty,
      );
    });

    test(
      'gives up the one the network names, as the other takes its place',
      () {
        expect(
          dependentsOfHome(
            'amnezia-awg2',
            networkRules: const [
              NetworkServerRule(
                transport: NetworkTransport.wifi,
                serverId: 'home',
                container: 'amnezia-awg2',
              ),
            ],
          ),
          isEmpty,
        );
      },
    );

    test('gives up one that never connected', () {
      final withUnsupported = _server('home', [
        _awg('amnezia-awg2'),
        const ContainerConfig(
          containerName: 'amnezia-openvpn',
          protocolConfig: OpaqueProtocolConfig(
            server: {},
            client: {},
            protocolName: 'openvpn',
          ),
        ),
      ]);

      expect(
        dependentsOfHome(
          'amnezia-openvpn',
          server: withUnsupported,
          networkRules: [_wifiToHome],
        ),
        isEmpty,
      );
    });

    test('a network given another server holds nothing back', () {
      final single = _server('home', [_awg('amnezia-awg2')]);

      expect(
        dependentsOfHome(
          'amnezia-awg2',
          server: single,
          networkRules: const [
            NetworkServerRule(
              transport: NetworkTransport.wifi,
              serverId: 'other',
            ),
          ],
        ),
        isEmpty,
      );
    });
  });
}
