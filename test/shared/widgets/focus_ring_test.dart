import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/focus_ring.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpRows(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(palette: AppColors.dark),
      home: Scaffold(
        body: Column(
          children: [
            FocusRing(
              key: const ValueKey('outer'),
              child: InkWell(
                onTap: () {},
                child: Row(
                  children: [
                    const Text('Row'),
                    FocusRing(
                      key: const ValueKey('inner'),
                      child: InkWell(onTap: () {}, child: const Text('Inner')),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  bool ringed(WidgetTester tester, String key) {
    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final decoration = box.decoration;
    return decoration is BoxDecoration && decoration.border != null;
  }

  testWidgets('the keyboard rings the focusable right under the ring', (
    tester,
  ) async {
    await pumpRows(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(ringed(tester, 'outer'), isTrue);
    expect(ringed(tester, 'inner'), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(ringed(tester, 'outer'), isFalse);
    expect(ringed(tester, 'inner'), isTrue);
  });

  testWidgets('a touch leaves no ring behind', (tester) async {
    await pumpRows(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.tap(find.text('Row'));
    await tester.pump();

    expect(ringed(tester, 'outer'), isFalse);
  });
}
