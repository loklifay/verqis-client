import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_reorder_grid.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('places', () {
    test('a row takes tiles until its columns are spent', () {
      expect(placeTiles([1, 1, 2, 4]), [
        (row: 0, column: 0, span: 1),
        (row: 0, column: 1, span: 1),
        (row: 0, column: 2, span: 2),
        (row: 1, column: 0, span: 4),
      ]);
    });

    test(
      'a tile that does not fit starts a row and the last one stretches',
      () {
        expect(placeTiles([1, 2, 2]), [
          (row: 0, column: 0, span: 1),
          (row: 0, column: 1, span: 3),
          (row: 1, column: 0, span: 4),
        ]);
      },
    );
  });

  testWidgets('a mouse carries a tile onto another place', (tester) async {
    (int, int)? moved;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Center(
          child: SizedBox(
            width: 400,
            child: AppReorderGrid(
              ids: const ['a', 'b', 'c'],
              spans: const [1, 1, 2],
              rowHeight: 60,
              movable: true,
              onMove: (from, to) => moved = (from, to),
              builder: (context, index, span) =>
                  Text('abc'[index], key: ValueKey('abc'[index])),
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('a')),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(find.byKey(const ValueKey('c'))));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(moved, (0, 2));
  });

  testWidgets('a key lifts a tile and the arrows carry it a row down', (
    tester,
  ) async {
    final moves = <(int, int)>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Center(
          child: SizedBox(
            width: 400,
            child: AppReorderGrid(
              ids: const ['a', 'b', 'c', 'd'],
              spans: const [1, 1, 2, 4],
              rowHeight: 60,
              movable: true,
              onMove: (from, to) => moves.add((from, to)),
              builder: (context, index, span) => Text('abcd'[index]),
            ),
          ),
        ),
      ),
    );
    Focus.of(tester.element(find.text('a'))).requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);

    expect(moves, [(0, 3)]);
  });

  testWidgets('a screen reader moves a tile by one place', (tester) async {
    final semantics = tester.ensureSemantics();
    final moves = <(int, int)>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Center(
          child: SizedBox(
            width: 400,
            child: AppReorderGrid(
              ids: const ['a', 'b', 'c'],
              spans: const [1, 1, 2],
              rowHeight: 60,
              movable: true,
              moveEarlierLabel: 'Earlier',
              moveLaterLabel: 'Later',
              onMove: (from, to) => moves.add((from, to)),
              builder: (context, index, span) => Text('abc'[index]),
            ),
          ),
        ),
      ),
    );

    final first = tester.getSemantics(find.text('a'));
    expect(first.getSemanticsData().customSemanticsActionIds, [
      CustomSemanticsAction.getIdentifier(
        const CustomSemanticsAction(label: 'Later'),
      ),
    ], reason: 'the first has nowhere earlier to go');
    final second = tester.getSemantics(find.text('b'));
    second.owner!.performAction(
      second.id,
      SemanticsAction.customAction,
      CustomSemanticsAction.getIdentifier(
        const CustomSemanticsAction(label: 'Earlier'),
      ),
    );

    expect(moves, [(1, 0)]);
    semantics.dispose();
  });
}
