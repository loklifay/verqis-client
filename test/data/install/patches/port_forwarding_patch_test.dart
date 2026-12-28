import 'package:verqis_client/data/install/iptables_rules.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/port_forwarding_codec.dart';
import 'package:verqis_client/data/install/patches/port_forwarding_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';
const PortForwardingPatch _patch = PortForwardingPatch();
final PortForwardingPatch _pooled = PortForwardingPatch(
  scripts: ScriptRegistry((key) => File(key).readAsString()),
);

/// Somebody else's rule, of the kind that has to be read and left alone.
const String _foreignRule =
    '-A PREROUTING -i eth0 -p tcp -m tcp --dport 8080 '
    '-j DNAT --to-destination 172.17.0.9:8080';

ForwardingRule _rule({
  String id = 'rule-1',
  String ports = '51413',
  ForwardedProtocol protocol = ForwardedProtocol.both,
  String target = '10.8.1.2',
}) => ForwardingRule(
  id: id,
  name: 'Torrents',
  ports: parsePortList(ports).ranges,
  protocol: protocol,
  targetAddress: target,
  createdAt: DateTime.utc(2026, 8, 29),
);

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf(List<ForwardingRule> rules) =>
      ServerPatchContext(
        session: session,
        container: const ContainerConfig(
          containerName: _container,
          protocolConfig: OpaqueProtocolConfig(
            server: {'port': 51820},
            client: {},
            protocolName: 'awg',
          ),
        ),
        docker: DockerContainer.awg2,
        settings: encodeForwardingRules(rules),
      );

  ServerPatchContext contextWith(PortForwarding forwarding) =>
      ServerPatchContext(
        session: session,
        container: const ContainerConfig(
          containerName: _container,
          protocolConfig: OpaqueProtocolConfig(
            server: {'port': 51820},
            client: {},
            protocolName: 'awg',
          ),
        ),
        docker: DockerContainer.awg2,
        settings: encodePortForwarding(forwarding),
      );

  final pool = PortForwarding(
    pool: parsePortList('20000-20999, 25565').ranges,
    grants: const {'10.8.1.5': 3, '10.8.1.6': unlimitedPorts},
  );

  /// A machine with systemd, nothing listening and no rules of ours.
  void answerMachine({
    String systemctl = '/usr/bin/systemctl\n',
    String listening = '',
    String natRules = '',
    String? containerRules,
  }) {
    session
      ..answer('command -v systemctl', stdout: systemctl)
      ..answer('lsof -i -P -n', stdout: listening)
      ..answer('docker exec', stdout: containerRules ?? natRules)
      ..answer('iptables -t nat -S PREROUTING', stdout: natRules)
      ..answer('go build', stdout: 'portmap-built');
  }

  setUp(() {
    session = FakeSshSession();
  });

  group('asking whether the machine can take it', () {
    test('free ports are ready, and the exposure is said out loud', () async {
      answerMachine();

      final check = await _patch.precheck(contextOf([_rule()]));

      expect(check.canApply, isTrue);
      expect(check.notices, contains(PatchNotice.internetExposure));
    });

    test(
      'a taken port is refused, and the refusal names who took it',
      () async {
        answerMachine(
          listening: 'sshd 701 root 3u IPv4 17284 0t0 TCP *:51413 (LISTEN)\n',
        );

        final check = await _patch.precheck(contextOf([_rule()]));

        expect(check.blocked, PatchFailureReason.portInUse);
        expect(check.detail, contains('51413'));
        expect(check.detail, contains('sshd'));
      },
    );

    test('a port this container already forwards is not taken', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -i eth0 -p tcp -m tcp --dport 51413 '
            '-m comment --comment "${PortForwardingPatch.tag}'
            ':$_container:rule-1" -j DNAT --to-destination 172.17.0.2:51413\n',
      );

      expect((await _patch.precheck(contextOf([_rule()]))).canApply, isTrue);
    });

    // Whichever `DNAT` sits earlier wins.
    test('a port our other container forwards is taken, not free', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -i eth0 -p tcp -m tcp --dport 51413 '
            '-m comment --comment "${PortForwardingPatch.tag}'
            ':verqis-awg-alt:rule-9" -j DNAT --to-destination 172.17.0.3:51413'
            '\n',
      );

      final check = await _patch.precheck(contextOf([_rule()]));

      expect(check.blocked, PatchFailureReason.portInUse);
      expect(check.detail, contains('51413'));
    });

    test('a port a stranger forwards is refused as well', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -i eth0 -p tcp -m tcp --dport 51413 '
            '-j DNAT --to-destination 172.17.0.9:51413\n',
      );

      expect(
        (await _patch.precheck(contextOf([_rule()]))).blocked,
        PatchFailureReason.portInUse,
      );
    });

    // The agent container runs the host half, and Docker keeps it running.
    test('a machine without systemd is not refused', () async {
      answerMachine(systemctl: '');

      expect((await _patch.precheck(contextOf([_rule()]))).canApply, isTrue);
    });

    // podman publishes through netavark, in a table of its own.
    test('a machine whose ports podman publishes is taken', () async {
      answerMachine();
      session.publisher = PortPublisher.netavark;

      expect((await _patch.precheck(contextOf([_rule()]))).canApply, isTrue);
    });

    test('a machine where nothing publishes a port is refused', () async {
      answerMachine();
      session.publisher = PortPublisher.unknown;

      expect(
        (await _patch.precheck(contextOf([_rule()]))).blocked,
        PatchFailureReason.runtimeNotDocker,
      );
    });

    test('a rule with nowhere to point never becomes a rule', () async {
      answerMachine();

      expect(
        (await _patch.precheck(contextOf([_rule(target: '')]))).canApply,
        isTrue,
      );
    });

    test('no rules is nothing to check', () async {
      expect((await _patch.precheck(contextOf(const []))).canApply, isTrue);
      expect(session.commands, isEmpty);
    });
  });

  group('applying', () {
    test('both hops are laid down, tagged with the rule', () async {
      answerMachine();

      final applied = await _patch.apply(contextOf([_rule()]));

      const tagged = '${PortForwardingPatch.tag}:$_container:rule-1';
      expect(applied.hostHook, contains('iptables -t nat -A PREROUTING'));
      expect(applied.hostHook, contains(tagged));
      expect(
        applied.containerHook,
        contains('--to-destination 10.8.1.2:51413'),
      );
      expect(applied.containerHook, contains(tagged));
    });

    test('both transports become their own rules', () async {
      answerMachine();

      final applied = await _patch.apply(
        contextOf([_rule(protocol: ForwardedProtocol.both)]),
      );

      expect(applied.containerHook, contains('-p tcp'));
      expect(applied.containerHook, contains('-p udp'));
    });

    test('a range travels as a range, not as twenty rules', () async {
      answerMachine();

      final applied = await _patch.apply(
        contextOf([
          _rule(ports: '27015-27020', protocol: ForwardedProtocol.udp),
        ]),
      );

      expect(applied.containerHook, contains('--dport 27015:27020'));
      expect('--dport'.allMatches(applied.containerHook).length, 2);
    });

    test('the address is the one the publication points at, waited for', () async {
      answerMachine();

      final applied = await _patch.apply(contextOf([_rule()]));

      // The hook's unit runs after the Docker daemon, not after the container.
      expect(applied.hostHook, contains('--dport 51820 -j DNAT'));
      expect(applied.hostHook, contains('attempt'));
      expect(applied.hostHook, contains('docker inspect'));
    });

    test('the hook clears by the tag of the container, not of a rule', () async {
      answerMachine();

      final applied = await _patch.apply(contextOf([_rule()]));

      expect(
        applied.hostHook,
        contains(
          "drop_tagged nat PREROUTING '${PortForwardingPatch.tag}:$_container:'",
        ),
      );
      expect(
        applied.containerHook,
        contains(
          "drop_tagged filter FORWARD '${PortForwardingPatch.tag}:$_container:'",
        ),
      );
    });

    test('a rule taken out of the set is taken off the machine too', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -i eth0 -p tcp -m tcp --dport 6881 '
            '-m comment --comment "${PortForwardingPatch.tag}'
            ':$_container:rule-2" -j DNAT --to-destination 172.17.0.2:6881\n',
      );

      await _patch.apply(contextOf([_rule()]));

      final dropped = session.commands.where(
        (command) => command.contains(':rule-2'),
      );
      expect(dropped, isNotEmpty);
      expect(dropped.single, contains('flush_conntrack tcp 6881 6881'));
    });

    test('a rule still in the set is left where it is', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -i eth0 -p tcp -m tcp --dport 51413 '
            '-m comment --comment "${PortForwardingPatch.tag}'
            ':$_container:rule-1" -j DNAT --to-destination 172.17.0.2:51413\n',
      );

      await _patch.apply(contextOf([_rule()]));

      expect(
        session.commands.any((command) => command.contains('flush_conntrack')),
        isFalse,
      );
    });

    test('a rule is dropped before it is laid down again', () async {
      answerMachine();

      final applied = await _patch.apply(contextOf([_rule()]));

      expect(
        applied.hostHook.indexOf('drop_tagged nat PREROUTING'),
        lessThan(applied.hostHook.indexOf('iptables -t nat -A PREROUTING')),
      );
    });

    test('the last rule taken away removes the patch instead', () async {
      answerMachine();

      final applied = await _patch.apply(contextOf(const []));

      expect(applied.hostHook, isEmpty);
      expect(applied.containerHook, isEmpty);
      expect(applied.settings, isEmpty);
      expect(
        session.commands.any((command) => command.contains('drop_tagged')),
        isTrue,
      );
    });
  });

  group('removing', () {
    test('both hops go, by the tag of this container', () async {
      await _patch.remove(contextOf([_rule()]));

      expect(
        session.commands.single,
        contains('${PortForwardingPatch.tag}:$_container:'),
      );
      expect(session.scripts.single, contains('drop_tagged filter FORWARD'));
    });

    test('what the rule was carrying goes with it', () async {
      await _patch.remove(
        contextOf([
          _rule(ports: '27015-27020', protocol: ForwardedProtocol.udp),
        ]),
      );

      expect(
        session.commands.single,
        contains('flush_conntrack udp 27015 27020'),
      );
    });
  });

  group('probing', () {
    test('every rule present means applied', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -m comment --comment '
            '"${PortForwardingPatch.tag}:$_container:rule-1" -j DNAT\n',
      );

      expect(
        await _patch.probe(contextOf([_rule()])),
        ServerPatchState.applied,
      );
    });

    test('a rule the server does not have reads as absent', () async {
      answerMachine(natRules: '$_foreignRule\n');

      expect(await _patch.probe(contextOf([_rule()])), ServerPatchState.absent);
    });

    test('a chain that cannot be listed is unknown, not absent', () async {
      answerMachine();

      expect(
        await _patch.probe(contextOf([_rule()])),
        ServerPatchState.unknown,
      );
    });

    test('the machine alone is not enough: the container is asked', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -m comment --comment '
            '"${PortForwardingPatch.tag}:$_container:rule-1" -j DNAT\n',
        containerRules: '-A PREROUTING -j RETURN\n',
      );

      expect(await _patch.probe(contextOf([_rule()])), ServerPatchState.absent);
    });

    test('a container that cannot answer is unknown, not absent', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -m comment --comment '
            '"${PortForwardingPatch.tag}:$_container:rule-1" -j DNAT\n',
        containerRules: '',
      );

      expect(
        await _patch.probe(contextOf([_rule()])),
        ServerPatchState.unknown,
      );
    });

    test('no rules of our own means the patch is not there', () async {
      answerMachine(natRules: '$_foreignRule\n');

      expect(await _patch.probe(contextOf(const [])), ServerPatchState.absent);
    });
  });

  /// `--dport` takes a range as `a:b`, `--to-destination` as `a-b`.
  group('a forwarded range', () {
    test('is written with a dash where the destination is', () async {
      final applied = await _patch.apply(
        contextOf([
          _rule(
            id: 'rule-range',
            ports: '51500-51502',
            protocol: ForwardedProtocol.tcp,
          ),
        ]),
      );

      expect(applied.hostHook, contains('--dport 51500:51502'));
      expect(
        applied.hostHook,
        contains(r'--to-destination "$address:51500-51502"'),
      );
      expect(
        applied.containerHook,
        contains('--to-destination 10.8.1.2:51500-51502'),
      );
    });
  });

  group('a pool for the devices holding a key', () {
    test('takes the first hop for both transports, once', () async {
      answerMachine();

      final applied = await _pooled.apply(contextWith(pool));

      const tagged = '${PortForwardingPatch.tag}:$_container:pool';
      expect(applied.hostHook, contains(tagged));
      expect(applied.hostHook, contains('-p tcp --dport 20000:20999'));
      expect(applied.hostHook, contains('-p udp --dport 25565'));
    });

    test('starts the mapper with the pool and its own tag', () async {
      answerMachine();

      final applied = await _pooled.apply(contextWith(pool));

      expect(applied.hostHook, contains(PortForwardingPatch.mapperInContainer));
      expect(applied.hostHook, contains('-pool 20000-20999,25565'));
      expect(
        applied.hostHook,
        contains('-tag ${PortForwardingPatch.mapperTag(_container)}'),
      );
    });

    test('writes who may take ports, so a grant holds at once', () async {
      answerMachine();

      final applied = await _pooled.apply(contextWith(pool));

      expect(applied.containerHook, contains(PortForwardingPatch.policyPath));
      expect(applied.containerHook, contains('10.8.1.5 3\n'));
      expect(applied.containerHook, contains('10.8.1.6 0\n'));
    });

    test('is not built again from the same sources', () async {
      answerMachine();
      final sources = await ScriptRegistry((key) => File(key).readAsString())
          .portmap();
      session
        ..answer(
          '/revision',
          stdout: PortForwardingPatch.sourceRevision(sources),
        )
        ..answer('test -x', stdout: 'present');

      await _pooled.apply(contextWith(pool));

      expect(
        session.commands.where((command) => command.contains('go build')),
        isEmpty,
      );
    });

    test('is built again once its binary is gone', () async {
      answerMachine();
      final sources = await ScriptRegistry((key) => File(key).readAsString())
          .portmap();
      session.answer(
        '/revision',
        stdout: PortForwardingPatch.sourceRevision(sources),
      );

      await _pooled.apply(contextWith(pool));

      final directory = PortForwardingPatch.directoryOf(_container);
      expect(
        session.commands.singleWhere((command) => command.contains('go build')),
        'sudo docker run --rm -v $directory/src:/src -w /src '
        '-e CGO_ENABLED=0 -e GOTOOLCHAIN=local '
        'docker.io/library/golang:1.27.5-alpine go build -p 1 -trimpath '
        '-ldflags="-s -w" -o /src/portmap.bin ./daemon < /dev/null 2>&1 '
        '&& sudo install -m 0755 $directory/src/portmap.bin $directory/portmap '
        '&& sudo rm -f $directory/src/portmap.bin '
        '&& echo portmap-built',
      );
    });

    test(
      'a build that did not finish is a refusal, and is not remembered',
      () async {
        session.answer('go build', stdout: 'Unable to find image\n');

        await expectLater(
          _pooled.apply(contextWith(pool)),
          throwsA(const ServerFailure(ServerFailureReason.dockerFailed)),
        );

        expect(
          session.commands.where(
            (command) =>
                command.contains('install -D') && command.contains('/revision'),
          ),
          isEmpty,
        );
      },
    );

    test('a rule inside the pool is refused before anything changes', () async {
      answerMachine();

      final check = await _pooled.precheck(
        contextWith(pool.copyWith(rules: [_rule(ports: '25565')])),
      );

      expect(check.blocked, PatchFailureReason.portInUse);
      expect(check.detail, '25565');
      expect(session.commands, isEmpty);
    });

    test('without a pool, nobody is granted anything', () {
      final stored = encodePortForwarding(
        PortForwarding(rules: [_rule()], grants: const {'10.8.1.5': 3}),
      );

      expect(decodePortForwarding(stored).grants, isEmpty);
    });
  });

  group('the hop inside the container', () {
    test('leaves the devices own traffic alone', () async {
      answerMachine();

      final applied = await _patch.apply(contextOf([_rule(ports: '443')]));

      expect(
        applied.containerHook,
        contains('-A PREROUTING ! -i awg0 -p tcp --dport 443'),
      );
    });
  });
}
