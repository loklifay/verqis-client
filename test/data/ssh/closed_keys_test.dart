import 'package:verqis_client/data/ssh/closed_keys.dart';
import 'package:verqis_client/data/ssh/private_key.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'closed_key_fixture.dart';

const ServerCredentials _throughBastion = ServerCredentials(
  userName: 'root',
  secretData: closedKey,
  port: 2222,
  jumpHost: SshJumpHost(
    hostName: 'bastion.example.com',
    credentials: ServerCredentials(userName: 'jump', secretData: closedKey),
  ),
);

void main() {
  group('closed keys', () {
    test('are found on the server and on the bastion in front of it', () {
      expect(closedKeysOf(_throughBastion), (server: true, jumpHost: true));
      expect(
        closedKeysOf(
          const ServerCredentials(userName: 'root', secretData: 'password'),
        ),
        noClosedKeys,
      );
    });

    test('open with their passphrases and leave the rest as it was', () async {
      final opened = await openCredentials(_throughBastion, (
        server: closedKeyPassphrase,
        jumpHost: closedKeyPassphrase,
      ));

      expect(closedKeysOf(opened), noClosedKeys);
      expect(isPrivateKey(opened.secretData), isTrue);
      expect(opened.userName, 'root');
      expect(opened.port, 2222);
      expect(opened.jumpHost?.hostName, 'bastion.example.com');
      expect(opened.jumpHost?.credentials.userName, 'jump');
    });

    test('a key given no passphrase stays closed', () async {
      final opened = await openCredentials(_throughBastion, (
        server: closedKeyPassphrase,
        jumpHost: null,
      ));

      expect(closedKeysOf(opened), (server: false, jumpHost: true));
    });
  });
}
