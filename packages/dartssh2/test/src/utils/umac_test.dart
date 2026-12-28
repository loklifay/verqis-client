import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:dartssh2/src/utils/umac.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

/// RFC 4418 appendix, with the `'a' * 2^25` row as corrected by the RFC
/// errata, and the full 128-bit tags (the RFC prints 96 bits) as nettle's
/// `testsuite/umac-test.c` lists them.
const _vectors = [
  ('', 1, '113145FB', '6E155FAD26900BE1', '32fedb100c79ad58f07ff7643cc60465'),
  ('a', 3, '3B91D102', '44B5CB542F220104', '185e4fe905cba7bd85e4c2dc3d117d8d'),
  (
    'a',
    1 << 10,
    '599B350B',
    '26BF2F5D60118BD9',
    '7a54abe04af82d60fb298c3cbd195bcb'
  ),
  (
    'a',
    1 << 15,
    '58DCF532',
    '27F8EF643B0D118D',
    '7b136bd911e4b734286ef2be501f2c3c'
  ),
  (
    'a',
    1 << 20,
    'DB6364D1',
    'A4477E87E9F55853',
    'f8acfa3ac31cfeea047f7b115b03bef5'
  ),
  (
    'a',
    1 << 25,
    '85EE5CAE',
    'FACA46F856E9B45F',
    'a621c2457c0012e64f3fdae9e7e1870c'
  ),
  (
    'abc',
    1,
    'ABF3A3A0',
    'D4D7B9F6BD4FBFCF',
    '883c3d4b97a61976ffcf232308cba5a5'
  ),
  (
    'abc',
    500,
    'ABEB3C8B',
    'D4CF26DDEFD5C01A',
    '8824a260c53c66a36c9260a62cb83aa1'
  ),
];

void main() {
  final key = Uint8List.fromList(utf8.encode('abcdefghijklmnop'));
  final nonce = Uint8List.fromList(utf8.encode('bcdefghi'));

  group('Umac RFC 4418', () {
    for (final (text, count, tag32, tag64, tag128) in _vectors) {
      test("'$text' * $count", () {
        final message = Uint8List.fromList(utf8.encode(text * count));
        expect(
            hex.encode(Umac(key, 4).tag(message, nonce)), tag32.toLowerCase());
        expect(
            hex.encode(Umac(key, 8).tag(message, nonce)), tag64.toLowerCase());
        expect(hex.encode(Umac(key, 16).tag(message, nonce)), tag128);
        expect(
          hex.encode(Umac(key, 12).tag(message, nonce)),
          tag128.substring(0, 24),
        );
      }, timeout: const Timeout(Duration(minutes: 5)));
    }
  });

  group('SSHUmac', () {
    test('takes the sequence number as a 64-bit nonce', () {
      final packet = Uint8List.fromList(utf8.encode('packet'));
      for (final size in [8, 16]) {
        final mac = SSHUmac(size)..init(KeyParameter(key));
        mac.update(Uint8List.fromList([0, 0, 1, 2]), 0, 4);
        mac.update(packet, 0, packet.length);
        final out = Uint8List(size);
        mac.doFinal(out, 0);

        final expected = Umac(key, size).tag(
          packet,
          Uint8List.fromList([0, 0, 0, 0, 0, 0, 1, 2]),
        );
        expect(out, expected);
      }
    });

    test('starts afresh after doFinal', () {
      final mac = SSHUmac(8)..init(KeyParameter(key));
      final input = Uint8List.fromList([0, 0, 0, 7, 1, 2, 3]);
      final first = mac.process(input);
      final second = mac.process(input);
      expect(second, first);
    });
  });
}
