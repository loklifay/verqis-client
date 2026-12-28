import 'package:verqis_client/domain/connection/connection_variant.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/fallback_scope.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/obfuscation_handover.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

const WireGuardClientConfig _client = WireGuardClientConfig(
  hostName: '203.0.113.10',
  port: 55424,
  clientIp: '10.8.1.2',
  clientPrivateKey: 'private',
  serverPublicKey: 'public',
);

ContainerConfig _awg(String name, {bool ready = true}) => ContainerConfig(
  containerName: name,
  protocolConfig: AwgProtocolConfig(
    server: const {'port': '55424'},
    client: const {},
    clientConfig: ready ? _client : null,
  ),
);

ContainerConfig _xray(String name) => ContainerConfig(
  containerName: name,
  protocolConfig: const XrayProtocolConfig(
    server: {'port': '443'},
    client: {},
    protocolName: 'xray',
    clientConfig: XrayClientConfig(nativeConfig: '{}'),
  ),
);

ContainerConfig _ipsec() => const ContainerConfig(
  containerName: 'amnezia-ipsec',
  protocolConfig: Ikev2ProtocolConfig(
    server: {},
    client: {},
    clientConfig: Ikev2ClientConfig(
      hostName: 'vpn.example.com',
      auth: Ikev2PskAuth('shared'),
      localId: 'phone',
    ),
  ),
);

Server _server(
  String id, {
  required List<ContainerConfig> containers,
  String? defaultContainerName,
}) => Server(
  id: id,
  name: 'Server $id',
  hostName: '203.0.113.10',
  containers: containers,
  defaultContainerName: defaultContainerName,
);

List<String> _names(List<ConnectionVariant> variants) => <String>[
  for (final variant in variants)
    '${variant.serverId}/${variant.containerName}'
        '${variant.endpoint == null ? '' : ':${variant.endpoint}'}'
        '${variant.cutHandshake ? ' cut' : ''}'
        '${variant.secondSet ? ' second' : ''}'
        '${variant.entrance == XrayEntrance.main ? '' : ' ${variant.entrance.name}'}'
        '${variant.viaSpareEntry ? ' spare' : ''}',
];

ContainerConfig _xrayWithMasque({bool first = false}) => ContainerConfig(
  containerName: 'amnezia-xray',
  protocolConfig: XrayProtocolConfig(
    server: const {'port': '443'},
    client: const {},
    protocolName: 'xray',
    clientConfig: XrayClientConfig(
      nativeConfig: '{}',
      entrances: const {XrayEntrance.masque: '{}'},
      first: first ? XrayEntrance.masque : XrayEntrance.main,
    ),
  ),
);

void main() {
  group('the order the ways in are tried', () {
    test('IKEv2 is tried only where it was chosen on the active server', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_ipsec(), _awg('amnezia-awg')],
          defaultContainerName: 'amnezia-ipsec',
        ),
        _server(
          'b',
          containers: [_awg('amnezia-awg'), _ipsec()],
          defaultContainerName: 'amnezia-awg',
        ),
        _server(
          'c',
          containers: [_ipsec()],
          defaultContainerName: 'amnezia-ipsec',
        ),
      ];

      expect(_names(orderConnectionVariants(servers, activeServerId: 'a')), [
        'a/amnezia-ipsec',
        'a/amnezia-awg',
        'b/amnezia-awg',
      ]);
    });

    test('the chosen container of the active server comes first', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_xray('amnezia-xray'), _awg('amnezia-awg')],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      expect(
        orderConnectionVariants(servers, activeServerId: 'a'),
        hasLength(2),
      );
      expect(_names(orderConnectionVariants(servers, activeServerId: 'a')), [
        'a/amnezia-awg',
        'a/amnezia-xray',
      ]);
    });

    test('XRay leads the rest', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [
            _awg('amnezia-awg'),
            _awg('amnezia-wireguard'),
            _xray('amnezia-xray'),
          ],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      expect(_names(orderConnectionVariants(servers, activeServerId: 'a')), [
        'a/amnezia-awg',
        'a/amnezia-xray',
        'a/amnezia-wireguard',
      ]);
    });

    test('the active server is exhausted before the others are touched', () {
      final servers = <Server>[
        _server('b', containers: [_awg('amnezia-awg')]),
        _server(
          'a',
          containers: [_awg('amnezia-awg'), _xray('amnezia-xray')],
          defaultContainerName: 'amnezia-awg',
        ),
        _server('c', containers: [_awg('amnezia-awg')]),
      ];

      expect(_names(orderConnectionVariants(servers, activeServerId: 'a')), [
        'a/amnezia-awg',
        'a/amnezia-xray',
        'b/amnezia-awg',
        'c/amnezia-awg',
      ]);
    });

    test('what worked last time is moved to the front', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg'), _xray('amnezia-xray')],
          defaultContainerName: 'amnezia-awg',
        ),
        _server('b', containers: [_awg('amnezia-awg')]),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        lastGood: const ConnectionVariant(
          serverId: 'a',
          containerName: 'amnezia-xray',
        ),
      );

      expect(_names(ordered), [
        'a/amnezia-xray',
        'a/amnezia-awg',
        'b/amnezia-awg',
      ]);
    });

    test('what worked last time on another server waits its turn', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg'), _xray('amnezia-xray')],
          defaultContainerName: 'amnezia-awg',
        ),
        _server('b', containers: [_awg('amnezia-awg')]),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        lastGood: const ConnectionVariant(
          serverId: 'b',
          containerName: 'amnezia-awg',
        ),
      );

      expect(_names(ordered), [
        'a/amnezia-awg',
        'a/amnezia-xray',
        'b/amnezia-awg',
      ]);
    });

    test('a struck way in goes behind the rest of its own server only', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [
            _awg('amnezia-awg'),
            _xray('amnezia-xray'),
            _awg('amnezia-awg2'),
          ],
          defaultContainerName: 'amnezia-awg',
        ),
        _server('b', containers: [_awg('amnezia-awg')]),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        struck: {
          const ConnectionVariant(serverId: 'a', containerName: 'amnezia-awg'),
        },
      );

      expect(_names(ordered), [
        'a/amnezia-xray',
        'a/amnezia-awg2',
        'a/amnezia-awg',
        'b/amnezia-awg',
      ]);
    });

    test('what worked last time leads even when it was struck before', () {
      const xray = ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-xray',
      );
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg'), _xray('amnezia-xray')],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        lastGood: xray,
        struck: {xray},
      );

      expect(_names(ordered), ['a/amnezia-xray', 'a/amnezia-awg']);
    });

    test('a remembered way in that is gone changes nothing', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg')],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        lastGood: const ConnectionVariant(
          serverId: 'gone',
          containerName: 'amnezia-awg',
        ),
      );

      expect(_names(ordered), ['a/amnezia-awg']);
    });

    test('a container that cannot raise a tunnel is not a way in', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [
            _awg('amnezia-awg'),
            _awg('amnezia-wireguard', ready: false),
          ],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      expect(_names(orderConnectionVariants(servers, activeServerId: 'a')), [
        'a/amnezia-awg',
      ]);
    });
  });

  group('the entrances a port range adds', () {
    test('come before the port the config carries', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg')],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        entrancesOf: (container) => const [20050, 20090],
      );

      expect(_names(ordered), [
        'a/amnezia-awg:20050',
        'a/amnezia-awg:20090',
        'a/amnezia-awg',
      ]);
    });

    test('a container without a band keeps its single way in', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg')],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        entrancesOf: (container) => const [],
      );

      expect(_names(ordered), ['a/amnezia-awg']);
    });

    test('a remembered entrance is still what is tried first', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg'), _xray('amnezia-xray')],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        lastGood: const ConnectionVariant(
          serverId: 'a',
          containerName: 'amnezia-awg',
          endpoint: '20090',
        ),
        entrancesOf: (container) => container.containerName == 'amnezia-awg'
            ? const [20050, 20090]
            : const [],
      );

      expect(_names(ordered).first, 'a/amnezia-awg:20090');
    });
  });

  group('a handshake cut in pieces', () {
    test('is tried after every plain entrance of its container', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_xray('amnezia-xray'), _awg('amnezia-awg')],
          defaultContainerName: 'amnezia-xray',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        entrancesOf: (container) =>
            container.containerName == 'amnezia-xray' ? const [8443] : const [],
        cutsHandshake: (container) => container.containerName == 'amnezia-xray',
      );

      expect(_names(ordered), [
        'a/amnezia-xray:8443',
        'a/amnezia-xray',
        'a/amnezia-xray:8443 cut',
        'a/amnezia-xray cut',
        'a/amnezia-awg',
      ]);
    });

    test('is no way in unless asked for', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_xray('amnezia-xray')],
          defaultContainerName: 'amnezia-xray',
        ),
      ];

      expect(_names(orderConnectionVariants(servers, activeServerId: 'a')), [
        'a/amnezia-xray',
      ]);
    });

    test('that worked last time is what is tried first', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_xray('amnezia-xray')],
          defaultContainerName: 'amnezia-xray',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        lastGood: const ConnectionVariant(
          serverId: 'a',
          containerName: 'amnezia-xray',
          cutHandshake: true,
        ),
        cutsHandshake: (container) => true,
      );

      expect(_names(ordered), ['a/amnezia-xray cut', 'a/amnezia-xray']);
    });
  });

  group('a second obfuscation set', () {
    ContainerConfig awgWithSecond() => _awg('amnezia-awg2').copyWith(
      secondObfuscation: const SecondObfuscation(
        settings: {'Jc': '9'},
        prepared: true,
      ),
    );

    test('is tried right behind the entrances of its container', () {
      final ordered = orderConnectionVariants(
        [
          _server(
            'a',
            containers: [awgWithSecond(), _xray('amnezia-xray')],
            defaultContainerName: 'amnezia-awg2',
          ),
        ],
        activeServerId: 'a',
        entrancesOf: (container) =>
            container.containerName == 'amnezia-awg2' ? const [20090] : [],
        cutsHandshake: (container) => container.containerName == 'amnezia-awg2',
      );

      expect(_names(ordered), [
        'a/amnezia-awg2:20090',
        'a/amnezia-awg2',
        'a/amnezia-awg2:20090 second',
        'a/amnezia-awg2 second',
        'a/amnezia-awg2:20090 cut',
        'a/amnezia-awg2 cut',
        'a/amnezia-xray',
      ]);
    });

    test('is no way in for a container that holds none', () {
      expect(
        _names(
          orderConnectionVariants([
            _server('a', containers: [_awg('amnezia-awg2')]),
          ], activeServerId: 'a'),
        ),
        ['a/amnezia-awg2'],
      );
    });

    test('survives the stored form and goes back to the own set', () {
      const second = ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-awg2',
        endpoint: '20090',
        secondSet: true,
      );

      expect(ConnectionVariant.decode(second.encode()), second);
      expect(
        second.onOwnSet,
        const ConnectionVariant(
          serverId: 'a',
          containerName: 'amnezia-awg2',
          endpoint: '20090',
        ),
      );
    });
  });

  group('a chain the client builds', () {
    const throughC = ClientEntry(serverId: 'c', container: 'amnezia-awg');

    test('is not left for a container that goes straight to the server', () {
      final server = _server(
        'b',
        containers: [
          _awg('amnezia-awg').copyWith(clientEntry: throughC),
          _xray('amnezia-xray'),
          _awg('amnezia-awg2').copyWith(clientEntry: throughC),
        ],
        defaultContainerName: 'amnezia-awg',
      );

      expect(_names(orderConnectionVariants([server], activeServerId: 'b')), [
        'b/amnezia-awg',
        'b/amnezia-awg2',
      ]);
    });

    test('on a container nobody chose leaves the others where they were', () {
      final server = _server(
        'b',
        containers: [
          _awg('amnezia-awg'),
          _xray('amnezia-xray').copyWith(clientEntry: throughC),
        ],
        defaultContainerName: 'amnezia-awg',
      );

      expect(_names(orderConnectionVariants([server], activeServerId: 'b')), [
        'b/amnezia-awg',
        'b/amnezia-xray',
      ]);
    });
  });

  group('a second entry of a chain', () {
    const throughA = ClientEntry(serverId: 'a', container: 'amnezia-awg');
    const throughC = ClientEntry(serverId: 'c', container: 'amnezia-awg');

    Server chained({ClientEntry? spare, ClientEntry? entry = throughA}) =>
        _server(
          'b',
          containers: [
            _awg('amnezia-awg').copyWith(
              clientEntry: entry,
              spareEntry: spare,
              secondObfuscation: const SecondObfuscation(
                settings: {'Jc': '9'},
                prepared: true,
              ),
            ),
          ],
          defaultContainerName: 'amnezia-awg',
        );

    List<String> waysOf(Server server) =>
        _names(orderConnectionVariants([server], activeServerId: 'b'));

    test('is tried right behind the first one', () {
      expect(waysOf(chained(spare: throughC)), [
        'b/amnezia-awg',
        'b/amnezia-awg spare',
        'b/amnezia-awg second',
      ]);
    });

    test('is no way in without a first one or when it is the same', () {
      expect(waysOf(chained(spare: throughA)), [
        'b/amnezia-awg',
        'b/amnezia-awg second',
      ]);
      expect(waysOf(chained(entry: null, spare: throughC)), [
        'b/amnezia-awg',
        'b/amnezia-awg second',
      ]);
    });

    test('is not asked of the server itself by a probe', () {
      expect(
        _names(
          orderConnectionVariants([chained(spare: throughC)], chains: false),
        ),
        ['b/amnezia-awg', 'b/amnezia-awg second'],
      );
    });

    test('survives the stored form, beside an entrance of its own too', () {
      for (final entrance in [XrayEntrance.main, XrayEntrance.masque]) {
        final variant = ConnectionVariant(
          serverId: 'b',
          containerName: 'amnezia-xray',
          entrance: entrance,
          viaSpareEntry: true,
        );
        expect(ConnectionVariant.decode(variant.encode()), variant);
      }
      expect(ConnectionVariant.decode('b|amnezia-awg||cut|second'), isNull);
      expect(ConnectionVariant.decode('b|amnezia-awg||spare|cut'), isNull);
    });
  });

  group('the MASQUE entrance of an XRay container', () {
    test('is tried after the main one and is never cut', () {
      final ordered = orderConnectionVariants(
        [
          _server('a', containers: [_xrayWithMasque()]),
        ],
        activeServerId: 'a',
        cutsHandshake: (container) => true,
      );

      expect(_names(ordered), [
        'a/amnezia-xray',
        'a/amnezia-xray masque',
        'a/amnezia-xray cut',
      ]);
    });

    test('goes first where this device chose it', () {
      final ordered = orderConnectionVariants([
        _server('a', containers: [_xrayWithMasque(first: true)]),
      ], activeServerId: 'a');

      expect(_names(ordered), ['a/amnezia-xray masque', 'a/amnezia-xray']);
    });

    test('is not there without its document', () {
      final ordered = orderConnectionVariants([
        _server('a', containers: [_xray('amnezia-xray')]),
      ], activeServerId: 'a');

      expect(_names(ordered), ['a/amnezia-xray']);
    });

    test('survives the stored form', () {
      const masque = ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-xray',
        entrance: XrayEntrance.masque,
      );

      expect(masque.encode(), 'a|amnezia-xray||masque');
      expect(ConnectionVariant.decode(masque.encode()), masque);
      expect(ConnectionVariant.decode('a|amnezia-xray||other'), isNull);
    });
  });

  group('the stored form of a way in', () {
    test('survives the round trip', () {
      const variant = ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-awg',
      );

      expect(ConnectionVariant.decode(variant.encode()), variant);
    });

    test('an entrance of its own survives it too', () {
      const variant = ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-awg',
        endpoint: '20050',
      );

      expect(ConnectionVariant.decode(variant.encode()), variant);
      expect(ConnectionVariant.decode(variant.encode())?.endpointPort, 20050);
    });

    test('a cut handshake survives it, and a way in without one reads as '
        'it always did', () {
      const cut = ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-xray',
        cutHandshake: true,
      );

      expect(ConnectionVariant.decode(cut.encode()), cut);
      expect(
        const ConnectionVariant(
          serverId: 'a',
          containerName: 'amnezia-xray',
        ).encode(),
        'a|amnezia-xray|',
      );
      expect(
        ConnectionVariant.decode('a|amnezia-xray|')?.cutHandshake,
        isFalse,
      );
    });

    test('the port the config carries is not a number of its own', () {
      const variant = ConnectionVariant(
        serverId: 'a',
        containerName: 'amnezia-awg',
      );

      expect(variant.endpointPort, isNull);
    });

    test('anything else decodes to nothing rather than to half a variant', () {
      expect(ConnectionVariant.decode(null), isNull);
      expect(ConnectionVariant.decode(''), isNull);
      expect(ConnectionVariant.decode('a|amnezia-awg'), isNull);
      expect(ConnectionVariant.decode('|amnezia-awg|'), isNull);
      expect(ConnectionVariant.decode('a|amnezia-xray||sliced'), isNull);
      expect(ConnectionVariant.decode('a|amnezia-xray||cut|'), isNull);
    });
  });

  group('a machine with two AmneziaWG entrances', () {
    test('offers both as ways in, the spare after the working one', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg2'), _awg('verqis-awg-alt')],
          defaultContainerName: 'amnezia-awg2',
        ),
      ];

      expect(
        orderConnectionVariants(servers, activeServerId: 'a'),
        hasLength(2),
      );
      expect(_names(orderConnectionVariants(servers, activeServerId: 'a')), [
        'a/amnezia-awg2',
        'a/verqis-awg-alt',
      ]);
    });

    test('starts on the spare when the spare is what worked last time', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg2'), _awg('verqis-awg-alt')],
          defaultContainerName: 'amnezia-awg2',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        lastGood: const ConnectionVariant(
          serverId: 'a',
          containerName: 'verqis-awg-alt',
        ),
      );

      expect(_names(ordered), ['a/verqis-awg-alt', 'a/amnezia-awg2']);
    });
    test('a confirmed entrance leads the ways into its own container', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg')],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        entrancesOf: (_) => const <int>[41001, 41002, 41003],
        answered: <ConnectionVariant>{
          const ConnectionVariant(
            serverId: 'a',
            containerName: 'amnezia-awg',
            endpoint: '41003',
          ),
        },
      );

      expect(_names(ordered).first, 'a/amnezia-awg:41003');
      expect(_names(ordered), hasLength(4));
    });

    test('a confirmed entrance never jumps its container', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_xray('amnezia-xray'), _awg('amnezia-awg')],
          defaultContainerName: 'amnezia-xray',
        ),
      ];

      final ordered = orderConnectionVariants(
        servers,
        activeServerId: 'a',
        answered: <ConnectionVariant>{
          const ConnectionVariant(serverId: 'a', containerName: 'amnezia-awg'),
        },
      );

      expect(_names(ordered), ['a/amnezia-xray', 'a/amnezia-awg']);
    });

    test('silence pushes nothing back', () {
      final servers = <Server>[
        _server(
          'a',
          containers: [_awg('amnezia-awg')],
          defaultContainerName: 'amnezia-awg',
        ),
      ];

      expect(
        _names(
          orderConnectionVariants(
            servers,
            activeServerId: 'a',
            entrancesOf: (_) => const <int>[41001, 41002],
          ),
        ),
        _names(
          orderConnectionVariants(
            servers,
            activeServerId: 'a',
            entrancesOf: (_) => const <int>[41001, 41002],
            answered: const <ConnectionVariant>{},
          ),
        ),
      );
    });
  });

  group('the servers a walk may reach', () {
    const catalog = ServerCatalog([
      GroupEntry(ServerGroup(id: 'work', name: 'Work', serverIds: ['a', 'b'])),
      ServerEntry('c'),
      ServerEntry('d'),
    ]);
    final servers = <Server>[
      for (final id in ['a', 'b', 'c', 'd'])
        _server(id, containers: [_awg('amnezia-awg')]),
    ];

    List<String> within(String id, FallbackScope scope) => [
      for (final server in serversWithinFallback(
        servers,
        catalog,
        servers.withId(id)?.copyWith(fallbackScope: scope),
      ))
        server.id,
    ];

    test('are its group by default', () {
      expect(servers.first.fallbackScope, FallbackScope.group);
      expect(within('a', FallbackScope.group), ['a', 'b']);
    });

    test('are the server alone when held to its own ways in', () {
      expect(within('a', FallbackScope.server), ['a']);
    });

    test('are every server when the whole list is allowed', () {
      expect(within('a', FallbackScope.list), ['a', 'b', 'c', 'd']);
    });

    test('are the server alone when its group is gone', () {
      expect(within('c', FallbackScope.group), ['c']);
    });

    test('are every server without a chosen one', () {
      expect(
        serversWithinFallback(servers, catalog, null),
        hasLength(servers.length),
      );
    });
  });
}
