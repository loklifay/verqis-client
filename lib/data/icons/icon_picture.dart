import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:meta/meta.dart';

/// Pixels across a stored icon: three times the largest size it is drawn at.
const int iconPictureSide = 256;

/// A square of a picture turned by [quarterTurns] clockwise, in fractions of
/// the turned picture so it holds at any decoded size: the centre of the width
/// and of the height, and the side of the shorter side.
@immutable
final class IconCrop {
  const IconCrop({
    this.centerX = 0.5,
    this.centerY = 0.5,
    this.side = 1,
    this.quarterTurns = 0,
  });

  static const IconCrop whole = IconCrop();

  static const double minimumSide = 0.1;

  final double centerX;
  final double centerY;
  final double side;
  final int quarterTurns;

  ui.Size turned(ui.Size source) =>
      quarterTurns.isOdd ? ui.Size(source.height, source.width) : source;

  /// The same square on the picture turned once more, so it frames the same
  /// part of it.
  IconCrop turnedClockwise() => IconCrop(
    centerX: 1 - centerY,
    centerY: centerX,
    side: side,
    quarterTurns: (quarterTurns + 1) % 4,
  );

  /// The same square moved and sized to lie inside a turned picture of [size].
  IconCrop within(ui.Size size) {
    final shortest = math.min(size.width, size.height);
    final clampedSide = side.clamp(minimumSide, 1.0);
    final half = clampedSide * shortest / 2;
    return IconCrop(
      centerX:
          (centerX * size.width).clamp(half, size.width - half) / size.width,
      centerY:
          (centerY * size.height).clamp(half, size.height - half) / size.height,
      side: clampedSide,
      quarterTurns: quarterTurns,
    );
  }

  /// The square in a turned picture of [size].
  ui.Rect rectIn(ui.Size size) {
    final inside = within(size);
    final pixels = inside.side * math.min(size.width, size.height);
    return ui.Rect.fromCenter(
      center: ui.Offset(
        inside.centerX * size.width,
        inside.centerY * size.height,
      ),
      width: pixels,
      height: pixels,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is IconCrop &&
      other.centerX == centerX &&
      other.centerY == centerY &&
      other.side == side &&
      other.quarterTurns == quarterTurns;

  @override
  int get hashCode => Object.hash(centerX, centerY, side, quarterTurns);
}

/// Paints [image] turned by [quarterTurns] clockwise with its corner at the
/// origin, in its own pixels.
void drawTurnedImage(
  ui.Canvas canvas,
  ui.Image image,
  int quarterTurns,
  ui.Paint paint,
) {
  final width = image.width.toDouble();
  final height = image.height.toDouble();
  final turned = quarterTurns.isOdd
      ? ui.Size(height, width)
      : ui.Size(width, height);
  canvas
    ..save()
    ..translate(turned.width / 2, turned.height / 2)
    ..rotate(quarterTurns * math.pi / 2)
    ..translate(-width / 2, -height / 2)
    ..drawImage(image, ui.Offset.zero, paint)
    ..restore();
}

/// [source] decoded with its longer side at most [longestSide], or null when no
/// picture decodes from it.
Future<ui.Image?> decodePicture(Uint8List source, {required int longestSide}) =>
    _decode(source, (width, height) {
      final longest = math.max(width, height);
      return longest <= longestSide ? 1 : longestSide / longest;
    });

/// The [crop] of [source], [side] pixels across, as PNG, or null when no picture
/// decodes from it. A large photo is decoded only as large as the crop needs.
Future<Uint8List?> squareIconPicture(
  Uint8List source, {
  IconCrop crop = IconCrop.whole,
  int side = iconPictureSide,
}) async {
  final image = await _decode(source, (width, height) {
    final cropped =
        crop.within(ui.Size(width, height)).side * math.min(width, height);
    return cropped <= side ? 1 : side / cropped;
  });
  if (image == null) return null;

  final square = crop.rectIn(
    crop.turned(ui.Size(image.width.toDouble(), image.height.toDouble())),
  );
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..scale(side / square.width)
    ..translate(-square.left, -square.top);
  drawTurnedImage(
    canvas,
    image,
    crop.quarterTurns,
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  try {
    return await picturePng(recorder.endRecording(), side, side);
  } finally {
    image.dispose();
  }
}

/// [picture] drawn [width] by [height] as PNG, null when the engine encodes
/// none. Disposes of [picture].
Future<Uint8List?> picturePng(ui.Picture picture, int width, int height) async {
  final ui.Image image;
  try {
    image = await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    return png?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

Future<ui.Image?> _decode(
  Uint8List source,
  double Function(double width, double height) scaleOf,
) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(source);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) {
        final scale = scaleOf(width.toDouble(), height.toDouble());
        if (scale >= 1) return ui.TargetImageSize(width: width);
        return ui.TargetImageSize(
          width: (width * scale).ceil(),
          height: (height * scale).ceil(),
        );
      },
    );
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    return image;
  } on Exception {
    return null;
  }
}
