import 'dart:math' as math;
import 'dart:typed_data';

import 'package:verqis_client/data/config/qr_chunks.dart';
import 'package:verqis_client/data/platform/qr_decode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr/qr.dart';

/// The code as a camera hands it over, drawn by `qr` rather than the decoder's
/// own library so a round trip cannot agree with itself on a misread.
LuminanceFrame _frame(
  String text, {
  int scale = 4,
  int quietZone = 4,
  int rowPadding = 13,
}) {
  final image = QrImage(
    QrCode(
      payload: QrPayload.fromString(text),
      errorCorrectLevel: QrErrorCorrectLevel.low,
    ),
  );
  final int side = (image.moduleCount + quietZone * 2) * scale;
  final int width = side * 16 ~/ 9;
  final int rowStride = width + rowPadding;
  final bytes = Uint8List(rowStride * side)
    ..fillRange(0, rowStride * side, 0xFF);
  final int left = (width - side) ~/ 2;

  for (var row = 0; row < image.moduleCount; row++) {
    for (var column = 0; column < image.moduleCount; column++) {
      if (!image.isDark(row, column)) continue;
      final int start = left + (quietZone + column) * scale;
      for (
        var y = (quietZone + row) * scale;
        y < (quietZone + row + 1) * scale;
        y++
      ) {
        bytes.fillRange(
          y * rowStride + start,
          y * rowStride + start + scale,
          0,
        );
      }
    }
  }

  return LuminanceFrame(
    bytes: bytes,
    width: width,
    height: side,
    rowStride: rowStride,
  );
}

/// The code in a corner, light on dark, as in a picture nobody aimed.
LuminanceFrame _picture(String text, {bool inverted = false}) {
  final frame = _frame(text);
  final bytes = Uint8List(frame.bytes.length);
  final int shift = frame.width ~/ 4;
  for (var y = 0; y < frame.height; y++) {
    for (var x = 0; x < frame.width; x++) {
      final int source = y * frame.rowStride + x;
      final int target = y * frame.rowStride + (x + shift) % frame.width;
      bytes[target] = inverted
          ? 255 - frame.bytes[source]
          : frame.bytes[source];
    }
  }
  return LuminanceFrame(
    bytes: bytes,
    width: frame.width,
    height: frame.height,
    rowStride: frame.rowStride,
  );
}

/// A 1080p frame of a screen held close: the code fills most of the height,
/// tilted, turned and bent by the barrel of a phone lens, then blurred. The
/// single perspective transform of a Java-style ZXing loses a dense code here.
LuminanceFrame _photographed(String text, {double barrel = 0.06}) {
  final image = QrImage(
    QrCode(
      payload: QrPayload.fromString(text),
      errorCorrectLevel: QrErrorCorrectLevel.low,
    ),
  );
  const int width = 1920;
  const int height = 1080;
  const double tilt = 0.08;
  const double turn = 0.05;
  final int cells = image.moduleCount + 8;
  final double side = height * 0.8;
  final sharp = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      var u = (x - width / 2) / (height / 2);
      var v = (y - height / 2) / (height / 2);
      final double bend = 1 + barrel * (u * u + v * v);
      final double depth = 1 + tilt * u * bend;
      u = u * bend / depth;
      v = v * bend / depth;
      final double turnedU = u * math.cos(turn) - v * math.sin(turn);
      final double turnedV = u * math.sin(turn) + v * math.cos(turn);
      final int column = (turnedU * height / 2 / side * cells + cells / 2 - 4)
          .floor();
      final int row = (turnedV * height / 2 / side * cells + cells / 2 - 4)
          .floor();
      final bool dark =
          row >= 0 &&
          column >= 0 &&
          row < image.moduleCount &&
          column < image.moduleCount &&
          image.isDark(row, column);
      sharp[y * width + x] = dark ? 40 : 215;
    }
  }

  final blurred = Uint8List(width * height);
  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      var sum = 0;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          sum += sharp[(y + dy) * width + x + dx];
        }
      }
      blurred[y * width + x] = sum ~/ 9;
    }
  }
  return LuminanceFrame(
    bytes: blurred,
    width: width,
    height: height,
    rowStride: width,
  );
}

Uint8List _payload(int length) =>
    Uint8List.fromList(List.generate(length, (index) => index % 251));

/// The longest chunk the original cuts: 850 bytes and a header, base64url.
final String _originalChunk = List.generate(
  1144,
  (index) =>
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_'[index %
          64],
).join();

void main() {
  group('frame decoding', () {
    test('a code in the middle of a frame is read', () {
      expect(decodeQrCodes(_frame('vpn://Zm9vYmFy')), ['vpn://Zm9vYmFy']);
    });

    test('row padding is not read as pixels', () {
      expect(decodeQrCodes(_frame('padded', rowPadding: 0)), ['padded']);
      expect(decodeQrCodes(_frame('padded', rowPadding: 37)), ['padded']);
    });

    test('a dense chunk of the original is read through a phone lens', () {
      expect(decodeQrCodes(_photographed(_originalChunk)), [_originalChunk]);
    });

    test('a frame with nothing on it holds no code', () {
      final blank = LuminanceFrame(
        bytes: Uint8List(320 * 240)..fillRange(0, 320 * 240, 0xFF),
        width: 320,
        height: 240,
        rowStride: 320,
      );
      expect(decodeQrCodes(blank), isEmpty);
    });

    test('a frame shorter than its own geometry holds no code', () {
      final truncated = LuminanceFrame(
        bytes: Uint8List(1024),
        width: 320,
        height: 240,
        rowStride: 320,
      );
      expect(decodeQrCodes(truncated), isEmpty);
    });
  });

  group('picture decoding', () {
    test('a code away from the middle is read', () {
      expect(decodeQrCodes(_picture('off to the side')), ['off to the side']);
    });

    test('a code drawn light on dark is read', () {
      expect(decodeQrCodes(_picture('dark theme', inverted: true)), [
        'dark theme',
      ]);
    });
  });

  group('a series read off frames', () {
    test('assembles into the payload it was cut from', () {
      final payload = _payload(1400);
      final codes = encodeQrChunks(payload);
      expect(codes, hasLength(3));

      final collector = QrChunkCollector();
      Uint8List? assembled;
      for (final code in codes) {
        final List<String> read = decodeQrCodes(_frame(code));
        expect(read, [code]);
        assembled = collector.add(read.single);
      }

      expect(assembled, payload);
    });
  });
}
