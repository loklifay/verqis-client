import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/patches/journal_cap_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const JournalCapPatch _patch = JournalCapPatch();
const String _path = JournalCapPatch.path;
const String _restart = 'systemctl restart systemd-journald';

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf([String container = 'amnezia-awg2']) =>
      ServerPatchContext(
        session: session,
        container: ContainerConfig(
          containerName: container,
          protocolConfig: const OpaqueProtocolConfig(
            server: {},
            client: {},
            protocolName: 'awg',
          ),
        ),
        docker: DockerContainer.awg2,
      );

  void answerMachine({
    String journal = '/usr/bin/journalctl\n',
    String limits = '',
  }) {
    session
      ..answer('command -v journalctl', stdout: journal)
      ..answer('SystemMaxUse', stdout: limits);
  }

  bool asked(String command) =>
      session.commands.any((line) => line.contains(command));

  setUp(() {
    session = FakeSshSession();
  });

  test('it is not laid down unless chosen', () {
    expect(defaultPatches, isNot(contains(ServerPatchId.journalCap)));
  });

  group('asking whether the machine can take it', () {
    test('a journal with no limit is ready', () async {
      answerMachine();

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });

    test('a machine without the journal is refused', () async {
      answerMachine(journal: '');

      expect(
        (await _patch.precheck(contextOf())).blocked,
        PatchFailureReason.journalUnavailable,
      );
    });

    test('a limit the owner set is left alone and named', () async {
      answerMachine(limits: '/etc/systemd/journald.conf:SystemMaxUse=50M\n');

      final check = await _patch.precheck(contextOf());

      expect(check.blocked, PatchFailureReason.journalCapped);
      expect(check.detail, '50M');
    });

    test('a limit of our own does not refuse the next container', () async {
      answerMachine(limits: '$_path:SystemMaxUse=100M\n');

      expect((await _patch.precheck(contextOf())).canApply, isTrue);
    });
  });

  group('applying', () {
    test('the limit is written, taken up and enforced at once', () async {
      final applied = await _patch.apply(contextOf());

      expect(
        session.hostFiles[_path],
        contains('[Journal]\nSystemMaxUse=100M'),
      );
      expect(asked(_restart), isTrue);
      expect(asked('journalctl --rotate --vacuum-size=100M'), isTrue);
      expect(applied.hostHook, isEmpty);
      expect(applied.containerHook, isEmpty);
    });

    test('applying twice names the container once', () async {
      await _patch.apply(contextOf());
      final first = session.hostFiles[_path];
      session.answer('sudo cat $_path', stdout: first!);

      await _patch.apply(contextOf());

      expect(session.hostFiles[_path], first);
    });

    test('a journal that does not come back is a failure', () async {
      session.answer(_restart, exitCode: 1);

      await expectLater(
        _patch.apply(contextOf()),
        throwsA(
          isA<PatchFailure>().having(
            (failure) => failure.reason,
            'reason',
            PatchFailureReason.journalUnavailable,
          ),
        ),
      );
      expect(asked('--vacuum-size'), isFalse);
    });
  });

  group('removing', () {
    test('the last container takes the file away', () async {
      session.answer(
        'sudo cat $_path',
        stdout: JournalCapPatch.contentFor({'amnezia-awg2'}),
      );

      await _patch.remove(contextOf());

      expect(session.commands, contains('sudo rm -f $_path'));
      expect(asked(_restart), isTrue);
    });

    test('the limit stays for the container that still wants it', () async {
      session.answer(
        'sudo cat $_path',
        stdout: JournalCapPatch.contentFor({'amnezia-awg', 'amnezia-awg2'}),
      );

      await _patch.remove(contextOf('amnezia-awg'));

      expect(session.commands, isNot(contains('sudo rm -f $_path')));
      expect(
        session.hostFiles[_path],
        JournalCapPatch.contentFor({'amnezia-awg2'}),
      );
    });

    test('a patch that was never applied changes nothing', () async {
      await _patch.remove(contextOf());

      expect(session.commands, isNot(contains('sudo rm -f $_path')));
      expect(asked(_restart), isFalse);
      expect(session.hostFiles, isEmpty);
    });
  });

  group('probing', () {
    test('only the container named in the file has it', () async {
      session.answer(
        'sudo cat $_path',
        stdout: JournalCapPatch.contentFor({'amnezia-awg2'}),
      );

      expect(await _patch.probe(contextOf()), ServerPatchState.applied);
      expect(
        await _patch.probe(contextOf('amnezia-awg')),
        ServerPatchState.absent,
      );
    });

    test('a machine without the file is absent', () async {
      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });
  });
}
