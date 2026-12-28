import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/ssh/script_vars.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';

import '../server_script_sandbox.dart';

String _script(String name) =>
    File('assets/server_scripts/xray/$name')
        .readAsStringSync()
        .replaceAll('/opt/amnezia', 'opt/amnezia');

/// `xray` of the release that names the X25519 fields with spaces, or of the
/// one that calls the public key a password. `x25519 -i` derives the public
/// key from the private one it is given.
String _xray({bool newer = false, bool failing = false}) =>
    '''
echo "\$*" >> "\$SANDBOX/xray.calls"
case "\$1" in
  uuid) echo 5f2c9a4e-1b7d-4c39-8e0a-2d6f4b8c1a90 ;;
  x25519)
    ${failing ? 'echo "failed to read random"; exit 1' : ''}
    private=\${3:-cHJpdmF0ZQ}
    ${newer ? r'echo "PrivateKey: $private"; echo "Password (PublicKey): public-of-$private"; echo "Hash32: aGFzaA"' : r'echo "Private key: $private"; echo "Public key: public-of-$private"'} ;;
  run) echo "core ran with \$*" >> "\$SANDBOX/core" ;;
esac''';

void main() {
  group('running the container', () {
    final vars = <String, String>{
      ...baseVars(hostName: '203.0.113.10', container: DockerContainer.xray),
      r'$XRAY_SERVER_PORT': '443',
      r'$XRAY_UDP_PUBLISH': '-p 443:443/udp -p 8443:8443/udp ',
      r'$XRAY_UDP_PORTS': '443 8443',
    };

    Future<List<String>> dockerCalls(Map<String, String> vars) async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..recorder('docker');
      await sandbox.runHost(
        replaceVars(
          File('assets/server_scripts/xray/run_container.sh')
              .readAsStringSync(),
          vars,
        ),
      );
      return sandbox.calls('docker');
    }

    test('gives the core the descriptors REALITY spends', () async {
      final run = (await dockerCalls(vars)).first;

      expect(run, startsWith('run -d '));
      expect(run, contains('--ulimit nofile=51200:51200'));
      expect(run, contains('--log-driver none'));
      expect(run, endsWith('--name amnezia-xray amnezia-xray'));
    }, skip: sandboxSkip);

    test('publishes the TCP port and only the UDP ports asked for', () async {
      final run = (await dockerCalls(vars)).first;

      expect(run, contains('-p 443:443/tcp -p 443:443/udp -p 8443:8443/udp '));
      expect(run, contains('-v amnezia-xray-data:/opt/amnezia/xray'));

      final tcpOnly = (await dockerCalls({
        ...vars,
        r'$XRAY_UDP_PUBLISH': '',
        r'$XRAY_UDP_PORTS': '',
      })).first;
      expect(tcpOnly, isNot(contains('/udp')));
    }, skip: sandboxSkip);

    test('joins the resolver network and gets a TUN device', () async {
      final calls = await dockerCalls(vars);

      expect(calls[1], 'network connect amnezia-dns-net amnezia-xray');
      expect(calls[2], startsWith('exec -i amnezia-xray sh -c'));
      expect(calls[2], contains('mknod /dev/net/tun c 10 200'));
    }, skip: sandboxSkip);
  });

  group('configuring the keys', () {
    final script = _script('configure_container.sh');
    const directory = 'opt/amnezia/xray';

    Map<String, String> keysIn(ScriptSandbox sandbox) => {
      for (final name in [
        'xray_uuid.key',
        'xray_short_id.key',
        'xray_private.key',
        'xray_public.key',
      ])
        if (sandbox.file('$directory/$name').existsSync())
          name: sandbox.read('$directory/$name'),
    };

    for (final newer in [false, true]) {
      test(
        'a fresh volume gets four keys${newer ? ' from a newer core' : ''}',
        () async {
          final sandbox = ScriptSandbox.create()
            ..stub('xray', _xray(newer: newer))
            ..stub('openssl', 'echo 0123456789abcdef');

          final run = await sandbox.runFile(script, interpreter: 'bash');

          expect(run.stdout, isEmpty);
          expect(keysIn(sandbox), {
            'xray_uuid.key': '5f2c9a4e-1b7d-4c39-8e0a-2d6f4b8c1a90\n',
            'xray_short_id.key': '0123456789abcdef\n',
            'xray_private.key': 'cHJpdmF0ZQ\n',
            'xray_public.key': 'public-of-cHJpdmF0ZQ\n',
          });
        },
        skip: sandboxSkip,
      );
    }

    test('configured again, it changes nothing', () async {
      final sandbox = ScriptSandbox.create()
        ..stub('xray', _xray())
        ..stub('openssl', 'echo 0123456789abcdef');
      await sandbox.runFile(script, interpreter: 'bash');
      final first = keysIn(sandbox);
      sandbox.stub(
        'xray',
        _xray(newer: true).replaceAll('cHJpdmF0ZQ', 'b3RoZXI'),
      );
      sandbox.stub('openssl', 'echo fedcba9876543210');

      await sandbox.runFile(script, interpreter: 'bash');

      expect(keysIn(sandbox), first);
    }, skip: sandboxSkip);

    test('a public key left empty is derived from the private one', () async {
      final sandbox = ScriptSandbox.create()
        ..stub('xray', _xray())
        ..stub('openssl', 'echo fedcba9876543210')
        ..write('$directory/xray_uuid.key', 'kept-uuid\n')
        ..write('$directory/xray_short_id.key', '0123456789abcdef\n')
        ..write('$directory/xray_private.key', 'a2VwdA\n')
        ..write('$directory/xray_public.key', '\n');

      await sandbox.runFile(script, interpreter: 'bash');

      expect(keysIn(sandbox), {
        'xray_uuid.key': 'kept-uuid\n',
        'xray_short_id.key': '0123456789abcdef\n',
        'xray_private.key': 'a2VwdA\n',
        'xray_public.key': 'public-of-a2VwdA\n',
      });
      expect(sandbox.calls('xray'), ['x25519 -i a2VwdA']);
    }, skip: sandboxSkip);

    test('a pair that did not come out leaves neither half', () async {
      final sandbox = ScriptSandbox.create()
        ..stub('xray', _xray(failing: true))
        ..stub('openssl', 'echo 0123456789abcdef');

      final run = await sandbox.runFile(script, interpreter: 'bash');

      expect(
        run.stdout.trim().split('\n'),
        contains('verqis_xray_keygen=failed'),
      );
      expect(keysIn(sandbox).keys, ['xray_uuid.key', 'xray_short_id.key']);
      expect(
        Directory('${sandbox.directory.path}/$directory')
            .listSync()
            .map((entry) => entry.uri.pathSegments.last),
        isNot(contains(endsWith('.new'))),
      );
    }, skip: sandboxSkip);
  });

  group('starting', () {
    final script = _script('start.sh');

    test('runs the core on server.json and outlives it', () async {
      final sandbox = ScriptSandbox.create()
        ..instantSleep()
        ..stub('xray', _xray())
        ..recorder('killall')
        ..stub('pidof', 'exit 1')
        ..write('opt/amnezia/xray/server.json', '{}');

      await sandbox.runFile(script, interpreter: 'bash');

      expect(sandbox.calls('killall'), ['xray']);
      expect(
        sandbox.read('core').trim(),
        'core ran with run -config opt/amnezia/xray/server.json',
      );
    }, skip: sandboxSkip);

    test('sends no UDP packet for a card to cut up', () async {
      final sandbox = ScriptSandbox.create()
        ..instantSleep()
        ..recorder('ethtool')
        ..stub('killall', 'exit 1')
        ..stub('pidof', 'exit 1');

      await sandbox.runFile(script, interpreter: 'bash');

      expect(sandbox.calls('ethtool'), [
        '-K eth0 tx-udp-segmentation off',
        '-K eth1 tx-udp-segmentation off',
      ]);
    }, skip: sandboxSkip);

    test('without server.json it only waits', () async {
      final sandbox = ScriptSandbox.create()
        ..instantSleep()
        ..stub('xray', _xray())
        ..stub('killall', 'exit 1')
        ..stub('pidof', 'exit 1');

      await sandbox.runFile(script, interpreter: 'bash');

      expect(sandbox.exists('core'), isFalse);
    }, skip: sandboxSkip);
  });
}
