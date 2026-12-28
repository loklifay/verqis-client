import 'dart:io';

import 'package:verqis_client/data/tunnel/server_resolvers.dart';
import 'package:verqis_client/domain/traffic/dns_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_tunnel_channel.dart';

void main() {
  group('a resolver for the server name', () {
    test('is written in the one form the engines read', () {
      expect(encryptedResolverUrl('tls://8.8.8.8'), 'tls://8.8.8.8:853');
      expect(
        encryptedResolverUrl('https://1.1.1.1'),
        'https://1.1.1.1:443/dns-query',
      );
      expect(
        encryptedResolverUrl(' https://[2606:4700:4700::1111]:8443/dns-query '),
        'https://[2606:4700:4700::1111]:8443/dns-query',
      );
    });

    test('is refused when it would need a lookup of its own', () {
      expect(encryptedResolverUrl('tls://dns.google'), isNull);
      expect(
        encryptedResolverUrl('https://cloudflare-dns.com/dns-query'),
        isNull,
      );
    });

    test('is refused when nothing could certify it or read it', () {
      expect(encryptedResolverUrl('tls://192.168.1.1'), isNull);
      expect(encryptedResolverUrl('udp://1.1.1.1'), isNull);
      expect(encryptedResolverUrl('quic://1.1.1.1'), isNull);
      expect(encryptedResolverUrl('https://1.1.1.1/resolve'), isNull);
      expect(encryptedResolverUrl('https://1.1.1.1/dns-query?dns=x'), isNull);
    });

    test('a resolver named twice is asked once', () {
      expect(
        serverResolverUrls(
          provided: ['tls://8.8.8.8', 'tls://8.8.8.8:853'],
          resolvers: ['8.8.8.8', '172.29.172.254'],
          transport: DnsTransport.tls,
        ),
        ['tls://8.8.8.8:853'],
      );
    });

    test('a resolver in the open is not asked for it', () {
      expect(
        serverResolverUrls(
          resolvers: ['1.1.1.1'],
          transport: DnsTransport.plain,
        ),
        isEmpty,
      );
    });
  });

  group('the server name before a session', () {
    late FakeTunnelChannel channel;

    setUp(() => channel = FakeTunnelChannel());
    tearDown(() => channel.dispose());

    test('is what the encrypted resolvers answered', () async {
      channel.serverAddresses = [InternetAddress('203.0.113.7')];

      for (final onDesktop in [false, true]) {
        final found = await lookupServer(
          channel,
          'vpn.example',
          const [],
          onDesktop: onDesktop,
        );

        expect(found.addresses.single.address, '203.0.113.7');
        expect(
          found.encrypted,
          !onDesktop,
          reason: 'the desktop service may have asked the network',
        );
      }
    });

    test(
      'is the answer of the network where nothing encrypted could ask',
      () async {
        final found = await lookupServer(
          channel,
          'localhost',
          const [],
          onDesktop: false,
        );

        expect(found.encrypted, isFalse);
        expect(
          found.addresses,
          everyElement(predicate<InternetAddress>((a) => a.isLoopback)),
        );
      },
    );

    test('an address is its own answer', () async {
      channel.serverAddresses = [InternetAddress('198.51.100.1')];

      final found = await lookupServer(
        channel,
        '203.0.113.7',
        const [],
        onDesktop: false,
      );

      expect(found.addresses.single.address, '203.0.113.7');
    });
  });
}
