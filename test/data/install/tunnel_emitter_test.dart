import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/tunnel_emitter.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _conf = '''
[Interface]
PrivateKey = wJDrJDXtsCLBu4gDCoJRCz3ZQ4RTe1ijaFRELhSt7VE=
Address = 10.8.1.1/24
ListenPort = 55424
Jc = 5

[Peer]
PublicKey = jVfDbAVYxLHnFHFPkgIVIlDcVYMxOTIFHZSNaLpBHXo=
AllowedIPs = 10.8.1.2/32
''';

FakeSshSession _server({String conf = _conf}) =>
    FakeSshSession()
      ..containerFiles[containerPathsOf(DockerContainer.awg2).config] = conf;

void main() {
  group('where the server answers inside its own tunnel', () {
    test('is read off the config', () async {
      expect(
        await readTunnelAddress(
          session: _server(),
          container: DockerContainer.awg2,
        ),
        '10.8.1.1',
      );
    });

    test('is the first address when the line carries several', () async {
      final session = _server(
        conf: '[Interface]\nAddress = 10.8.1.1/24, fd42::1/64\n',
      );

      expect(
        await readTunnelAddress(
          session: session,
          container: DockerContainer.awg2,
        ),
        '10.8.1.1',
      );
    });

    test('is nothing when the container has no config to read', () async {
      expect(
        await readTunnelAddress(
          session: FakeSshSession(),
          container: DockerContainer.awg2,
        ),
        isNull,
      );
    });
  });

  group('standing the emitter up', () {
    test('answers where to pull from', () async {
      final session = _server();

      final url = await raiseTunnelEmitter(
        session: session,
        container: DockerContainer.awg2,
      );

      expect(url, Uri.parse('http://10.8.1.1:$tunnelEmitterPort/payload.bin'));
      expect(
        session.commands,
        contains(contains('nc -lk -p $tunnelEmitterPort -e ')),
      );
      expect(session.commands, contains(contains('dd if=/dev/urandom')));
    });

    /// The image has no `httpd`, so `nc` hands the socket to a script of ours.
    test('writes the emitter it hands the socket to', () async {
      final session = _server();

      await raiseTunnelEmitter(
        session: session,
        container: DockerContainer.awg2,
      );

      final emitter = session.containerUploads.singleWhere(
        (upload) => upload.path.endsWith('/emit'),
      );
      expect(emitter.text, startsWith('#!/bin/sh'));
      expect(emitter.text, contains('HTTP/1.0 200 OK'));
      expect(emitter.text, contains('exec cat '));
      expect(session.commands, contains(contains('chmod 700 ${emitter.path}')));
      expect(session.commands, contains(contains('-e ${emitter.path}')));
    });

    test('sweeps before it starts', () async {
      final session = _server();

      await raiseTunnelEmitter(
        session: session,
        container: DockerContainer.awg2,
      );

      final sweep = session.commands.indexWhere(
        (command) => command.contains('pkill'),
      );
      final start = session.commands.indexWhere(
        (command) => command.contains('nc -lk -p'),
      );
      expect(sweep, isNonNegative);
      expect(sweep, lessThan(start));
    });

    /// `docker exec -d` answers whether the exec started, not the program.
    test(
      'a listener that never came up is a refusal, not a silent success',
      () async {
        final session = _server()..answer('pgrep', exitCode: 1);

        final url = await raiseTunnelEmitter(
          session: session,
          container: DockerContainer.awg2,
        );

        expect(url, isNull);
        expect(
          session.commands.where((command) => command.contains('rm -rf')),
          hasLength(greaterThan(1)),
        );
      },
    );

    test(
      'looks for the very listener it started, and not for itself',
      () async {
        final session = _server();

        await raiseTunnelEmitter(
          session: session,
          container: DockerContainer.awg2,
        );

        final listener = session.commands.singleWhere(
          (command) => command.contains('nc -lk -p'),
        );
        for (final search in session.commands.where(
          (command) =>
              (command.contains('pgrep') || command.contains('pkill')) &&
              !command.contains('mnezia-awg-probe'),
        )) {
          final quoted = RegExp('"(.+)"').firstMatch(search)?.group(1);
          expect(quoted, isNotNull, reason: search);
          final pattern = RegExp(quoted ?? '');
          expect(pattern.hasMatch(listener), isTrue, reason: search);
          expect(pattern.hasMatch(search), isFalse, reason: search);
        }
      },
    );

    test('sweeps an emitter a client before the rename left running', () async {
      final session = _server();

      await dropTunnelEmitter(
        session: session,
        container: DockerContainer.awg2,
      );

      final former = session.commands.singleWhere(
        (command) =>
            command.contains('pkill') && command.contains('mnezia-awg-probe'),
      );
      final quoted = RegExp('"(.+)"').firstMatch(former)?.group(1) ?? '';
      expect(
        RegExp(quoted)
            .hasMatch('nc -lk -p 8452 -e /tmp/amnezia-awg-probe/emit'),
        isTrue,
      );
      expect(RegExp(quoted).hasMatch(former), isFalse);
      expect(
        session.commands,
        contains(contains('rm -rf /tmp/amnezia-awg-probe')),
      );
    });

    test('a container that will not say its address is a refusal', () async {
      final session = FakeSshSession();

      expect(
        await raiseTunnelEmitter(
          session: session,
          container: DockerContainer.awg2,
        ),
        isNull,
      );
      expect(session.commands, isNot(contains(contains('nc -lk -p'))));
    });
  });

  test('a ping is answered by the same emitter, without the payload', () {
    expect(
      tunnelEmitterPing(
        Uri.parse('http://10.8.1.1:$tunnelEmitterPort/payload.bin'),
      ),
      Uri.parse('http://10.8.1.1:$tunnelEmitterPort/ping'),
    );
  });

  /// The sender's socket buffer passes for sent bytes, only the count read on
  /// the far side proves arrival.
  test(
    'a post is read by the same emitter and answered with its count',
    () async {
      final session = _server();

      await raiseTunnelEmitter(
        session: session,
        container: DockerContainer.awg2,
      );

      expect(
        tunnelEmitterSink(
          Uri.parse('http://10.8.1.1:$tunnelEmitterPort/payload.bin'),
        ),
        Uri.parse('http://10.8.1.1:$tunnelEmitterPort/sink'),
      );
      final emitter = session.containerUploads.singleWhere(
        (upload) => upload.path.endsWith('/emit'),
      );
      expect(emitter.text, contains("'POST /sink '"));
      expect(emitter.text, contains(r'head -c "$length" | wc -c'));
    },
  );

  group('taking the emitter away', () {
    test('never matches the command line it rides on', () async {
      final session = _server();

      await dropTunnelEmitter(
        session: session,
        container: DockerContainer.awg2,
      );

      for (final command in session.commands.where(
        (command) => command.contains('pkill'),
      )) {
        expect(
          command,
          isNot(contains(tunnelEmitterMark)),
          reason: 'the sweep would take its own shell with it',
        );
      }
    });

    test('takes both the process and the payload', () async {
      final session = _server();

      await dropTunnelEmitter(
        session: session,
        container: DockerContainer.awg2,
      );

      expect(session.commands, contains(contains('pkill -f')));
      expect(
        session.commands,
        contains(contains('rm -rf /tmp/$tunnelEmitterMark')),
      );
    });
  });
}
