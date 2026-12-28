// Reaches the server of `../.env` through a bastion as `ssh -J` does, signed in
// to the bastion by key:
//   LIVE_SSH_JUMP=1 JUMP_HOST=<address> JUMP_USER=<name> JUMP_KEY_FILE=<path> flutter test test_live/ssh_jump_live_test.dart

import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

/// TEST-NET-1: nothing answers there, from the bastion or from anywhere.
const String _nowhere = '192.0.2.1';

void main() {
  final hostName = liveSetting('VPS_HOST');
  final skip = !liveAsked('LIVE_SSH_JUMP');

  SshJumpHost bastion({String? userName}) => SshJumpHost(
    hostName: liveSetting('JUMP_HOST'),
    credentials: ServerCredentials(
      userName: userName ?? liveSetting('JUMP_USER'),
      secretData: File(liveSetting('JUMP_KEY_FILE')).readAsStringSync(),
    ),
  );

  ServerCredentials server(SshJumpHost jumpHost) =>
      vpsCredentials(defaultUser: 'root', jumpHost: jumpHost);

  test('the server answers through the bastion', () async {
    final asked = _AskedHosts();
    final session = await DartSshSession.connect(
      hostName: hostName,
      credentials: server(bastion()),
      checkHostKey: asked,
    );
    try {
      expect((await session.run('echo signed-in')).stdout.trim(), 'signed-in');
    } finally {
      await session.close();
    }
    expect(asked.hosts, [liveSetting('JUMP_HOST'), hostName]);
  }, skip: skip);

  test('a bastion that refuses is the end of it', () async {
    final asked = _AskedHosts();
    await expectLater(
      DartSshSession.connect(
        hostName: hostName,
        credentials: server(bastion(userName: 'verqis-nobody')),
        checkHostKey: asked,
      ),
      throwsA(
        isA<SshFailure>().having(
          (failure) => failure.reason,
          'reason',
          SshFailureReason.authentication,
        ),
      ),
    );
    expect(asked.hosts, [liveSetting('JUMP_HOST')]);
  }, skip: skip);

  test('a server the bastion cannot reach is unreachable', () async {
    await expectLater(
      DartSshSession.connect(
        hostName: _nowhere,
        credentials: server(bastion()),
        checkHostKey: const AnyHostKey(),
      ),
      throwsA(
        isA<SshFailure>().having(
          (failure) => failure.reason,
          'reason',
          SshFailureReason.unreachable,
        ),
      ),
    );
  }, skip: skip);
}

final class _AskedHosts implements HostKeyCheck {
  final List<String> hosts = [];

  @override
  Future<Set<String>> knownTypes(String hostName) async => const {};

  @override
  Future<bool> admit(
    String hostName,
    String algorithm,
    String fingerprint,
  ) async {
    hosts.add(hostName);
    return true;
  }
}
