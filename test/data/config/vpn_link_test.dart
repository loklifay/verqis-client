import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:verqis_client/data/config/qt_compression.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('qCompress', () {
    test('writes the uncompressed size as a big-endian header', () {
      final payload = utf8.encode('{"description":"Test server"}');
      final compressed = qCompress(payload);

      expect(ByteData.sublistView(compressed).getUint32(0), payload.length);
      expect(qUncompress(compressed), payload);
    });

    test('rejects bytes that are not a qCompress payload', () {
      expect(qUncompress(utf8.encode('plain text, never compressed')), isNull);
      expect(qUncompress(const [1, 2, 3]), isNull);
    });
  });

  group('vpn:// links', () {
    test('round-trips a config', () {
      final payload = utf8.encode('{"containers":[],"description":"Test"}');
      final link = encodeVpnLink(payload);

      expect(link, startsWith('vpn://'));
      expect(link, isNot(contains('=')));
      expect(decodeVpnLink(link), payload);
    });

    test('reads a subscription key whose header is a marker, not a size', () {
      final payload = utf8.encode('{"api_key":"subscription"}');
      final link =
          'vpn://${base64Url.encode([0, 0, 0, 0xff, ...ZLibCodec(level: 6).encode(payload)])}';

      expect(decodeVpnLink(link), payload);
    });

    test('reads a link that was never compressed', () {
      final payload = utf8.encode('{"containers":[]}');
      final link = 'vpn://${base64Url.encode(payload).replaceAll('=', '')}';

      expect(decodeVpnLink(link), payload);
    });

    test('accepts plain base64 with padding as well as base64url', () {
      final payload = utf8.encode('{"containers":[],"description":"Test"}');
      final body = base64.encode(qCompress(payload));

      expect(decodeVpnLink('vpn://$body'), payload);
    });

    test('accepts a bare payload without the scheme', () {
      final payload = utf8.encode('{"containers":[]}');
      final link = encodeVpnLink(payload).replaceFirst('vpn://', '');

      expect(decodeVpnLink(link), payload);
    });

    test('reads the same body under verqis://', () {
      final payload = utf8.encode('{"containers":[],"description":"Test"}');
      final link = encodeVpnLink(payload).replaceFirst('vpn://', 'verqis://');

      expect(decodeVpnLink(link), payload);
    });

    test('refuses a body that is not base64 at all', () {
      expect(decodeVpnLink('vpn://not base64 ~~~'), isNull);
      expect(decodeVpnLink('vpn://'), isNull);
    });
  });
}
