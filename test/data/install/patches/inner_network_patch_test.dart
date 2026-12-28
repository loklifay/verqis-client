import 'package:verqis_client/data/install/patches/inner_network_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const InnerNetworkPatch _patch = InnerNetworkPatch();

void main() {
  late FakeSshSession session;

  ServerPatchContext context() => ServerPatchContext(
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
    settings: const {},
  );

  setUp(() {
    session = FakeSshSession();
  });

  test('a new server gets it, and XRay has no need of it', () {
    expect(defaultPatches, contains(ServerPatchId.innerNetwork));
    expect(_patch.containers, isNot(contains(DockerContainer.xray)));
  });

  group('applying', () {
    late String hook;

    setUp(() async {
      hook = (await _patch.apply(context())).containerHook;
    });

    test('answers and what was redirected here pass before any refusal', () {
      expect(
        hook.indexOf('--ctstate ESTABLISHED,RELATED,DNAT -j RETURN'),
        isNonNegative,
      );
      expect(
        hook.indexOf('--ctstate ESTABLISHED,RELATED,DNAT -j RETURN'),
        lessThan(hook.indexOf('-j REJECT')),
      );
    });

    test('AmneziaDNS sits on such a network and stays open', () {
      expect(
        hook.indexOf('-d 172.29.172.254 -j RETURN'),
        inInclusiveRange(0, hook.indexOf('-j REJECT')),
      );
    });

    test('the cloud is refused along with the networks read at the start', () {
      expect(
        hook,
        contains(r'lay iptables 169.254.0.0/16 168.63.129.16 $(networks -4)'),
      );
      expect(hook, contains('iptables -I FORWARD 1 -i awg0 '));
    });
  });

  group('probing', () {
    test('our rule is applied, its absence is absent', () async {
      session.answer(
        'iptables -S FORWARD',
        stdout:
            '-P FORWARD ACCEPT\n-A FORWARD -i awg0 -m comment '
            '--comment "verqis-inner:amnezia-awg2:" -j verqis-inner\n',
      );
      expect(await _patch.probe(context()), ServerPatchState.applied);

      session = FakeSshSession()
        ..answer('iptables -S FORWARD', stdout: '-P FORWARD ACCEPT\n');
      expect(await _patch.probe(context()), ServerPatchState.absent);
    });

    test('a container that says nothing is unknown', () async {
      expect(await _patch.probe(context()), ServerPatchState.unknown);
    });
  });
}
