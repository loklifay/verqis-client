import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/ip/host_literal.dart';

void main() {
  group('a host before a port', () {
    test('an IPv6 literal gets brackets', () {
      expect(bracketedHost('2001:db8::1'), '[2001:db8::1]');
    });

    test('a name and an IPv4 address stay as they are', () {
      for (final host in ['vpn.example.com', '203.0.113.10']) {
        expect(bracketedHost(host), host);
      }
    });
  });
}
