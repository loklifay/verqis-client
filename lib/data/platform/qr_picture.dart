import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../core/logging/app_logger.dart';
import 'qr_decode.dart';

const AppLogger _logger = AppLogger('qr');

/// Plenty for a code, every pixel above it is copied into the isolate twice.
const int _longestSide = 1600;

/// Empty when the bytes hold no code or are not a picture. A screenshot of
/// several codes of a series yields them all.
Future<List<String>> readQrFromPicture(Uint8List bytes) async {
  final ({Uint8List rgba, int width, int height})? picture = await _pixelsOf(
    bytes,
  );
  if (picture == null) return const [];

  return Isolate.run(
    () => decodeQrCodes(
      LuminanceFrame.fromRgba(
        picture.rgba,
        width: picture.width,
        height: picture.height,
      ),
    ),
  );
}

/// Decoded on this isolate: the engine does it off the UI thread anyway, and
/// `dart:ui` in a spawned isolate is not relied on.
Future<({Uint8List rgba, int width, int height})?> _pixelsOf(
  Uint8List bytes,
) async {
  ui.Codec? codec;
  ui.Image? image;
  try {
    codec = await ui.instantiateImageCodecWithSize(
      await ui.ImmutableBuffer.fromUint8List(bytes),
      getTargetSize: _targetSize,
    );
    image = (await codec.getNextFrame()).image;
    final ByteData? rgba = await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    if (rgba == null) return null;
    return (
      rgba: rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes),
      width: image.width,
      height: image.height,
    );
  } on Exception catch (error, stackTrace) {
    _logger.warning('A picked picture could not be decoded', error, stackTrace);
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

ui.TargetImageSize _targetSize(int width, int height) {
  if (width <= _longestSide && height <= _longestSide) {
    return const ui.TargetImageSize();
  }
  return width >= height
      ? const ui.TargetImageSize(width: _longestSide)
      : const ui.TargetImageSize(height: _longestSide);
}
