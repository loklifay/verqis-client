import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/patches/connection_rate_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';

import '../../ssh/fake_ssh_session.dart';

const ConnectionRatePatch _patch = ConnectionRatePatch();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;

  ServerPatchContext contextOf({String? port}) => ServerPatchContext(
    session: session,
    container: ContainerConfig(
      containerName: 'amnezia-xray',
      protocolConfig: OpaqueProtocolConfig(
        server: {'port': ?port},
        client: const {},
        protocolName: 'xray',
      ),
    ),
    docker: DockerContainer.xray,
  );

  void answerSystemd() =>
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');

  setUp(() {
    session = FakeSshSession();
  });

  test('a fresh install does not carry it', () {
    expect(defaultPatches, isNot(contains(ServerPatchId.connectionRate)));
  });

  // The reason is the REALITY handshake: a silent connection costs the server two.
  test('it is offered on XRay and nowhere else', () {
    expect(_patch.containers, <DockerContainer>{DockerContainer.xray});
  });

  group('asking whether the machine can take it', () {
    test('a machine that takes the rule is ready', () async {
      answerSystemd();
      session.answer('AMNEZIA_RATE_PROBE', stdout: 'countable\n');

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    // The agent container runs the host half, and Docker keeps it running.
    test('a machine without systemd is not refused', () async {
      session.answer('AMNEZIA_RATE_PROBE', stdout: 'countable\n');

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    test('a machine that will not take the rule is refused', () async {
      answerSystemd();

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.connectionRateUnavailable,
      );
    });

    test('the question is asked in a chain nothing traverses', () async {
      answerSystemd();
      session.answer('AMNEZIA_RATE_PROBE', stdout: 'countable\n');

      await _patch.precheck(contextOf());

      final probe = session.commands.firstWhere(
        (command) => command.contains(ConnectionRatePatch.probeChain),
      );
      expect(probe, contains('-N ${ConnectionRatePatch.probeChain}'));
      expect(probe, contains('-X ${ConnectionRatePatch.probeChain}'));
      expect(probe, isNot(contains('-I DOCKER-USER')));
      expect(probe, isNot(contains('-A DOCKER-USER')));
    });
  });

  group('applying', () {
    test('the hook counts new connections per address', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, contains('-I DOCKER-USER'));
      expect(applied.hostHook, contains('--ctstate NEW'));
      expect(applied.hostHook, contains('--hashlimit-mode srcip'));
      expect(
        applied.hostHook,
        contains('--hashlimit-above ${ConnectionRatePatch.perSecond}/sec'),
      );
      expect(
        applied.hostHook,
        contains('--hashlimit-burst ${ConnectionRatePatch.burst}'),
      );
      expect(applied.hostHook, contains('-j DROP'));
    });

    test('the rule is laid on the port the container answers on', () async {
      final applied = await _patch.apply(contextOf(port: '8443'));

      expect(applied.hostHook, contains('--dport 8443'));
    });

    test('a container that names no port is the XRay default', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, contains('--dport 443'));
    });

    // Otherwise a re-apply over an older client's rule would count twice.
    test('the rule an older client laid goes under its own tag', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, contains("'amnezia-rate:amnezia-xray:'"));
      expect(
        applied.hostHook,
        contains('--comment "verqis-rate:amnezia-xray:'),
      );
    });

    // The outward interface can be renamed between boots.
    test('the previous copy goes before the new one is laid', () async {
      final applied = await _patch.apply(contextOf());

      final dropped = applied.hostHook.indexOf(
        'drop_tagged filter DOCKER-USER',
      );
      final laid = applied.hostHook.indexOf('-I DOCKER-USER');
      expect(dropped, isNonNegative);
      expect(laid, greaterThan(dropped));
    });

    test(
      'nothing runs inside the container: the rule is the machine\'s',
      () async {
        final applied = await _patch.apply(contextOf());

        expect(applied.containerHook, isEmpty);
        expect(applied.settings, isEmpty);
      },
    );
  });

  group('removing', () {
    test('every rule carrying our tag goes', () async {
      await _patch.remove(contextOf());

      expect(
        session.commands,
        contains(contains('drop_tagged filter DOCKER-USER')),
      );
      expect(
        session.commands,
        contains(contains('${ConnectionRatePatch.tag}:amnezia-xray:')),
      );
    });
  });

  group('probing', () {
    test('our tag in the chain is applied', () async {
      session.answer(
        'iptables -S DOCKER-USER',
        stdout:
            '-N DOCKER-USER\n'
            '-A DOCKER-USER -p tcp -m comment '
            '--comment "${ConnectionRatePatch.tag}:amnezia-xray:20" -j DROP\n',
      );

      expect(await _patch.probe(contextOf()), ServerPatchState.applied);
    });

    test('the rule an older client laid is applied too', () async {
      session.answer(
        'iptables -S DOCKER-USER',
        stdout:
            '-N DOCKER-USER\n'
            '-A DOCKER-USER -p tcp -m comment '
            '--comment "amnezia-rate:amnezia-xray:20" -j DROP\n',
      );

      expect(await _patch.probe(contextOf()), ServerPatchState.applied);
    });

    test('a chain without it is absent', () async {
      session.answer('iptables -S DOCKER-USER', stdout: '-N DOCKER-USER\n');

      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });

    test('a server that answers nothing is unknown, not absent', () async {
      expect(await _patch.probe(contextOf()), ServerPatchState.unknown);
    });
  });
}
