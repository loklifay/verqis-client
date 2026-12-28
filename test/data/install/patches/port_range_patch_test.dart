import 'package:verqis_client/data/install/iptables_rules.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/port_range_codec.dart';
import 'package:verqis_client/data/install/patches/port_range_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';
const PortRangePatch _patch = PortRangePatch();

/// Somebody else's translation, of the kind that has to be read and left alone.
const String _foreignRule =
    '-A PREROUTING -i eth0 -p tcp -m tcp --dport 8080 '
    '-j DNAT --to-destination 172.17.0.9:8080';

const ServerPortRange _band = ServerPortRange(ports: PortRange(20000, 20100));

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf({
    ServerPortRange? range = _band,
    String port = '51820',
  }) => ServerPatchContext(
    session: session,
    container: ContainerConfig(
      containerName: _container,
      protocolConfig: OpaqueProtocolConfig(
        server: {ConfigKeys.port: port},
        client: const {},
        protocolName: 'awg',
      ),
    ),
    docker: DockerContainer.awg2,
    settings: range == null ? const {} : encodePortRange(range),
  );

  /// A machine with systemd, nothing listening and no rules of ours.
  void answerMachine({
    String systemctl = '/usr/bin/systemctl\n',
    String listening = '',
    String natRules = '',
  }) {
    session
      ..answer('command -v systemctl', stdout: systemctl)
      ..answer('lsof -i -P -n', stdout: listening)
      ..answer('iptables -t nat -S PREROUTING', stdout: natRules);
  }

  setUp(() {
    session = FakeSshSession();
  });

  test('it is offered on the WireGuard family and not on XRay', () {
    expect(_patch.containers, isNot(contains(DockerContainer.xray)));
    expect(_patch.containers, contains(DockerContainer.awg2));
  });

  group('asking whether the band can be taken', () {
    test('a free band on a machine with systemd is ready', () async {
      answerMachine();

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    // The agent container runs the host half, and Docker keeps it running.
    test('a machine without systemd is not refused', () async {
      answerMachine(systemctl: '');

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    // podman publishes through netavark, in a table of its own.
    test('a machine whose ports podman publishes is taken', () async {
      answerMachine();
      session.publisher = PortPublisher.netavark;

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    test('a machine where nothing publishes a port is refused', () async {
      answerMachine();
      session.publisher = PortPublisher.unknown;

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.runtimeNotDocker,
      );
    });

    test('something listening inside the band is refused by name', () async {
      answerMachine(listening: 'sshd 1 root 3u IPv4 TCP *:20022 (LISTEN)\n');

      final check = await _patch.precheck(contextOf());

      expect(check.blocked, PatchFailureReason.portInUse);
      expect(check.detail, contains('20022'));
      expect(check.detail, contains('sshd'));
    });

    test('a translation of somebody else is refused by target', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -i eth0 -p udp -m udp --dport 20050 '
            '-j DNAT --to-destination 172.17.0.4:20050\n',
      );

      final check = await _patch.precheck(contextOf());

      expect(check.blocked, PatchFailureReason.portInUse);
      expect(check.detail, contains('172.17.0.4'));
    });

    test('a translation beside the band is left alone', () async {
      answerMachine(natRules: '$_foreignRule\n');

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    test('our own band is not what holds our own band', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -i eth0 -p udp -m udp --dport 20000:20100 '
            '-m comment --comment "${PortRangePatch.tag}:$_container:" '
            '-j DNAT --to-destination 172.17.0.4:51820\n',
      );

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    /// `amnezia-awg` is a prefix of `amnezia-awg2`.
    test(
      'the band of a container whose name is a prefix is not ours',
      () async {
        answerMachine(
          natRules:
              '-A PREROUTING -i eth0 -p udp -m udp --dport 20000:20100 '
              '-m comment --comment "${PortRangePatch.tag}:amnezia-awg:" '
              '-j DNAT --to-destination 172.17.0.4:51820\n',
        );

        final check = await _patch.precheck(contextOf());

        expect(check.blocked, PatchFailureReason.portInUse);
      },
    );

    test('a container with no port of its own is refused', () async {
      answerMachine();

      expect(
        (await _patch.precheck(contextOf(port: ''))).blocked,
        PatchFailureReason.containerUnreachable,
      );
    });

    test('nothing is changed while asking', () async {
      answerMachine();

      await _patch.precheck(contextOf());

      expect(
        session.commands.any(
          (command) => command.contains('iptables -t nat -A'),
        ),
        isFalse,
      );
    });
  });

  group('applying', () {
    test('the hook translates the band into the published port', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, contains('--dport 20000:20100'));
      expect(applied.hostHook, contains(r'--to-destination "$address:51820"'));
      expect(applied.hostHook, contains('-p udp'));
    });

    test('the address of the container is read at every run', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, contains('docker inspect'));
      expect(applied.hostHook, isNot(contains('172.17')));
    });

    /// A container stands on several networks, `inspect` lists them alphabetically.
    test(
      'the address comes from the publication, not from the alphabet',
      () async {
        final applied = await _patch.apply(contextOf());

        expect(applied.hostHook, contains('--dport 51820 -j DNAT'));
        expect(
          applied.hostHook.indexOf('iptables -t nat -S DOCKER'),
          lessThan(applied.hostHook.indexOf(r'if [ -z "$address" ]')),
        );
      },
    );

    /// The hook's unit runs after the Docker daemon, not after the container.
    test('the publication is waited for rather than assumed', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, contains(r'while [ "$attempt" -lt 60 ]'));
      expect(
        applied.hostHook.indexOf(r'[ -n "$address" ] && break'),
        lessThan(applied.hostHook.indexOf('iptables -t nat -A PREROUTING')),
      );
    });

    test('the old rule is dropped before the new one is laid down', () async {
      final applied = await _patch.apply(contextOf());

      final drop = applied.hostHook.indexOf('drop_tagged nat PREROUTING');
      final add = applied.hostHook.indexOf('iptables -t nat -A PREROUTING');
      expect(drop, greaterThan(-1));
      expect(add, greaterThan(drop));
    });

    test('nothing is added to the filter tables', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, isNot(contains('DOCKER-USER')));
      expect(applied.hostHook, isNot(contains('FORWARD')));
    });

    test('the band goes back into the record as it was read', () async {
      final applied = await _patch.apply(
        contextOf(
          range: const ServerPortRange(
            ports: PortRange(20000, 20100),
            selection: PortSelection.fixed,
            fixedPort: 20050,
          ),
        ),
      );

      expect(decodePortRange(applied.settings)?.chosenPort, 20050);
    });

    test('applying twice writes the same hook', () async {
      final first = await _patch.apply(contextOf());
      final second = await _patch.apply(contextOf());

      expect(second.hostHook, first.hostHook);
    });

    test('a band taken away leaves nothing to run', () async {
      final applied = await _patch.apply(contextOf(range: null));

      expect(applied.hostHook, isEmpty);
      expect(applied.settings, isEmpty);
      expect(session.commands.join(), contains('drop_tagged'));
    });
  });

  group('removing', () {
    test('the rule of this container goes and nothing else', () async {
      await _patch.remove(contextOf());

      final removal = session.commands.single;
      expect(removal, contains('${PortRangePatch.tag}:$_container'));
      expect(removal, contains('drop_tagged nat PREROUTING'));
    });

    test('removing twice is the same as removing once', () async {
      await _patch.remove(contextOf());
      final first = session.commands.single;
      await _patch.remove(contextOf());

      expect(session.commands, [first, first]);
    });
  });

  group('probing', () {
    test('our rule in PREROUTING is the patch being there', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -i eth0 -p udp --dport 20000:20100 '
            '-m comment --comment "${PortRangePatch.tag}:$_container:" '
            '-j DNAT --to-destination 172.17.0.4:51820\n',
      );

      expect(await _patch.probe(contextOf()), ServerPatchState.applied);
    });

    test('somebody else\'s rules are not ours', () async {
      answerMachine(natRules: '$_foreignRule\n');

      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });

    test('a chain that cannot be listed is not an answer', () async {
      answerMachine();

      expect(await _patch.probe(contextOf()), ServerPatchState.unknown);
    });

    test('a record with no band is a patch that is not there', () async {
      answerMachine(natRules: '$_foreignRule\n');

      expect(
        await _patch.probe(contextOf(range: null)),
        ServerPatchState.absent,
      );
    });
  });
}
