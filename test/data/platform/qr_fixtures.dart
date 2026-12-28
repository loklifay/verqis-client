import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:qr/qr.dart';

/// A gallery PNG with the code in a corner, drawn by `qr` rather than the
/// decoder's own library so a round trip cannot agree with itself on a misread.
Future<Uint8List> qrPng(String text, {int scale = 6, int? canvasSide}) async {
  final image = QrImage(
    QrCode(
      payload: QrPayload.fromString(text),
      errorCorrectLevel: QrErrorCorrectLevel.low,
    ),
  );
  const int quietZone = 4;
  final int codeSide = (image.moduleCount + quietZone * 2) * scale;
  final int side = canvasSide ?? codeSide + codeSide ~/ 2;
  final rgba = Uint8List(side * side * 4)..fillRange(0, side * side * 4, 0xFF);

  for (var row = 0; row < image.moduleCount; row++) {
    for (var column = 0; column < image.moduleCount; column++) {
      if (!image.isDark(row, column)) continue;
      for (
        var y = (quietZone + row) * scale;
        y < (quietZone + row + 1) * scale;
        y++
      ) {
        for (
          var x = (quietZone + column) * scale;
          x < (quietZone + column + 1) * scale;
          x++
        ) {
          final int pixel = (y * side + x) * 4;
          rgba
            ..[pixel] = 0
            ..[pixel + 1] = 0
            ..[pixel + 2] = 0;
        }
      }
    }
  }

  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    side,
    side,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  final ui.Image picture = await completer.future;
  final ByteData? png = await picture.toByteData(
    format: ui.ImageByteFormat.png,
  );
  picture.dispose();
  if (png == null) fail('The engine encoded no PNG.');
  return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
}
