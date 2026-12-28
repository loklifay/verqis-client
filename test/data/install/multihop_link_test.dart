import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/multihop_link.dart';
import 'package:flutter_test/flutter_test.dart';

/// The client half of an access as `template.conf` produces it.
String _issued({Map<String, String> obfuscation = const {}, String? mtu}) {
  final buffer = StringBuffer()
    ..writeln('[Interface]')
    ..writeln('Address = 10.9.0.7/32')
    ..writeln('DNS = 10.8.1.1, 1.1.1.1')
    ..writeln('PrivateKey = cGxhaW4tcHJpdmF0ZS1rZXktZm9yLXRoZS10ZXN0cw=');
  if (mtu != null) buffer.writeln('MTU = $mtu');
  for (final entry in obfuscation.entries) {
    buffer.writeln('${entry.key} = ${entry.value}');
  }
  return (buffer
        ..writeln()
        ..writeln('[Peer]')
        ..writeln('PublicKey = c2VydmVyLXB1YmxpYy1rZXktZm9yLXRoZS10ZXN0cw=')
        ..writeln('PresharedKey = cHJlc2hhcmVkLWtleS1mb3ItdGhlLXRlc3Rz')
        ..writeln('AllowedIPs = 0.0.0.0/0, ::/0')
        ..writeln('Endpoint = 198.51.100.7:51820')
        ..writeln('PersistentKeepalive = 25'))
      .toString();
}

/// The four generations, told apart by the parameters they carry.
const Map<String, String> _v1 = {'Jc': '4', 'Jmin': '50', 'Jmax': '1000'};
const Map<String, String> _v15 = {..._v1, 'S1': '30', 'S2': '40'};
const Map<String, String> _v2 = {..._v15, 'S3': '20', 'S4': '15'};
const Map<String, String> _v3 = {
  ..._v2,
  'I1': '<b 0xf1e2d3>',
  'I2': '<c>',
  'ContentPaddingAddition': '10-100',
};

void main() {
  group('the config the second interface is raised with', () {
    test('the address the exit gave away never sits on the interface', () {
      // Both servers hand out `10.8.1.0/24` by default.
      final config = hopConfigFrom(_issued());

      expect(config, isNot(contains('Address =')));
      expect(config, contains('Table = off'));
    });

    test('the resolver of the access is left behind with it', () {
      // `awg-quick` would go looking for `resolvconf` inside the container.
      expect(hopConfigFrom(_issued()), isNot(contains('DNS =')));
    });

    test('a size the exit wrote is dropped, because the hook measures one', () {
      expect(hopConfigFrom(_issued(mtu: '1280')), isNot(contains('MTU =')));
    });

    test('the peer the link is made of survives whole', () {
      final config = hopConfigFrom(_issued(obfuscation: _v3));

      expect(config, contains('Endpoint = 198.51.100.7:51820'));
      expect(config, contains('AllowedIPs = 0.0.0.0/0, ::/0'));
      expect(
        config,
        contains('PresharedKey = cHJlc2hhcmVkLWtleS1mb3ItdGhlLXRlc3Rz'),
      );
      expect(config, contains('PersistentKeepalive = 25'));
    });

    test('the signature packets never reach the file', () {
      final config = hopConfigFrom(_issued(obfuscation: _v3));

      expect(config, isNot(contains('I1 =')));
      expect(config, isNot(contains('I2 =')));
      expect(config, contains('S4 = 15'));
    });

    test('a plain WireGuard access becomes a plain hop', () {
      final config = hopConfigFrom(_issued());

      expect(config, contains('Table = off'));
      for (final key in const ['Jc', 'S1', 'S4', 'ContentPaddingAddition']) {
        expect(config, isNot(contains('$key =')));
      }
    });
  });

  group('the signature packets of the exit', () {
    test('come out lowercased, the way `awg set` takes them', () {
      expect(hopSignaturesOf(_v3.cast<String, Object?>()), {
        'i1': '<b 0xf1e2d3>',
        'i2': '<c>',
      });
    });

    test('a set without them asks for nothing to be set', () {
      expect(hopSignaturesOf(_v2.cast<String, Object?>()), isEmpty);
    });
  });

  group('the address the source is rewritten to', () {
    test('is the one of the first family, without its prefix', () {
      expect(
        hopAddressOf(<String, Object?>{
          ConfigKeys.clientIp: '10.9.0.7/32, fd42:9::7/128',
        }),
        '10.9.0.7',
      );
    });

    test(
      'an access of the second family alone gives nothing to rewrite to',
      () {
        expect(
          hopAddressOf(<String, Object?>{ConfigKeys.clientIp: 'fd42:9::7/128'}),
          isNull,
        );
      },
    );
  });

  group('what one packet of a set costs the chain', () {
    int costOf(Map<String, String> set) =>
        packetCostOf(set.cast<String, Object?>());

    test('plain WireGuard costs the reserve and nothing else', () {
      expect(packetCostOf(const {}), wireGuardPacketReserve);
    });

    test('the sets without transport junk cost the same as plain', () {
      // `Jc`, `S1` and `S2` are paid at the handshake, not per packet.
      expect(costOf(_v1), wireGuardPacketReserve);
      expect(costOf(_v15), wireGuardPacketReserve);
    });

    test('2.0 pays for the junk in front of every transport packet', () {
      expect(costOf(_v2), wireGuardPacketReserve + 15);
    });

    test('3.1 pays for the content padding as well, at its average', () {
      expect(costOf(_v3), wireGuardPacketReserve + 15 + 55);
    });
  });
}
