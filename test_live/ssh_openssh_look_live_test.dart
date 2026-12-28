// Signs in to sshd as an OpenSSH look-alike, one port per algorithm. Needs
// `test_live/openssh_stand` as trixie (2201-2211) and noble (STAND=noble, 2220):
//   LIVE_SSH_OPENSSH=1 flutter test test_live/ssh_openssh_look_live_test.dart
@Timeout(Duration(minutes: 5))
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/server/server.dart';

import 'live_support.dart';

const String _host = '127.0.0.1';
const String _password = 'verqis-live';

/// The port, and what its sshd log must say was agreed.
const List<(int, String, List<String>)> _stands = [
  (
    2201,
    'OpenSSH 10.0, nothing restricted',
    ['kex: algorithm: mlkem768x25519-sha256'],
  ),
  (
    2202,
    'mlkem768x25519-sha256 only',
    ['kex: algorithm: mlkem768x25519-sha256'],
  ),
  (
    2203,
    'sntrup761x25519-sha512 only',
    ['kex: algorithm: sntrup761x25519-sha512'],
  ),
  (
    2204,
    'sntrup761x25519-sha512@openssh.com only',
    ['kex: algorithm: sntrup761x25519-sha512@openssh.com'],
  ),
  (
    2205,
    'diffie-hellman-group16-sha512 only',
    ['kex: algorithm: diffie-hellman-group16-sha512'],
  ),
  (
    2206,
    'diffie-hellman-group18-sha512 only',
    ['kex: algorithm: diffie-hellman-group18-sha512'],
  ),
  (
    2207,
    'aes128-ctr with umac-64',
    ['cipher: aes128-ctr MAC: umac-64@openssh.com compression: none'],
  ),
  (
    2208,
    'aes128-ctr with umac-128',
    ['cipher: aes128-ctr MAC: umac-128@openssh.com compression: none'],
  ),
  (
    2209,
    'aes256-ctr with umac-64-etm',
    ['cipher: aes256-ctr MAC: umac-64-etm@openssh.com compression: none'],
  ),
  (
    2210,
    'aes192-ctr with umac-128-etm',
    ['cipher: aes192-ctr MAC: umac-128-etm@openssh.com compression: none'],
  ),
  (
    2211,
    'aes128-ctr with hmac-sha1-etm',
    ['cipher: aes128-ctr MAC: hmac-sha1-etm@openssh.com compression: none'],
  ),
  (
    2220,
    'OpenSSH 9.6 of Ubuntu 24.04, nothing restricted',
    ['kex: algorithm: sntrup761x25519-sha512@openssh.com'],
  ),
];

ServerCredentials _credentials(int port, {SshJumpHost? jumpHost}) =>
    ServerCredentials(
      userName: 'root',
      secretData: _password,
      port: port,
      jumpHost: jumpHost,
    );

Future<SshSession> _connect(
  ServerCredentials credentials, {
  String hostName = _host,
  bool asOpenSsh = true,
}) => DartSshSession.connect(
  hostName: hostName,
  credentials: credentials,
  checkHostKey: const AnyHostKey(),
  asOpenSsh: asOpenSsh,
);

/// The last connection's lines of the sshd log, which the session reading
/// them belongs to.
Future<String> _lastSession(SshSession session, int port) async {
  final result = await session.run(
    "awk '/Connection from/ {block=\"\"} {block=block \$0 \"\\n\"} "
    "END {printf \"%s\", block}' /var/log/sshd_$port.log",
  );
  return result.stdout;
}

/// A quarter of a megabyte each way, so every MAC is computed over many
/// packets and over packets longer than one UMAC chunk.
Future<void> _moveData(SshSession session) async {
  final random = Random(7);
  final data = List<int>.generate(256 * 1024, (_) => random.nextInt(256));
  await session.uploadFile('/tmp/verqis-upload', data);
  final size = await session.run('wc -c < /tmp/verqis-upload');
  expect(size.stdout.trim(), '${data.length}');

  final download = await session.run("head -c 262144 /dev/zero | tr '\\0' a");
  expect(download.stdout.length, 262144);
}

void main() {
  final skip = !liveAsked('LIVE_SSH_OPENSSH');

  for (final (port, name, agreed) in _stands) {
    test('$name: signs in as OpenSSH and agrees on it', () async {
      final session = await _connect(_credentials(port));
      try {
        await _moveData(session);
        final log = await _lastSession(session, port);
        expect(
          log,
          contains('remote software version OpenSSH_10.0p2 Debian-7+deb13u4'),
        );
        for (final line in agreed) {
          expect(log, contains(line));
        }
      } finally {
        await session.close();
      }
    }, skip: skip);
  }

  test('without the switch it is dartssh2 and its own choice', () async {
    final session = await _connect(_credentials(2201), asOpenSsh: false);
    try {
      final log = await _lastSession(session, 2201);
      expect(log, contains('remote software version DartSSH_2.0'));
      expect(log, contains('kex: algorithm: curve25519-sha256'));
    } finally {
      await session.close();
    }
  }, skip: skip);

  test('the server behind a jump host is reached as OpenSSH too', () async {
    final session = await _connect(
      _credentials(
        2220,
        jumpHost: SshJumpHost(hostName: _host, credentials: _credentials(2203)),
      ),
      hostName: 'verqis-openssh-noble',
    );
    try {
      final log = await _lastSession(session, 2220);
      expect(
        log,
        contains('remote software version OpenSSH_10.0p2 Debian-7+deb13u4'),
      );
      expect(
        log,
        contains('kex: algorithm: sntrup761x25519-sha512@openssh.com'),
      );
    } finally {
      await session.close();
    }
  }, skip: skip);
}
