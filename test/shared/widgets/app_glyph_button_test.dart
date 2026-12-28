import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<String>> pumpButton(
    WidgetTester tester, {
    Brightness brightness = Brightness.dark,
    bool enabled = true,
  }) async {
    final pressed = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          palette: brightness == Brightness.dark
              ? AppColors.dark
              : AppColors.light,
        ),
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => AppGlyphButton(
                icon: AppIcons.delete,
                color: context.colors.textMuted,
                onPressed: enabled ? () => pressed.add('delete') : null,
                tooltip: 'Delete',
              ),
            ),
          ),
        ),
      ),
    );
    return pressed;
  }

  Icon glyph(WidgetTester tester) => tester.widget<Icon>(find.byType(Icon));

  Future<TestGesture> hover(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(AppGlyphButton)));
    await tester.pumpAndSettle();
    return mouse;
  }

  testWidgets('a press runs the action', (tester) async {
    final pressed = await pumpButton(tester);

    await tester.tap(find.byTooltip('Delete'));

    expect(pressed, ['delete']);
  });

  for (final brightness in Brightness.values) {
    testWidgets('hover lights the glyph on a ${brightness.name} theme', (
      tester,
    ) async {
      await pumpButton(tester, brightness: brightness);
      final resting = glyph(tester);
      expect(resting.shadows, isEmpty);

      await hover(tester);

      final lit = glyph(tester);
      expect(lit.shadows, isNotEmpty);
      final page = brightness == Brightness.dark ? Colors.black : Colors.white;
      double contrast(Color? color) =>
          ((color ?? page).computeLuminance() - page.computeLuminance()).abs();
      expect(contrast(lit.color), greaterThan(contrast(resting.color)));
    });
  }

  testWidgets('hover lays no disc under the glyph', (tester) async {
    await pumpButton(tester);

    await hover(tester);

    final ink = tester.widget<InkResponse>(find.byType(InkResponse));
    expect(ink.hoverColor, Colors.transparent);
    expect(ink.highlightColor, Colors.transparent);
    expect(ink.splashFactory, NoSplash.splashFactory);
  });

  testWidgets('a disabled button stays unlit under the pointer', (
    tester,
  ) async {
    await pumpButton(tester, enabled: false);

    await hover(tester);

    expect(glyph(tester).shadows, isEmpty);
  });
}
