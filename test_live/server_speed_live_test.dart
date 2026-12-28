// Runs the speed measurement against a real container's emitter through a
// forwarded port (`bun tools/srv.ts forward 18452 <container address>:8452 &`):
//   LIVE_SPEED=1 LIVE_SPEED_FORWARD=127.0.0.1:18452 flutter test test_live/server_speed_live_test.dart

import 'dart:io';

import 'package:verqis_client/data/diagnostics/server_speed.dart';
import 'package:verqis_client/data/install/tunnel_download.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

/// No test binding: it stands a fake in for every `HttpClient`.
void main() {
  final credentials = vpsCredentials(defaultUser: 'root');
  final server = Server(
    id: 'live',
    name: 'live',
    hostName: liveSetting('VPS_HOST'),
    containers: const [],
    defaultContainerName: '',
    credentials: credentials,
  );

  /// The emitter names its tunnel address, the forward stands in for it.
  Uri forwarded(Uri url) {
    final [host, port] = liveSetting('LIVE_SPEED_FORWARD').split(':');
    return url.replace(host: host, port: int.parse(port));
  }

  test(
    'both directions and every answer series come back from the emitter',
    () async {
      final run = <String>[];
      final speed = await measureServerSpeed(
        server: server,
        container: DockerContainer.awg2,
        onPhase: (phase) => run.add(phase.name),
        sessionChanged: () => false,
        sources: ServerSpeedSources(
          withSession: <T>(server, action) async {
            final session = await DartSshSession.connect(
              hostName: server.hostName,
              credentials: credentials,
              checkHostKey: const AnyHostKey(),
            );
            try {
              return await action(session);
            } finally {
              await session.close();
            }
          },
          downloader: _Forwarded(forwarded),
          upload: (url, bytes, limit) =>
              postTunnelRound(forwarded(url), bytes, limit),
          clock: (url) => timeTunnelResponse(forwarded(url)),
          route: (address) async => RouteDirection.tunnel,
        ),
      );

      // The numbers are what a live run is read for.
      stdout.writeln(
        ServerSpeedRun(startedAt: DateTime.now(), result: speed).text,
      );
      expect(speed.refusal, isNull);
      expect(speed.download, isNotNull);
      expect(speed.upload, isNotNull);
      expect(speed.idle?.lost, 0);
      expect(speed.uploading?.answered, isNotEmpty);
      expect(run, ['preparing', 'idle', 'download', 'upload']);
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: !liveAsked('LIVE_SPEED'),
  );
}

final class _Forwarded implements TunnelDownloader {
  const _Forwarded(this.forwarded);

  final Uri Function(Uri url) forwarded;

  @override
  Future<SpeedSample?> pull(Uri url, {required Duration limit}) =>
      const HttpTunnelDownloader().pull(forwarded(url), limit: limit);
}
