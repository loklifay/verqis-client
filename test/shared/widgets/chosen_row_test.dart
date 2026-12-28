import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/chosen_row.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpRow(
    WidgetTester tester, {
    required bool on,
    AppColors palette = AppColors.dark,
    TextDirection direction = TextDirection.ltr,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: palette),
        home: Directionality(
          textDirection: direction,
          child: Center(
            child: ChosenRow(
              on: on,
              child: const SizedBox(width: 200, height: 60),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final bar = find.descendant(
    of: find.byType(ChosenRow),
    matching: find.byType(CustomPaint),
  );

  testWidgets('the bar stands at the reading edge', (tester) async {
    for (final direction in TextDirection.values) {
      await pumpRow(tester, on: true, direction: direction);

      final context = tester.element(find.byType(ChosenRow));
      expect(
        bar,
        paints..rrect(
          rrect: ChosenRow.barOf(
            Offset.zero & const Size(200, 60),
            spacing: context.spacing,
            radii: context.radii,
            textDirection: direction,
          ),
          color: context.colors.accent,
        ),
        reason: direction.name,
      );
    }
  });

  testWidgets('a row not chosen draws no bar', (tester) async {
    await pumpRow(tester, on: true);
    await pumpRow(tester, on: false);

    expect(bar, paintsNothing);
  });

  testWidgets('another theme recolours the bar', (tester) async {
    await pumpRow(tester, on: true);
    await pumpRow(tester, on: true, palette: AppColors.light);

    expect(bar, paints..rrect(color: AppColors.light.accent));
  });
}
