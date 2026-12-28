import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/ssh/access_key.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/server_access_key_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/servers/ssh_password_login_providers.dart';
import 'package:verqis_client/features/servers/ssh_port_providers.dart';
import 'package:verqis_client/features/setup/setup_providers.dart';

import '../../features/servers/machine_container.dart';
import 'fake_ssh_session.dart';

const String _host = '203.0.113.10';

/// What the probe prints before password sign-in is turned off and after.
const List<String> _passwordLoginTurnedOff = [
  'systemd=yes\ninclude=yes\n'
      'passwordauthentication yes\nkbdinteractiveauthentication no\n',
  'systemd=yes\ninclude=yes\n'
      'passwordauthentication no\nkbdinteractiveauthentication no\n',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;
  late ProviderContainer container;
  late List<ServerCredentials> attempts;

  /// The key the machine shows, checked as a real connection would.
  late String fingerprint;

  setUp(() async {
    attempts = <ServerCredentials>[];
    fingerprint = 'SHA256:first';
    session = FakeSshSession()
      ..answer('systemd-run', stdout: 'armed\n')
      ..answer('is-active --quiet', stdout: 'unarmed\n')
      ..answerEach('sshd -T', _passwordLoginTurnedOff)
      ..answer(
        'systemctl is-active ssh.socket',
        stdout: 'socket=active\nunit=ssh\ninclude=yes\nlistening=22\n',
      )
      ..answer('sshd -t', stdout: 'valid\n');
    container = await machineContainer(
      session,
      connect: ({required hostName, required credentials, checkHostKey}) async {
        attempts.add(credentials);
        final admitted = await checkHostKey?.admit(
          hostName,
          'ssh-ed25519',
          fingerprint,
        );
        if (admitted != true) {
          throw const SshFailure(SshFailureReason.hostKeyRejected);
        }
        return session;
      },
    );
    await container.read(serversControllerProvider.future);
  });

  Future<Server> stored(String secret) async {
    final server = Server(
      id: 'a',
      name: 'Berlin',
      hostName: _host,
      containers: const [],
      credentials: ServerCredentials(userName: 'root', secretData: secret),
    );
    await container.read(serversControllerProvider.notifier).add(server);
    return server;
  }

  Future<String> privateKey() async =>
      (await generateSshAccessKey(comment: 'test')).privateKeyPem;

  Future<Result<Object?>> movePort(Server server) => container
      .read(sshPortControllerProvider.notifier)
      .move(server, port: 2222);

  Future<Result<Object?>> issueKey(Server server) => container
      .read(serverAccessKeyControllerProvider.notifier)
      .issue(server, credentials: server.credentials!);

  Future<Result<Object?>> turnPasswordOff(Server server) => container
      .read(sshPasswordLoginControllerProvider.notifier)
      .set(server, enabled: false);

  Future<Result<Object?>> reconfigure(Server server) => container
      .read(installControllerProvider.notifier)
      .reconfigure(server, DockerContainer.xray, const {});

  group('a way in is proved past the pool', () {
    late FakeSshSession shared;

    Future<void> holdSession(Server server) async {
      shared = FakeSshSession();
      final lease = await container.read(sshSessionPoolProvider).lease((
        server.hostName,
        server.credentials,
      ), () async => shared);
      addTearDown(lease.close);
    }

    test('a new port', () async {
      final server = await stored('password');
      await holdSession(server);

      final moved = await movePort(server);

      expect(
        moved,
        isA<Success<Object?>>().having(
          (success) => success.value,
          'outcome',
          SshPortOutcome.moved,
        ),
      );
      expect(attempts.map((credentials) => credentials.port), [22, 2222]);
      expect(shared.commands, isEmpty);
    });

    test('a new key', () async {
      final server = await stored('password');
      await holdSession(server);

      expect(await issueKey(server), isA<Success<Object?>>());

      expect(attempts, hasLength(2));
      expect(attempts.first.secretData, 'password');
      expect(attempts.last.secretData, contains('PRIVATE KEY'));
      expect(shared.commands, isEmpty);
    });

    test('the key alone, with the very credentials the pool holds', () async {
      final server = await stored(await privateKey());
      await holdSession(server);

      expect(await turnPasswordOff(server), isA<Success<Object?>>());

      expect(attempts, [server.credentials, server.credentials]);
      expect(shared.commands, isEmpty);
    });
  });

  test('a host key other than the kept one stops every one of them', () async {
    final knownHosts = await container.read(
      knownHostsRepositoryProvider.future,
    );
    await knownHosts.admit(_host, 'ssh-ed25519', 'SHA256:first');
    fingerprint = 'SHA256:second';
    final server = await stored(await privateKey());

    for (final (name, attempt) in [
      ('port', movePort),
      ('key', issueKey),
      ('password', turnPasswordOff),
      ('settings', reconfigure),
    ]) {
      expect(
        await attempt(server),
        isA<Failure<Object?>>().having(
          (refused) => refused.failure,
          'failure',
          const SshFailure(SshFailureReason.hostKeyRejected),
        ),
        reason: name,
      );
    }

    expect(attempts, hasLength(4));
    expect(session.commands, isEmpty);
  });
}
