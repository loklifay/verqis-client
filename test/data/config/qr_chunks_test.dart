import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/data/config/qr_chunks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr/qr.dart';

Uint8List _payload(int length) =>
    Uint8List.fromList(List.generate(length, (index) => index % 251));

void main() {
  group('chunk series', () {
    test('a payload of 600 bytes fits into one chunk', () {
      expect(encodeQrChunks(_payload(600)), hasLength(1));
      expect(encodeQrChunks(_payload(601)), hasLength(2));
    });

    /// The original's 850-byte chunks make 113-module codes a camera loses.
    test('a full chunk is a code of 97 modules', () {
      final chunk = encodeQrChunks(_payload(600)).first;
      final image = QrImage(
        QrCode(
          payload: QrPayload.fromString(chunk),
          errorCorrectLevel: QrErrorCorrectLevel.low,
        ),
      );

      expect(image.moduleCount, 97);
    });

    test('a payload past 255 chunks makes them longer, not the count wrap', () {
      final payload = _payload(255 * 600 + 1);
      final chunks = encodeQrChunks(payload);
      final collector = QrChunkCollector();

      expect(chunks, hasLength(255));
      Uint8List? assembled;
      for (final chunk in chunks) {
        assembled = collector.add(chunk);
      }
      expect(assembled, payload);
    });

    test('an empty payload produces no chunks', () {
      expect(encodeQrChunks(const []), isEmpty);
    });

    test('the header is the QDataStream layout of the original', () {
      final chunk = encodeQrChunks(_payload(10)).single;
      final bytes = base64.decode(base64.normalize(chunk));
      final view = ByteData.sublistView(bytes);

      expect(view.getInt16(0), 1984);
      expect(view.getUint8(2), 1);
      expect(view.getUint8(3), 0);
      expect(view.getUint32(4), 10);
      expect(bytes.length, 18);
    });
  });

  group('collecting a series', () {
    test('assembles the payload once the last chunk arrives', () {
      final payload = _payload(1400);
      final chunks = encodeQrChunks(payload);
      final collector = QrChunkCollector();

      expect(chunks, hasLength(3));
      expect(collector.add(chunks[0]), isNull);
      expect(collector.receivedChunks, 1);
      expect(collector.totalChunks, 3);
      expect(collector.add(chunks[1]), isNull);
      expect(collector.add(chunks[2]), payload);
    });

    test('tells the chunks it holds from the ones still missing', () {
      final chunks = encodeQrChunks(_payload(1400));
      final collector = QrChunkCollector()..add(chunks[2]);

      expect(collector.holds(2), isTrue);
      expect(collector.holds(0), isFalse);
      expect(collector.holds(1), isFalse);
    });

    test('the order the codes are scanned in does not matter', () {
      final payload = _payload(1400);
      final chunks = encodeQrChunks(payload);
      final collector = QrChunkCollector();

      collector.add(chunks[2]);
      collector.add(chunks[0]);

      expect(collector.add(chunks[1]), payload);
    });

    test('a repeated chunk does not complete the series', () {
      final chunks = encodeQrChunks(_payload(1400));
      final collector = QrChunkCollector();

      collector.add(chunks[0]);
      collector.add(chunks[0]);

      expect(collector.receivedChunks, 1);
      expect(collector.add(chunks[1]), isNull);
    });

    test('a chunk of another series starts the collection over', () {
      final first = encodeQrChunks(_payload(1400));
      final second = encodeQrChunks(_payload(1000));
      final collector = QrChunkCollector();

      collector.add(first[0]);
      collector.add(second[0]);

      expect(collector.totalChunks, 2);
      expect(collector.receivedChunks, 1);
    });

    test('a code that is not a chunk leaves the collector alone', () {
      final collector = QrChunkCollector();

      expect(collector.add('vpn://AAAAJnjaq1ZKSS1OLsosKMnMz1Oy'), isNull);
      expect(collector.add('not base64 at all ~~~'), isNull);
      expect(collector.isEmpty, isTrue);
      expect(collector.totalChunks, 0);
    });

    test('reset drops a half-scanned series', () {
      final chunks = encodeQrChunks(_payload(1400));
      final collector = QrChunkCollector()..add(chunks[0]);

      collector.reset();

      expect(collector.isEmpty, isTrue);
      expect(collector.totalChunks, 0);
    });
  });

  group('codes read together', () {
    test('a whole series assembles in any order', () {
      final payload = _payload(1400);
      final chunks = encodeQrChunks(payload);

      final reading = resolveQrCodes(chunks.reversed);

      expect(reading, isA<QrAssembled>());
      expect((reading as QrAssembled).payload, payload);
    });

    test('a code that is not a chunk is taken as it is', () {
      final reading = resolveQrCodes(const ['vpn://plain', 'vpn://other']);

      expect(reading, isA<QrPlain>());
      expect((reading as QrPlain).text, 'vpn://plain');
    });

    test('a series short of a piece says how much there is', () {
      final chunks = encodeQrChunks(_payload(1400));

      final reading = resolveQrCodes([chunks[0], 'vpn://plain', chunks[2]]);

      expect(reading, isA<QrIncomplete>());
      expect((reading as QrIncomplete).received, 2);
      expect(reading.total, 3);
    });

    test('no codes amount to nothing', () {
      expect(resolveQrCodes(const []), isA<QrNone>());
    });
  });
}
