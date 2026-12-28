import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/server_session.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/tunnel_exit.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';

import '../ssh/closed_key_fixture.dart';
import '../ssh/fake_ssh_session.dart';
import '../storage/in_memory_secure_store.dart';
import '../tunnel/fake_tunnel_channel.dart';

/// What `ip -o addr show` prints on a host running the AmneziaWG container.
const String _addresses = r'''
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
1: lo    inet6 ::1/128 scope host noprefixroute \       valid_lft forever preferred_lft forever
2: eth0    inet 203.0.113.10/24 metric 100 brd 203.0.113.255 scope global dynamic eth0\       valid_lft 86000sec preferred_lft 86000sec
2: eth0    inet6 2001:db8:1::10/64 scope global \       valid_lft forever preferred_lft forever
3: amn0    inet 172.29.172.1/24 brd 172.29.172.255 scope global amn0\       valid_lft forever preferred_lft forever
''';

String _answer(String client) => '$client 51234 22\n$_addresses';

const ServerCredentials _credentials = ServerCredentials(
  userName: 'root',
  secretData: 'secret',
);

Server _server({ServerCredentials? credentials = _credentials}) => Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: const [],
  defaultContainerName: '',
  credentials: credentials,
);

void main() {
  group('reading the answer', () {
    /// The container masquerades the session to its bridge address, not the server's.
    test('a session out of the container comes through the server', () {
      expect(readTunnelExit(_answer('172.29.172.2')), TunnelExit.throughServer);
    });

    test('a session from the machine itself comes through the server', () {
      expect(readTunnelExit(_answer('203.0.113.10')), TunnelExit.throughServer);
    });

    test('a session from an outside address came past the tunnel', () {
      expect(readTunnelExit(_answer('198.51.100.7')), TunnelExit.pastTunnel);
      expect(readTunnelExit(_answer('2001:db8:2::5')), TunnelExit.pastTunnel);
    });

    /// A dual-stack sshd names an IPv4 peer in its IPv6 form.
    test('an IPv4 peer in its mapped form is read as IPv4', () {
      expect(
        readTunnelExit(_answer('::ffff:172.29.172.2')),
        TunnelExit.throughServer,
      );
    });

    test('an answer without a client address decides nothing', () {
      expect(readTunnelExit('\n$_addresses'), isNull);
    });

    test('an answer without the networks decides nothing', () {
      expect(readTunnelExit('172.29.172.2 51234 22\n'), isNull);
    });
  });

  group('asking the server', () {
    late FakeSshSession session;
    late int opened;
    late FakeTunnelChannel channel;
    late ProviderContainer container;

    setUp(() {
      session = FakeSshSession();
      opened = 0;
      channel = FakeTunnelChannel();
      container = ProviderContainer(
        overrides: [
          tunnelChannelProvider.overrideWithValue(channel),
          knownHostsStoreProvider.overrideWith(
            (ref) async => InMemorySecureStore(),
          ),
          sshSessionPoolProvider.overrideWithValue(
            SshSessionPool(idle: Duration.zero),
          ),
          sshConnectProvider.overrideWithValue(({
            required String hostName,
            required credentials,
            checkHostKey,
          }) async {
            opened++;
            return session;
          }),
        ],
      );
    });

    tearDown(() => container.dispose());

    Future<TunnelExit> probe(Server server) => container.read(
      Provider(
        (ref) => probeTunnelExit(
          server,
          withSession: <T>(server, action) =>
              withServerSession(ref, server, action),
          channel: channel,
        ),
      ),
    );

    test('the answer of the server is read', () async {
      session.answer(exitProbeCommand, stdout: _answer('172.29.172.2'));

      expect(await probe(_server()), TunnelExit.throughServer);
      expect(session.commands, [exitProbeCommand]);
      expect(session.isClosed, isTrue);
    });

    RouteExplanation serverGoes(RouteDirection direction) => RouteExplanation(
      engine: RouteEngine.service,
      verdicts: [
        RouteVerdict(
          address: '203.0.113.10',
          direction: direction,
          reason: RouteReason.byDefault,
        ),
      ],
    );

    test('a policy sending the server past the tunnel is no leak', () async {
      session.answer(exitProbeCommand, stdout: _answer('198.51.100.7'));
      channel.routeAnswer = serverGoes(RouteDirection.bypass);

      expect(await probe(_server()), TunnelExit.pastByPolicy);
      expect(channel.routeQuestions.single.addresses, ['203.0.113.10']);
    });

    test('a server the policy keeps in the tunnel came past it', () async {
      session.answer(exitProbeCommand, stdout: _answer('198.51.100.7'));
      channel.routeAnswer = serverGoes(RouteDirection.tunnel);

      expect(await probe(_server()), TunnelExit.pastTunnel);
    });

    test('an engine that cannot say leaves it past the tunnel', () async {
      session.answer(exitProbeCommand, stdout: _answer('198.51.100.7'));

      expect(await probe(_server()), TunnelExit.pastTunnel);
    });

    test('a server without credentials is not dialled', () async {
      expect(await probe(_server(credentials: null)), TunnelExit.noAccess);
      expect(opened, 0);
    });

    test('a key closed by its passphrase is not dialled', () async {
      final closed = _server(
        credentials: _credentials.copyWith(secretData: closedKey),
      );

      expect(await probe(closed), TunnelExit.noAccess);
      expect(opened, 0);
    });

    test('a server behind a bastion is not asked', () async {
      final behind = _server(
        credentials: _credentials.copyWith(
          jumpHost: const SshJumpHost(
            hostName: '192.0.2.1',
            credentials: _credentials,
          ),
        ),
      );

      expect(await probe(behind), TunnelExit.behindBastion);
      expect(opened, 0);
    });

    test('a session that fails is unanswered', () async {
      session.failWith(
        exitProbeCommand,
        const SshFailure(SshFailureReason.timeout),
      );

      expect(await probe(_server()), TunnelExit.unanswered);
    });

    test('an answer nothing reads is unanswered', () async {
      session.answer(exitProbeCommand, stdout: 'sh: ip: not found\n');

      expect(await probe(_server()), TunnelExit.unanswered);
    });
  });
}
