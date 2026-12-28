import 'package:verqis_client/data/config/awg_conf.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:flutter_test/flutter_test.dart';

const String _serverConf = '''
[Interface]
PrivateKey = wJDrJDXtsCLBu4gDCoJRCz3ZQ4RTe1ijaFRELhSt7VE=
Address = 10.8.1.0/24
ListenPort = 55424
Jc = 5
Jmin = 10
Jmax = 50
S1 = 30
S2 = 47
H1 = 1
H2 = 2
H3 = 3
H4 = 4
RandomTrailers = on
# I1 = <b 0xdead>

[Peer]
PublicKey = jVfDbAVYxLHnFHFPkgIVIlDcVYMxOTIFHZSNaLpBHXo=
PresharedKey = Y4tFRCxCXlSWDhKAvLLnGOSNMhpXvHfTnCTLKjNTsHQ=
AllowedIPs = 10.8.1.2/32
''';

const String _clientConf = '''
[Interface]
Address = 10.8.1.2/32
DNS = 1.1.1.1, 1.0.0.1
PrivateKey = wJDrJDXtsCLBu4gDCoJRCz3ZQ4RTe1ijaFRELhSt7VE=
Jc = 5
H1 = 1
I1 = <b 0xdead>

[Peer]
PublicKey = jVfDbAVYxLHnFHFPkgIVIlDcVYMxOTIFHZSNaLpBHXo=
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = 198.51.100.7:55424
PersistentKeepalive = 25-35
''';

void main() {
  group('reading a set off a config', () {
    test('finds the parameters, commented ones included', () {
      final settings = readAwgObfuscation(_serverConf);

      expect(settings[ConfigKeys.junkPacketCount], '5');
      expect(settings[ConfigKeys.initPacketJunkSize], '30');
      // `I1` lives behind a `#` because `awg-quick` cannot read the brackets.
      expect(settings[ConfigKeys.specialJunk1], '<b 0xdead>');
    });

    test('a parameter the file does not carry is absent, not empty', () {
      final settings = readAwgObfuscation(_serverConf);

      expect(settings.containsKey(ConfigKeys.headerProtectionKey), isFalse);
      expect(settings.containsKey(ConfigKeys.specialJunk2), isFalse);
    });
  });

  group('writing a set into a config', () {
    test('the keys, the address and every peer survive', () {
      final rewritten = writeAwgObfuscation(_serverConf, const {
        'Jc': '9',
        'Jmin': '16',
        'Jmax': '64',
      });

      expect(
        rewritten,
        contains('PrivateKey = wJDrJDXtsCLBu4gDCoJRCz3ZQ4RTe1ijaFRELhSt7VE='),
      );
      expect(rewritten, contains('Address = 10.8.1.0/24'));
      expect(rewritten, contains('ListenPort = 55424'));
      expect(rewritten, contains('AllowedIPs = 10.8.1.2/32'));
    });

    test('a parameter that is gone from the set is gone from the file', () {
      final rewritten = writeAwgObfuscation(_serverConf, const {'Jc': '9'});

      expect(readAwgObfuscation(rewritten), const {'Jc': '9'});
      expect(rewritten, isNot(contains('H1 =')));
      expect(rewritten, isNot(contains('RandomTrailers')));
    });

    test('the signature packets go in commented out', () {
      final rewritten = writeAwgObfuscation(_serverConf, const {
        'Jc': '9',
        'I1': '<b 0xbeef>',
      }, commented: awgCommentedOnServer);

      expect(rewritten, contains('# I1 = <b 0xbeef>'));
      expect(rewritten, contains('Jc = 9'));
      expect(rewritten, isNot(contains('0xdead')));
    });

    test('a config carrying no obfuscation gets it inside [Interface]', () {
      const bare =
          '[Interface]\nPrivateKey = k\nAddress = 10.8.1.0/24\n\n'
          '[Peer]\nPublicKey = p\n';

      final rewritten = writeAwgObfuscation(bare, const {'Jc': '4'});

      expect(rewritten.indexOf('Jc = 4'), greaterThan(rewritten.indexOf('k')));
      expect(
        rewritten.indexOf('Jc = 4'),
        lessThan(rewritten.indexOf('[Peer]')),
      );
    });

    test('the parameters are written in the order of the template', () {
      const order = [
        ...['Jc', 'Jmin', 'Jmax', 'S1', 'S2', 'S3', 'S4'],
        ...['H1', 'H2', 'H3', 'H4', 'I1', 'I2', 'I3', 'I4', 'I5'],
        ...['HeaderProtectionKey', 'ContentPaddingAddition'],
        ...['RekeyAfterTime', 'RekeyTimeout', 'RejectAfterTime'],
        ...['KeepaliveTimeout', 'MaxHandshakeAttempts'],
        ...['RandomTrailers', 'DisableCookies'],
      ];

      final rewritten = writeAwgObfuscation('[Interface]\n', {
        for (final key in order.reversed) key: '1',
      });

      expect(rewritten.trim().split('\n'), [
        '[Interface]',
        for (final key in order) '$key = 1',
      ]);
      expect(ConfigKeys.awgProtocolKeys, orderedEquals(order));
    });

    test('writing back what was read changes nothing that matters', () {
      final settings = readAwgObfuscation(_serverConf);
      final rewritten = writeAwgObfuscation(
        _serverConf,
        settings,
        commented: awgCommentedOnServer,
      );

      expect(readAwgObfuscation(rewritten), settings);
    });
  });

  group('carrying a client half over', () {
    test('the set is replaced in both halves of it', () {
      final client = clientWithObfuscation(
        <String, Object?>{
          ConfigKeys.config: _clientConf,
          ConfigKeys.clientIp: '10.8.1.2',
          ConfigKeys.junkPacketCount: '5',
          ConfigKeys.specialJunk1: '<b 0xdead>',
        },
        const {'Jc': '9', 'Jmin': '16', 'RekeyAfterTime': '1800-3400'},
      );

      expect(client[ConfigKeys.junkPacketCount], '9');
      expect(client[ConfigKeys.rekeyAfterTime], '1800-3400');
      expect(client.containsKey(ConfigKeys.specialJunk1), isFalse);

      final conf = client[ConfigKeys.config]! as String;
      expect(conf, contains('Jc = 9'));
      expect(conf, isNot(contains('I1 =')));
      expect(conf, contains('Endpoint = 198.51.100.7:55424'));
      expect(conf, contains('Address = 10.8.1.2/32'));
    });

    test('the keepalive follows the version the set amounts to', () {
      final older = clientWithObfuscation(
        <String, Object?>{ConfigKeys.config: _clientConf},
        const {'Jc': '9', 'I1': '<b 0xbeef>'},
      );

      expect(older[ConfigKeys.persistentKeepAlive], '25');
      expect(older[ConfigKeys.config], contains('PersistentKeepalive = 25\n'));

      final current = clientWithObfuscation(
        <String, Object?>{ConfigKeys.config: _clientConf},
        const {'Jc': '9', 'RekeyTimeout': '15-30'},
      );

      expect(current[ConfigKeys.persistentKeepAlive], '25-35');
    });
  });
}
