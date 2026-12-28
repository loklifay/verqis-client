import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_pressable.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    VoidCallback? onTap,
    VoidCallback? onLongPress,
    bool reduceMotion = false,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(palette: AppColors.dark),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Scaffold(
          body: Center(
            child: AppPressable(
              onTap: onTap,
              onLongPress: onLongPress,
              child: const SizedBox(width: 200, height: 60, child: Text('Row')),
            ),
          ),
        ),
      ),
    ),
  );

  double scale(WidgetTester tester) =>
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;

  testWidgets('a tap and a long press each reach their callback', (
    tester,
  ) async {
    final heard = <String>[];
    await pump(
      tester,
      onTap: () => heard.add('tap'),
      onLongPress: () => heard.add('long'),
    );

    await tester.tap(find.text('Row'));
    await tester.longPress(find.text('Row'));

    expect(heard, ['tap', 'long']);
  });

  testWidgets('the content gives way while pressed and lays no ink', (
    tester,
  ) async {
    await pump(tester, onTap: () {});

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Row')),
    );
    await tester.pump(kPressTimeout);
    expect(scale(tester), AppPressable.pressedScale);
    expect(
      Theme.of(tester.element(find.text('Row'))).splashFactory,
      NoSplash.splashFactory,
    );

    await gesture.up();
    await tester.pump();
    expect(scale(tester), 1);
  });

  testWidgets('under reduced motion the press is not animated', (tester) async {
    await pump(tester, onTap: () {}, reduceMotion: true);

    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).duration,
      Duration.zero,
    );
  });

  testWidgets('Enter activates it once focused from the keyboard', (
    tester,
  ) async {
    final heard = <String>[];
    await pump(tester, onTap: () => heard.add('tap'));

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(heard, ['tap']);
  });

  testWidgets('without callbacks it does not give way', (tester) async {
    await pump(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Row')),
    );
    await tester.pump(kPressTimeout);
    expect(scale(tester), 1);
    await gesture.up();
  });

  testWidgets('a button gives way as the surface does', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppButton(label: 'Save', onPressed: () {}),
                AppSquareButton(
                  icon: AppIcons.delete,
                  label: 'Delete',
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    for (final target in [find.text('Save'), find.byIcon(AppIcons.delete)]) {
      final gesture = await tester.startGesture(tester.getCenter(target));
      await tester.pump(kPressTimeout);
      expect(
        tester
            .widget<AnimatedScale>(
              find.ancestor(of: target, matching: find.byType(AnimatedScale)),
            )
            .scale,
        AppPressable.pressedScale,
      );
      await gesture.up();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a square button draws a mark of its own in its foreground and '
      'takes the press', (tester) async {
    var pressed = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Scaffold(
          body: Center(
            child: AppSquareButton.child(
              label: 'Server icon',
              onPressed: () => pressed++,
              child: Builder(
                builder: (context) =>
                    Icon(AppIcons.server, color: IconTheme.of(context).color),
              ),
            ),
          ),
        ),
      ),
    );

    expect(
      tester.widget<Icon>(find.byIcon(AppIcons.server)).color,
      AppColors.dark.textPrimary,
    );
    expect(
      tester.getSize(find.byType(AppPressable)),
      const Size.square(kMinInteractiveDimension),
    );

    await tester.tap(find.byTooltip('Server icon'));
    expect(pressed, 1);
  });
}
