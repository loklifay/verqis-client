import 'dart:ui' as ui;

import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/accent_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<AccentSettings> reported;
  late int committed;

  setUp(() {
    reported = <AccentSettings>[];
    committed = 0;
  });

  Future<Rect> pumpPlane(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.light),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: AccentPlane(
            accent: AccentSettings.neutral,
            onChanged: reported.add,
            onCommitted: () => committed++,
          ),
        ),
      ),
    );
    await tester.pump();
    return tester.getRect(find.byType(AccentPlane));
  }

  testWidgets('the top left corner is the fully saturated first hue', (
    tester,
  ) async {
    final plane = await pumpPlane(tester);

    await tester.tapAt(plane.topLeft + const Offset(1, 1));
    await tester.pump();

    expect(reported.single.hue, closeTo(0, 2));
    expect(reported.single.saturation, closeTo(1, 0.02));
  });

  testWidgets('the bottom edge is the neutral accent whatever the hue', (
    tester,
  ) async {
    final plane = await pumpPlane(tester);

    await tester.tapAt(Offset(plane.center.dx, plane.bottom - 1));
    await tester.pump();

    expect(reported.single.saturation, closeTo(0, 0.02));
    expect(reported.single.hue, closeTo(180, 4));
  });

  /// A blend mode that dropped the vertex colours would leave a flat rectangle.
  testWidgets('the plane paints the hues themselves', (tester) async {
    await pumpPlane(tester);

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.descendant(
        of: find.byType(AccentPlane),
        matching: find.byType(RepaintBoundary),
      ),
    );
    final image = await tester.runAsync(boundary.toImage);
    final data = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    addTearDown(() => image?.dispose());

    final width = image!.width;
    int pixelAt(int x, int y) => data!.getUint32((y * width + x) * 4);

    expect(
      pixelAt(2, 2),
      isNot(pixelAt(width ~/ 2, 2)),
      reason: 'the hue axis is flat',
    );
    expect(
      pixelAt(width ~/ 2, 2),
      isNot(pixelAt(width ~/ 2, image.height - 3)),
      reason: 'the saturation axis is flat',
    );
  });

  testWidgets('the arrow keys move the accent', (tester) async {
    await pumpPlane(tester);

    await tester.tapAt(tester.getCenter(find.byType(AccentPlane)));
    await tester.pump();
    reported.clear();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();

    // The plane is driven from outside, so both keys act on the given accent.
    expect(reported, hasLength(2));
    expect(reported.first.hue, closeTo(2, 0.001));
    expect(reported.last.saturation, closeTo(0.02, 0.001));
  });

  testWidgets('dragging keeps reporting while the pointer moves', (
    tester,
  ) async {
    final plane = await pumpPlane(tester);

    final gesture = await tester.startGesture(plane.center);
    await gesture.moveBy(const Offset(40, 0));
    await gesture.moveBy(const Offset(40, 0));
    final beforeLetGo = committed;
    await gesture.up();
    await tester.pump();

    expect(reported.length, greaterThanOrEqualTo(2));
    expect(reported.last.hue, greaterThan(reported.first.hue));
    expect(committed, beforeLetGo + 1);
  });
}
