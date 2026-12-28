import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:meta/meta.dart';

import '../icons/icon_picture.dart';

/// The longer side of a stored wallpaper. The fade and the blur hide what a
/// larger screen would gain.
const int wallpaperLongestSide = 2560;

/// The point of a wallpaper kept in sight on a screen of any shape, as shares
/// of the picture's width and height.
@immutable
final class WallpaperFocus {
  const WallpaperFocus(this.x, this.y);

  static const WallpaperFocus centre = WallpaperFocus(0.5, 0.5);

  final double x;
  final double y;

  /// The same point of the picture once it is turned a quarter clockwise.
  WallpaperFocus turnedClockwise() => WallpaperFocus(1 - y, x);

  /// The part of a [picture] a screen as wide as [aspect] times its height
  /// shows: the picture covers it, and this point holds its share of the
  /// screen as it does of the picture.
  ui.Rect windowIn(ui.Size picture, double aspect) {
    if (picture.width / picture.height > aspect) {
      final width = picture.height * aspect;
      return ui.Rect.fromLTWH(
        (picture.width - width) * x,
        0,
        width,
        picture.height,
      );
    }
    final height = picture.width / aspect;
    return ui.Rect.fromLTWH(
      0,
      (picture.height - height) * y,
      picture.width,
      height,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WallpaperFocus && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);
}

/// [source] decoded no larger than [wallpaperLongestSide], or null when no
/// picture decodes from it.
Future<ui.Image?> decodeWallpaper(Uint8List source) =>
    decodePicture(source, longestSide: wallpaperLongestSide);

/// [image] turned by [quarterTurns] clockwise, as one still PNG, so an animation
/// stops and a camera photo is not decoded at full size on every start. Null
/// when the engine encodes none.
Future<Uint8List?> wallpaperPicture(ui.Image image, {int quarterTurns = 0}) {
  final (width, height) = quarterTurns.isEven
      ? (image.width, image.height)
      : (image.height, image.width);
  final recorder = ui.PictureRecorder();
  drawTurnedImage(ui.Canvas(recorder), image, quarterTurns % 4, ui.Paint());
  return picturePng(recorder.endRecording(), width, height);
}
