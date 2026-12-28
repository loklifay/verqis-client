import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';

import '../until.dart';
import 'fake_ssh_session.dart';

void main() {
  late List<FakeSshSession> opened;

  Future<FakeSshSession> open() async {
    final session = FakeSshSession();
    opened.add(session);
    return session;
  }

  setUp(() => opened = <FakeSshSession>[]);

  group('a pooled connection', () {
    test('is shared by whoever comes within the idle time', () async {
      final pool = SshSessionPool(idle: const Duration(seconds: 5));
      addTearDown(pool.close);

      final first = await pool.lease('vps', open);
      await first.run('true');
      await first.close();
      final second = await pool.lease('vps', open);
      await second.run('true');
      await second.close();

      expect(opened, hasLength(1));
      expect(opened.single.commands, ['true', 'true']);
      expect(opened.single.isClosed, isFalse);
    });

    test('is closed once idle for long enough', () async {
      final pool = SshSessionPool(idle: const Duration(milliseconds: 20));
      addTearDown(pool.close);

      await (await pool.lease('vps', open)).close();
      await until('the idle session closed', () => opened.first.isClosed);
      await (await pool.lease('vps', open)).close();

      expect(opened, hasLength(2));
      expect(opened.first.isClosed, isTrue);
    });

    test('with no idle time is closed by its last holder', () async {
      final pool = SshSessionPool(idle: Duration.zero);

      final first = await pool.lease('vps', open);
      final second = await pool.lease('vps', open);
      await first.close();
      expect(opened.single.isClosed, isFalse);

      await second.close();
      expect(opened.single.isClosed, isTrue);
    });

    test('other credentials are another connection', () async {
      final pool = SshSessionPool();
      addTearDown(pool.close);

      await (await pool.lease(('vps', 'root'), open)).close();
      await (await pool.lease(('vps', 'admin'), open)).close();

      expect(opened, hasLength(2));
    });

    test('one that stopped answering while idle is replaced', () async {
      final pool = SshSessionPool();
      addTearDown(pool.close);

      await (await pool.lease('vps', open)).close();
      opened.single.answering = false;
      final lease = await pool.lease('vps', open);
      await lease.run('true');

      expect(opened, hasLength(2));
      expect(opened.first.isClosed, isTrue);
      expect(opened.last.commands, ['true']);
    });

    test('a lost connection is not handed out again', () async {
      final pool = SshSessionPool();
      addTearDown(pool.close);

      final lease = await pool.lease('vps', open);
      opened.single.failWith(
        'restart',
        const SshFailure(SshFailureReason.connectionLost),
      );
      await expectLater(
        lease.run('restart'),
        throwsA(const SshFailure(SshFailureReason.connectionLost)),
      );
      await lease.close();
      await (await pool.lease('vps', open)).close();

      expect(opened, hasLength(2));
      expect(opened.first.isClosed, isTrue);
    });

    test('a failed command keeps the connection', () async {
      final pool = SshSessionPool();
      addTearDown(pool.close);

      final lease = await pool.lease('vps', open);
      opened.single.failWith(
        'sudo',
        const SshFailure(SshFailureReason.sudoRequired),
      );
      await expectLater(lease.run('sudo true'), throwsA(isA<SshFailure>()));
      await lease.close();
      await (await pool.lease('vps', open)).close();

      expect(opened, hasLength(1));
    });

    test(
      'a refused opening reaches every waiting holder and keeps nothing',
      () async {
        final pool = SshSessionPool();
        addTearDown(pool.close);
        Future<FakeSshSession> refuse() async =>
            throw const SshFailure(SshFailureReason.authentication);

        final waits = [pool.lease('vps', refuse), pool.lease('vps', refuse)];
        for (final wait in waits) {
          await expectLater(
            wait,
            throwsA(const SshFailure(SshFailureReason.authentication)),
          );
        }
        await (await pool.lease('vps', open)).close();

        expect(opened, hasLength(1));
      },
    );

    test('closing the pool closes what it holds', () async {
      final pool = SshSessionPool();

      await (await pool.lease('vps', open)).close();
      await pool.close();

      expect(opened.single.isClosed, isTrue);
    });
  });
}
