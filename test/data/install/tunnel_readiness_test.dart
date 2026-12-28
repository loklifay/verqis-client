import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/tunnel_readiness.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _publicKey = 'jVfDbAVYxLHnFHFPkgIVIlDcVYMxOTIFHZSNaLpBHXo=';

void main() {
  group('the tunnel interface', () {
    test('an interface that comes up passes', () async {
      final session = FakeSshSession();

      await awaitTunnelInterface(
        session: session,
        container: DockerContainer.awg2,
      );

      expect(session.commands.single, contains('ip link show awg0'));
    });

    test('each generation is asked for its own interface', () async {
      final session = FakeSshSession();

      await awaitTunnelInterface(
        session: session,
        container: DockerContainer.awg,
      );

      expect(session.commands.single, contains('ip link show wg0'));
    });

    test('an interface that never comes up fails the install', () async {
      final session = FakeSshSession()
        ..answer('ip link show', exitCode: 1)
        ..containerFiles[tunnelStartupLog] =
            'Unable to modify interface: Invalid argument\n';

      await expectLater(
        awaitTunnelInterface(session: session, container: DockerContainer.awg2),
        throwsA(const ServerFailure(ServerFailureReason.tunnelNotStarted)),
      );
    });
  });

  group('the issued peer', () {
    test('a peer the interface lists passes', () async {
      final session = FakeSshSession();

      await ensurePeerApplied(
        session: session,
        container: DockerContainer.awg2,
        publicKey: _publicKey,
      );

      expect(session.commands.single, contains('awg show awg0 peers'));
      expect(session.commands.single, contains(_publicKey));
    });

    test('a peer the interface does not list fails the issue', () async {
      final session = FakeSshSession()..answer('show awg0 peers', exitCode: 1);

      await expectLater(
        ensurePeerApplied(
          session: session,
          container: DockerContainer.awg2,
          publicKey: _publicKey,
        ),
        throwsA(const ServerFailure(ServerFailureReason.peerNotApplied)),
      );
    });
  });
}
