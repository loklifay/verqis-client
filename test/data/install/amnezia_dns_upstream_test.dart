import 'package:verqis_client/data/install/amnezia_dns_upstream.dart';
import 'package:flutter_test/flutter_test.dart';

const String _image =
    'forward-zone:\n'
    '   name: .\n'
    '   forward-tls-upstream: yes\n'
    '   forward-addr: 1.1.1.1@853#cloudflare-dns.com\n'
    '   forward-addr: 1.0.0.1@853#cloudflare-dns.com\n';

void main() {
  group('an upstream typed in', () {
    test('takes either family, a port and a TLS name', () {
      expect(
        upstreamResolverOf('2606:4700:4700::1111', '853', 'Cloudflare-DNS.com'),
        const UpstreamAccepted(
          UpstreamResolver(
            address: '2606:4700:4700::1111',
            port: 853,
            tlsName: 'cloudflare-dns.com',
          ),
        ),
      );
      expect(
        upstreamResolverOf(' 9.9.9.9 ', '53', ''),
        const UpstreamAccepted(UpstreamResolver(address: '9.9.9.9', port: 53)),
      );
    });

    test('is refused by the field that is wrong', () {
      expect(
        upstreamResolverOf('dns.quad9.net', '853', ''),
        const UpstreamRejected(UpstreamField.address),
      );
      expect(
        upstreamResolverOf('fe80::1%eth0', '853', ''),
        const UpstreamRejected(UpstreamField.address),
      );
      for (final port in ['0', '65536', '85x', '']) {
        expect(
          upstreamResolverOf('9.9.9.9', port, ''),
          const UpstreamRejected(UpstreamField.port),
          reason: port,
        );
      }
      for (final name in [
        'quad9',
        'dns..quad9.net',
        '-dns.quad9.net',
        'днс.рф',
      ]) {
        expect(
          upstreamResolverOf('9.9.9.9', '853', name),
          const UpstreamRejected(UpstreamField.tlsName),
          reason: name,
        );
      }
    });
  });

  group('the root forward-zone', () {
    test('is read as the addresses unbound forwards to', () {
      final upstream = readUpstream(_image);

      expect(upstream?.tls, isTrue);
      expect(upstream?.resolvers, const [
        UpstreamResolver(
          address: '1.1.1.1',
          port: 853,
          tlsName: 'cloudflare-dns.com',
        ),
        UpstreamResolver(
          address: '1.0.0.1',
          port: 853,
          tlsName: 'cloudflare-dns.com',
        ),
      ]);
    });

    test('an address without a port takes the one its transport uses', () {
      expect(
        readUpstream('forward-zone:\n  name: "."\n  forward-addr: 9.9.9.9\n')
            ?.resolvers
            .single
            .port,
        53,
      );
      expect(
        readUpstream(
          'forward-zone:\n  name: "."\n  forward-tls-upstream: yes\n'
          '  forward-addr: 9.9.9.9 # quad9\n',
        )?.resolvers.single,
        const UpstreamResolver(address: '9.9.9.9', port: 853),
      );
    });

    test('recursion has nothing to edit', () {
      expect(readUpstream('# recursion\n'), isNull);
    });

    test('another zone of the owner is not the root one', () {
      final upstream = readUpstream(
        'forward-zone:\n  name: "corp."\n  forward-addr: 10.0.0.53\n'
        '$_image',
      );

      expect(upstream?.resolvers, hasLength(2));
    });
  });

  group('writing the root forward-zone', () {
    const quad9 = [
      UpstreamResolver(address: '9.9.9.9', port: 853, tlsName: 'dns.quad9.net'),
      UpstreamResolver(
        address: '2620:fe::fe',
        port: 853,
        tlsName: 'dns.quad9.net',
      ),
    ];

    test('replaces only the addresses, where the first of them stood', () {
      expect(
        withUpstream(_image, quad9),
        'forward-zone:\n'
        '   name: .\n'
        '   forward-tls-upstream: yes\n'
        '   forward-addr: 9.9.9.9@853#dns.quad9.net\n'
        '   forward-addr: 2620:fe::fe@853#dns.quad9.net\n',
      );
    });

    test('keeps what the owner wrote around them', () {
      const owned =
          '# mine\n'
          'forward-zone:\n'
          '  name: "corp."\n'
          '  forward-addr: 10.0.0.53\n'
          'forward-zone:\n'
          '  name: "."\n'
          '  forward-first: yes\n'
          '  forward-addr: 1.1.1.1@853#cloudflare-dns.com # main\n'
          '  forward-tls-upstream: yes\n';

      final written = withUpstream(owned, quad9) ?? '';

      expect(written, startsWith('# mine\nforward-zone:\n  name: "corp."\n'));
      expect(written, contains('  forward-addr: 10.0.0.53\n'));
      expect(written, contains('  forward-first: yes\n'));
      expect(written, contains('  forward-tls-upstream: yes\n'));
      expect(written, isNot(contains('cloudflare')));
      expect(readUpstream(written)?.resolvers, quad9);
    });

    test('is read back as written', () {
      expect(readUpstream(withUpstream(_image, quad9) ?? '')?.resolvers, quad9);
    });

    test('a file with no root zone is not written into', () {
      expect(withUpstream('# recursion\n', quad9), isNull);
    });
  });
}
