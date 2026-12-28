import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const double _notch = 120;

void main() {
  Future<ScrollableState> pumpScreen(
    WidgetTester tester, {
    bool reduceMotion = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          // showBack keeps the header from asking for a router.
          child: const AppScreen(
            title: 'Long',
            showBack: false,
            child: SizedBox(width: double.infinity, height: 4000),
          ),
        ),
      ),
    );
    await tester.pump();
    return tester.state<ScrollableState>(find.byType(Scrollable).first);
  }

  Future<void> turnWheel(WidgetTester tester) async {
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    // The scrollable is as tall as its content, so its middle is off screen.
    final centre = tester.getCenter(find.byType(AppScreen));
    await tester.sendEventToBinding(pointer.hover(centre));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, _notch)));
    await tester.pump();
  }

  testWidgets('a wheel notch is animated rather than jumped', (tester) async {
    final scrollable = await pumpScreen(tester);

    await turnWheel(tester);
    final midway = scrollable.position.pixels;

    expect(midway, lessThan(_notch), reason: 'the notch landed at once');

    await tester.pump(const Duration(milliseconds: 200));

    expect(scrollable.position.pixels, closeTo(_notch, 1));
  });

  testWidgets('a second notch continues from where the first was going', (
    tester,
  ) async {
    final scrollable = await pumpScreen(tester);

    await turnWheel(tester);
    await tester.pump(const Duration(milliseconds: 40));
    await turnWheel(tester);
    await tester.pump(const Duration(milliseconds: 300));

    expect(scrollable.position.pixels, closeTo(_notch * 2, 1));
  });

  testWidgets('reduced motion keeps the jump', (tester) async {
    final scrollable = await pumpScreen(tester, reduceMotion: true);

    await turnWheel(tester);

    expect(scrollable.position.pixels, closeTo(_notch, 1));
  });
}
