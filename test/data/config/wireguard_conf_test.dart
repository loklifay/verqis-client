import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/wireguard_conf.dart';
import 'package:flutter_test/flutter_test.dart';

import 'config_fixtures.dart';

Map<String, Object?> _read(String text) => switch (parseWireGuardConf(text)) {
  Success(:final value) => value,
  Failure(:final failure) => fail('refused: $failure'),
};

AppFailure _refused(String text) => switch (parseWireGuardConf(text)) {
  Success() => fail('expected a refusal'),
  Failure(:final failure) => failure,
};

Map<String, Object?> _client(Map<String, Object?> config) {
  final container =
      (config['containers']! as List).first as Map<String, Object?>;
  final protocol = container.values.whereType<Map<String, Object?>>().single;
  return jsonDecode(protocol['last_config']! as String) as Map<String, Object?>;
}

void main() {
  group('native wg0.conf', () {
    test('reads a WireGuard file into the amnezia-wireguard container', () {
      final config = _read(wireGuardConf);

      expect(config['defaultContainer'], 'amnezia-wireguard');
      expect(config['hostName'], '203.0.113.10');
      expect(config['dns1'], '1.1.1.1');
      expect(config['dns2'], '1.0.0.1');

      final client = _client(config);
      expect(client['hostName'], '203.0.113.10');
      expect(client['port'], 51820);
      expect(client['client_ip'], '10.8.1.2/32');
      expect(client['client_priv_key'], clientPrivateKey);
      expect(client['server_pub_key'], serverPublicKey);
      expect(client['psk_key'], presharedKey);
      expect(client['allowed_ips'], ['0.0.0.0/0', '::/0']);
      expect(client['mtu'], '1420');
      expect(client['persistent_keep_alive'], '25');
    });

    test('an obfuscation key makes it an AmneziaWG config', () {
      final config = _read(awgConf);

      expect(config['defaultContainer'], 'amnezia-awg');

      final client = _client(config);
      expect(client['Jc'], '4');
      expect(client['H4'], '4');
      expect(client['port'], 55424);
    });

    test('a file that names no MTU leaves the key out', () {
      final client = _client(_read(awgConf));

      expect(client.containsKey('mtu'), isFalse);
    });

    test('an MTU the file names is kept', () {
      final config = _read('$awgConf\nMTU = 1280');

      expect(_client(config)['mtu'], '1280');
    });

    // An empty list is «everything» to wg-quick, «no route» to Android.
    test('a file that names no allowed addresses gets the default ones', () {
      final text = wireGuardConf
          .split('\n')
          .where((line) => !line.startsWith('AllowedIPs'))
          .join('\n');

      final client = _client(_read(text));
      expect(client['allowed_ips'], ['0.0.0.0/0', '::/0']);
    });

    test('a missing key parameter makes the file unreadable', () {
      for (final missing in [
        'Endpoint',
        'PrivateKey',
        'Address',
        'PublicKey',
      ]) {
        final text = wireGuardConf
            .split('\n')
            .where((line) => !line.startsWith(missing))
            .join('\n');

        expect(
          _refused(text),
          const ConfigFailure(ConfigFailureReason.malformed),
          reason: 'without $missing',
        );
      }
    });

    test('an endpoint without a port takes the WireGuard default', () {
      final text = wireGuardConf.replaceAll(
        'Endpoint = 203.0.113.10:51820',
        'Endpoint = vpn.example.org',
      );

      final client = _client(_read(text));
      expect(client['hostName'], 'vpn.example.org');
      expect(client['port'], 51820);
    });

    test('an IPv6 endpoint keeps its address and port apart', () {
      final text = wireGuardConf.replaceAll(
        'Endpoint = 203.0.113.10:51820',
        'Endpoint = [2001:db8::1]:51821',
      );

      final client = _client(_read(text));
      expect(client['hostName'], '2001:db8::1');
      expect(client['port'], 51821);
    });

    // The shape the original's Linux daemon and NAT64 on macOS write.
    test(
      'an IPv6 endpoint without brackets takes its last group as the port',
      () {
        final text = wireGuardConf.replaceAll(
          'Endpoint = 203.0.113.10:51820',
          'Endpoint = 2001:db8::1:443',
        );

        final client = _client(_read(text));
        expect(client['hostName'], '2001:db8::1');
        expect(client['port'], 443);
      },
    );

    test('an IPv6 endpoint without brackets or a port takes the default', () {
      final text = wireGuardConf.replaceAll(
        'Endpoint = 203.0.113.10:51820',
        'Endpoint = 2001:db8::1',
      );

      final client = _client(_read(text));
      expect(client['hostName'], '2001:db8::1');
      expect(client['port'], 51820);
    });

    test('a single DNS entry is kept rather than dropped', () {
      final text = wireGuardConf.replaceAll(
        'DNS = 1.1.1.1, 1.0.0.1',
        'DNS = 9.9.9.9',
      );

      final config = _read(text);
      expect(config['dns1'], '9.9.9.9');
      expect(config.containsKey('dns2'), isFalse);
    });

    test('an IPv6 resolver is kept, in the order the file names it', () {
      for (final (line, first, second) in [
        ('DNS = fd00::53', 'fd00::53', null),
        (
          'DNS = 2606:4700:4700::1111, 1.1.1.1',
          '2606:4700:4700::1111',
          '1.1.1.1',
        ),
        ('DNS = 10.8.1.1, home.lan, fd00::53', '10.8.1.1', 'fd00::53'),
      ]) {
        final config = _read(
          wireGuardConf.replaceAll('DNS = 1.1.1.1, 1.0.0.1', line),
        );
        expect(config['dns1'], first, reason: line);
        expect(config['dns2'], second, reason: line);
      }
    });

    test('a resolver that is no address is not taken for one', () {
      final text = wireGuardConf.replaceAll(
        'DNS = 1.1.1.1, 1.0.0.1',
        'DNS = 999.1.1.1, 9.9.9.9',
      );

      final config = _read(text);
      expect(config['dns1'], '9.9.9.9');
      expect(config.containsKey('dns2'), isFalse);
    });

    // wg-quick cuts every line at its first `#`.
    test('an inline comment is no part of a value or a section', () {
      final text = wireGuardConf
          .replaceAll(
            'Endpoint = 203.0.113.10:51820',
            'Endpoint = 203.0.113.10:51999 # moved',
          )
          .replaceAll(
            'PublicKey = $serverPublicKey',
            'PublicKey = $serverPublicKey # server',
          )
          .replaceAll('[Peer]', '[Peer] # the server');
      final second =
          '$text\n[Peer] # another\nPublicKey = $clientPrivateKey\n'
          'Endpoint = 198.51.100.9:51820\n';

      final client = _client(_read(text));
      expect(client['port'], 51999);
      expect(client['hostName'], '203.0.113.10');
      expect(client['server_pub_key'], serverPublicKey);
      expect(
        _refused(second),
        const ConfigFailure(ConfigFailureReason.multiplePeers),
      );
    });

    // wg-quick reads Address, DNS and AllowedIPs repeated as one list.
    test('repeated allowed address lines add up', () {
      final text = wireGuardConf.replaceAll(
        'AllowedIPs = 0.0.0.0/0, ::/0',
        'AllowedIPs = 10.0.0.0/8\nAllowedIPs = 192.168.0.0/16',
      );

      expect(_client(_read(text))['allowed_ips'], [
        '10.0.0.0/8',
        '192.168.0.0/16',
      ]);
    });

    test('repeated DNS lines add up', () {
      final text = wireGuardConf.replaceAll(
        'DNS = 1.1.1.1, 1.0.0.1',
        'DNS = 9.9.9.9\nDNS = 149.112.112.112',
      );

      final config = _read(text);
      expect(config['dns1'], '9.9.9.9');
      expect(config['dns2'], '149.112.112.112');
    });

    test('repeated Address lines add up', () {
      final text = wireGuardConf.replaceAll(
        'Address = 10.8.1.2/32',
        'Address = 10.8.1.2/32\nAddress = fd00::2/128',
      );

      expect(_client(_read(text))['client_ip'], '10.8.1.2/32, fd00::2/128');
    });

    test('a second peer is not mixed into the first', () {
      final text =
          '$wireGuardConf\n[Peer]\nPublicKey = $clientPrivateKey\n'
          'AllowedIPs = 10.9.0.0/24\nEndpoint = 198.51.100.9:51820\n';

      final fields = readConfFields(text);
      expect(fields['PublicKey'], serverPublicKey);
      expect(fields['Endpoint'], '203.0.113.10:51820');
      expect(fields['AllowedIPs'], '0.0.0.0/0, ::/0');
    });

    test('two peers are named before what the first one lacks', () {
      expect(
        _refused('[Interface]\n[Peer]\n[Peer]\n'),
        const ConfigFailure(ConfigFailureReason.multiplePeers),
      );
    });

    test('the alternative PreSharedKey spelling is understood', () {
      final text = wireGuardConf.replaceAll('PresharedKey =', 'PreSharedKey =');

      expect(_client(_read(text))['psk_key'], presharedKey);
    });
  });

  group('the keepalive in the text', () {
    test('an existing line takes the new value', () {
      final text = withConfKeepalive(wireGuardConf, '40');

      expect(text, contains('PersistentKeepalive = 40\n'));
      expect(text, isNot(contains('PersistentKeepalive = 25')));
    });

    test('a file without the line gets one under the peer', () {
      final text = withConfKeepalive(awgConf, '30');

      expect(text, contains('[Peer]\nPersistentKeepalive = 30\n'));
      expect(_client(_read(text))['persistent_keep_alive'], '30');
    });

    test('Windows line endings stay Windows line endings', () {
      final text = withConfKeepalive(awgConf.replaceAll('\n', '\r\n'), '30');

      expect(text, contains('[Peer]\r\nPersistentKeepalive = 30\r\n'));
    });
  });

  group('the endpoint in the text', () {
    test('the line takes the new address and port', () {
      final text = withConfEndpoint(wireGuardConf, '2001:db8::7', 443);

      expect(text, contains('Endpoint = [2001:db8::7]:443\n'));
      expect(_client(_read(text))['port'], 443);
    });

    test('Windows line endings stay Windows line endings', () {
      final text = withConfEndpoint(
        wireGuardConf.replaceAll('\n', '\r\n'),
        '198.51.100.8',
        51820,
      );

      expect(text, contains('Endpoint = 198.51.100.8:51820\r\n'));
    });
  });

  group('the preshared key in the text', () {
    test('the line takes the new key, either spelling', () {
      final text = withConfPresharedKey(
        wireGuardConf.replaceAll('PresharedKey =', 'PreSharedKey ='),
        'bmV3',
      );

      expect(text, contains('PreSharedKey = bmV3\n'));
      expect(text, isNot(contains(presharedKey)));
    });

    test('Windows line endings stay Windows line endings', () {
      final text = withConfPresharedKey(
        wireGuardConf.replaceAll('\n', '\r\n'),
        'bmV3',
      );

      expect(text, contains('PresharedKey = bmV3\r\n'));
    });
  });
}
