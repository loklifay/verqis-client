import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_drag.dart';
import 'package:verqis_client/shared/widgets/app_menu.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(AppDragStage.end);

  Widget row(String name, {List<String> Function()? carries}) =>
      AppDragRow<String>(
        data: name,
        entries: [AppMenuItem(label: 'Delete', onSelected: () {})],
        carries: carries,
        builder: (context, grip) => SizedBox(
          height: 56,
          child: Row(children: [?grip, Text('$name row')]),
        ),
      );

  Future<void> pump(WidgetTester tester, List<Widget> children) =>
      tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          home: Scaffold(body: Column(children: children)),
        ),
      );

  Finder gripOf(String name) => find.descendant(
    of: find.ancestor(
      of: find.text('$name row'),
      matching: find.byType(AppDragRow<String>),
    ),
    matching: find.byIcon(AppIcons.dragHandle),
  );

  Offset lowerHalfOf(WidgetTester tester, String name) {
    final rect = tester.getRect(
      find.ancestor(
        of: find.text('$name row'),
        matching: find.byType(AppDragRow<String>),
      ),
    );
    return Offset(rect.center.dx, rect.top + rect.height * 0.75);
  }

  Future<List<List<String>>> pumpZone(WidgetTester tester) async {
    final dropped = <List<String>>[];
    await pump(tester, [
      row('Chrome'),
      const SizedBox(height: 120),
      AppDropZone<String>(
        accepts: (_) => true,
        onDrop: dropped.add,
        child: const SizedBox(height: 120, width: 300, child: Text('Category')),
      ),
    ]);
    return dropped;
  }

  List<Widget> slots(
    List<String> names,
    List<(String, String, bool)> placed, {
    List<String> Function()? carries,
  }) => [
    for (final name in names)
      AppDropSlot<String>(
        accepts: (dragged) => dragged != name,
        onDrop: (dragged, {required after}) =>
            placed.add((dragged.join(', '), name, after)),
        child: row(name, carries: carries),
      ),
  ];

  testWidgets('a mouse drags the row by its handle', (tester) async {
    final dropped = await pumpZone(tester);

    final mouse = await tester.startGesture(
      tester.getCenter(gripOf('Chrome')),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(0, 20));
    await mouse.moveTo(tester.getCenter(find.text('Category')));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();

    expect(dropped, [
      ['Chrome'],
    ]);
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('a finger drags the row by its handle', (tester) async {
    final dropped = await pumpZone(tester);

    final finger = await tester.startGesture(
      tester.getCenter(gripOf('Chrome')),
    );
    await finger.moveBy(const Offset(0, 20));
    await finger.moveTo(tester.getCenter(find.text('Category')));
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();

    expect(dropped, [
      ['Chrome'],
    ]);
  });

  testWidgets('a hold on the row opens the menu', (tester) async {
    final dropped = await pumpZone(tester);

    await tester.longPress(find.text('Chrome row'));
    await tester.pumpAndSettle();

    expect(find.text('Delete'), findsOneWidget);
    expect(dropped, isEmpty);
  });

  testWidgets('a hold on the handle lifts the row, not the menu', (
    tester,
  ) async {
    final dropped = await pumpZone(tester);

    final finger = await tester.startGesture(
      tester.getCenter(gripOf('Chrome')),
    );
    await tester.pump(kLongPressTimeout);

    expect(AppDragStage.load.value?.lifted, 'Chrome');
    expect(find.text('Delete'), findsNothing);

    await finger.moveTo(tester.getCenter(find.text('Category')));
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();

    expect(dropped, [
      ['Chrome'],
    ]);
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('a right click opens the menu', (tester) async {
    await pumpZone(tester);

    await tester.tap(
      find.text('Chrome row'),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(find.text('Delete'), findsOneWidget);
  });

  testWidgets('the rows part where a dragged row would land', (tester) async {
    final placed = <(String, String, bool)>[];
    await pump(tester, slots(['Chrome', 'Firefox', 'Opera'], placed));
    final chrome = tester.getTopLeft(find.text('Chrome row'));
    final opera = tester.getTopLeft(find.text('Opera row'));

    final mouse = await tester.startGesture(
      tester.getCenter(gripOf('Chrome')),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(0, 20));
    await mouse.moveTo(opera + const Offset(4, 4));
    await tester.pumpAndSettle();

    // Its own place closes up, and the gap opens above Opera instead.
    expect(find.text('Chrome row'), findsNothing);
    expect(tester.getTopLeft(find.text('Firefox row')), chrome);
    expect(tester.getTopLeft(find.text('Opera row')), opera);

    await mouse.up();
    await tester.pumpAndSettle();

    expect(placed, [('Chrome', 'Opera', false)]);
  });

  testWidgets('a past drop opens no place in the next drag', (tester) async {
    final placed = <(String, String, bool)>[];
    await pump(tester, slots(['Chrome', 'Firefox', 'Opera', 'Edge'], placed));
    final opera = tester.getTopLeft(find.text('Opera row'));
    final edge = tester.getTopLeft(find.text('Edge row'));

    for (final name in ['Firefox', 'Opera']) {
      final mouse = await tester.startGesture(
        tester.getCenter(gripOf('Chrome')),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, 20));
      await mouse.moveTo(lowerHalfOf(tester, name));
      await tester.pumpAndSettle();
      await mouse.up();
      await tester.pumpAndSettle();
    }
    expect(placed, [('Chrome', 'Firefox', true), ('Chrome', 'Opera', true)]);

    final mouse = await tester.startGesture(
      tester.getCenter(gripOf('Chrome')),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(0, 20));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.text('Opera row')), opera);
    expect(tester.getTopLeft(find.text('Edge row')), edge);

    await mouse.up();
    await tester.pumpAndSettle();
  });

  testWidgets('a selected row carries the selection with it', (tester) async {
    final placed = <(String, String, bool)>[];
    await pump(
      tester,
      slots(
        ['Chrome', 'Firefox', 'Opera', 'Edge'],
        placed,
        carries: () => ['Chrome', 'Opera'],
      ),
    );

    final mouse = await tester.startGesture(
      tester.getCenter(gripOf('Chrome')),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(0, 20));
    await tester.pumpAndSettle();

    expect(
      find.text('Opera row').hitTestable(),
      findsNothing,
      reason: 'it goes along',
    );
    expect(AppDragStage.load.value?.count, 2);

    await mouse.moveTo(lowerHalfOf(tester, 'Edge'));
    await tester.pumpAndSettle();
    await mouse.up();
    await tester.pumpAndSettle();

    expect(placed, [('Chrome, Opera', 'Edge', true)]);
    expect(find.text('Opera row').hitTestable(), findsOneWidget);
  });

  testWidgets('a tap of the other hand gathers a row into the drag', (
    tester,
  ) async {
    final placed = <(String, String, bool)>[];
    await pump(tester, slots(['Chrome', 'Firefox', 'Opera'], placed));

    final finger = await tester.startGesture(
      tester.getCenter(gripOf('Chrome')),
    );
    await finger.moveBy(const Offset(0, 20));
    await tester.pump();

    final other = await tester.startGesture(
      tester.getCenter(find.text('Firefox row')),
    );
    await other.up();
    await tester.pumpAndSettle();

    expect(AppDragStage.load.value?.items, ['Chrome', 'Firefox']);

    await finger.moveTo(lowerHalfOf(tester, 'Opera'));
    await tester.pumpAndSettle();
    await finger.up();
    await tester.pumpAndSettle();

    expect(placed, [('Chrome, Firefox', 'Opera', true)]);
  });

  testWidgets('a place held under the drag a moment opens', (tester) async {
    var opened = 0;
    await pump(tester, [
      row('Chrome'),
      const SizedBox(height: 120),
      AppDropZone<String>(
        accepts: (_) => true,
        onDrop: (_) {},
        onLinger: () => opened++,
        child: const SizedBox(height: 120, width: 300, child: Text('Category')),
      ),
    ]);

    final mouse = await tester.startGesture(
      tester.getCenter(gripOf('Chrome')),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(0, 20));
    await mouse.moveTo(tester.getCenter(find.text('Category')));
    await tester.pump();
    await mouse.moveBy(const Offset(2, 0));
    await tester.pump(appDragLinger + const Duration(milliseconds: 50));

    expect(opened, 1);

    await mouse.up();
    await tester.pumpAndSettle();
  });
}
