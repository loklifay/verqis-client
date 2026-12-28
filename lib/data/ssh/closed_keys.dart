import 'dart:isolate';

import '../../domain/server/server.dart';
import 'private_key.dart';

/// Of the server's key and the bastion's, null for a key without one.
typedef KeyPassphrases = ({String? server, String? jumpHost});

const KeyPassphrases noPassphrases = (server: null, jumpHost: null);

typedef ClosedKeys = ({bool server, bool jumpHost});

const ClosedKeys noClosedKeys = (server: false, jumpHost: false);

ClosedKeys closedKeysOf(ServerCredentials credentials) => (
  server: isEncryptedPrivateKey(credentials.secretData),
  jumpHost: isEncryptedPrivateKey(
    credentials.jumpHost?.credentials.secretData ?? '',
  ),
);

/// Keys are stored open: later sessions run when nobody can be asked. Off the
/// calling isolate, since bcrypt and Argon2 are slow on purpose.
Future<ServerCredentials> openCredentials(
  ServerCredentials credentials,
  KeyPassphrases passphrases,
) async {
  final jump = credentials.jumpHost;
  return credentials.copyWith(
    secretData: await _opened(credentials.secretData, passphrases.server),
    jumpHost: jump == null
        ? null
        : SshJumpHost(
            hostName: jump.hostName,
            credentials: jump.credentials.copyWith(
              secretData: await _opened(
                jump.credentials.secretData,
                passphrases.jumpHost,
              ),
            ),
          ),
  );
}

Future<String> _opened(String secret, String? passphrase) async {
  if (passphrase == null || !isEncryptedPrivateKey(secret)) return secret;
  return Isolate.run(() => openedPrivateKey(secret, passphrase));
}
