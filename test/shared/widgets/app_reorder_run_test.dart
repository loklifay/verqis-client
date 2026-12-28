import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_reorder_run.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<(int, int)> moves;

  setUp(() => moves = []);

  Future<void> pumpRun(WidgetTester tester, List<String> ids) =>
      tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          home: Center(
            child: AppReorderRun(
              ids: ids,
              axis: Axis.horizontal,
              extent: 50,
              crossExtent: 40,
              onMove: (from, to) => moves.add((from, to)),
              left: const SizedBox.shrink(),
              lifted: (context, index) => Text('${ids[index]} lifted'),
              builder: (context, index) => Text(ids[index]),
            ),
          ),
        ),
      );

  Future<TestGesture> lift(WidgetTester tester, String id) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.text(id)),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    return gesture;
  }

  List<String> order(WidgetTester tester) {
    final texts = ['a', 'b', 'c']
      ..sort(
        (one, other) => tester
            .getTopLeft(find.text(one))
            .dx
            .compareTo(tester.getTopLeft(find.text(other)).dx),
      );
    return texts;
  }

  testWidgets('a drop stands until the new order comes, and is told once', (
    tester,
  ) async {
    await pumpRun(tester, const ['a', 'b', 'c']);
    final last = tester.getCenter(find.text('c'));

    final gesture = await lift(tester, 'a');
    await gesture.moveTo(last);
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(moves, [(0, 2)]);
    expect(order(tester), ['b', 'c', 'a'], reason: 'the ids are still old');

    await pumpRun(tester, const ['b', 'c', 'a']);
    expect(order(tester), ['b', 'c', 'a']);
    await tester.pumpAndSettle();
    expect(order(tester), ['b', 'c', 'a']);
    expect(moves, hasLength(1));
  });

  testWidgets('a drop on its own place or off the run moves nothing', (
    tester,
  ) async {
    await pumpRun(tester, const ['a', 'b', 'c']);

    final own = await lift(tester, 'b');
    await own.up();
    await tester.pumpAndSettle();

    final off = await lift(tester, 'a');
    await off.moveTo(tester.getCenter(find.text('c')));
    await tester.pumpAndSettle();
    await off.moveBy(const Offset(0, 200));
    await tester.pumpAndSettle();
    await off.up();
    await tester.pumpAndSettle();

    expect(moves, isEmpty);
    expect(order(tester), ['a', 'b', 'c']);
  });
}
