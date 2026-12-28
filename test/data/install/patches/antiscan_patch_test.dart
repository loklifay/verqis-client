import 'package:verqis_client/data/install/patches/antiscan_patch.dart';
import 'package:verqis_client/data/install/patches/scanner_networks.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const AntiscanPatch _patch = AntiscanPatch();

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf([Map<String, Object?> settings = const {}]) =>
      ServerPatchContext(
        session: session,
        container: const ContainerConfig(
          containerName: 'amnezia-awg2',
          protocolConfig: OpaqueProtocolConfig(
            server: {},
            client: {},
            protocolName: 'awg',
          ),
        ),
        docker: DockerContainer.awg2,
        settings: settings,
      );

  setUp(() {
    session = FakeSshSession();
  });

  test('nobody gets it without asking', () {
    expect(defaultPatches, isNot(contains(ServerPatchId.antiscan)));
  });

  test('the chain of every container has a name the kernel takes', () {
    final chains = {
      for (final container in _patch.containers)
        AntiscanPatch.chainOf(container.wireName),
    };

    expect(chains, hasLength(_patch.containers.length));
    expect(chains.every((chain) => chain.length <= 28), isTrue);
  });

  group('applying', () {
    test('new connections alone are judged, before Docker rewrites them', () {
      final hook = AntiscanPatch.hostHook('amnezia-awg2', const []);

      expect(
        hook,
        contains(
          'iptables -t mangle -I PREROUTING 1 -m conntrack --ctstate NEW',
        ),
      );
      for (final network in scannerNetworks.followedBy(scannerNetworks6)) {
        expect(hook, contains('-s $network -j DROP'));
      }
    });

    test('the address it is applied from is let through first', () async {
      session.answer(r'$SSH_CLIENT', stdout: '185.224.228.7 50112 22\n');

      final applied = await _patch.apply(contextOf());

      expect(applied.settings, {
        AntiscanPatch.allowedKey: ['185.224.228.7'],
      });
      expect(
        applied.hostHook.indexOf('-s 185.224.228.7 -j RETURN'),
        lessThan(applied.hostHook.indexOf('-j DROP')),
      );
    });

    test('earlier addresses are kept, and a family keeps to its own', () async {
      session.answer(r'$SSH_CLIENT', stdout: '2001:db8::7 50112 22\n');

      final applied = await _patch.apply(
        contextOf(const {
          AntiscanPatch.allowedKey: ['203.0.113.9', 'x; reboot'],
        }),
      );

      expect(applied.settings[AntiscanPatch.allowedKey], [
        '2001:db8::7',
        '203.0.113.9',
      ]);
      final (first, second) = switch (applied.hostHook.split(
        'ip6tables-restore --noflush',
      )) {
        [final first, final second] => (first, second),
        final parts => fail('${parts.length} parts'),
      };
      expect(first, isNot(contains('2001:db8::7')));
      expect(second, isNot(contains('203.0.113.9')));
    });
  });

  group('probing', () {
    test('our rule is applied, its absence is absent', () async {
      session.answer(
        'iptables -t mangle -S PREROUTING',
        stdout:
            '-P PREROUTING ACCEPT\n'
            '-A PREROUTING -m conntrack --ctstate NEW -m comment '
            '--comment "verqis-scan:amnezia-awg2:" -j verqis-scan-awg2\n',
      );
      expect(await _patch.probe(contextOf()), ServerPatchState.applied);

      session = FakeSshSession()
        ..answer(
          'iptables -t mangle -S PREROUTING',
          stdout: '-P PREROUTING ACCEPT\n',
        );
      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });

    test('a server that answers nothing is unknown', () async {
      expect(await _patch.probe(contextOf()), ServerPatchState.unknown);
    });
  });
}
