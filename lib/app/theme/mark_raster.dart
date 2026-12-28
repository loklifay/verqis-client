import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import '../../data/icons/icon_picture.dart';
import 'app_icon.dart';
import 'gradient_field.dart';

const String _silhouette = 'assets/brand/mark.webp';
const String _artwork = 'assets/brand/glyph.webp';

/// For the Windows `.ico` and Android pinned shortcuts, from the same assets
/// the screen draws.
Future<ui.Image> decodeMark(AssetBundle bundle, {required bool artwork}) async {
  final bytes = await bundle.load(artwork ? _artwork : _silhouette);
  final codec = await ui.instantiateImageCodec(bytes.buffer.asUint8List());
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

/// Uses a layer, or the blend would read against what the surface held.
void paintMark(
  Canvas canvas,
  Rect rect,
  ui.Image source, {
  ui.Image? field,
  Color? ink,
}) {
  canvas.saveLayer(rect, Paint());
  canvas.drawImageRect(
    source,
    Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
    rect,
    Paint()
      ..filterQuality = FilterQuality.high
      ..colorFilter = ink == null
          ? null
          : ColorFilter.mode(ink, BlendMode.srcIn),
  );
  if (field != null) {
    canvas.drawRect(
      rect,
      Paint()
        ..shader = artworkShader(field, rect)
        ..blendMode = BlendMode.srcIn,
    );
  }
  canvas.restore();
}

/// Over the artwork square without padding, as the icon generator does.
ui.ImageShader artworkShader(ui.Image field, Rect bounds) {
  final edge = bounds.shortestSide * brandMarkArtworkShare;
  final left = bounds.left + (bounds.width - edge) / 2;
  final top = bounds.top + (bounds.height - edge) / 2;
  final scale = edge / gradientFieldEdge;

  return ui.ImageShader(
    field,
    TileMode.clamp,
    TileMode.clamp,
    (Matrix4.identity()
          ..setEntry(0, 0, scale)
          ..setEntry(1, 1, scale)
          ..setEntry(0, 3, left)
          ..setEntry(1, 3, top))
        .storage,
    filterQuality: FilterQuality.medium,
  );
}

Future<Uint8List> encodeFrame(ui.Picture picture, int edge) async =>
    (await picturePng(picture, edge, edge))!;
