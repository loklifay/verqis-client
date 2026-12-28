import 'dart:io';

import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/fallback_scope.dart';
import 'package:verqis_client/domain/server/knock.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:flutter_test/flutter_test.dart';

ContainerConfig _container(String name, {bool withClient = false}) =>
    ContainerConfig(
      containerName: name,
      protocolConfig: AwgProtocolConfig(
        server: const {'port': '55424'},
        client: const {},
        clientConfig: withClient
            ? const WireGuardClientConfig(
                hostName: '203.0.113.10',
                port: 55424,
                clientIp: '10.8.1.2',
                clientPrivateKey: 'private',
                serverPublicKey: 'public',
              )
            : null,
      ),
    );

Server _server({List<ContainerConfig> containers = const []}) => Server(
  id: 'stored',
  name: 'My server',
  hostName: '203.0.113.10',
  containers: containers,
  defaultContainerName: 'amnezia-awg2',
  credentials: const ServerCredentials(userName: 'root', secretData: 'secret'),
  dns1: '1.1.1.1',
);

/// Every field away from its default, so one left behind shows.
final Server _full = Server(
  id: 'stored',
  name: 'My server',
  hostName: '203.0.113.10',
  containers: [_container('amnezia-awg2'), _container('amnezia-xray')],
  defaultContainerName: 'amnezia-awg2',
  credentials: const ServerCredentials(userName: 'root', secretData: 'secret'),
  dns1: '1.1.1.1',
  dns2: '1.0.0.1',
  icon: const FlagIcon('nl'),
  accessKey: 'ssh-ed25519 AAAA',
  publicHost: 'vpn.example.com',
  hidden: true,
  knock: const ServerKnock(allowed: true),
  fallbackScope: FallbackScope.server,
  namesOnDeviceUntil: DateTime.utc(2026, 11, 28, 12),
  raw: const {'unknown': 1},
);

Map<String, Object?> _fieldsOf(Server server) => {
  'id': server.id,
  'name': server.name,
  'hostName': server.hostName,
  'containers': server.containers,
  'defaultContainerName': server.defaultContainerName,
  'credentials': server.credentials,
  'dns1': server.dns1,
  'dns2': server.dns2,
  'icon': server.icon,
  'accessKey': server.accessKey,
  'publicHost': server.publicHost,
  'hidden': server.hidden,
  'knock': server.knock,
  'fallbackScope': server.fallbackScope,
  'namesOnDeviceUntil': server.namesOnDeviceUntil,
  'raw': server.raw,
};

/// [changed] differs from [before] in [fields] and nowhere else.
void _expectOnly(
  Server changed,
  Map<String, Object?> fields, {
  Server? before,
}) => expect(_fieldsOf(changed), {..._fieldsOf(before ?? _full), ...fields});

void main() {
  group('a changed server carries every other field', () {
    final awg = _full.containers.first;
    final xray = _full.containers.last;

    test('the fields compared here are all the fields there are', () {
      final source = File('lib/domain/server/server.dart').readAsStringSync();
      final constructor = RegExp(
        r'const Server\(\{(.*?)\}\);',
        dotAll: true,
      ).firstMatch(source)?.group(1);

      expect(
        RegExp(r'this\.(\w+)')
            .allMatches(constructor ?? '')
            .map((match) => match.group(1)),
        unorderedEquals(_fieldsOf(_full).keys),
      );
    });

    test('a copy without a change', () => _expectOnly(_full.copyWith(), {}));

    test('a container folded in', () {
      final installed = _container('amnezia-wireguard');

      _expectOnly(
        _full.withContainers([
          installed,
        ], defaultContainerName: 'amnezia-wireguard'),
        {
          'containers': [awg, xray, installed],
          'defaultContainerName': 'amnezia-wireguard',
        },
      );
    });

    test('a container replaced in its place, one of no name here ignored', () {
      final replaced = _container('amnezia-awg2', withClient: true);

      _expectOnly(_full.withContainer(replaced), {
        'containers': [replaced, xray],
      });
      _expectOnly(_full.withContainer(_container('amnezia-wireguard')), {});
    });

    test('a container taken away, the default remembered', () {
      _expectOnly(_full.withoutContainer('amnezia-awg2'), {
        'containers': [xray],
      });
    });

    test('a service put last', () {
      final service = _container('amnezia-socks5proxy');

      _expectOnly(_full.withService(service), {
        'containers': [awg, xray, service],
      });
    });

    test('the default chosen and taken away', () {
      _expectOnly(_full.withDefaultContainer('amnezia-xray'), {
        'defaultContainerName': 'amnezia-xray',
      });
      _expectOnly(_full.withoutDefaultContainer(), {
        'defaultContainerName': null,
      });
    });

    test('a move leaves the key of the old machine behind', () {
      const credentials = ServerCredentials(
        userName: 'admin',
        secretData: 'new',
      );

      _expectOnly(
        _full.movedTo(hostName: '198.51.100.7', credentials: credentials),
        {
          'hostName': '198.51.100.7',
          'credentials': credentials,
          'accessKey': null,
        },
      );
    });

    test('another endpoint moves the machine only when it moved', () {
      final named = _full.copyWith(name: _full.hostName);

      _expectOnly(
        named.withConnectionEndpoint(
          hostName: '198.51.100.7',
          containers: [xray],
        ),
        {
          'containers': [xray],
        },
        before: named,
      );
      _expectOnly(
        named.withConnectionEndpoint(
          hostName: '198.51.100.7',
          containers: [xray],
          machineMoved: true,
        ),
        {
          'name': '198.51.100.7',
          'hostName': '198.51.100.7',
          'containers': [xray],
        },
        before: named,
      );
      _expectOnly(
        _full.withConnectionEndpoint(
          hostName: '198.51.100.7',
          containers: [xray],
          machineMoved: true,
        ),
        {
          'hostName': '198.51.100.7',
          'containers': [xray],
        },
      );
    });

    test('an edited file brings its resolvers, none included', () {
      final edited = _container('amnezia-awg2', withClient: true);

      _expectOnly(
        _full.withEditedFile(
          hostName: '198.51.100.7',
          container: edited,
          dns1: '9.9.9.9',
          dns2: null,
        ),
        {
          'hostName': '198.51.100.7',
          'containers': [edited, xray],
          'dns1': '9.9.9.9',
          'dns2': null,
        },
      );
      _expectOnly(
        _full.withEditedFile(
          hostName: _full.hostName,
          container: awg,
          dns1: null,
          dns2: null,
        ),
        {'dns1': null, 'dns2': null},
      );
    });
  });

  group('servers by id', () {
    Server named(String id, String name) =>
        Server(id: id, name: name, hostName: '', containers: const []);

    test('come in the order asked, the first of a repeated id', () {
      final servers = [
        named('a', 'first'),
        named('b', 'second'),
        named('a', 'again'),
      ];

      expect(
        servers.withIds(['b', 'gone', 'a', 'b']).map((server) => server.name),
        ['second', 'first', 'second'],
      );
      expect(servers.withIds(const []), isEmpty);
    });

    test('are found in one pass over the list', () {
      var visited = 0;
      final servers = List.generate(100, (index) => named('$index', '')).map((
        server,
      ) {
        visited += 1;
        return server;
      });

      servers.withIds([for (var index = 99; index >= 0; index--) '$index']);

      expect(visited, 100);
    });
  });

  group('folding an installed container in', () {
    test('keeps the identity the stored server already has', () {
      final merged = _server(containers: [_container('amnezia-awg2')])
          .copyWith(hidden: true, fallbackScope: FallbackScope.server)
          .withContainers([
            _container('amnezia-wireguard'),
          ], defaultContainerName: 'amnezia-wireguard');

      expect(merged.id, 'stored');
      expect(merged.hidden, isTrue);
      expect(merged.fallbackScope, FallbackScope.server);
      expect(merged.name, 'My server');
      expect(merged.credentials?.userName, 'root');
      expect(merged.dns1, '1.1.1.1');
    });

    test('adds the new container and makes it the default', () {
      final merged = _server(containers: [_container('amnezia-awg2')])
          .withContainers([
            _container('amnezia-wireguard'),
          ], defaultContainerName: 'amnezia-wireguard');

      expect(merged.containers.map((entry) => entry.containerName), [
        'amnezia-awg2',
        'amnezia-wireguard',
      ]);
      expect(merged.defaultContainerName, 'amnezia-wireguard');
    });

    test('replaces a container of the same name instead of doubling it', () {
      final merged = _server(containers: [_container('amnezia-awg2')])
          .withContainers([
            _container('amnezia-awg2', withClient: true),
          ], defaultContainerName: 'amnezia-awg2');

      expect(merged.containers, hasLength(1));
      expect(merged.defaultContainer!.isConnectable, isTrue);
    });
  });

  group('choosing the default container', () {
    test('points the default at the chosen tunnel and keeps the rest', () {
      final chosen = _server(
        containers: [_container('amnezia-awg2'), _container('amnezia-xray')],
      ).copyWith(hidden: true).withDefaultContainer('amnezia-xray');

      expect(chosen.defaultContainer?.containerName, 'amnezia-xray');
      expect(chosen.containers, hasLength(2));
      expect(chosen.hidden, isTrue);
      expect(chosen.credentials?.userName, 'root');
    });

    test('a name that is no tunnel here changes nothing', () {
      final server = _server(
        containers: [
          _container('amnezia-awg2'),
          _container('amnezia-socks5proxy'),
        ],
      );

      expect(server.withDefaultContainer('amnezia-socks5proxy'), same(server));
      expect(server.withDefaultContainer('amnezia-xray'), same(server));
    });

    test('a choice remembered under the older name still finds it', () {
      final server = _server(containers: [_container('verqis-awg-alt')]);

      expect(
        server.tunnelContainerNamed('amnezia-awg-alt')?.containerName,
        'verqis-awg-alt',
      );
    });
  });

  test('a server moved to another machine stays hidden if it was', () {
    final moved = _server()
        .copyWith(hidden: true)
        .movedTo(
          hostName: '198.51.100.7',
          credentials: const ServerCredentials(
            userName: 'root',
            secretData: 'new',
          ),
        );

    expect(moved.hidden, isTrue);
    expect(moved.hostName, '198.51.100.7');
  });

  group('the country of a server', () {
    test('is its flag icon before the flag its name starts with', () {
      final server = _server().copyWith(
        name: '🇺🇸 New York',
        icon: const FlagIcon('nl'),
      );

      expect(server.country, 'nl');
    });

    test('is the flag its name starts with under any other icon', () {
      final server = _server().copyWith(
        name: '🇺🇸 New York',
        icon: const SymbolIcon(IconSymbol.home),
      );

      expect(server.country, 'us');
    });

    test('is unknown without a flag anywhere', () {
      expect(_server().country, isNull);
    });
  });

  group('the settings of a server', () {
    test('are there for a machine reached over SSH with no protocol yet', () {
      expect(_server().hasSettings, isTrue);
    });

    test('are there for a server added by key', () {
      final server = Server(
        id: 'stored',
        name: 'My server',
        hostName: '203.0.113.10',
        containers: [_container('amnezia-awg2', withClient: true)],
      );

      expect(server.hasSettings, isTrue);
    });

    test('are absent where nothing was issued yet', () {
      const server = Server(
        id: 'group.nl',
        name: 'Netherlands',
        hostName: '',
        containers: [],
      );

      expect(server.hasSettings, isFalse);
    });
  });

  group('names resolved on the device', () {
    final until = DateTime.utc(2026, 11, 28, 12);

    test('hold until the moment they were set to', () {
      final server = _server().copyWith(namesOnDeviceUntil: until);

      expect(
        server.namesOnDeviceAt(until.subtract(const Duration(minutes: 1))),
        isTrue,
      );
    });

    test('run out by themselves at that moment', () {
      final server = _server().copyWith(namesOnDeviceUntil: until);

      expect(server.namesOnDeviceAt(until), isFalse);
    });

    test('are off on a server never flagged', () {
      expect(_server().namesOnDeviceAt(until), isFalse);
    });

    test('survive a new container', () {
      final merged = _server(containers: [_container('amnezia-awg2')])
          .copyWith(namesOnDeviceUntil: until)
          .withContainers([
            _container('amnezia-wireguard'),
          ], defaultContainerName: 'amnezia-wireguard');

      expect(merged.namesOnDeviceUntil, until);
    });
  });
}
