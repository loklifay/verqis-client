import 'package:verqis_client/data/config/malicious_config.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:flutter_test/flutter_test.dart';

import 'config_fixtures.dart';

void main() {
  group('malicious strings', () {
    test('finds the directives that would run a command', () {
      final server = decodeServer(id: 'a', json: openVpnServerJson());

      expect(inspectForMaliciousStrings(server)!.dangerousLines, [
        'up /tmp/pwn.sh',
        'down /tmp/pwn.sh',
      ]);
    });

    test('an openvpn container warns even with nothing dangerous in it', () {
      final json = openVpnServerJson();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['openvpn']! as Map<String, Object?>)['last_config'] =
          '{"config":"client\\ndev tun\\nremote 203.0.113.30 1194\\n"}';

      final warning = inspectForMaliciousStrings(
        decodeServer(id: 'a', json: json),
      );

      expect(warning, isNotNull);
      expect(warning!.dangerousLines, isEmpty);
    });

    test('a wireguard server raises nothing', () {
      final server = decodeServer(id: 'a', json: amneziaServerJson());

      expect(inspectForMaliciousStrings(server), isNull);
    });
  });
}
