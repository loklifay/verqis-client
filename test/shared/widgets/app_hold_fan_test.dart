import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_hold_fan.dart';
import 'package:verqis_client/shared/widgets/app_menu.dart';
import 'package:verqis_client/shared/widgets/screen_bar.dart';

void main() {
  Future<List<String>> pumpAction(WidgetTester tester) async {
    final chosen = <String>[];
    AppFanChoice choice(String label) => AppFanChoice(
      label: label,
      icon: AppIcons.group,
      onChosen: ({required remember}) =>
          chosen.add(remember ? '$label, remembered' : label),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: ScreenActionButton(
              action: AppScreenAction(
                icon: AppIcons.favorite,
                tooltip: 'Favorites',
                onPressed: () => chosen.add('pressed'),
                fan: AppFan(
                  menuLabel: 'Choose a folder',
                  choices: [choice('Work'), choice('Home')],
                  menu: [
                    AppMenuItem(
                      label: 'Work in the menu',
                      onSelected: () => chosen.add('menu'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return chosen;
  }

  /// Holds the button and moves onto the bubble named [label].
  Future<TestGesture> holdOnto(WidgetTester tester, String label) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byIcon(AppIcons.favorite)),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    await gesture.moveTo(tester.getCenter(find.text(label)));
    await tester.pump();
    return gesture;
  }

  testWidgets('a press does what it did, a hold opens the fan', (tester) async {
    final chosen = await pumpAction(tester);

    await tester.tap(find.byIcon(AppIcons.favorite));
    expect(chosen, ['pressed']);
    expect(find.text('Work'), findsNothing);

    final gesture = await holdOnto(tester, 'Work');
    expect(find.text('Home'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(chosen, ['pressed', 'Work']);
    expect(find.text('Home'), findsNothing);
  });

  testWidgets('a finger resting on a bubble has it remembered', (tester) async {
    final chosen = await pumpAction(tester);

    final gesture = await holdOnto(tester, 'Home');
    await tester.pump(AppFan.rememberAfter);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(chosen, ['Home, remembered']);
  });

  testWidgets('letting go away from the bubbles chooses nothing', (
    tester,
  ) async {
    final chosen = await pumpAction(tester);

    final gesture = await holdOnto(tester, 'Work');
    await gesture.moveTo(const Offset(20, 500));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(chosen, isEmpty);
    expect(find.text('Work'), findsNothing);
  });

  testWidgets('Shift+F10 opens the menu in place of the hold', (tester) async {
    final chosen = await pumpAction(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work in the menu'));
    await tester.pumpAndSettle();

    expect(chosen, ['menu']);
  });

  testWidgets('a screen reader opens the same menu by its action', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpAction(tester);

    final node = tester.getSemantics(find.byIcon(AppIcons.favorite));
    node.owner!.performAction(
      node.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(
        const CustomSemanticsAction(label: 'Choose a folder'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Work in the menu'), findsOneWidget);
    semantics.dispose();
  });

  test('bubbles in a corner face the middle, apart and inside', () {
    const window = Rect.fromLTWH(0, 0, 360, 740);
    final centers = fanCenters(
      origin: const Offset(330, 30),
      window: window,
      count: AppFan.most + 1,
      bubble: 64,
      inset: 8,
    );

    for (final center in centers) {
      expect(window.deflate(39).contains(center), isTrue, reason: '$center');
    }
    for (final (index, center) in centers.indexed) {
      for (final other in centers.skip(index + 1)) {
        expect((center - other).distance, greaterThan(64));
      }
    }
  });
}
