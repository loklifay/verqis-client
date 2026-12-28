import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/ip/local_networks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a local address', () {
    test('is the device or the local network and nothing else', () {
      for (final local in [
        '127.0.0.1',
        '192.168.1.20',
        '10.0.0.5',
        'fd00::2',
      ]) {
        expect(isLocalAddress(InternetAddress(local)), isTrue, reason: local);
      }
      for (final public in ['203.0.113.9', '100.64.0.1', '2001:db8::1']) {
        expect(
          isLocalAddress(InternetAddress(public)),
          isFalse,
          reason: public,
        );
      }
    });
  });

  group('the list the service lets past the kill switch', () {
    const shared =
        '../verqis-service/internal/route/testdata/local_networks.json';
    final noService = File(shared).existsSync()
        ? false
        : 'no service beside this repository';

    test('is this one', () {
      if (jsonDecode(File(shared).readAsStringSync()) case {
        'prefixes': final List<Object?> prefixes,
        'addresses': final Map<String, Object?> addresses,
      }) {
        expect(localNetworkPrefixes, prefixes);
        for (final MapEntry(:key, :value) in addresses.entries) {
          expect(isLocalAddress(InternetAddress(key)), value, reason: key);
        }
      } else {
        fail('$shared is not a list of prefixes and addresses');
      }
    }, skip: noService);
  });
}
