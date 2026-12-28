import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/patches/bbr_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const BbrPatch _patch = BbrPatch();

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf({Map<String, Object?> settings = const {}}) =>
      ServerPatchContext(
        session: session,
        container: const ContainerConfig(
          containerName: 'amnezia-xray',
          protocolConfig: OpaqueProtocolConfig(
            server: {},
            client: {},
            protocolName: 'xray',
          ),
        ),
        docker: DockerContainer.xray,
        settings: settings,
      );

  /// The fake keeps the first answer registered for a command.
  void answerMachine({
    String systemctl = '/usr/bin/systemctl\n',
    String available = 'reno cubic bbr\n',
    String modinfo = '',
    String current = 'hybla\n',
    String qdisc = 'pfifo_fast\n',
  }) {
    session
      ..answer('command -v systemctl', stdout: systemctl)
      ..answer('tcp_available_congestion_control', stdout: available)
      ..answer('modinfo tcp_bbr', stdout: modinfo)
      ..answer('sysctl -n ${BbrPatch.controlKey}', stdout: current)
      ..answer('sysctl -n ${BbrPatch.qdiscKey}', stdout: qdisc);
  }

  setUp(() {
    session = FakeSshSession();
  });

  test('it is offered on XRay and nowhere else', () {
    expect(_patch.containers, {DockerContainer.xray});
  });

  group('asking whether the machine can take it', () {
    test('a kernel that lists bbr is ready', () async {
      answerMachine();

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    test('a kernel that only carries the module is ready too', () async {
      answerMachine(available: 'reno cubic\n', modinfo: 'filename: tcp_bbr.ko');

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    test('a kernel without it at all is refused', () async {
      answerMachine(available: 'reno cubic\n');

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.congestionControlUnavailable,
      );
    });

    // The agent container runs the host half, and Docker keeps it running.
    test('a machine without systemd is not refused', () async {
      answerMachine(systemctl: '');

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    test('nothing is changed while asking', () async {
      answerMachine();

      await _patch.precheck(contextOf());

      expect(
        session.commands.any((command) => command.contains('sysctl -w')),
        isFalse,
      );
      expect(
        session.commands.any((command) => command.contains('modprobe')),
        isFalse,
      );
    });
  });

  group('applying', () {
    test('what the machine used before is remembered', () async {
      answerMachine();

      final applied = await _patch.apply(contextOf());

      expect(applied.settings[BbrPatch.previousControlKey], 'hybla');
      expect(applied.settings[BbrPatch.previousQdiscKey], 'pfifo_fast');
    });

    test('applying twice does not remember bbr as the way back', () async {
      answerMachine();

      final first = await _patch.apply(contextOf());
      answerMachine(current: 'bbr\n', qdisc: 'fq\n');
      final second = await _patch.apply(contextOf(settings: first.settings));

      expect(second.settings[BbrPatch.previousControlKey], 'hybla');
      expect(second.settings[BbrPatch.previousQdiscKey], 'pfifo_fast');
    });

    test('the hook loads the module, sets the queue and the control', () async {
      answerMachine();

      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, contains('modprobe tcp_bbr'));
      expect(applied.hostHook, contains('${BbrPatch.qdiscKey}=fq'));
      expect(applied.hostHook, contains('${BbrPatch.controlKey}=bbr'));
      expect(applied.containerHook, isEmpty);
    });

    test(
      'the hook reaches the container, which has a control of its own',
      () async {
        answerMachine();

        final applied = await _patch.apply(contextOf());

        expect(
          applied.hostHook,
          stringContainsInOrder([
            'docker inspect -f {{.State.Pid}} amnezia-xray',
            'nsenter -t "\$pid" -n sysctl -w ${BbrPatch.controlKey}=bbr',
          ]),
        );
      },
    );

    test('nothing is written into the configuration of the machine', () async {
      answerMachine();

      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, isNot(contains('sysctl.conf')));
    });
  });

  group('removing', () {
    test('what was there before goes back', () async {
      await _patch.remove(
        contextOf(
          settings: {
            BbrPatch.previousControlKey: 'hybla',
            BbrPatch.previousQdiscKey: 'pfifo_fast',
          },
        ),
      );

      expect(
        session.commands,
        contains('sudo sysctl -w ${BbrPatch.controlKey}=hybla'),
      );
      expect(
        session.commands,
        contains('sudo sysctl -w ${BbrPatch.qdiscKey}=pfifo_fast'),
      );
      expect(
        session.commands,
        contains(
          contains(
            'nsenter -t "\$pid" -n sysctl -w ${BbrPatch.controlKey}=hybla',
          ),
        ),
      );
    });

    test('a patch that was never applied does nothing', () async {
      await _patch.remove(contextOf());

      expect(session.commands, isEmpty);
    });
  });

  group('probing', () {
    /// Our hook on the machine tells our work apart from the distribution's.
    void answerTrace({required bool present}) =>
        session.answer('test -f', stdout: present ? 'present\n' : '');

    test('our hook and bbr in place is applied', () async {
      answerTrace(present: true);
      session.answer('sysctl -n ${BbrPatch.controlKey}', stdout: 'bbr\n');

      expect(await _patch.probe(contextOf()), ServerPatchState.applied);
    });

    test('bbr without our hook is the distribution, not the patch', () async {
      // `bbr` is the kernel default on a current Ubuntu.
      answerTrace(present: false);
      session.answer('sysctl -n ${BbrPatch.controlKey}', stdout: 'bbr\n');

      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });

    test('a container left on another algorithm is absent', () async {
      answerTrace(present: true);
      session
        ..answer('sysctl -n ${BbrPatch.controlKey}', stdout: 'bbr\n')
        ..answer('docker exec amnezia-xray cat', stdout: 'cubic\n');

      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });

    test('our hook with the value changed under it is absent', () async {
      answerTrace(present: true);
      session.answer('sysctl -n ${BbrPatch.controlKey}', stdout: 'cubic\n');

      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });

    test('a server that answers nothing is unknown, not absent', () async {
      answerTrace(present: true);

      expect(await _patch.probe(contextOf()), ServerPatchState.unknown);
    });

    test('the value is not even asked for without our hook', () async {
      answerTrace(present: false);

      await _patch.probe(contextOf());

      expect(
        session.commands.any((command) => command.contains('sysctl -n')),
        isFalse,
      );
    });
  });
}
