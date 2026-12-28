// Moves the SSH port of a throwaway VPS and back with the card's commands, a
// mistake leaves the machine unreachable:
//   LIVE_SSH_PORT=1 flutter test test_live/ssh_port_live_test.dart

import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/ssh_port.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/host_checks.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final credentials = vpsCredentials(defaultUser: 'root');

  Future<SshSession> connect(ServerCredentials on) => DartSshSession.connect(
    hostName: liveSetting('VPS_HOST'),
    credentials: on,
    checkHostKey: const AnyHostKey(),
  );

  Future<bool> answersOn(int port) async {
    SshSession? proof;
    try {
      proof = await connect(credentials.copyWith(port: port));
      await checkConnection(proof, const ScriptRegistry());
      return true;
    } on AppFailure catch (failure) {
      stdout.writeln('port $port did not answer: $failure');
      return false;
    } finally {
      await proof?.close();
    }
  }

  late SshSession session;

  setUp(() async => session = await connect(credentials));
  tearDown(() async => session.close());

  Future<List<int>> listening() async =>
      (await probeSshPort(session)).listening;

  Future<void> guard(SshPortProbe probe) =>
      armSshPortGuard(session, probe: probe, port: credentials.port);

  Future<void> unguard() => standDownSshPortGuard(session);

  test('the machine says how it holds the port', () async {
    final probe = await probeSshPort(session);
    stdout.writeln(
      'mechanism ${probe.mechanism.name}, unit ${probe.unit}, '
      'include ${probe.includesDirectory}, firewalls ${probe.firewalls.map((each) => each.name)}, '
      'declared ${probe.declared}, listening ${probe.listening}',
    );
    expect(probe.declared, isFalse);
    expect(probe.listening, [credentials.port]);
  }, skip: !liveAsked('LIVE_SSH_PORT'));

  test(
    'the port moves, answers there alone, and comes back',
    () async {
      const moved = 2222;
      final probe = await probeSshPort(session);
      await checkPortIsFree(session, port: '$moved', transportProto: 'tcp');

      await guard(probe);
      await session.run(sshPortCommand(port: moved, probe: probe));
      try {
        expect(await answersOn(moved), isTrue);
        expect(await listening(), [moved]);
      } finally {
        await session.run(
          sshPortRevertCommand(probe: probe, port: credentials.port),
        );
        await unguard();
      }
      expect(await listening(), [credentials.port]);
      expect(await answersOn(credentials.port), isTrue);
    },
    timeout: const Timeout(Duration(minutes: 5)),
    skip: !liveAsked('LIVE_SSH_PORT'),
  );

  test(
    'a port closed from outside does not answer, and the machine goes back',
    () async {
      const moved = 2223;
      await session.run('sudo iptables -I INPUT -p tcp --dport $moved -j DROP');
      try {
        final probe = await probeSshPort(session);
        await guard(probe);
        await session.run(sshPortCommand(port: moved, probe: probe));
        try {
          expect(await answersOn(moved), isFalse);
        } finally {
          await session.run(
            sshPortRevertCommand(probe: probe, port: credentials.port),
          );
          await unguard();
        }
        expect(await listening(), [credentials.port]);
        expect(await answersOn(credentials.port), isTrue);
      } finally {
        await session.run(
          'sudo iptables -D INPUT -p tcp --dport $moved -j DROP',
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
    skip: !liveAsked('LIVE_SSH_PORT'),
  );

  test('a port something already holds is refused before anything is written', () async {
    const taken = 2224;
    await session.run(
      'nohup timeout 60 nc -l $taken >/dev/null 2>&1 & sleep 1',
    );

    await expectLater(
      checkPortIsFree(session, port: '$taken', transportProto: 'tcp'),
      throwsA(const ServerFailure(ServerFailureReason.portInUse)),
    );
    expect(
      await session
          .run(
            'ls $sshPortSocketOverride $sshPortConfigFile 2>/dev/null || true',
          )
          .then((result) => result.stdout.trim()),
      isEmpty,
    );
  }, skip: !liveAsked('LIVE_SSH_PORT'));
}
