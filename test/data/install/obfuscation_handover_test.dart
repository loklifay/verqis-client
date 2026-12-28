import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/obfuscation_handover.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/patches/tunnel_responder_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/obfuscation_handover.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

ContainerConfig _container({
  DockerContainer docker = DockerContainer.awg2,
  Map<ServerPatchId, Map<String, Object?>> patches = const {},
}) => ContainerConfig(
  containerName: docker.wireName,
  protocolConfig: OpaqueProtocolConfig(
    server: const {},
    client: const {},
    protocolName: docker.protocol.wireName,
  ),
  patches: patches,
);

void main() {
  group('who fetched the prepared set', () {
    test('reads the addresses the kernel prints', () {
      expect(addressOfKernelHex('0100007F'), '127.0.0.1');
      expect(addressOfKernelHex('0301080A'), '10.8.1.3');
      expect(
        addressOfKernelHex('0000000000000000FFFF00000301080A'),
        '10.8.1.3',
        reason: 'an IPv4 peer on a dual-stack socket',
      );
      expect(addressOfKernelHex('000042FD000000000000000002000000'), 'fd42::2');
    });

    test('anything else is no address', () {
      for (final line in ['', '0100007F:86DF', 'zzzzzzzz', '0100']) {
        expect(addressOfKernelHex(line), isNull, reason: line);
      }
    });

    test('is read off the journal beside the set', () async {
      final session = FakeSshSession()
        ..containerFiles[TunnelResponderPatch.takenPath('amnezia-awg2')] =
            '0301080A\n0401080A\nnoise\n';

      expect(
        await readObfuscationTakers(
          session: session,
          container: DockerContainer.awg2,
        ),
        {'10.8.1.3', '10.8.1.4'},
      );
    });
  });

  group('the mark an issued key carries', () {
    test('is the responder of an AmneziaWG container', () {
      final owned = _container(
        patches: {
          ServerPatchId.tunnelResponder: {'address': '10.8.1.0', 'port': 8453},
        },
      );

      expect(
        obfuscationSourceFor(owned),
        const ObfuscationSource(address: '10.8.1.0', port: 8453),
      );
    });

    test('is none without a responder, or on plain WireGuard', () {
      expect(obfuscationSourceFor(_container()), isNull);
      expect(
        obfuscationSourceFor(
          _container(
            docker: DockerContainer.wireGuard,
            patches: {
              ServerPatchId.tunnelResponder: {
                'address': '10.8.1.0',
                'port': 8453,
              },
            },
          ),
        ),
        isNull,
      );
    });
  });

  group('laying the responder on a container an older client patched', () {
    test('lays its rules again beside it', () async {
      final session = FakeSshSession()
        ..containerFiles[containerPathsOf(DockerContainer.awg2).config] =
            '[Interface]\nAddress = 10.8.1.0/24\n'
        ..containerFiles[PatchEntrypoint.script] = '#!/bin/bash\nexec stock\n';

      final laid = await layTunnelResponder(
        session: session,
        container: _container(
          patches: {
            ServerPatchId.managedRules: {
              'address': '10.8.1.0',
              'port': 8453,
              'document': '{"version":1,"rules":[]}',
            },
          },
        ),
        docker: DockerContainer.awg2,
      );

      expect(laid.hasPatch(ServerPatchId.tunnelResponder), isTrue);
      expect(
        session.containerUploads.map((upload) => upload.path),
        contains(PatchEntrypoint.hookPath(ServerPatchId.managedRules)),
      );
    });
  });
}
