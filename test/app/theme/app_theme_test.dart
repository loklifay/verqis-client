import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

AppColors _paletteOf(ThemeData theme) => theme.extension<AppColors>()!;

void main() {
  group('buildAppTheme', () {
    test('the brightness follows the background of the palette', () {
      expect(
        buildAppTheme(palette: AppColors.oled).brightness,
        Brightness.dark,
      );
      expect(
        buildAppTheme(palette: AppColors.light).brightness,
        Brightness.light,
      );
    });

    test('the palette arrives whole as the colour extension', () {
      final palette = AppColors.dark.copyWith(accent: const Color(0xFF4A9EFF));

      expect(
        _paletteOf(buildAppTheme(palette: palette)).accent,
        palette.accent,
      );
      expect(
        buildAppTheme(palette: palette).colorScheme.primary,
        palette.accent,
      );
    });

    testWidgets('a keyboard focus shows the tooltip a pointer would', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          home: Scaffold(
            body: Center(
              child: AppGlyphButton(
                icon: Icons.delete,
                color: AppColors.dark.textPrimary,
                onPressed: () {},
                tooltip: 'Delete',
              ),
            ),
          ),
        ),
      );
      expect(find.text('Delete'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();

      expect(find.text('Delete'), findsOneWidget);
    });
  });
}
