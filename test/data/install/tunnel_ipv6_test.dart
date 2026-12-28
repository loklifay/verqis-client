import 'package:verqis_client/data/install/tunnel_ipv6.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _addressOutput = '''
3: awg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420 state UNKNOWN qlen 1000
    inet6 fd12:3456:789a::1/64 scope global
       valid_lft forever preferred_lft forever
    inet6 fe80::1/64 scope link
       valid_lft forever preferred_lft forever
''';

void main() {
  group('the address a client is issued', () {
    test('carries its own IPv4 address in the low bits', () {
      expect(
        clientIpv6For(
          serverAddress: 'fd12:3456:789a::1/64',
          clientIpv4: '10.8.1.2',
        ),
        'fd12:3456:789a::a08:102',
      );
    });

    test('two clients differ exactly where their IPv4 addresses do', () {
      final first = clientIpv6For(
        serverAddress: 'fd12:3456:789a::1/64',
        clientIpv4: '10.8.1.2',
      );
      final second = clientIpv6For(
        serverAddress: 'fd12:3456:789a::1/64',
        clientIpv4: '10.8.1.3',
      );

      expect(first, isNot(second));
    });

    test('the host half of the server address is not carried over', () {
      expect(
        clientIpv6For(
          serverAddress: 'fd12:3456:789a:0:dead:beef::1/64',
          clientIpv4: '10.8.1.2',
        ),
        'fd12:3456:789a::a08:102',
      );
    });

    test('a prefix with no room for an address of its own gives none', () {
      expect(
        clientIpv6For(
          serverAddress: 'fd12:3456:789a::1/112',
          clientIpv4: '10.8.1.2',
        ),
        isNull,
      );
    });

    test('an address of the wrong family on either side gives none', () {
      expect(
        clientIpv6For(serverAddress: '10.8.1.1/24', clientIpv4: '10.8.1.2'),
        isNull,
      );
      expect(
        clientIpv6For(
          serverAddress: 'fd12:3456:789a::1/64',
          clientIpv4: 'fd12::2',
        ),
        isNull,
      );
    });
  });

  group('the address the server holds', () {
    test('is the global one, not the link-local beside it', () async {
      final session = FakeSshSession()
        ..answer('ip -6 addr show', stdout: _addressOutput);

      expect(
        await serverTunnelIpv6(
          session: session,
          container: DockerContainer.awg2,
        ),
        'fd12:3456:789a::1/64',
      );
    });

    test('is absent on a server that hands out one family', () async {
      final session = FakeSshSession();

      expect(
        await serverTunnelIpv6(
          session: session,
          container: DockerContainer.awg2,
        ),
        isNull,
      );
    });

    test('is asked of the interface the container actually raises', () async {
      final session = FakeSshSession();

      await serverTunnelIpv6(session: session, container: DockerContainer.awg);

      expect(session.commands.single, contains('ip -6 addr show dev wg0'));
    });
  });
}
