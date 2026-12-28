import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/qt_compression.dart';

Uint8List _headed(int claimed, List<int> deflated) {
  final header = ByteData(4)..setUint32(0, claimed);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...deflated]);
}

void main() {
  group('qUncompress bounds', () {
    test('a header claiming more than the limit is not inflated', () {
      final small = qCompress(const [0x78]);
      final claimed = _headed(1 << 30, small.sublist(4));

      expect(qUncompress(claimed), isNull);
    });

    test('a header is a size hint, as the Amnezia app writes 0xff', () {
      final document = Uint8List(1 << 10);

      expect(
        qUncompress(_headed(0xff, ZLibCodec(level: 6).encode(document))),
        document,
      );
    });

    test('a view into a larger buffer is read within its own bounds', () {
      final packed = qCompress(const [1, 2, 3]);
      final buffer = Uint8List.fromList([9, 9, 9, ...packed, 9, 9]);

      expect(qUncompress(Uint8List.sublistView(buffer, 3, 3 + packed.length)), [
        1,
        2,
        3,
      ]);
    });

    test('a stream that inflates past the limit is refused', () {
      final large = Uint8List(64 << 10);

      expect(qUncompress(qCompress(large), limit: 1 << 10), isNull);
      expect(qUncompress(qCompress(large)), large);
    });
  });
}
