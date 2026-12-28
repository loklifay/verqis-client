// Signs in with keys in other tools' formats (.ppk, PKCS#8, open and encrypted)
// made on the server, their public halves marked in `authorized_keys`:
//   LIVE_SSH_KEYS=1 flutter test test_live/ssh_keys_live_test.dart

import 'dart:convert';

import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/private_key.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

const String _marker = 'verqis-live-key';
const String _directory = '/tmp/verqis-live-keys';
const String _passphrase = 'correct horse';

/// What each file is, and the passphrase it was written under, if any.
const Map<String, String?> _keys = {
  'ed25519-v3.ppk': null,
  'rsa-v2.ppk': null,
  'ed25519-v3-closed.ppk': _passphrase,
  'rsa-pkcs8.pem': null,
  'ed25519-pkcs8.pem': null,
  'rsa-pkcs8-closed.pem': _passphrase,
};

const String _makeKeys =
    '''
set -e
command -v puttygen >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq putty-tools >/dev/null
rm -rf $_directory && mkdir -p $_directory && cd $_directory
puttygen -t ed25519 -o ed25519-v3.ppk --new-passphrase /dev/null -C $_marker
puttygen -t rsa -b 2048 -o rsa-v2.ppk --ppk-param version=2 --new-passphrase /dev/null -C $_marker
printf '%s' '$_passphrase' > pass
puttygen -t ed25519 -o ed25519-v3-closed.ppk --new-passphrase pass -C $_marker
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out rsa-pkcs8.pem 2>/dev/null
openssl genpkey -algorithm ED25519 -out ed25519-pkcs8.pem
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -aes-256-cbc -pass file:pass -out rsa-pkcs8-closed.pem 2>/dev/null
for key in *.ppk; do
  if [ "\$key" = ed25519-v3-closed.ppk ]; then
    puttygen "\$key" --old-passphrase pass -L
  else
    puttygen "\$key" -L
  fi
done > public
for key in rsa-pkcs8.pem ed25519-pkcs8.pem; do
  ssh-keygen -y -f "\$key" | sed "s/\$/ $_marker/"
done >> public
openssl pkey -in rsa-pkcs8-closed.pem -passin file:pass -out open.pem
chmod 600 open.pem
ssh-keygen -y -f open.pem | sed "s/\$/ $_marker/" >> public
cat public >> ~/.ssh/authorized_keys
''';

void main() {
  final hostName = liveSetting('VPS_HOST');
  final owner = vpsCredentials(defaultUser: 'root');

  Future<SshSession> connect(ServerCredentials credentials) =>
      DartSshSession.connect(
        hostName: hostName,
        credentials: credentials,
        checkHostKey: const AnyHostKey(),
      );

  final written = <String, String>{};

  setUpAll(() async {
    if (!liveAsked('LIVE_SSH_KEYS')) return;
    final session = await connect(owner);
    try {
      // runScript runs line by line, the way the stock server scripts expect.
      await session.uploadFile(
        '/tmp/verqis-live-keys.sh',
        utf8.encode(_makeKeys),
      );
      final made = await session.run('bash /tmp/verqis-live-keys.sh');
      expect(made.exitCode, 0, reason: made.output);
      for (final name in _keys.keys) {
        written[name] = (await session.run('cat $_directory/$name')).stdout;
      }
    } finally {
      await session.close();
    }
  });

  tearDownAll(() async {
    if (!liveAsked('LIVE_SSH_KEYS')) return;
    final session = await connect(owner);
    try {
      await session.run(
        "sed -i '/ $_marker\$/d' ~/.ssh/authorized_keys; "
        'rm -rf $_directory /tmp/verqis-live-keys.sh',
      );
    } finally {
      await session.close();
    }
  });

  for (final MapEntry(key: name, value: passphrase) in _keys.entries) {
    test('$name signs in', () async {
      final text = written[name] ?? fail('$name was not made');
      final secretData = passphrase == null
          ? text
          : await openedPrivateKey(text, passphrase);

      final session = await connect(owner.copyWith(secretData: secretData));
      try {
        expect(
          (await session.run('echo signed-in')).stdout.trim(),
          'signed-in',
        );
      } finally {
        await session.close();
      }
    }, skip: !liveAsked('LIVE_SSH_KEYS'));
  }
}
