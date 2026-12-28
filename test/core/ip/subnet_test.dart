import 'package:verqis_client/core/ip/subnet.dart';
import 'package:flutter_test/flutter_test.dart';

String? _next(List<String> taken, {Set<String> held = const {}}) =>
    nextClientAddress(
      subnetAddress: '10.8.1.0',
      subnetCidr: '24',
      takenAddresses: taken,
      heldAddresses: held,
    );

void main() {
  group('peers of a server config', () {
    test('are read in the order they were added', () {
      const config = '''
[Peer]
PublicKey = first
AllowedIPs = 10.8.1.2/32

[Peer]
PublicKey = second
AllowedIPs = 10.8.1.3/32
''';

      expect(parseAllowedIps(config), ['10.8.1.2', '10.8.1.3']);
    });

    test('a config without peers has none', () {
      expect(parseAllowedIps('[Interface]\nListenPort = 55424\n'), isEmpty);
    });
  });

  group('next client address', () {
    test('the first client sits one past the subnet', () {
      expect(_next(const []), '10.8.1.1');
    });

    test('the next one follows the last peer of the file', () {
      expect(_next(const ['10.8.1.1', '10.8.1.2']), '10.8.1.3');
    });

    test('a gap is left alone while the subnet has room', () {
      // The original client reads the last peer, not the highest.
      expect(_next(const ['10.8.1.1', '10.8.1.3']), '10.8.1.4');
    });

    test('a file out of order never hands out a taken address', () {
      expect(
        _next(const ['10.8.1.1', '10.8.1.3', '10.8.1.6', '10.8.1.2']),
        '10.8.1.4',
      );
    });

    test('.254 jumps by three and .255 by two inside a wider subnet', () {
      expect(
        nextClientAddress(
          subnetAddress: '10.8.0.0',
          subnetCidr: '16',
          takenAddresses: const ['10.8.1.254'],
        ),
        '10.8.2.1',
      );
      expect(
        nextClientAddress(
          subnetAddress: '10.8.0.0',
          subnetCidr: '16',
          takenAddresses: const ['10.8.1.255'],
        ),
        '10.8.2.1',
      );
    });

    test('the edge of the subnet turns to its gaps, not to the next one', () {
      expect(_next(const ['10.8.1.254']), '10.8.1.1');
    });

    test('a full subnet reuses what a revoked access left behind', () {
      final taken = [for (var host = 1; host <= 254; host++) '10.8.1.$host']
        ..remove('10.8.1.7');

      expect(_next(taken), '10.8.1.7');
    });

    test('a subnet with nothing free at all is no address', () {
      final taken = [for (var host = 1; host <= 254; host++) '10.8.1.$host'];

      expect(_next(taken), isNull);
    });

    test('an address a rule still names is walked past, not into a gap', () {
      expect(
        _next(const ['10.8.1.1', '10.8.1.3'], held: {'10.8.1.4', '10.8.1.5'}),
        '10.8.1.6',
      );
    });

    test('a full subnet does not hand out an address a rule still names', () {
      final taken = [for (var host = 1; host <= 254; host++) '10.8.1.$host']
        ..remove('10.8.1.7')
        ..remove('10.8.1.9');

      expect(_next(taken, held: {'10.8.1.7'}), '10.8.1.9');
    });

    test('an unreadable peer falls back to the subnet', () {
      expect(_next(const ['not an address']), '10.8.1.1');
    });
  });

  group('addresses', () {
    test('survive the round trip', () {
      expect(formatIpv4(parseIpv4('192.168.42.1')!), '192.168.42.1');
    });

    test('a malformed one is not an address', () {
      expect(parseIpv4('10.8.1'), isNull);
      expect(parseIpv4('10.8.1.256'), isNull);
      expect(parseIpv4('10.8.1.x'), isNull);
    });
  });
  group('the order addresses read in', () {
    List<String> sorted(List<String> addresses) =>
        [...addresses]..sort(compareAddresses);

    test('the numbers decide, not the characters', () {
      expect(sorted(['11.231.193.22', '1.1.1.1', '8.8.8.8']), [
        '1.1.1.1',
        '8.8.8.8',
        '11.231.193.22',
      ]);
    });

    test('every octet counts, not only the first', () {
      expect(sorted(['10.8.1.100', '10.8.1.9', '10.8.2.1']), [
        '10.8.1.9',
        '10.8.1.100',
        '10.8.2.1',
      ]);
    });

    test('the shorter prefix comes first on the same network', () {
      expect(sorted(['10.0.0.0/24', '10.0.0.0/8', '10.0.0.1']), [
        '10.0.0.0/8',
        '10.0.0.0/24',
        '10.0.0.1',
      ]);
    });

    test('IPv4 stands before IPv6', () {
      expect(sorted(['2001:db8::1', '203.0.113.7', '::1']), [
        '203.0.113.7',
        '::1',
        '2001:db8::1',
      ]);
    });

    test('what cannot be parsed falls back to its text', () {
      expect(sorted(['zzz', '1.1.1.1', 'aaa']), ['1.1.1.1', 'aaa', 'zzz']);
    });
  });

  group('a prefix with holes taken out', () {
    test('keeps what lies around the hole, widest pieces first', () {
      expect(subtractCidrs(['10.0.0.0/8'], ['10.20.0.0/16']), [
        '10.128.0.0/9',
        '10.64.0.0/10',
        '10.32.0.0/11',
        '10.0.0.0/12',
        '10.24.0.0/13',
        '10.16.0.0/14',
        '10.22.0.0/15',
        '10.21.0.0/16',
      ]);
    });

    test('covers exactly the prefix less the hole', () {
      final pieces = subtractCidrs(['192.168.0.0/16'], ['192.168.1.0/24']);

      for (final address in ['192.168.0.1', '192.168.2.1', '192.168.255.254']) {
        expect(
          pieces.where((piece) => cidrContains(piece, address)),
          hasLength(1),
        );
      }
      expect(
        pieces.where((piece) => cidrContains(piece, '192.168.1.7')),
        isEmpty,
      );
    });

    test('a hole that holds the whole prefix leaves nothing', () {
      expect(subtractCidrs(['10.20.0.0/16'], ['10.0.0.0/8']), isEmpty);
      expect(subtractCidrs(['10.20.0.0/16'], ['10.20.0.0/16']), isEmpty);
    });

    test('a hole elsewhere, or of the other family, changes nothing', () {
      expect(
        subtractCidrs(
          ['10.0.0.0/8', 'fc00::/7'],
          ['172.16.0.0/12', '10.0.0.0/64'],
        ),
        ['10.0.0.0/8', 'fc00::/7'],
      );
    });

    test('IPv6 is cut the same way', () {
      expect(subtractCidrs(['fc00::/7'], ['fd00::/8']), ['fc00::/8']);
    });

    test('several holes in one prefix are all taken out', () {
      final pieces = subtractCidrs(
        ['10.0.0.0/8'],
        ['10.20.0.0/16', '10.30.0.0/16'],
      );

      expect(
        pieces.where((piece) => cidrContains(piece, '10.20.1.1')),
        isEmpty,
      );
      expect(
        pieces.where((piece) => cidrContains(piece, '10.30.1.1')),
        isEmpty,
      );
      expect(
        pieces.where((piece) => cidrContains(piece, '10.25.1.1')),
        hasLength(1),
      );
    });
  });
}
