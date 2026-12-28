import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../server_script_sandbox.dart';
import '../ssh/fake_ssh_session.dart';

void main() {
  late FakeSshSession session;

  setUp(() {
    session = FakeSshSession();
  });

  group('writing a file the SSH user cannot write', () {
    test(
      'the text is staged, installed with its mode, and cleaned up',
      () async {
        await writeHostFile(
          session,
          '/opt/amnezia/thing.sh',
          'body\n',
          mode: '0755',
        );

        final staged = session.uploadedFiles.keys.single;
        expect(staged, startsWith('/tmp/verqis-patch-'));
        expect(utf8.decode(session.uploadedFiles[staged]!), 'body\n');
        expect(
          session.commands,
          containsAllInOrder([
            'sudo install -D -m 0755 $staged /opt/amnezia/thing.sh',
            'rm -f $staged',
          ]),
        );
      },
    );

    test('files written one after another never share a name', () async {
      for (var written = 0; written < 8; written++) {
        await writeHostFile(
          session,
          '/opt/amnezia/$written.sh',
          '$written',
          mode: '0644',
        );
      }

      expect(session.uploadedFiles, hasLength(8));
    });
  });

  group('the agent that keeps host hooks alive', () {
    test('a machine without one gets it started', () async {
      session.answerEach(PatchHostHooks.agentStateCommand, [
        '',
        'true ${PatchHostHooks.agentRevision}\n',
      ]);

      await installHostRunner(session);

      expect(session.commands, contains(PatchHostHooks.agentRunCommand));
      expect(
        session.uploadedFiles.values.map(utf8.decode),
        contains(PatchHostHooks.agentScriptText),
      );
    });

    test('a running agent with the same script is left alone', () async {
      session
        ..answer(
          'sudo cat ${PatchHostHooks.agentScript}',
          stdout: PatchHostHooks.agentScriptText,
        )
        ..answer(
          PatchHostHooks.agentStateCommand,
          stdout: 'true ${PatchHostHooks.agentRevision}\n',
        );

      await installHostRunner(session);

      expect(session.uploadedFiles, isEmpty);
      expect(
        session.commands.where(
          (command) =>
              command.contains('docker run') ||
              command.contains('docker restart'),
        ),
        isEmpty,
      );
    });

    // `sh` reads the script as it goes.
    test('a new script restarts the agent that is running', () async {
      session.answer(
        PatchHostHooks.agentStateCommand,
        stdout: 'true ${PatchHostHooks.agentRevision}\n',
      );

      await installHostRunner(session);

      expect(
        session.commands,
        contains('sudo docker restart ${PatchHostHooks.agentName}'),
      );
      expect(session.commands, isNot(contains(PatchHostHooks.agentRunCommand)));
    });

    test('an agent made by another revision is made again', () async {
      session.answerEach(PatchHostHooks.agentStateCommand, [
        'true 0\n',
        'true ${PatchHostHooks.agentRevision}\n',
      ]);

      await installHostRunner(session);

      expect(session.commands, contains(PatchHostHooks.agentRunCommand));
    });

    test('an agent that does not come up is a failure, not a pass', () async {
      session.agentStarts = false;

      await expectLater(
        installHostRunner(session),
        throwsA(const PatchFailure(PatchFailureReason.hostAgentNotRunning)),
      );
    });

    test('it comes down with the last hook that needed it', () async {
      await removeHostRunner(session);

      final commands = session.commands.join('\n');
      expect(commands, contains('docker rm -f ${PatchHostHooks.agentName}'));
      expect(commands, contains(PatchHostHooks.agentScript));
      expect(commands, contains('rm -rf ${PatchHostHooks.directory}'));
    });

    // Docker refuses `local` with `max-file=1`, podman has no `local` driver.
    test('its options are ones Docker and podman both accept', () {
      expect(
        PatchHostHooks.agentRunCommand,
        contains('--log-driver json-file'),
      );
      expect(
        PatchHostHooks.agentRunCommand,
        isNot(contains('--log-driver local')),
      );
      expect(PatchHostHooks.agentImage, startsWith('docker.io/'));
    });

    test('it runs in the namespaces of the machine, not its own', () {
      expect(PatchHostHooks.agentRunCommand, contains('--pid host'));
      expect(PatchHostHooks.agentRunCommand, contains('--restart always'));
      expect(
        PatchHostHooks.agentScriptText,
        contains('nsenter -t 1 -m -u -i -n --'),
      );
    });
  });

  group('what an older client left on the machine', () {
    test('a timer becomes a schedule beside its hook', () async {
      const timer = 'amnezia-key-expiry-amnezia-xray.timer';
      session
        ..answer(
          'ls -1 ${LegacyHostUnits.directory}',
          stdout:
              '${LegacyHostUnits.boot}\n'
              '$timer\n'
              'amnezia-key-expiry-amnezia-xray.service\n'
              'ssh.service\n',
        )
        ..answer(
          'sudo cat ${LegacyHostUnits.path(timer)}',
          stdout: '[Timer]\nOnCalendar=*-*-* 04:00:00\nPersistent=true\n',
        );

      await migrateLegacyHostUnits(session);

      expect(
        session.commands,
        contains(
          endsWith(
            PatchHostHooks.schedulePath(
              'amnezia-xray',
              ServerPatchId.keyExpiry,
            ),
          ),
        ),
      );
      expect(
        session.uploadedFiles.values.map(utf8.decode),
        contains('daily 4\n'),
      );
      final disable = session.commands.singleWhere(
        (command) => command.contains('systemctl disable'),
      );
      expect(disable, contains(LegacyHostUnits.boot));
      expect(disable, contains('amnezia-key-expiry-amnezia-xray.service'));
      expect(disable, isNot(contains('ssh.service')));
    });

    test('a machine that never had units is not asked to drop any', () async {
      await migrateLegacyHostUnits(session);

      expect(
        session.commands.where((command) => command.contains('systemctl')),
        isEmpty,
      );
    });

    test('a timer is known by the patch and the container it served', () {
      expect(
        LegacyHostUnits.ownerOf('amnezia-access-limits-amnezia-awg2.timer'),
        ('amnezia-awg2', ServerPatchId.accessLimits),
      );
      expect(
        LegacyHostUnits.ownerOf('amnezia-access-limits-amnezia-awg2.service'),
        isNull,
      );
      expect(LegacyHostUnits.ownerOf(LegacyHostUnits.boot), isNull);
    });

    test('both calendars an older client wrote are read back', () {
      expect(
        scheduleOfLegacyTimer('[Timer]\nOnCalendar=*:0/5\n'),
        const EveryMinutes(5),
      );
      expect(
        scheduleOfLegacyTimer('[Timer]\nOnCalendar=*-*-* 23:00:00\n'),
        const DailyAt(23),
      );
      expect(scheduleOfLegacyTimer('[Timer]\nOnBootSec=5min\n'), isNull);
    });

    test('taking a hook away takes its schedule and old timer too', () async {
      await removeHostHook(
        session: session,
        container: 'amnezia-awg2',
        id: ServerPatchId.keyExpiry,
      );

      final command = session.commands.single;
      expect(
        command,
        contains(
          PatchHostHooks.schedulePath('amnezia-awg2', ServerPatchId.keyExpiry),
        ),
      );
      expect(command, contains('amnezia-key-expiry-amnezia-awg2.timer'));
    });
  });

  group('a machine an older client set up', () {
    /// `docker` that knows the second entrance, its image and the agent by
    /// the names an older client gave them, and records the rest.
    const String docker = r'''
echo "$*" >> "$SANDBOX/docker.calls"
case "$*" in
  'inspect amnezia-awg-alt' | 'image inspect amnezia-awg-alt' | 'inspect amnezia-patches') exit 0 ;;
  'inspect '* | 'image inspect '*) exit 1 ;;
esac
exit 0''';

    const String oldHook =
        'container=amnezia-awg-alt\n'
        "drop_tagged nat PREROUTING 'amnezia-forward:amnezia-awg-alt:'\n"
        'binary=/opt/amnezia/pqpsk/amnezia-awg-alt/peer\n'
        'docker exec -i "\$container" sh /opt/amnezia/access-limits/sweep.sh\n';

    Future<(ScriptSandbox, ScriptRun)> moved({bool before = true}) async {
      final sandbox = ScriptSandbox.create()..recorder('docker', exitCode: 1);
      if (before) {
        sandbox
          ..stub('docker', docker)
          ..write(
            'opt/amnezia/host-patches.sh',
            '# amnezia-client host patches 2\n',
          )
          ..write(
            'opt/amnezia/host-patches/amnezia-awg-alt.portForwarding.sh',
            oldHook,
          )
          ..write('opt/amnezia/host-patches/amnezia-awg2.bbr.sh', 'old\n')
          ..write('opt/verqis/host-patches/amnezia-awg2.bbr.sh', 'new\n')
          ..write(
            'opt/amnezia/container-patches/amnezia-awg2.isolation.sh',
            'x\n',
          )
          ..write('opt/amnezia/pqpsk/amnezia-awg-alt/peer', 'binary\n')
          ..write('opt/amnezia/awg/awg0.conf', '[Interface]\n');
      }
      final run = await sandbox.runFile(
        legacyHostMove
            .replaceAll('/opt/amnezia', 'opt/amnezia')
            .replaceAll('/opt/verqis', 'opt/verqis'),
      );
      return (sandbox, run);
    }

    test(
      'the second entrance, its image and its folder take the new name',
      () async {
        final (sandbox, _) = await moved();

        expect(
          sandbox.calls('docker'),
          containsAll([
            'rename amnezia-awg-alt verqis-awg-alt',
            'tag amnezia-awg-alt verqis-awg-alt',
            'rmi amnezia-awg-alt',
          ]),
        );
      },
      skip: sandboxSkip,
    );

    test('the old agent goes and says so', () async {
      final (sandbox, run) = await moved();

      expect(sandbox.calls('docker'), contains('rm -f amnezia-patches'));
      expect(run.stdout, contains('legacy_agent=removed'));
      expect(sandbox.exists('opt/amnezia/host-patches.sh'), isFalse);
    }, skip: sandboxSkip);

    test('the hooks and the peer move to /opt/verqis', () async {
      final (sandbox, _) = await moved();

      expect(sandbox.exists('opt/amnezia/host-patches'), isFalse);
      expect(sandbox.exists('opt/amnezia/container-patches'), isFalse);
      expect(sandbox.exists('opt/amnezia/pqpsk'), isFalse);
      expect(
        sandbox.read('opt/verqis/container-patches/amnezia-awg2.isolation.sh'),
        'x\n',
      );
      expect(sandbox.read('opt/verqis/pqpsk/verqis-awg-alt/peer'), 'binary\n');
      expect(sandbox.read('opt/amnezia/awg/awg0.conf'), '[Interface]\n');
    }, skip: sandboxSkip);

    test('what this client already wrote there wins', () async {
      final (sandbox, _) = await moved();

      expect(
        sandbox.read('opt/verqis/host-patches/amnezia-awg2.bbr.sh'),
        'new\n',
      );
    }, skip: sandboxSkip);

    test('a moved hook runs by the new names and keeps its tags', () async {
      final (sandbox, _) = await moved();

      expect(
        sandbox.read(
          'opt/verqis/host-patches/verqis-awg-alt.portForwarding.sh',
        ),
        'container=verqis-awg-alt\n'
        "drop_tagged nat PREROUTING 'amnezia-forward:amnezia-awg-alt:'\n"
        'binary=/opt/verqis/pqpsk/verqis-awg-alt/peer\n'
        'docker exec -i "\$container" sh /opt/amnezia/access-limits/sweep.sh\n',
      );
    }, skip: sandboxSkip);

    test('a machine already moved is left as it is', () async {
      final (sandbox, run) = await moved(before: false);

      expect(run.stdout, isEmpty);
      expect(
        sandbox
            .calls('docker')
            .where(
              (call) =>
                  !call.startsWith('inspect ') && !call.startsWith('image '),
            ),
        isEmpty,
      );
    }, skip: sandboxSkip);

    test('a new agent stands where the old one was taken down', () async {
      session
        ..answer('echo legacy_agent=removed', stdout: 'legacy_agent=removed\n')
        ..answer(
          'ls -1 ${PatchHostHooks.directory}',
          stdout: 'amnezia-awg2.bbr.sh\n',
        )
        ..answerEach(PatchHostHooks.agentStateCommand, [
          '',
          'true ${PatchHostHooks.agentRevision}\n',
        ]);

      await adoptLegacyHost(session);

      expect(session.commands, contains(PatchHostHooks.agentRunCommand));
    });

    test('a machine an older client never set up gets no agent', () async {
      await adoptLegacyHost(session);

      expect(session.commands, isNot(contains(PatchHostHooks.agentRunCommand)));
    });

    test('the new agent reads Verqis\'s directory, not the original\'s', () {
      expect(
        PatchHostHooks.agentRunCommand,
        contains('-v /opt/verqis:/opt/verqis:ro'),
      );
      expect(PatchHostHooks.agentRunCommand, contains('--name verqis-patches'));
      expect(PatchHostHooks.agentRunCommand, contains('io.verqis.patches='));
    });
  });

  group('schedules', () {
    test('a schedule is one line the agent reads back', () {
      expect(
        HostSchedule.parse(const EveryMinutes(5).line),
        const EveryMinutes(5),
      );
      expect(HostSchedule.parse(const DailyAt(0).line), const DailyAt(0));
      expect(HostSchedule.parse('daily 24'), isNull);
      expect(HostSchedule.parse('every 0'), isNull);
      expect(HostSchedule.parse('hourly 1'), isNull);
    });

    test('a hook that is no longer timed loses its old schedule', () async {
      await writeHostHook(
        session: session,
        container: 'amnezia-awg2',
        id: ServerPatchId.portForwarding,
        hook: '#!/bin/sh\ntrue\n',
      );

      expect(
        session.commands,
        contains(
          'sudo rm -f ${PatchHostHooks.schedulePath('amnezia-awg2', ServerPatchId.portForwarding)}',
        ),
      );
    });

    test('the probe counts an old timer as a schedule', () {
      expect(
        scheduledProbe('amnezia-awg2', ServerPatchId.keyExpiry),
        contains('amnezia-key-expiry-amnezia-awg2.timer'),
      );
      expect(
        scheduledProbe('amnezia-awg2', ServerPatchId.portForwarding),
        isNot(contains('.timer')),
      );
    });
  });

  group('the hooks themselves', () {
    test('a hook is named after its container and its patch', () {
      expect(
        PatchHostHooks.hookPath('amnezia-awg2', ServerPatchId.portForwarding),
        '${PatchHostHooks.directory}/amnezia-awg2.portForwarding.sh',
      );
    });

    test('two containers keep their own hook of the same patch', () {
      expect(
        PatchHostHooks.hookPath('amnezia-awg2', ServerPatchId.portForwarding),
        isNot(
          PatchHostHooks.hookPath(
            'verqis-awg-alt',
            ServerPatchId.portForwarding,
          ),
        ),
      );
    });

    test('the watcher runs the hooks of the container that started', () {
      expect(PatchHostHooks.agentScriptText, contains('"\$hooks/\$name".*.sh'));
    });

    /// `docker exec -i` reads stdin to the end, and here stdin is the event stream.
    test('the watcher lays the container half down again too', () {
      expect(
        PatchHostHooks.agentScriptText,
        contains('"\$container_hooks/\$name".*.sh'),
      );
      expect(
        PatchHostHooks.agentScriptText,
        contains('docker exec -i "\$name" sh -s < "\$hook"'),
      );
    });

    test('a container hook on the machine is named for both', () {
      expect(
        PatchHostHooks.containerHookPath('amnezia-awg2', ServerPatchId.ipv6),
        '${PatchHostHooks.containerDirectory}/amnezia-awg2.ipv6.sh',
      );
    });
  });
}
