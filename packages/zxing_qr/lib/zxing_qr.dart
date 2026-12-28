/// The QR reader of zxing-cpp over a plane of 8-bit luminance.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

/// Thrown when the native reader reports a failure rather than no code.
final class QrReadException implements Exception {
  const QrReadException();

  @override
  String toString() => 'QrReadException: the native QR reader failed';
}

/// Every code found, in no particular order, empty when there is none. Blocks
/// for up to some tens of milliseconds: call it off the UI isolate.
///
/// [rowStride] may exceed [width], as camera planes pad their rows.
List<String> readQrCodes(
  Uint8List luminance, {
  required int width,
  required int height,
  required int rowStride,
  int maxCodes = 8,
}) {
  if (width <= 0 ||
      height <= 0 ||
      rowStride < width ||
      luminance.length < (height - 1) * rowStride + width) {
    throw ArgumentError('The plane does not hold a $width x $height image');
  }

  final Pointer<Uint8> result = _read(
    luminance.address,
    width,
    height,
    rowStride,
    maxCodes.clamp(1, 255),
  );
  if (result == nullptr) throw const QrReadException();
  try {
    return _unpack(result);
  } finally {
    _free(result);
  }
}

List<String> _unpack(Pointer<Uint8> result) {
  int offset = 0;
  int next() {
    final int value = (result + offset).cast<Int32>().value;
    offset += sizeOf<Int32>();
    return value;
  }

  final int count = next();
  return [
    for (var index = 0; index < count; index++)
      () {
        final int length = next();
        final String text = utf8.decode(
          (result + offset).asTypedList(length),
          allowMalformed: true,
        );
        offset += length;
        return text;
      }(),
  ];
}

@Native<Pointer<Uint8> Function(Pointer<Uint8>, Int32, Int32, Int32, Int32)>(
  symbol: 'zxing_qr_read',
  isLeaf: true,
)
external Pointer<Uint8> _read(
  Pointer<Uint8> luminance,
  int width,
  int height,
  int rowStride,
  int maxCodes,
);

@Native<Void Function(Pointer<Uint8>)>(symbol: 'zxing_qr_free', isLeaf: true)
external void _free(Pointer<Uint8> result);
