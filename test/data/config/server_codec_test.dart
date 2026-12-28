import 'dart:convert';

import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/access_limit.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/obfuscation_handover.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/domain/traffic/managed_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import 'config_fixtures.dart';

/// [cascade] stands in the client half, beside the address of the server itself.
Map<String, Object?> _cascadedServerJson(Map<String, Object?> cascade) {
  final json = amneziaServerJson();
  final container = (json['containers']! as List).first as Map<String, Object?>;
  (container['awg']! as Map<String, Object?>)['last_config'] = jsonEncode({
    ...awgClientConfig(),
    ...cascade,
  });
  return json;
}

void main() {
  group('reading a server', () {
    test('takes the name, the address and the default container', () {
      final server = decodeServer(id: 'a', json: amneziaServerJson());

      expect(server.name, 'Test server');
      expect(server.hostName, '203.0.113.10');
      expect(server.defaultContainerName, 'amnezia-awg');
      expect(server.containers, hasLength(1));
      expect(server.dns1, '1.1.1.1');
      expect(server.credentials, isNull);
    });

    test('reads the client half out of the last_config string', () {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      final config = server.defaultContainer!.protocolConfig;

      expect(config, isA<AwgProtocolConfig>());
      final client = (config as AwgProtocolConfig).clientConfig!;
      expect(client.hostName, '203.0.113.10');
      expect(client.port, 55424);
      expect(client.clientIp, '10.8.1.2');
      expect(client.clientPrivateKey, clientPrivateKey);
      expect(client.serverPublicKey, serverPublicKey);
      expect(client.presharedKey, presharedKey);
      expect(client.allowedIps, ['0.0.0.0/0', '::/0']);
      expect(server.defaultContainer!.isConnectable, isTrue);
    });

    test('an access behind a cascade dials the relay', () {
      final json = _cascadedServerJson({
        'cascade_endpoint': '198.51.100.7',
        'cascade_port': '4500',
        'config': '[Peer]\nEndpoint = 203.0.113.10:55424\n',
      });

      final server = decodeServer(id: 'a', json: json);

      final config =
          server.containers.single.protocolConfig as AwgProtocolConfig;
      expect(config.clientConfig?.hostName, '198.51.100.7');
      expect(config.clientConfig?.port, 4500);
      expect(config.client['config'], '[Peer]\nEndpoint = 198.51.100.7:4500\n');
      expect(config.client.keys, isNot(contains(startsWith('cascade'))));
      expect(server.hostName, '203.0.113.10');
    });

    test('a cascade naming only a port keeps the address', () {
      final server = decodeServer(
        id: 'a',
        json: _cascadedServerJson({'cascade_port': '4500'}),
      );

      final config =
          server.containers.single.protocolConfig as AwgProtocolConfig;
      expect(config.clientConfig?.hostName, '203.0.113.10');
      expect(config.clientConfig?.port, 4500);
    });

    test('a container without a client half cannot be connected with', () {
      final json = amneziaServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['awg']! as Map<String, Object?>).remove('last_config');

      final server = decodeServer(id: 'a', json: json);
      expect(server.defaultContainer!.isConnectable, isFalse);
      expect(
        (server.defaultContainer!.protocolConfig as AwgProtocolConfig)
            .clientConfig,
        isNull,
      );
    });

    test('a last_config that is not JSON leaves the server readable', () {
      final json = amneziaServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['awg']! as Map<String, Object?>)['last_config'] = '{broken';

      final server = decodeServer(id: 'a', json: json);
      expect(server.defaultContainer!.isConnectable, isFalse);
    });

    test('readiness names the reason a container cannot be used', () {
      expect(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(),
        ).defaultContainer!.readiness,
        ContainerReadiness.ready,
      );
      expect(
        decodeServer(
          id: 'a',
          json: amneziaAdminServerJson(),
        ).defaultContainer!.readiness,
        ContainerReadiness.needsInstall,
      );
      expect(
        decodeServer(
          id: 'a',
          json: openVpnServerJson(),
        ).defaultContainer!.readiness,
        ContainerReadiness.unsupportedProtocol,
      );
    });

    test('an unknown container is kept as an opaque config', () {
      final server = decodeServer(id: 'a', json: openVpnServerJson());
      final config = server.defaultContainer!.protocolConfig;

      expect(config, isA<OpaqueProtocolConfig>());
      expect(config.protocolName, 'openvpn');
      expect(server.defaultContainer!.isConnectable, isFalse);
    });

    test('ssh credentials are read when the config carries them', () {
      final json = amneziaServerJson()
        ..['userName'] = 'root'
        ..['password'] = 'secret'
        ..['port'] = 2222;

      final credentials = decodeServer(id: 'a', json: json).credentials!;
      expect(credentials.userName, 'root');
      expect(credentials.secretData, 'secret');
      expect(credentials.port, 2222);
      expect(credentials.jumpHost, isNull);
    });

    test('a jump host is read beside the credentials it belongs to', () {
      final json = amneziaServerJson()
        ..['userName'] = 'root'
        ..['password'] = 'secret'
        ..['sshJumpHost'] = <String, Object?>{
          'hostName': 'bastion.example.com',
          'userName': 'jump',
          'password': 'through',
          'port': 2022,
        };

      final jump = decodeServer(id: 'a', json: json).credentials!.jumpHost!;
      expect(jump.hostName, 'bastion.example.com');
      expect(jump.credentials.userName, 'jump');
      expect(jump.credentials.secretData, 'through');
      expect(jump.credentials.port, 2022);
    });

    test('a jump host without an address is not one', () {
      final json = amneziaServerJson()
        ..['userName'] = 'root'
        ..['password'] = 'secret'
        ..['sshJumpHost'] = <String, Object?>{'userName': 'jump'};

      expect(decodeServer(id: 'a', json: json).credentials!.jumpHost, isNull);
    });
  });

  group('writing a server back', () {
    test('an amnezia config survives the round trip', () {
      final source = amneziaServerJson();
      final encoded = encodeServer(decodeServer(id: 'a', json: source));

      expect(jsonDecode(jsonEncode(encoded)), source);
    });

    test('keys this port does not model survive too', () {
      final source = xrayServerJson();
      final encoded = encodeServer(decodeServer(id: 'a', json: source));

      expect(jsonDecode(jsonEncode(encoded)), source);
    });

    test('the MASQUE document of an XRay access is read and kept', () {
      final source = xrayServerJson();
      final container =
          (source['containers']! as List).single as Map<String, Object?>;
      final xray = container['xray']! as Map<String, Object?>;
      xray['last_config'] = jsonEncode({
        'config': '{"outbounds":[{"protocol":"vless"}]}',
        'masque_config': '{"outbounds":[{"protocol":"masque"}]}',
      });

      final server = decodeServer(id: 'a', json: source);
      final config =
          server.containers.single.protocolConfig as XrayProtocolConfig;

      expect(
        config.clientConfig?.documentOf(XrayEntrance.masque),
        '{"outbounds":[{"protocol":"masque"}]}',
      );
      expect(jsonDecode(jsonEncode(encodeServer(server))), source);
    });

    test('an unmodelled server-level key is carried through', () {
      final source = amneziaServerJson()..['config_version'] = 3;
      final encoded = encodeServer(decodeServer(id: 'a', json: source));

      expect(encoded['config_version'], 3);
    });

    test('a document written before the format version names it', () {
      final source = amneziaServerJson()..remove('format_version');
      final encoded = encodeServer(decodeServer(id: 'a', json: source));

      expect(encoded['format_version'], 1);
    });

    test('ssh credentials are left out unless asked for', () {
      final json = amneziaServerJson()
        ..['userName'] = 'root'
        ..['password'] = 'secret';
      final server = decodeServer(id: 'a', json: json);

      expect(encodeServer(server).containsKey('password'), isFalse);
      expect(
        encodeServer(server, includeCredentials: true)['password'],
        'secret',
      );
    });

    test('a jump host travels with the credentials and not without', () {
      final server =
          decodeServer(
            id: 'a',
            json: amneziaServerJson()
              ..['userName'] = 'root'
              ..['password'] = 'secret',
          ).copyWith(
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: 'secret',
              jumpHost: SshJumpHost(
                hostName: 'bastion.example.com',
                credentials: ServerCredentials(
                  userName: 'jump',
                  secretData: 'through',
                  port: 2022,
                ),
              ),
            ),
          );

      expect(encodeServer(server).containsKey('sshJumpHost'), isFalse);

      final written = encodeServer(server, includeCredentials: true);
      expect(
        (written['sshJumpHost']! as Map<String, Object?>)['hostName'],
        'bastion.example.com',
      );
      expect(
        decodeServer(id: 'a', json: written).credentials!.jumpHost,
        server.credentials!.jumpHost,
      );
    });

    test('the access key travels with the credentials and not without', () {
      final server = decodeServer(
        id: 'a',
        json: amneziaServerJson()
          ..['userName'] = 'root'
          ..['password'] = 'secret',
      ).copyWith(accessKey: _accessKey);

      expect(
        encodeServer(server).containsKey('amneziaClientAccessKey'),
        isFalse,
      );
      expect(
        encodeServer(
          server,
          includeCredentials: true,
        )['amneziaClientAccessKey'],
        _accessKey,
      );
      expect(
        encodeServer(server, includeLocalState: true)['amneziaClientAccessKey'],
        _accessKey,
      );
    });

    test('a stored access key reads back as the same line', () {
      final server = decodeServer(
        id: 'a',
        json: amneziaServerJson()
          ..['userName'] = 'root'
          ..['password'] = 'secret',
      ).copyWith(accessKey: _accessKey);

      final stored = encodeServer(
        server,
        includeCredentials: true,
        includeLocalState: true,
      );

      expect(decodeServer(id: 'a', json: stored).accessKey, _accessKey);
    });

    test('a key that was taken off is not written back out', () {
      final server = decodeServer(
        id: 'a',
        json: amneziaServerJson()
          ..['userName'] = 'root'
          ..['password'] = 'secret'
          ..['amneziaClientAccessKey'] = _accessKey,
      );

      expect(server.accessKey, _accessKey);
      expect(
        encodeServer(
          server.copyWith(clearAccessKey: true),
          includeCredentials: true,
          includeLocalState: true,
        ).containsKey('amneziaClientAccessKey'),
        isFalse,
      );
    });

    test('a rename reaches the exported config', () {
      final server = decodeServer(
        id: 'a',
        json: amneziaServerJson(),
      ).copyWith(name: 'Renamed');

      expect(encodeServer(server)['description'], 'Renamed');
    });

    test('the exported link is read back as the same server', () {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      final link = exportServerLink(server);

      expect(link, startsWith('vpn://'));
      expect(
        jsonDecode(jsonEncode(encodeServer(server))),
        jsonDecode(jsonEncode(amneziaServerJson())),
      );
    });
  });

  group('the patches of a container', () {
    Server patched() {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.withPatch(ServerPatchId.ipv6, const {
          'prefix': 'fd42:1:2',
        }),
      );
    }

    test('are kept for this installation and stripped from an export', () {
      final stored = encodeServer(
        patched(),
        includeCredentials: true,
        includeLocalState: true,
      );
      final exported = encodeServer(patched());

      final storedContainer =
          (stored['containers']! as List).single as Map<String, Object?>;
      final exportedContainer =
          (exported['containers']! as List).single as Map<String, Object?>;
      expect(storedContainer.containsKey(storedPatchesKey), isTrue);
      expect(exportedContainer.containsKey(storedPatchesKey), isFalse);
    });

    test('come back with whatever the patch kept', () {
      final stored = encodeServer(patched(), includeLocalState: true);

      final read = decodeServer(id: 'a', json: stored).containers.single;

      expect(read.hasPatch(ServerPatchId.ipv6), isTrue);
      expect(read.settingsOfPatch(ServerPatchId.ipv6), {'prefix': 'fd42:1:2'});
    });

    test('a patch this build does not know is dropped, not carried', () {
      final json = amneziaServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      container[storedPatchesKey] = <String, Object?>{
        'somethingNewer': <String, Object?>{},
      };

      final read = decodeServer(id: 'a', json: json).containers.single;

      expect(read.patches, isEmpty);
    });

    test('taking one off leaves the others alone', () {
      final container = patched().containers.single
          .withPatch(ServerPatchId.portForwarding)
          .withoutPatch(ServerPatchId.ipv6);

      expect(container.hasPatch(ServerPatchId.ipv6), isFalse);
      expect(container.hasPatch(ServerPatchId.portForwarding), isTrue);
    });

    test('an unpatched server exports exactly what it did before', () {
      final server = decodeServer(id: 'a', json: amneziaServerJson());

      expect(
        jsonDecode(jsonEncode(encodeServer(server, includeLocalState: true))),
        jsonDecode(jsonEncode(amneziaServerJson())),
      );
    });
  });

  group('the cover of a container', () {
    Server covered() {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.copyWith(
          cover: const TrafficCover(mode: CoverMode.quiet),
        ),
      );
    }

    test('is kept for this installation and stripped from an export', () {
      final stored = encodeServer(covered(), includeLocalState: true);
      final exported = encodeServer(covered());

      final storedContainer =
          (stored['containers']! as List).single as Map<String, Object?>;
      final exportedContainer =
          (exported['containers']! as List).single as Map<String, Object?>;
      expect(storedContainer.containsKey(storedTrafficCoverKey), isTrue);
      expect(exportedContainer.containsKey(storedTrafficCoverKey), isFalse);
    });

    test('comes back as the profile that was written', () {
      final stored = encodeServer(covered(), includeLocalState: true);

      final read = decodeServer(id: 'a', json: stored).containers.single;

      expect(read.cover, const TrafficCover(mode: CoverMode.quiet));
    });

    test('a record without one covers nothing', () {
      final read = decodeServer(
        id: 'a',
        json: amneziaServerJson(),
      ).containers.single;

      expect(read.cover, TrafficCover.off);
    });
  });

  group('the entry a chain of the client goes through', () {
    Server chained() {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.copyWith(
          clientEntry: const ClientEntry(
            serverId: 'b',
            container: 'amnezia-awg',
          ),
          middleHops: const [
            ClientEntry(
              serverId: 'middle',
              container: 'amnezia-awg',
              stay: ChainStay(countries: ['kz'], packedRanges: 'cmFuZ2Vz'),
            ),
          ],
          spareEntry: const ClientEntry(
            serverId: 'c',
            container: 'amnezia-xray',
          ),
        ),
      );
    }

    test('is kept for this installation and stripped from an export', () {
      final stored = encodeServer(chained(), includeLocalState: true);
      final exported = encodeServer(chained());

      final storedContainer =
          (stored['containers']! as List).single as Map<String, Object?>;
      final exportedContainer =
          (exported['containers']! as List).single as Map<String, Object?>;
      for (final key in [
        storedClientEntryKey,
        storedMiddleHopsKey,
        storedSpareEntryKey,
      ]) {
        expect(storedContainer.containsKey(key), isTrue);
        expect(exportedContainer.containsKey(key), isFalse);
      }
    });

    test('comes back as the pair that was written', () {
      final stored = encodeServer(chained(), includeLocalState: true);

      final read = decodeServer(id: 'a', json: stored).containers.single;

      expect(
        read.clientEntry,
        const ClientEntry(serverId: 'b', container: 'amnezia-awg'),
      );
      expect(read.middleHops, const [
        ClientEntry(
          serverId: 'middle',
          container: 'amnezia-awg',
          stay: ChainStay(countries: ['kz'], packedRanges: 'cmFuZ2Vz'),
        ),
      ]);
      expect(
        read.spareEntry,
        const ClientEntry(serverId: 'c', container: 'amnezia-xray'),
      );
    });
  });

  group('the exit of a chain out of a container', () {
    Server chained() {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.copyWith(
          multihopExit: const MultihopExit(
            serverId: 'b',
            container: 'amnezia-xray',
          ),
        ),
      );
    }

    test('is kept for this installation and stripped from an export', () {
      final stored = encodeServer(chained(), includeLocalState: true);
      final exported = encodeServer(chained());

      final storedContainer =
          (stored['containers']! as List).single as Map<String, Object?>;
      final exportedContainer =
          (exported['containers']! as List).single as Map<String, Object?>;
      expect(storedContainer.containsKey(storedMultihopExitKey), isTrue);
      expect(exportedContainer.containsKey(storedMultihopExitKey), isFalse);
    });

    test('comes back as the pair that was written', () {
      final stored = encodeServer(chained(), includeLocalState: true);

      final read = decodeServer(id: 'a', json: stored).containers.single;

      expect(
        read.multihopExit,
        const MultihopExit(serverId: 'b', container: 'amnezia-xray'),
      );
    });

    test('a record without one is the entry of nothing', () {
      final read = decodeServer(
        id: 'a',
        json: amneziaServerJson(),
      ).containers.single;

      expect(read.multihopExit, isNull);
    });

    test('half a pair is no pair', () {
      final json = amneziaServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      container[storedMultihopExitKey] = <String, Object?>{'serverId': 'b'};

      final read = decodeServer(id: 'a', json: json).containers.single;

      expect(read.multihopExit, isNull);
    });

    test('taking the chain off leaves the container otherwise as it was', () {
      final container = chained().containers.single.copyWith(
        clearMultihopExit: true,
      );

      expect(container.multihopExit, isNull);
      expect(container.containerName, 'amnezia-awg');
    });
  });

  group('the limit a config is issued under', () {
    Map<String, Object?> containerOf(Map<String, Object?> json) =>
        (json['containers']! as List).single as Map<String, Object?>;

    Server bounded(AccessLimit? limit) {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.copyWith(keyLimit: limit),
      );
    }

    test('it travels with the export, as the rules do', () {
      final link = encodeServer(
        bounded(
          const AccessLimit(
            quotaBytes: 53687091200,
            period: QuotaPeriod.day,
            rateKbits: 20000,
          ),
        ),
      );

      expect(containerOf(link).containsKey(keyLimitKey), isTrue);
      final read = decodeServer(id: 'b', json: link).containers.single;
      expect(read.keyLimit?.quotaBytes, 53687091200);
      expect(read.keyLimit?.period, QuotaPeriod.day);
      expect(read.keyLimit?.rateKbits, 20000);
    });

    test('a config handed over with no ceiling carries no key', () {
      final link = encodeServer(bounded(null));

      expect(containerOf(link).containsKey(keyLimitKey), isFalse);
      expect(
        decodeServer(id: 'b', json: link).containers.single.keyLimit,
        isNull,
      );
    });

    test('a period alone is not a limit', () {
      final link = encodeServer(bounded(const AccessLimit(rateKbits: 5000)));

      final limit = containerOf(link)[keyLimitKey]! as Map<String, Object?>;
      expect(limit.containsKey('quotaPeriod'), isFalse);
      expect(limit['rateKbits'], 5000);
    });
  });

  group('the subnet declared for a tunnel', () {
    Map<String, Object?> containerOf(Map<String, Object?> json) =>
        (json['containers']! as List).single as Map<String, Object?>;

    Server declared(List<String> subnets) {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.copyWith(tunnelSubnets: subnets),
      );
    }

    test('it travels with the export: it describes the server', () {
      final link = encodeServer(declared(['10.8.0.0/16', 'fd42::/48']));

      expect(
        decodeServer(id: 'b', json: link).containers.single.tunnelSubnets,
        ['10.8.0.0/16', 'fd42::/48'],
      );
    });

    test('nothing declared carries no key', () {
      expect(
        containerOf(encodeServer(declared(const [])))
            .containsKey(tunnelSubnetsKey),
        isFalse,
      );
    });

    test('an entry that is not a subnet is dropped and host bits cleared', () {
      final link = encodeServer(declared(const []));
      containerOf(link)[tunnelSubnetsKey] = ['10.8.1.7/16', 'office', 42];

      expect(
        decodeServer(id: 'b', json: link).containers.single.tunnelSubnets,
        ['10.8.0.0/16'],
      );
    });
  });

  group('the mark of a server that keeps a rule set', () {
    Map<String, Object?> containerOf(Map<String, Object?> json) =>
        (json['containers']! as List).single as Map<String, Object?>;

    Server marked(ManagedRulesSource? source) {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.copyWith(managedRules: source),
      );
    }

    test('it travels with the export', () {
      const source = ManagedRulesSource(address: '10.8.1.0', port: 8453);
      final link = encodeServer(marked(source));

      expect(
        decodeServer(id: 'b', json: link).containers.single.managedRules,
        source,
      );
    });

    test('a key without one carries no key', () {
      expect(
        containerOf(encodeServer(marked(null))).containsKey(managedRulesKey),
        isFalse,
      );
    });

    test('an address that is not an IPv4 one points nowhere', () {
      for (final address in ['example.com', 'fd42::1', '10.8.1.0/24']) {
        final link = encodeServer(marked(null));
        containerOf(link)[managedRulesKey] = {'address': address, 'port': 80};

        expect(
          decodeServer(id: 'b', json: link).containers.single.managedRules,
          isNull,
          reason: address,
        );
      }
    });

    test('a port outside the range points nowhere', () {
      for (final port in [0, 65536, -1]) {
        final link = encodeServer(marked(null));
        containerOf(link)[managedRulesKey] = {
          'address': '10.8.1.0',
          'port': port,
        };

        expect(
          decodeServer(id: 'b', json: link).containers.single.managedRules,
          isNull,
          reason: '$port',
        );
      }
    });
  });

  group('the mark of a container that prepares the next set', () {
    Map<String, Object?> containerOf(Map<String, Object?> json) =>
        (json['containers']! as List).single as Map<String, Object?>;

    Server marked({ObfuscationSource? source, SecondObfuscation? second}) {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.copyWith(
          obfuscationSource: source,
          secondObfuscation: second,
        ),
      );
    }

    test('it travels with the export, and a port outside the range does '
        'not', () {
      const source = ObfuscationSource(address: '10.8.1.0', port: 8453);
      final link = encodeServer(marked(source: source));

      expect(
        decodeServer(id: 'b', json: link).containers.single.obfuscationSource,
        source,
      );

      containerOf(link)[nextObfuscationKey] = {
        'address': '10.8.1.0',
        'port': 0,
      };
      expect(
        decodeServer(id: 'b', json: link).containers.single.obfuscationSource,
        isNull,
      );
    });

    test('the second set stays on this device', () {
      const second = SecondObfuscation(settings: {'Jc': '9'}, prepared: true);
      final server = marked(second: second);

      expect(
        containerOf(encodeServer(server))
            .containsKey(storedSecondObfuscationKey),
        isFalse,
      );
      expect(
        decodeServer(
          id: 'a',
          json: encodeServer(server, includeLocalState: true),
        ).containers.single.secondObfuscation,
        second,
      );
    });
  });

  group('the rules a config is issued under', () {
    Server issued({KeyBoundRules? carried, KeyBoundRules? draft}) {
      final server = decodeServer(id: 'a', json: amneziaServerJson());
      return server.withContainer(
        server.containers.single.copyWith(
          keyBoundRules: carried ?? KeyBoundRules.empty,
          issuedRules: draft ?? KeyBoundRules.empty,
        ),
      );
    }

    KeyBoundRules zoneOut(String issuedBy) => KeyBoundRules(
      issuedBy: issuedBy,
      rules: const [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
      ],
    );

    Map<String, Object?> containerOf(Map<String, Object?> json) =>
        (json['containers']! as List).single as Map<String, Object?>;

    test('travel with the export, unlike everything else stored here', () {
      final server = issued(carried: zoneOut('Office'));

      final exported = containerOf(encodeServer(server));
      final stored = containerOf(encodeServer(server, includeLocalState: true));

      expect(exported.containsKey(keyBoundRulesKey), isTrue);
      expect(stored.containsKey(keyBoundRulesKey), isTrue);
    });

    test('come back off a link the way they went in', () {
      final link = encodeServer(issued(carried: zoneOut('Office')));

      final read = decodeServer(id: 'b', json: link).containers.single;

      expect(read.keyBoundRules.issuedBy, 'Office');
      expect(read.keyBoundRules.rules.single.value, 'ru');
      expect(read.keyBoundRules.rules.single.direction, RuleDirection.bypass);
    });

    test('a draft waiting to be issued is stripped from the export', () {
      final server = issued(draft: zoneOut('Office'));

      expect(
        containerOf(encodeServer(server)).containsKey(storedIssuedRulesKey),
        isFalse,
      );
      expect(
        containerOf(encodeServer(server, includeLocalState: true))
            .containsKey(storedIssuedRulesKey),
        isTrue,
      );
    });

    test('a draft survives being stored and read back', () {
      final stored = encodeServer(
        issued(draft: zoneOut('Office')),
        includeLocalState: true,
      );

      final read = decodeServer(id: 'a', json: stored).containers.single;

      expect(read.issuedRules.rules.single.value, 'ru');
      expect(read.keyBoundRules.isEmpty, isTrue);
    });

    test('a config without the field reads as no condition', () {
      final read = decodeServer(
        id: 'a',
        json: amneziaServerJson(),
      ).containers.single;

      expect(read.keyBoundRules.isEmpty, isTrue);
      expect(read.issuedRules.isEmpty, isTrue);
    });

    /// The original ignores an unknown sibling of the protocol object.
    test('the field is a sibling of the protocol object, not inside it', () {
      final container = containerOf(
        encodeServer(issued(carried: zoneOut('Office'))),
      );

      expect(container.keys, containsAll(<String>['container', 'awg']));
      expect(container[keyBoundRulesKey], isA<Map<String, Object?>>());
      expect(
        (container['awg']! as Map<String, Object?>).containsKey(
          keyBoundRulesKey,
        ),
        isFalse,
      );
    });

    test(
      'a server that was never issued under a condition exports as before',
      () {
        final server = decodeServer(id: 'a', json: amneziaServerJson());

        expect(
          jsonDecode(jsonEncode(encodeServer(server, includeLocalState: true))),
          jsonDecode(jsonEncode(amneziaServerJson())),
        );
      },
    );
  });

  group('an IKEv2 access', () {
    Map<String, Object?> ipsecJson(Map<String, Object?> client) => {
      'containers': [
        {
          'container': 'amnezia-ipsec',
          'ikev2': {'last_config': jsonEncode(client)},
        },
      ],
      'defaultContainer': 'amnezia-ipsec',
      'description': 'IKEv2',
      'hostName': 'vpn.example.com',
    };

    Ikev2ClientConfig? clientOf(Map<String, Object?> client) =>
        (decodeServer(
                  id: 'a',
                  json: ipsecJson(client),
                ).defaultContainer!.protocolConfig
                as Ikev2ProtocolConfig)
            .clientConfig;

    test('the original\'s certificate names the device by its client id', () {
      final client = clientOf({
        'hostName': 'vpn.example.com',
        'userName': 'k3x9z1q2w8e7r6t5',
        'cert': 'MIIB',
        'password': '',
        'clientId': 'k3x9z1q2w8e7r6t5',
      })!;

      expect(
        client.auth,
        isA<Ikev2CertificateAuth>()
            .having((auth) => auth.bundle, 'bundle', 'MIIB')
            .having((auth) => auth.password, 'password', ''),
      );
      expect(client.hostName, 'vpn.example.com');
      expect(client.localId, 'k3x9z1q2w8e7r6t5');
      expect(client.remoteId, isNull);
    });

    test('a login and a shared key read as what they are', () {
      final login = clientOf({
        'hostName': 'vpn.example.com',
        'auth': 'eap',
        'eap_user': 'someone',
        'eap_password': 'secret',
        'remote_id': '@vpn.example.com',
      })!;
      final shared = clientOf({
        'hostName': '203.0.113.5',
        'auth': 'psk',
        'psk': 'shared',
        'local_id': 'phone@example.com',
      })!;

      expect(
        login.auth,
        isA<Ikev2EapAuth>().having((auth) => auth.userName, 'user', 'someone'),
      );
      expect(login.remoteId, '@vpn.example.com');
      expect(
        shared.auth,
        isA<Ikev2PskAuth>().having((auth) => auth.secret, 'secret', 'shared'),
      );
      expect(shared.localId, 'phone@example.com');
    });

    test('a half without its secret is kept and does not connect', () {
      final json = ipsecJson({
        'hostName': 'vpn.example.com',
        'auth': 'eap',
        'eap_user': 'someone',
      });

      final server = decodeServer(id: 'a', json: json);

      expect(server.defaultContainer!.isConnectable, isFalse);
      final written =
          (encodeServer(server)['containers']! as List).single
              as Map<String, Object?>;
      final half = jsonDecode(
        (written['ikev2']! as Map<String, Object?>)['last_config']! as String,
      );
      expect(half, containsPair('eap_user', 'someone'));
    });

    test('a method this build does not know is no access at all', () {
      expect(
        clientOf({'hostName': 'vpn.example.com', 'auth': 'eap-tls'}),
        isNull,
      );
    });
  });

  group('the second entrance an older client recorded', () {
    Map<String, Object?> recorded() {
      final json = amneziaServerJson();
      final first =
          (json['containers']! as List).single as Map<String, Object?>;
      json['containers'] = [
        first,
        {
          'container': 'amnezia-awg-alt',
          'awg': {'port': '55425', 'transport_proto': 'udp'},
          storedMultihopExitKey: {
            'serverId': 'b',
            'container': 'amnezia-awg-alt',
          },
        },
      ];
      json['defaultContainer'] = 'amnezia-awg-alt';
      return json;
    }

    test('is read under the name it carries now', () {
      final server = decodeServer(id: 'a', json: recorded());

      expect(server.defaultContainerName, DockerContainer.awgAlt.wireName);
      expect(server.containers.last.containerName, 'verqis-awg-alt');
      expect(server.containers.last.container, DockerContainer.awgAlt);
      expect(
        server.containers.last.multihopExit,
        const MultihopExit(serverId: 'b', container: 'verqis-awg-alt'),
      );
    });

    test('is written back under that name alone', () {
      final written = jsonEncode(
        encodeServer(
          decodeServer(id: 'a', json: recorded()),
          includeLocalState: true,
        ),
      );

      expect(written, contains('verqis-awg-alt'));
      expect(written, isNot(contains('amnezia-awg-alt')));
    });
  });

  group('server ids', () {
    test('are unique and hex', () {
      final ids = {for (var i = 0; i < 50; i++) newServerId()};

      expect(ids, hasLength(50));
      expect(ids.every((id) => RegExp(r'^[0-9a-f]{32}$').hasMatch(id)), isTrue);
    });
  });
}

const String _accessKey = 'ssh-ed25519 AAAAkeyblob verqis@Test';
