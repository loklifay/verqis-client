import 'package:verqis_client/data/install/patches/ping_quiet_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const PingQuietPatch _patch = PingQuietPatch();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;

  ServerPatchContext contextOf() => ServerPatchContext(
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
  );

  setUp(() {
    session = FakeSshSession();
  });

  test('a fresh install carries it unless somebody says otherwise', () {
    expect(defaultPatches, contains(ServerPatchId.pingQuiet));
  });

  test('it is offered on every container that carries traffic', () {
    expect(
      _patch.containers,
      containsAll(<DockerContainer>{
        DockerContainer.awg2,
        DockerContainer.wireGuard,
        DockerContainer.xray,
      }),
    );
  });

  test('the install script no longer lays the rule', () async {
    const registry = ScriptRegistry();

    final script = await registry.shared(SharedScript.setupHostFirewall);

    expect(script, isNot(contains('icmp-type echo-request')));
  });

  group('asking whether the machine can take it', () {
    test('a machine with systemd is ready', () async {
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    // The agent container runs the host hooks, and Docker keeps it running.
    test('a machine without systemd is not refused', () async {
      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    test('nothing is changed while asking', () async {
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');

      await _patch.precheck(contextOf());

      expect(
        session.commands.any((command) => command.contains('iptables')),
        isFalse,
      );
    });
  });

  group('applying', () {
    test('the hook drops the echo of both families', () async {
      final applied = await _patch.apply(contextOf());

      expect(
        applied.hostHook,
        contains('iptables -C INPUT ${PingQuietPatch.rule}'),
      );
      expect(
        applied.hostHook,
        contains('iptables -A INPUT ${PingQuietPatch.rule}'),
      );
      expect(applied.hostHook, contains(PingQuietPatch.ruleV6));
      expect(applied.containerHook, isEmpty);
    });

    // Neighbour discovery and «packet too big» ride on ICMPv6 too.
    test('only the echo is dropped', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, isNot(contains('-p ipv6-icmp -j DROP')));
      expect(applied.hostHook, isNot(contains('-p icmp -j DROP')));
    });

    test(
      'a machine without ip6tables is left after the first family',
      () async {
        final applied = await _patch.apply(contextOf());

        expect(applied.hostHook, contains('command -v ip6tables'));
      },
    );

    test('nothing is remembered: the rule is the same everywhere', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.settings, isEmpty);
    });
  });

  group('removing', () {
    test('every copy of the rule goes, in both families', () async {
      await _patch.remove(contextOf());

      expect(
        session.commands,
        contains(contains('iptables -D INPUT ${PingQuietPatch.rule}')),
      );
      expect(
        session.commands,
        contains(contains('ip6tables -D INPUT ${PingQuietPatch.ruleV6}')),
      );
    });
  });

  group('probing', () {
    void answerTrace({required bool present}) =>
        session.answer('test -f', stdout: present ? 'present\n' : '');

    test('our hook and the rule in place is applied', () async {
      answerTrace(present: true);
      session.answer('iptables -C INPUT', stdout: 'quiet\n');

      expect(await _patch.probe(contextOf()), ServerPatchState.applied);
    });

    test('our hook with the rule taken out under it is absent', () async {
      answerTrace(present: true);
      session.answer('iptables -C INPUT', stdout: 'answering\n');

      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });

    // Older builds and the original lay the rule without the hook.
    test('the rule without our hook is not this patch', () async {
      answerTrace(present: false);
      session.answer('iptables -C INPUT', stdout: 'quiet\n');

      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });

    test('a server that answers nothing is unknown, not absent', () async {
      answerTrace(present: true);

      expect(await _patch.probe(contextOf()), ServerPatchState.unknown);
    });

    test('the rule is not even asked about without our hook', () async {
      answerTrace(present: false);

      await _patch.probe(contextOf());

      expect(
        session.commands.any((command) => command.contains('iptables -C')),
        isFalse,
      );
    });
  });
}
