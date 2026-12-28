import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/awg_generator.dart';
import 'package:verqis_client/data/install/second_entrance.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

const ServerCredentials _root = ServerCredentials(
  userName: 'root',
  secretData: 'secret',
);

ContainerConfig _entrance(
  String name, {
  String subnet = '10.8.1.0',
  String port = '55424',
}) => ContainerConfig(
  containerName: name,
  protocolConfig: AwgProtocolConfig(
    server: {
      ConfigKeys.subnetAddress: subnet,
      ConfigKeys.subnetCidr: '24',
      ConfigKeys.port: port,
    },
    client: const {},
  ),
);

Server _server(
  List<ContainerConfig> containers, {
  String? defaultContainerName,
  ServerCredentials? credentials = _root,
}) => Server(
  id: 'server',
  name: 'Server',
  hostName: '203.0.113.10',
  containers: containers,
  defaultContainerName:
      defaultContainerName ?? containers.firstOrNull?.containerName,
  credentials: credentials,
);

void main() {
  group('a machine that can take a second entrance', () {
    test('is one that already has a first and can be reached', () {
      expect(
        canAddSecondEntrance(_server([_entrance('amnezia-awg2')])),
        isTrue,
      );
    });

    test('is not one without SSH access', () {
      expect(
        canAddSecondEntrance(
          _server([_entrance('amnezia-awg2')], credentials: null),
        ),
        isFalse,
      );
    });

    test('is not one that already has two', () {
      expect(
        canAddSecondEntrance(
          _server([
            _entrance('amnezia-awg2'),
            _entrance('verqis-awg-alt', subnet: '10.8.2.0', port: '55425'),
          ]),
        ),
        isFalse,
      );
    });

    test('is not one running no AmneziaWG at all', () {
      final xray = ContainerConfig(
        containerName: 'amnezia-xray',
        protocolConfig: XrayProtocolConfig(
          server: const {},
          client: const {},
          protocolName: VpnProtocol.xray.wireName,
        ),
      );

      expect(canAddSecondEntrance(_server([xray])), isFalse);
    });
  });

  group('a machine with only one way in', () {
    test('is one of ours on its first entrance with no range', () {
      expect(hasOnlyOneWayIn(_server([_entrance('amnezia-awg2')])), isTrue);
    });

    test('is not one with a spare entrance', () {
      expect(
        hasOnlyOneWayIn(
          _server([
            _entrance('amnezia-awg2'),
            _entrance('verqis-awg-alt', subnet: '10.8.2.0', port: '55425'),
          ]),
        ),
        isFalse,
      );
    });

    test('is not one the session reaches by another protocol', () {
      final xray = ContainerConfig(
        containerName: 'amnezia-xray',
        protocolConfig: XrayProtocolConfig(
          server: const {},
          client: const {},
          protocolName: VpnProtocol.xray.wireName,
        ),
      );

      expect(
        hasOnlyOneWayIn(
          _server([
            _entrance('amnezia-awg2'),
            xray,
          ], defaultContainerName: 'amnezia-xray'),
        ),
        isFalse,
      );
    });

    test('is not one nobody here can add an entrance to', () {
      expect(
        hasOnlyOneWayIn(
          _server([_entrance('amnezia-awg2')], credentials: null),
        ),
        isFalse,
      );
    });
  });

  group('which entrance came first', () {
    test('is the one the connect button points at', () {
      final server = _server([
        _entrance('verqis-awg-alt', subnet: '10.8.2.0', port: '55425'),
        _entrance('amnezia-awg2'),
      ], defaultContainerName: 'amnezia-awg2');

      expect(firstEntranceOf(server)?.containerName, 'amnezia-awg2');
      expect(secondEntranceOf(server)?.containerName, 'verqis-awg-alt');
    });

    test('is never the spare, whatever the default says', () {
      final server = _server([
        _entrance('verqis-awg-alt', subnet: '10.8.2.0', port: '55425'),
        _entrance('amnezia-awg2'),
      ], defaultContainerName: 'verqis-awg-alt');

      expect(firstEntranceOf(server)?.containerName, 'amnezia-awg2');
    });
  });

  group('the containers offered as the default', () {
    ContainerConfig ready(String name) => ContainerConfig(
      containerName: name,
      protocolConfig: const AwgProtocolConfig(
        server: {},
        client: {},
        clientConfig: WireGuardClientConfig(
          hostName: '203.0.113.10',
          port: 55424,
          clientIp: '10.8.1.2',
          clientPrivateKey: 'private',
          serverPublicKey: 'public',
        ),
      ),
    );

    test('leave the spare out while a first entrance stands', () {
      final server = _server([
        ready('amnezia-awg2'),
        ready('verqis-awg-alt'),
        ready('amnezia-xray'),
      ]);

      expect(
        defaultContainerChoices(server).map((entry) => entry.containerName),
        ['amnezia-awg2', 'amnezia-xray'],
      );
    });

    test('leave out a container with no client half', () {
      final server = _server([
        _entrance('amnezia-awg2'),
        ready('amnezia-xray'),
      ]);

      expect(
        defaultContainerChoices(server).map((entry) => entry.containerName),
        ['amnezia-xray'],
      );
    });
  });

  group('the subnet offered to a second entrance', () {
    test('is the block after the one the first entrance holds', () {
      expect(
        nextFreeAwgSubnet(_server([_entrance('amnezia-awg2')])),
        '10.8.2.0',
      );
    });

    test('steps over a block something else already holds', () {
      final server = _server([
        _entrance('amnezia-awg2'),
        _entrance('amnezia-wireguard', subnet: '10.8.2.0', port: '51820'),
      ]);

      expect(nextFreeAwgSubnet(server), '10.8.3.0');
    });

    test('follows the first entrance wherever it sits', () {
      expect(
        nextFreeAwgSubnet(
          _server([_entrance('amnezia-awg2', subnet: '10.9.5.0')]),
        ),
        '10.9.6.0',
      );
    });
  });

  group('the port offered to a second entrance', () {
    test('is the one after the first entrance', () {
      expect(nextFreeAwgPort(_server([_entrance('amnezia-awg2')])), '55425');
    });

    test('steps over a port another container publishes', () {
      final server = _server([
        _entrance('amnezia-awg2'),
        _entrance('amnezia-wireguard', subnet: '10.8.9.0', port: '55425'),
      ]);

      expect(nextFreeAwgPort(server), '55426');
    });
  });

  group('a subnet typed by hand', () {
    final server = _server([
      _entrance('amnezia-awg2'),
      _entrance('verqis-awg-alt', subnet: '10.8.2.0', port: '55425'),
    ]);

    test('names the entrance already sitting on it', () {
      expect(
        entranceOnSubnet(server, '10.8.1.0')?.containerName,
        'amnezia-awg2',
      );
    });

    test('does not collide with the entrance being edited', () {
      expect(
        entranceOnSubnet(server, '10.8.2.0', exceptContainer: 'verqis-awg-alt'),
        isNull,
      );
    });

    test('is free when nobody holds it', () {
      expect(entranceOnSubnet(server, '10.8.7.0'), isNull);
    });
  });

  group('the parameters a further protocol starts from', () {
    test('step off the subnet the first entrance holds', () async {
      final parameters = await addedContainerParameters(
        _server([_entrance('amnezia-awg2')]),
        DockerContainer.wireGuard,
      );

      expect(readString(parameters, ConfigKeys.subnetAddress), '10.8.2.0');
      expect(readString(parameters, ConfigKeys.port), '51820');
    });

    test('keep the default subnet while nobody holds it', () async {
      final parameters = await addedContainerParameters(
        _server([_entrance('amnezia-awg2', subnet: '10.9.5.0')]),
        DockerContainer.wireGuard,
      );

      expect(readString(parameters, ConfigKeys.subnetAddress), '10.8.1.0');
    });

    test('are those of the spare entrance for the spare entrance', () async {
      final parameters = await addedContainerParameters(
        _server([_entrance('amnezia-awg2')]),
        DockerContainer.awgAlt,
      );

      expect(readString(parameters, ConfigKeys.port), '55425');
      expect(readString(parameters, ConfigKeys.subnetAddress), '10.8.2.0');
    });
  });

  group('the parameters a second entrance starts from', () {
    test('carry the free port and the free subnet', () async {
      final parameters = await secondEntranceParameters(
        _server([_entrance('amnezia-awg2')]),
      );

      expect(readString(parameters, ConfigKeys.port), '55425');
      expect(readString(parameters, ConfigKeys.subnetAddress), '10.8.2.0');
    });

    test('carry a set the container can actually write', () async {
      final parameters = await secondEntranceParameters(
        _server([_entrance('amnezia-awg2')]),
      );
      final allowed = containerObfuscationKeys(DockerContainer.awgAlt);

      final carried = ConfigKeys.awgProtocolKeys.where(
        (key) => readString(parameters, key) != null,
      );
      expect(carried, isNotEmpty);
      expect(carried.where((key) => !allowed.contains(key)), isEmpty);
    });
  });
}
