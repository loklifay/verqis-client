import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/icons/icon_picture.dart';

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

void main() {
  testWidgets('a picture is let go whether the engine draws it or not', (
    tester,
  ) async {
    ui.Picture recorded() {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawRect(
        const ui.Rect.fromLTWH(0, 0, 40, 20),
        ui.Paint()..color = const ui.Color(0xFFFF0000),
      );
      return recorder.endRecording();
    }

    await tester.runAsync(() async {
      final drawn = recorded();
      final image = await _decoded((await picturePng(drawn, 40, 20))!);
      expect((image.width, image.height), (40, 20));
      expect(drawn.debugDisposed, isTrue);

      final refused = recorded();
      await expectLater(picturePng(refused, 0, 0), throwsA(anything));
      expect(refused.debugDisposed, isTrue);
    });
  });

  testWidgets('a wide picture becomes its centre square at full size', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final squared = await squareIconPicture(await _png(900, 300));
      final image = await _decoded(squared!);

      expect(image.width, iconPictureSide);
      expect(image.height, iconPictureSide);

      final pixels = (await image.toByteData())!;
      int redAt(int x) =>
          pixels.getUint8((iconPictureSide ~/ 2 * iconPictureSide + x) * 4);
      expect(
        redAt(10),
        greaterThan(200),
        reason: 'the left of the centre is red',
      );
      expect(redAt(iconPictureSide - 10), lessThan(50));
    });
  });

  testWidgets('a crop keeps its own square of the picture', (tester) async {
    await tester.runAsync(() async {
      final image = await _decoded(
        (await squareIconPicture(
          await _png(900, 300),
          crop: const IconCrop(centerX: 0.9, side: 0.5),
        ))!,
      );

      final pixels = (await image.toByteData())!;
      expect(
        pixels.getUint8((iconPictureSide ~/ 2 * iconPictureSide + 10) * 4 + 2),
        greaterThan(200),
        reason: 'the right of the picture is blue',
      );
    });
  });

  testWidgets('a turned crop reads the picture as turned', (tester) async {
    await tester.runAsync(() async {
      final image = await _decoded(
        (await squareIconPicture(
          await _png(900, 300),
          crop: const IconCrop(centerY: 0.1, side: 0.5, quarterTurns: 1),
        ))!,
      );

      final pixels = (await image.toByteData())!;
      expect(
        pixels.getUint8((iconPictureSide ~/ 2 * iconPictureSide + 10) * 4),
        greaterThan(200),
        reason: 'turned clockwise, the red left is on top',
      );
    });
  });

  test('a turn keeps the frame on the same part of the picture', () {
    const crop = IconCrop(centerX: 0.2, centerY: 0.3, side: 0.4);

    expect(
      crop.turnedClockwise(),
      const IconCrop(centerX: 0.7, centerY: 0.2, side: 0.4, quarterTurns: 1),
    );
    final round = crop
        .turnedClockwise()
        .turnedClockwise()
        .turnedClockwise()
        .turnedClockwise();
    expect(round.centerX, closeTo(crop.centerX, 1e-9));
    expect(round.centerY, closeTo(crop.centerY, 1e-9));
    expect(round.quarterTurns, 0);
  });

  test('a crop past the edge is moved and sized back inside', () {
    final inside = const IconCrop(
      centerX: 1,
      centerY: 0,
      side: 2,
    ).within(const ui.Size(900, 300));

    expect(inside.side, 1);
    expect(
      inside.rectIn(const ui.Size(900, 300)),
      const ui.Rect.fromLTWH(600, 0, 300, 300),
    );
  });

  testWidgets('a small picture is drawn up to the stored size', (tester) async {
    await tester.runAsync(() async {
      final image = await _decoded(
        (await squareIconPicture(await _png(32, 32)))!,
      );

      expect(image.width, iconPictureSide);
    });
  });

  testWidgets('bytes that are not a picture give nothing', (tester) async {
    await tester.runAsync(() async {
      expect(
        await squareIconPicture(Uint8List.fromList('not a picture'.codeUnits)),
        isNull,
      );
    });
  });
}
