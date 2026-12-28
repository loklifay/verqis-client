import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/ip/ssh_address.dart';

void main() {
  group('an SSH address as typed', () {
    test('an IPv6 literal in brackets loses them', () {
      expect(parseSshAddress(' [2001:db8::1] '), (
        host: '2001:db8::1',
        port: null,
      ));
    });

    test('a port after the brackets is taken apart', () {
      expect(parseSshAddress('[2001:db8::1]:2222'), (
        host: '2001:db8::1',
        port: 2222,
      ));
    });

    test('a bare literal, a name and an IPv4 address stay as typed', () {
      for (final typed in ['2001:db8::1', 'vpn.example.com', '203.0.113.10']) {
        expect(parseSshAddress(typed), (host: typed, port: null));
      }
    });

    test('what is not a bracketed address with a port is left alone', () {
      for (final typed in ['[2001:db8::1]x', '[2001:db8::1]:0', '[]', '[::1']) {
        expect(parseSshAddress(typed), (host: typed, port: null));
      }
    });
  });
}
