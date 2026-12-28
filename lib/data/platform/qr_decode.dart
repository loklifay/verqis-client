import 'dart:typed_data';

import 'package:zxing_qr/zxing_qr.dart';

/// [rowStride] may exceed [width]: the camera pads rows.
final class LuminanceFrame {
  const LuminanceFrame({
    required this.bytes,
    required this.width,
    required this.height,
    required this.rowStride,
  });

  /// Composited on white: the bytes are premultiplied, so a code drawn on
  /// transparency would be black on black.
  factory LuminanceFrame.fromRgba(
    Uint8List rgba, {
    required int width,
    required int height,
  }) {
    final luminance = Uint8List(width * height);
    for (
      var index = 0, pixel = 0;
      index < luminance.length;
      index++, pixel += 4
    ) {
      final int transparency = 255 - rgba[pixel + 3];
      luminance[index] =
          ((rgba[pixel] + transparency) * 77 +
              (rgba[pixel + 1] + transparency) * 150 +
              (rgba[pixel + 2] + transparency) * 29) >>
          8;
    }
    return LuminanceFrame(
      bytes: luminance,
      width: width,
      height: height,
      rowStride: width,
    );
  }

  final Uint8List bytes;
  final int width;
  final int height;
  final int rowStride;

  bool get _holdsItsPixels =>
      width > 0 &&
      height > 0 &&
      rowStride >= width &&
      bytes.length >= (height - 1) * rowStride + width;
}

/// Every non-empty code anywhere in the frame, light on dark and rotated ones
/// included. Too slow for the UI isolate.
List<String> decodeQrCodes(LuminanceFrame frame) {
  if (!frame._holdsItsPixels) return const [];
  return [
    for (final code in readQrCodes(
      frame.bytes,
      width: frame.width,
      height: frame.height,
      rowStride: frame.rowStride,
    ))
      if (code.isNotEmpty) code,
  ];
}
