import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/wallpaper/wallpaper_picture.dart';

/// A [width]×[height] PNG, red on the left half and blue on the right.
Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawRect(
      ui.Rect.fromLTWH(0, 0, width / 2, height.toDouble()),
      ui.Paint()..color = const ui.Color(0xFFFF0000),
    )
    ..drawRect(
      ui.Rect.fromLTWH(width / 2, 0, width / 2, height.toDouble()),
      ui.Paint()..color = const ui.Color(0xFF0000FF),
    );
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Future<ui.Image> _decoded(Uint8List png) async =>
    (await (await ui.instantiateImageCodec(png)).getNextFrame()).image;

Future<Uint8List?> _kept(Uint8List source, {int quarterTurns = 0}) async =>
    wallpaperPicture(
      (await decodeWallpaper(source))!,
      quarterTurns: quarterTurns,
    );

void main() {
  testWidgets('a large picture is kept at the longest side, in proportion', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final stored = await _kept(await _png(4000, 1000));
      final image = await _decoded(stored!);

      expect(image.width, wallpaperLongestSide);
      expect(image.height, wallpaperLongestSide ~/ 4);
    });
  });

  testWidgets('a small picture is kept at its own size', (tester) async {
    await tester.runAsync(() async {
      final stored = await _kept(await _png(300, 200));
      final image = await _decoded(stored!);

      expect((image.width, image.height), (300, 200));
    });
  });

  testWidgets('a picture turned a quarter clockwise has its left on top', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final stored = await _kept(await _png(300, 200), quarterTurns: 1);
      final image = await _decoded(stored!);
      final pixels = (await image.toByteData())!;
      int redAt(int x, int y) => pixels.getUint8((y * image.width + x) * 4);

      expect((image.width, image.height), (200, 300));
      expect(redAt(100, 10), greaterThan(200), reason: 'the top is not red');
      expect(redAt(100, 290), lessThan(50));
    });
  });

  test('the focus follows the picture as it turns', () {
    const focus = WallpaperFocus(0.25, 0.125);

    expect(focus.turnedClockwise(), const WallpaperFocus(0.875, 0.25));
    expect(
      focus
          .turnedClockwise()
          .turnedClockwise()
          .turnedClockwise()
          .turnedClockwise(),
      focus,
    );
  });

  test(
    'a screen narrower than the picture keeps its width around the focus',
    () {
      const picture = ui.Size(400, 200);

      expect(
        const WallpaperFocus(0, 0.5).windowIn(picture, 9 / 20),
        const ui.Rect.fromLTWH(0, 0, 90, 200),
      );
      expect(
        const WallpaperFocus(1, 0.5).windowIn(picture, 9 / 20),
        const ui.Rect.fromLTWH(310, 0, 90, 200),
      );
      expect(
        const WallpaperFocus(0.5, 0.5).windowIn(picture, 9 / 20).center.dx,
        200,
      );
    },
  );

  test('a screen wider than the picture keeps its height around the focus', () {
    const picture = ui.Size(200, 400);

    expect(
      const WallpaperFocus(0.5, 0.25).windowIn(picture, 2),
      const ui.Rect.fromLTWH(0, 75, 200, 100),
    );
  });
}
