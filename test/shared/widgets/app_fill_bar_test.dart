import 'package:verqis_client/shared/widgets/app_fill_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a share fills the bar from the reading edge', (tester) async {
    for (final direction in TextDirection.values) {
      await tester.pumpWidget(
        Directionality(
          textDirection: direction,
          child: const Center(
            child: SizedBox(
              width: 200,
              child: AppFillBar(
                share: 0.25,
                tint: Color(0xFF00FF00),
                thickness: 6,
              ),
            ),
          ),
        ),
      );

      final bar = tester.getRect(find.byType(AppFillBar));
      final filled = tester.getRect(find.byType(ColoredBox));
      expect(bar.size, const Size(200, 6));
      expect(filled.size, const Size(50, 6));
      switch (direction) {
        case TextDirection.ltr:
          expect(filled.left, bar.left);
        case TextDirection.rtl:
          expect(filled.right, bar.right);
      }
    }
  });
}
