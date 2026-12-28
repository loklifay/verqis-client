import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/tunnel/tunnel_config_codec.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';
import 'package:verqis_client/domain/connection/connection_variant.dart';

import '../config/config_fixtures.dart';

HandshakeTarget _handshake(ProbeTarget? target) => switch (target) {
  final HandshakeTarget found => found,
  _ => throw TestFailure('expected a handshake, got $target'),
};

ProbeTarget? _firstEntrance(String id, Map<String, Object?> json) {
  final server = decodeServer(id: id, json: json);
  return probeTargetFor(
    server,
    ConnectionVariant(
      serverId: id,
      containerName: server.containers.first.containerName,
    ),
  );
}

/// An XRay server this device administers over SSH on [sshPort].
Map<String, Object?> _administeredXray({
  String host = '203.0.113.20',
  int sshPort = 2222,
}) => {
  ...xrayIssuedServerJson(),
  'hostName': host,
  'userName': 'root',
  'password': 'secret',
  'port': sshPort,
};

void main() {
  test('the probe takes its address and keys out of the container', () {
    final server = decodeServer(id: 'a', json: amneziaServerJson());
    final variant = ConnectionVariant(
      serverId: 'a',
      containerName: server.containers.first.containerName,
    );

    final target = _handshake(probeTargetFor(server, variant));

    expect(target.host, '203.0.113.10');
    expect(target.clientPrivateKey, clientPrivateKey);
    expect(target.serverPublicKey, serverPublicKey);
    expect(target.presharedKey, presharedKey);
    expect(
      target.obfuscation,
      containsPair('Jc', isNotNull),
      reason: 'the AmneziaWG parameters travel with it or the server drops it',
    );
  });

  test('an entrance out of the port range replaces the stock port', () {
    final server = decodeServer(id: 'a', json: amneziaServerJson());
    final stock = _handshake(
      probeTargetFor(
        server,
        ConnectionVariant(
          serverId: 'a',
          containerName: server.containers.first.containerName,
        ),
      ),
    );
    final ranged = _handshake(
      probeTargetFor(
        server,
        ConnectionVariant(
          serverId: 'a',
          containerName: server.containers.first.containerName,
          endpoint: '41234',
        ),
      ),
    );

    expect(ranged.port, 41234);
    expect(stock.port, isNot(41234));
  });

  group('an XRay entrance', () {
    XrayTarget xrayOf(Map<String, Object?> json) =>
        switch (_firstEntrance('x', json)) {
          final XrayTarget found => found,
          final other => throw TestFailure('expected XRay, got $other'),
        };

    test('is asked through its outbounds whether or not SSH reaches it', () {
      for (final json in [_administeredXray(), xrayIssuedServerJson()]) {
        expect(jsonDecode(xrayOf(json).documents.single), {
          'outbounds': xrayDocument()['outbounds'],
        });
      }
    });

    test('over UDP is asked through the core like any other', () {
      expect(
        jsonDecode(
          xrayOf(xrayIssuedServerJson(document: hysteriaDocument()))
              .documents
              .single,
        ),
        {'outbounds': hysteriaDocument()['outbounds']},
      );
    });

    test('through MASQUE is asked through its own document', () {
      final json = xrayIssuedServerJson();
      final xray =
          ((json['containers']! as List).single as Map)['xray']
              as Map<String, Object?>;
      xray['last_config'] = jsonEncode({
        ...jsonDecode(xray['last_config']! as String) as Map<String, Object?>,
        'masque_config': jsonEncode(hysteriaDocument()),
      });
      final server = decodeServer(id: 'x', json: json);

      final target = probeTargetFor(
        server,
        const ConnectionVariant(
          serverId: 'x',
          containerName: 'amnezia-xray',
          entrance: XrayEntrance.masque,
        ),
      );

      final documents = switch (target) {
        XrayTarget(:final documents) => documents,
        final other => throw TestFailure('expected XRay, got $other'),
      };
      expect(jsonDecode(documents.single), {
        'outbounds': hysteriaDocument()['outbounds'],
      });
    });
  });

  test('a protocol no probe can ask about is recorded as not asked', () {
    expect(
      _firstEntrance('o', openVpnServerJson()),
      isA<NoProbeTarget>().having(
        (target) => target.reason,
        'reason',
        'protocol',
      ),
    );
  });

  group('the SSH port', () {
    test('is the server address and the port of its access', () {
      final target = sshPortTargetFor(
        decodeServer(id: 'x', json: _administeredXray(sshPort: 2222)),
      );

      expect(target?.host, '203.0.113.20');
      expect(target?.port, 2222);
    });

    test('is not there without SSH access', () {
      expect(
        sshPortTargetFor(decodeServer(id: 'a', json: amneziaServerJson())),
        isNull,
      );
    });

    test('behind a jump host would time the jump host, so it is not asked', () {
      expect(
        sshPortTargetFor(
          decodeServer(
            id: 'x',
            json: {
              ..._administeredXray(),
              'sshJumpHost': {
                'hostName': '198.51.100.7',
                'userName': 'root',
                'password': 'secret',
                'port': 22,
              },
            },
          ),
        ),
        isNull,
      );
    });
  });

  group('the probe document', () {
    test('is the first outbound alone, with no rule', () {
      final entrance = (xrayDocument()['outbounds']! as List).first;
      final document = {
        ...xrayDocument(),
        'routing': {
          'rules': [
            {
              'ip': ['203.0.113.20'],
              'outboundTag': 'direct',
            },
          ],
        },
        'outbounds': [
          entrance,
          {'protocol': 'freedom', 'tag': 'direct'},
        ],
      };

      expect(jsonDecode(xrayProbeDocuments(jsonEncode(document)).single), {
        'outbounds': [entrance],
      });
    });

    test('leads with the server where the direct way comes first', () {
      final server = (xrayDocument()['outbounds']! as List).first;
      final imported = switch (importConfigFromText(
        jsonEncode({
          ...xrayDocument(),
          'outbounds': [
            {'protocol': 'freedom', 'tag': 'direct'},
            server,
          ],
        }),
      )) {
        Success(:final value) => value.server,
        Failure(:final failure) => fail('not imported: $failure'),
      };

      final target = probeTargetFor(
        imported,
        ConnectionVariant(
          serverId: imported.id,
          containerName: imported.containers.single.containerName,
        ),
      );

      final document = decodeJsonObject(
        (target! as XrayTarget).documents.single,
      );
      expect(readObjectList(document ?? const {}, 'outbounds'), [server]);
    });

    test('keeps every outbound the first dials through, and only those', () {
      const entrance = {
        'protocol': 'vless',
        'tag': 'proxy',
        'streamSettings': {
          'sockopt': {'dialerProxy': 'hop'},
        },
      };
      const hop = {
        'protocol': 'vless',
        'tag': 'hop',
        'proxySettings': {'tag': 'door'},
      };
      const door = {'protocol': 'shadowsocks', 'tag': 'door'};
      const other = {'protocol': 'trojan', 'tag': 'other'};
      final document = {
        'outbounds': [
          entrance,
          other,
          door,
          {'protocol': 'freedom', 'tag': 'direct'},
          hop,
        ],
      };

      expect(jsonDecode(xrayProbeDocuments(jsonEncode(document)).single), {
        'outbounds': [entrance, hop, door],
      });
    });

    test('asks each server a balancer picks among, leading with it', () {
      const dead = {'protocol': 'vless', 'tag': 'cand-01'};
      const alive = {'protocol': 'vless', 'tag': 'cand-02'};
      const spare = {'protocol': 'vless', 'tag': 'spare'};
      const direct = {'protocol': 'freedom', 'tag': 'direct'};
      final document = {
        'routing': {
          'balancers': [
            {
              'tag': 'auto',
              'selector': ['cand-'],
              'fallbackTag': 'spare',
              'strategy': {'type': 'leastLoad'},
            },
          ],
          'rules': [
            {'network': 'tcp,udp', 'balancerTag': 'auto'},
          ],
        },
        'observatory': {
          'subjectSelector': ['cand-'],
        },
        'outbounds': [dead, alive, direct, spare],
      };

      final probes = [
        for (final probe in xrayProbeDocuments(jsonEncode(document)))
          jsonDecode(probe),
      ];

      expect(probes, [
        {
          'outbounds': [dead],
        },
        {
          'outbounds': [alive],
        },
        {
          'outbounds': [spare],
        },
      ], reason: 'until the observatory answers the core dials the fallback');
    });

    test('of a session goes through the servers before its own', () {
      final exit = decodeServer(
        id: 'x',
        json: xrayIssuedServerJson(document: xrayDocument(host: 'x.example')),
      );
      final entry = decodeServer(
        id: 'e',
        json: xrayIssuedServerJson(document: xrayDocument(host: 'e.example')),
      );
      final built = buildTunnelConfig(
        exit.withContainer(
          exit.containers.single.copyWith(
            clientEntry: const ClientEntry(
              serverId: 'e',
              container: 'amnezia-xray',
            ),
          ),
        ),
        servers: [exit, entry],
      );
      final config = switch (built) {
        Success(:final value) => value,
        Failure(:final failure) => throw TestFailure('refused: $failure'),
      };

      final outbounds = readObjectList(
        decodeJsonObject(sessionProbeDocuments(config).single) ?? const {},
        'outbounds',
      );

      expect(outbounds, hasLength(2));
      expect('${outbounds.first}', contains('x.example'));
      expect('${outbounds.last}', contains('e.example'));
    });

    test('is not built for a session that is not XRay', () {
      final built = buildTunnelConfig(
        decodeServer(id: 'a', json: amneziaServerJson()),
      );

      expect(
        built,
        isA<Success<Map<String, Object?>>>().having(
          (result) => sessionProbeDocuments(result.value),
          'documents',
          isEmpty,
        ),
      );
    });

    test('is not built from a document with nothing to dial', () {
      expect(xrayProbeDocuments('not json'), isEmpty);
      expect(
        xrayProbeDocuments(jsonEncode({'outbounds': <Object?>[]})),
        isEmpty,
      );
      expect(xrayProbeDocuments('[]'), isEmpty);
    });
  });

  test('two entrances of one container contend, two containers do not', () {
    final server = decodeServer(id: 'a', json: twoContainerServerJson());
    final targets = <HandshakeTarget>[
      for (final container in server.containers)
        if (probeTargetFor(
              server,
              ConnectionVariant(
                serverId: 'a',
                containerName: container.containerName,
              ),
            )
            case final HandshakeTarget target)
          target,
    ];
    final same = _handshake(
      probeTargetFor(
        server,
        ConnectionVariant(
          serverId: 'a',
          containerName: server.containers.first.containerName,
        ),
      ),
    );

    expect(same.contention, targets.first.contention);
    expect(
      targets.map((target) => target.contention).toSet(),
      hasLength(targets.length),
      reason: 'a different container is a different question',
    );
  });
}
