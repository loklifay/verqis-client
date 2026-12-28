import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';

import '../../test_live/live_support.dart';
import '../data/ssh/fake_ssh_session.dart';

const String _up =
    '4: awg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1376 qdisc fq state UNKNOWN';

void main() {
  late FakeSshSession session;
  setUp(() => session = FakeSshSession());

  Patience brief() => Patience(
    within: const Duration(milliseconds: 60),
    every: const Duration(milliseconds: 5),
  );

  group('the way into the server', () {
    test('is read off the settings, the port included', () {
      const settings = {
        'VPS_USER': 'admin',
        'VPS_SECRET': 'secret',
        'VPS_PORT': '2222',
      };

      expect(
        vpsCredentials(defaultUser: 'root', setting: (name) => settings[name]),
        const ServerCredentials(
          userName: 'admin',
          secretData: 'secret',
          port: 2222,
        ),
      );
    });

    test('takes port 22 and only the user a scenario asked for', () {
      String? unset(String name) => null;
      const jumpHost = SshJumpHost(
        hostName: '198.51.100.7',
        credentials: ServerCredentials(userName: 'jump', secretData: 'key'),
      );

      expect(
        vpsCredentials(setting: unset),
        const ServerCredentials(userName: '', secretData: ''),
      );
      expect(
        vpsCredentials(defaultUser: 'root', jumpHost: jumpHost, setting: unset),
        const ServerCredentials(
          userName: 'root',
          secretData: '',
          jumpHost: jumpHost,
        ),
      );
    });
  });

  group('waiting for the interface', () {
    test('one answer is enough once it is up', () async {
      session.answer('ip -o link show awg0', stdout: _up);

      await waitForInterface(session, 'amnezia-awg2', brief());

      expect(session.commands, hasLength(1));
    });

    test('an error naming the interface is not the interface', () async {
      for (final (stdout, stderr) in [
        ('', 'Device "awg0" does not exist.'),
        ('Device "awg0" does not exist.', ''),
      ]) {
        session = FakeSshSession()
          ..answer(
            'ip -o link show awg0',
            stdout: stdout,
            stderr: stderr,
            exitCode: 1,
          );
        await expectLater(
          waitForInterface(session, 'amnezia-awg2', brief()),
          throwsStateError,
        );
        expect(session.commands.length, greaterThan(1));
      }
    });

    test('an interface that is there and down is waited for', () async {
      session.answerEach('ip -o link show awg0', [
        '4: awg0: <POINTOPOINT,NOARP> mtu 1376 qdisc noop state DOWN',
        _up,
      ]);

      await waitForInterface(session, 'amnezia-awg2', brief());

      expect(session.commands, hasLength(2));
    });

    test('a rule that comes after it is waited for on its own', () async {
      session
        ..answer('ip -o link show awg0', stdout: _up)
        ..answerEach('iptables -S', [
          '-P FORWARD ACCEPT',
          '-A FORWARD -j OURS',
        ]);
      final patience = brief();

      await waitForInterface(session, 'amnezia-awg2', patience);
      final rules = await patience.until(
        'the rule',
        () => readRemote(session, 'iptables -S'),
        (rules) => rules.contains('OURS'),
      );

      expect(rules, contains('OURS'));
      expect(session.commands, hasLength(3));
    });
  });

  test('the questions of a scenario share one deadline', () async {
    final patience = brief();
    await Future<void>.delayed(const Duration(milliseconds: 70));
    var asked = 0;

    await expectLater(
      patience.until('it', () async => ++asked, (_) => false),
      throwsStateError,
    );

    expect(asked, 1);
  });

  test('a reading that failed is not an empty answer', () async {
    session.answer('iptables -S', stderr: 'Permission denied', exitCode: 4);

    await expectLater(readRemote(session, 'iptables -S'), throwsStateError);
  });

  group('the rules once ours is off', () {
    const tag = 'verqis-range:amnezia-awg2:';
    const docker = '-A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER';
    const foreign = '-A PREROUTING -p tcp --dport 80 -j REDIRECT';
    const ours = '-A PREROUTING -m comment --comment "$tag" -j DNAT';
    final before = rulesIn(
      ['-P PREROUTING ACCEPT', foreign, ours, docker, foreign, ''].join('\n'),
    );
    final left = withoutOwnRule(before, tag);

    test('keep their order and their repeats', () {
      expect(left, ['-P PREROUTING ACCEPT', foreign, docker, foreign]);
    });

    for (final (name, after) in [
      ('a neighbour lost', [left[0], docker, foreign]),
      ('a neighbour lost with ours kept', [left[0], ours, docker, foreign]),
      ('two neighbours in another order', [left[0], docker, foreign, foreign]),
      (
        'a neighbour replaced',
        [left[0], foreign.replaceFirst('80', '81'), docker, foreign],
      ),
    ]) {
      test(
        'differ from $name',
        () => expect(after, isNot(orderedEquals(left))),
      );
    }

    test('are not told where ours was gone already or stood twice', () {
      expect(() => withoutOwnRule(left, tag), throwsStateError);
      expect(() => withoutOwnRule([...before, ours], tag), throwsStateError);
      expect(withoutOwnRule([...before, ours], tag, count: 2), left);
    });
  });

  group('the entrypoint once a patch is off', () {
    const id = ServerPatchId.isolation;
    final own = PatchEntrypoint.hookPath(id);
    final other = PatchEntrypoint.hookPath(ServerPatchId.tunnelResponder);
    final alone = {
      PatchEntrypoint.script: 'wrapper',
      PatchEntrypoint.original: 'stock',
      own: 'isolation',
      PatchEntrypoint.stopHookPath(id): 'stop',
    };

    test('keeps the wrapper for another patch, and nothing of its own', () {
      expect(entrypointWithout({...alone, other: 'responder'}, id), {
        PatchEntrypoint.script: 'wrapper',
        PatchEntrypoint.original: 'stock',
        other: 'responder',
      });
    });

    test('is the stock one again where no other patch is left', () {
      expect(entrypointWithout(alone, id), {PatchEntrypoint.script: 'stock'});
    });

    test('is not told where the patch was not laid', () {
      expect(
        () => entrypointWithout({PatchEntrypoint.script: 'stock'}, id),
        throwsStateError,
      );
    });

    test('is read off the digests of the container', () async {
      const digest = '80beeb888e63b204e71a2eaa10f4a2ae';
      session.answer('md5sum', stdout: '$digest  $other\n');

      expect(await entrypointFiles(session, 'amnezia-awg2'), {other: digest});
    });
  });
}
