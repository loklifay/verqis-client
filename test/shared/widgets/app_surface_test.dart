import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/domain/settings/glass_look.dart';
import 'package:verqis_client/shared/widgets/app_surface.dart';

const Color _behind = Color(0xFFFF0000);
const Key _pane = Key('pane');

void main() {
  Future<void> pumpPane(
    WidgetTester tester, {
    GlassLook? glass,
    bool floating = false,
    bool blurs = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          palette: AppColors.oled,
          glass: glass,
          blurs: blurs,
        ),
        home: Center(
          child: RepaintBoundary(
            key: _pane,
            child: ColoredBox(
              color: _behind,
              child: SizedBox(
                width: 100,
                height: 60,
                child: AppSurface(
                  floating: floating,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // A new theme is animated in.
    await tester.pumpAndSettle();
  }

  Future<Color> centreOf(WidgetTester tester) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_pane),
    );
    final image = await tester.runAsync(boundary.toImage);
    addTearDown(() => image?.dispose());
    final data = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final bytes = data!.buffer.asUint8List();
    final at = ((30 * 100) + 50) * 4;
    return Color.fromARGB(255, bytes[at], bytes[at + 1], bytes[at + 2]);
  }

  testWidgets('a solid surface hides what lies behind it', (tester) async {
    await pumpPane(tester);

    expect(await centreOf(tester), AppColors.oled.surface);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('a glass surface lets what lies behind it through', (
    tester,
  ) async {
    await pumpPane(tester, glass: const GlassLook());

    final centre = await centreOf(tester);
    expect(centre.r, greaterThan(0.5));
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('only a floating pane blurs, and not where blur is off', (
    tester,
  ) async {
    await pumpPane(tester, glass: const GlassLook(), floating: true);
    expect(find.byType(BackdropFilter), findsOneWidget);

    await pumpPane(
      tester,
      glass: const GlassLook(),
      floating: true,
      blurs: false,
    );
    expect(find.byType(BackdropFilter), findsNothing);
    expect(await centreOf(tester), isNot(_behind));
  });

  testWidgets('reduced motion stops the blur as a television does', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await pumpPane(tester, glass: const GlassLook(), floating: true);

    expect(find.byType(BackdropFilter), findsNothing);
  });

  Future<int Function(int x, int y)> pumpTall(
    WidgetTester tester,
    GlassLook glass,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.oled, glass: glass),
        home: const Center(
          child: RepaintBoundary(
            key: _pane,
            child: ColoredBox(
              color: Color(0xFF000000),
              child: SizedBox(
                width: 100,
                height: 400,
                child: AppSurface(child: SizedBox.expand()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_pane),
    );
    final image = await tester.runAsync(boundary.toImage);
    addTearDown(() => image?.dispose());
    final data = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final bytes = data!.buffer.asUint8List();
    return (int x, int y) => bytes[(y * 100 + x) * 4];
  }

  testWidgets('a tall glass pane keeps its rim down the sides', (tester) async {
    final redAt = await pumpTall(tester, const GlassLook());

    expect(redAt(0, 200), greaterThan(redAt(6, 200) + 8));
    expect(redAt(50, 399), greaterThan(redAt(50, 393) + 8));
  });

  testWidgets('a pane whose part has no edge draws no rim', (tester) async {
    final redAt = await pumpTall(
      tester,
      const GlassLook(edges: {GlassPart.homeList}),
    );

    expect(redAt(0, 200), redAt(6, 200));
    expect(redAt(0, 0), lessThanOrEqualTo(redAt(6, 6)));
  });
}
