import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../icons/icon_picture.dart';
import 'wallpaper_picture.dart';

/// The longer side a photo is decoded at to pick a colour from it: more
/// pixels would not change an average over a window.
const int _decodedLongestSide = 1024;

/// The window averaged is this share of the shorter side across.
const double _windowShare = 0.03;
const int _windowLeast = 3;
const int _windowMost = 33;

/// [source] decoded for sampling, or null when no picture decodes from it.
Future<ui.Image?> decodePhoto(Uint8List source) =>
    decodePicture(source, longestSide: _decodedLongestSide);

/// The mean colour of a small window around [point] of [image] once turned by
/// [quarterTurns], or null when the engine gives no pixels. Only the window is
/// drawn and read, never the whole picture.
Future<ui.Color?> samplePhoto(
  ui.Image image,
  WallpaperFocus point, {
  int quarterTurns = 0,
}) async {
  final turned = quarterTurns.isOdd
      ? ui.Size(image.height.toDouble(), image.width.toDouble())
      : ui.Size(image.width.toDouble(), image.height.toDouble());
  final side = (math.min(turned.width, turned.height) * _windowShare)
      .round()
      .clamp(_windowLeast, _windowMost);
  final width = math.min(side, turned.width.floor());
  final height = math.min(side, turned.height.floor());
  final left = (point.x * turned.width - width / 2).clamp(
    0.0,
    turned.width - width,
  );
  final top = (point.y * turned.height - height / 2).clamp(
    0.0,
    turned.height - height,
  );

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..translate(-left, -top);
  drawTurnedImage(canvas, image, quarterTurns % 4, ui.Paint());
  final picture = recorder.endRecording();
  final ui.Image window;
  try {
    window = await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
  try {
    final pixels = await window.toByteData(format: ui.ImageByteFormat.rawRgba);
    return pixels == null ? null : averageColor(pixels.buffer.asUint8List());
  } finally {
    window.dispose();
  }
}

/// The mean of straight RGBA [pixels], each counted by how opaque it is, and
/// null when none is visible.
ui.Color? averageColor(Uint8List pixels) {
  var red = 0;
  var green = 0;
  var blue = 0;
  var weight = 0;
  for (var at = 0; at + 3 < pixels.length; at += 4) {
    final alpha = pixels[at + 3];
    red += pixels[at] * alpha;
    green += pixels[at + 1] * alpha;
    blue += pixels[at + 2] * alpha;
    weight += alpha;
  }
  if (weight == 0) return null;
  return ui.Color.fromARGB(
    255,
    (red / weight).round(),
    (green / weight).round(),
    (blue / weight).round(),
  );
}
