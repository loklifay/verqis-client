import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/patches/ipv6_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';
const Ipv6Patch _patch = Ipv6Patch();

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf({Map<String, Object?> settings = const {}}) =>
      ServerPatchContext(
        session: session,
        container: const ContainerConfig(
          containerName: _container,
          protocolConfig: OpaqueProtocolConfig(
            server: {},
            client: {},
            protocolName: 'awg',
          ),
        ),
        docker: DockerContainer.awg2,
        settings: settings,
      );

  /// A machine that can take the patch. The fake keeps the first answer.
  void answerMachine({
    String systemctl = '/usr/bin/systemctl\n',
    String routes = 'default via fe80::1 dev eth0\n',
    String addresses = 'inet6 2a01:4f8::1/64 scope global\n',
    String ip6tables = '/sbin/ip6tables\n',
    String daemon = '',
    String peers = '',
    String daemonArgs = '/usr/bin/dockerd -H fd://\n',
  }) {
    session
      ..answer('command -v systemctl', stdout: systemctl)
      ..answer('-C dockerd', stdout: daemonArgs)
      ..answer('ip -6 route show default', stdout: routes)
      ..answer('ip -6 addr show scope global', stdout: addresses)
      ..answer('command -v ip6tables', stdout: ip6tables)
      ..answer('cat ${Ipv6Patch.dockerConfig}', stdout: daemon)
      ..answer('grep -c', stdout: peers);
  }

  setUp(() {
    session = FakeSshSession();
  });

  group('asking whether the machine can take it', () {
    test('a machine with IPv6 is ready, and says what it will cost', () async {
      answerMachine();

      final check = await _patch.precheck(contextOf());

      expect(check.canApply, isTrue);
      expect(check.notices, contains(PatchNotice.dockerDaemonRestart));
      expect(check.notices, contains(PatchNotice.ipv6PerAccess));
    });

    test('a machine without IPv6 is refused, and nothing is done', () async {
      answerMachine(routes: '');

      final check = await _patch.precheck(contextOf());

      expect(check.blocked, PatchFailureReason.hostHasNoIpv6);
      expect(session.containerUploads, isEmpty);
    });

    test('a machine with no global address of its own is refused', () async {
      answerMachine(addresses: '');

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.hostHasNoIpv6,
      );
    });

    // NixOS starts the daemon on a file in the store.
    test('a daemon reading its settings elsewhere is refused', () async {
      answerMachine(
        daemonArgs:
            '/nix/store/abc-docker/bin/dockerd '
            '--config-file=/nix/store/def-daemon.json\n',
      );

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.dockerConfigElsewhere,
      );
    });

    // podman reads no daemon.json at all: there is no dockerd to read it.
    test('a machine with no Docker daemon is refused', () async {
      answerMachine(daemonArgs: '');

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.runtimeNotDocker,
      );
    });

    test('the settings file is read off both shapes of the flag', () {
      expect(daemonConfigFileOf('dockerd -H fd://'), isNull);
      expect(
        daemonConfigFileOf('dockerd --config-file=/nix/store/x.json'),
        '/nix/store/x.json',
      );
      expect(
        daemonConfigFileOf('dockerd --config-file ${Ipv6Patch.dockerConfig}'),
        Ipv6Patch.dockerConfig,
      );
    });

    test('a machine without systemd is refused', () async {
      answerMachine(systemctl: '');

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.systemdMissing,
      );
    });

    test('a container without ip6tables is refused', () async {
      answerMachine(ip6tables: '');

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.containerLacksIpv6Tools,
      );
    });

    test('a daemon configuration that is not JSON is refused', () async {
      answerMachine(daemon: 'not json {');

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.dockerConfigUnreadable,
      );
    });

    test('a daemon that already has IPv6 costs no restart', () async {
      answerMachine(daemon: '{"ipv6": true}');

      final check = await _patch.precheck(contextOf());

      expect(check.canApply, isTrue);
      expect(check.notices, isNot(contains(PatchNotice.dockerDaemonRestart)));
    });

    test('the accesses already out are named, not counted', () async {
      answerMachine();
      session.containerFiles[clientsTablePath(
        DockerContainer.awg2,
      )] = encodeClientsTable(const [
        ServerClient(clientId: 'one', name: 'Laptop'),
        ServerClient(clientId: 'two', name: 'Phone'),
      ]);

      final check = await _patch.precheck(contextOf());

      expect(check.affected, ['Laptop', 'Phone']);
      expect(check.detail, '2');
    });

    test(
      'a server whose table this build never wrote is counted instead',
      () async {
        answerMachine(peers: '3\n');

        final check = await _patch.precheck(contextOf());

        expect(check.detail, '3');
        expect(check.affected, hasLength(3));
        expect(check.affected.every((name) => name.isEmpty), isTrue);
      },
    );

    test('asking does not rebuild the table of accesses', () async {
      answerMachine(peers: '1\n');

      await _patch.precheck(contextOf());

      expect(session.containerUploads, isEmpty);
    });
  });

  group('applying', () {
    test('the daemon keeps its own keys and gains IPv6', () async {
      answerMachine(daemon: '{"log-driver": "journald"}');

      await _patch.apply(contextOf());

      final written = session.uploadedFiles.values.map(utf8.decode);
      final daemon = written.firstWhere((text) => text.contains('log-driver'));
      final decoded = jsonDecode(daemon) as Map<String, Object?>;
      expect(decoded['log-driver'], 'journald');
      expect(decoded['ipv6'], true);
      expect(decoded['fixed-cidr-v6'], contains('::/64'));
    });

    test('a daemon that is already set up is not restarted', () async {
      answerMachine(daemon: '{"ipv6": true}');

      await _patch.apply(contextOf());

      expect(
        session.commands.any(
          (command) => command.contains('systemctl restart docker'),
        ),
        isFalse,
      );
    });

    test('a daemon without IPv6 is set up, and that costs a restart', () async {
      answerMachine();

      await _patch.apply(contextOf());

      expect(
        session.commands.any(
          (command) => command.contains('systemctl restart docker'),
        ),
        isTrue,
      );
    });

    test(
      'the prefix is kept, so applying again keeps the same addresses',
      () async {
        answerMachine();

        final first = await _patch.apply(contextOf());
        final second = await _patch.apply(contextOf(settings: first.settings));

        expect(first.settings[Ipv6Patch.prefixKey], isNotNull);
        expect(second.settings, first.settings);
        expect(second.containerHook, first.containerHook);
      },
    );

    test(
      'the hook is idempotent and carries the tunnel of this container',
      () async {
        answerMachine();

        final applied = await _patch.apply(contextOf());

        expect(applied.containerHook, contains('tunnel=awg0'));
        expect(applied.containerHook, contains('ip6tables -C'));
        expect(
          applied.containerHook,
          contains('net.ipv6.conf.all.forwarding=1'),
        );
        expect(applied.hostHook, contains('ip6tables -t nat -C POSTROUTING'));
      },
    );
  });

  group('removing', () {
    test('a patch that was never applied does nothing', () async {
      await _patch.remove(contextOf());

      expect(session.commands, isEmpty);
      expect(session.scripts, isEmpty);
    });

    test('the address and the rules are taken back off', () async {
      await _patch.remove(contextOf(settings: {'prefix': 'fd42:1:2'}));

      expect(session.scripts.single, contains('ip -6 addr del'));
      expect(
        session.scripts.single,
        contains('ip6tables -t nat -D POSTROUTING'),
      );
      expect(
        session.commands.any(
          (command) => command.contains('systemctl restart docker'),
        ),
        isFalse,
      );
    });
  });

  group('probing', () {
    test('the address on the tunnel is what applied means', () async {
      session.answer(
        'ip -6 addr show dev awg0',
        stdout: '    inet6 fd42:1:2::1/64 scope global\n',
      );

      expect(
        await _patch.probe(contextOf(settings: {'prefix': 'fd42:1:2'})),
        ServerPatchState.applied,
      );
    });

    test(
      'a tunnel without it is absent, whatever the record remembers',
      () async {
        session.answer('ip -6 addr show dev awg0', stdout: '');

        expect(
          await _patch.probe(contextOf(settings: {'prefix': 'fd42:1:2'})),
          ServerPatchState.absent,
        );
      },
    );

    test('a container that is not there is unknown, not absent', () async {
      session.answer(
        'ip -6 addr show dev awg0',
        stderr: 'Error: No such container: amnezia-awg2',
      );

      expect(await _patch.probe(contextOf()), ServerPatchState.unknown);
    });

    test('an address put there by another installation still counts', () async {
      session.answer(
        'ip -6 addr show dev awg0',
        stdout: '    inet6 fdaa:bb:cc::1/64 scope global\n',
      );

      expect(await _patch.probe(contextOf()), ServerPatchState.applied);
    });
  });
}
