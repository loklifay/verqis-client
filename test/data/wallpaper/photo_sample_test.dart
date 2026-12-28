import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/wallpaper/photo_sample.dart';
import 'package:verqis_client/data/wallpaper/wallpaper_picture.dart';

/// A [width]×[height] picture, red on the left half and blue on the right.
Future<ui.Image> _halves(int width, int height) async {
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
  return recorder.endRecording().toImage(width, height);
}

void main() {
  group('averageColor', () {
    test('is the mean of the pixels', () {
      final pixels = Uint8List.fromList([255, 0, 0, 255, 0, 0, 255, 255]);

      expect(averageColor(pixels), const ui.Color.fromARGB(255, 128, 0, 128));
    });

    test('counts a pixel by how opaque it is', () {
      final pixels = Uint8List.fromList([255, 0, 0, 255, 0, 0, 255, 0]);

      expect(averageColor(pixels), const ui.Color(0xFFFF0000));
    });

    test('is null when nothing shows', () {
      expect(averageColor(Uint8List(8)), isNull);
      expect(averageColor(Uint8List(0)), isNull);
    });
  });

  group('samplePhoto', () {
    testWidgets('reads the colour under the point', (tester) async {
      await tester.runAsync(() async {
        final image = await _halves(200, 100);

        expect(
          await samplePhoto(image, const WallpaperFocus(0.1, 0.5)),
          const ui.Color(0xFFFF0000),
        );
        expect(
          await samplePhoto(image, const WallpaperFocus(0.9, 0.5)),
          const ui.Color(0xFF0000FF),
        );
        image.dispose();
      });
    });

    testWidgets('follows the picture turned a quarter clockwise', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final image = await _halves(200, 100);

        // Turned clockwise the red left half is the top, the blue the bottom.
        expect(
          await samplePhoto(
            image,
            const WallpaperFocus(0.5, 0.1),
            quarterTurns: 1,
          ),
          const ui.Color(0xFFFF0000),
        );
        expect(
          await samplePhoto(
            image,
            const WallpaperFocus(0.5, 0.9),
            quarterTurns: 1,
          ),
          const ui.Color(0xFF0000FF),
        );
        image.dispose();
      });
    });

    testWidgets('keeps the window inside the picture at its edges', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final image = await _halves(40, 20);

        expect(
          await samplePhoto(image, const WallpaperFocus(0, 0)),
          const ui.Color(0xFFFF0000),
        );
        expect(
          await samplePhoto(image, const WallpaperFocus(1, 1)),
          const ui.Color(0xFF0000FF),
        );
        image.dispose();
      });
    });

    testWidgets('averages a window that straddles two colours', (tester) async {
      await tester.runAsync(() async {
        final image = await _halves(2000, 1000);

        final mixed = await samplePhoto(image, const WallpaperFocus(0.5, 0.5));

        expect(mixed, isNotNull);
        expect(mixed!.r, closeTo(0.5, 0.1));
        expect(mixed.b, closeTo(0.5, 0.1));
        image.dispose();
      });
    });
  });
}
