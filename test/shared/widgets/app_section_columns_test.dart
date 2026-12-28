import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_section_columns.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pumpBlocks(
    WidgetTester tester, {
    required double width,
    required List<double> heights,
    bool reduceMotion = false,
    bool settle = true,
    Set<int> spans = const {},
    bool single = false,
  }) async {
    Widget blockOf(int index, double height) => SizedBox(
      key: ValueKey(index),
      height: height,
      child: Text('block $index'),
    );
    final blocks = [
      for (final (index, height) in heights.indexed)
        spans.contains(index)
            ? AppSectionSpan(child: blockOf(index, height))
            : blockOf(index, height),
    ];
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Scaffold(
            body: SingleChildScrollView(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: single
                      ? AppSectionColumns.single(gap: 10, blocks: blocks)
                      : AppSectionColumns(gap: 10, blocks: blocks),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  Rect blockAt(WidgetTester tester, int index) =>
      tester.getRect(find.byKey(ValueKey(index)));

  testWidgets('a narrow place stacks the blocks in their order', (
    tester,
  ) async {
    await pumpBlocks(tester, width: 800, heights: [100, 50, 80]);

    expect(blockAt(tester, 0).top, 0);
    expect(blockAt(tester, 1).top, 110);
    expect(blockAt(tester, 2).top, 170);
    expect(blockAt(tester, 2).width, 800);
  });

  testWidgets('room for two readable columns splits them in two', (
    tester,
  ) async {
    await pumpBlocks(tester, width: 1210, heights: [100, 50, 80, 40]);

    expect(blockAt(tester, 0).topLeft, Offset.zero);
    expect(blockAt(tester, 1).topLeft, const Offset(610, 0));
    expect(
      blockAt(tester, 2).topLeft,
      const Offset(610, 60),
      reason: 'the second column was the shorter one',
    );
    expect(blockAt(tester, 3).topLeft, const Offset(0, 110));
    expect(blockAt(tester, 0).width, 600);
    expect(
      tester.getSize(find.byType(AppSectionColumns)).height,
      150,
      reason: 'as tall as the taller column',
    );
  });

  testWidgets('just below two readable columns it stays one', (tester) async {
    await pumpBlocks(
      tester,
      width: 2 * AppSectionColumns.minColumnWidth + 9,
      heights: [100, 50],
    );

    expect(blockAt(tester, 1).left, 0);
  });

  testWidgets('a spanning block stands across both below the taller', (
    tester,
  ) async {
    await pumpBlocks(
      tester,
      width: 1210,
      heights: [100, 50, 30, 40, 20],
      spans: {2},
    );

    expect(blockAt(tester, 2).topLeft, const Offset(0, 110));
    expect(blockAt(tester, 2).width, 1210);
    expect(
      blockAt(tester, 3).topLeft,
      const Offset(0, 150),
      reason: 'the columns start level again under it',
    );
    expect(blockAt(tester, 4).topLeft, const Offset(610, 150));
  });

  testWidgets('a single column stays one however wide', (tester) async {
    await pumpBlocks(tester, width: 1210, heights: [100, 50], single: true);

    expect(blockAt(tester, 1).topLeft, const Offset(0, 110));
    expect(blockAt(tester, 1).width, 1210);
  });

  double opacityOf(WidgetTester tester, int index) => tester
      .widgetList<Opacity>(
        find.ancestor(
          of: find.byKey(ValueKey(index)),
          matching: find.byType(Opacity),
        ),
      )
      .fold(1, (opacity, widget) => opacity * widget.opacity);

  testWidgets('the first blocks rise into place one after another', (
    tester,
  ) async {
    await pumpBlocks(
      tester,
      width: 800,
      heights: List.filled(10, 20),
      settle: false,
    );
    await tester.pump(const AppMotion().listItem);

    expect(opacityOf(tester, 0), 1);
    expect(opacityOf(tester, 3), lessThan(1));
    expect(opacityOf(tester, 9), 1);

    await tester.pumpAndSettle();
    expect(opacityOf(tester, 3), 1);
    expect(blockAt(tester, 3).top, 90);
  });

  testWidgets('under reduced motion every block stands at once', (
    tester,
  ) async {
    await pumpBlocks(
      tester,
      width: 800,
      heights: List.filled(4, 20),
      reduceMotion: true,
      settle: false,
    );

    expect(opacityOf(tester, 3), 1);
    expect(blockAt(tester, 3).top, 90);
  });

  testWidgets('a block that arrives during the cascade stands at once', (
    tester,
  ) async {
    await pumpBlocks(
      tester,
      width: 800,
      heights: List.filled(2, 20),
      settle: false,
    );
    await tester.pump(const Duration(milliseconds: 20));
    await pumpBlocks(
      tester,
      width: 800,
      heights: List.filled(5, 20),
      settle: false,
    );

    expect(tester.takeException(), isNull);
    expect(opacityOf(tester, 4), 1);
    await tester.pumpAndSettle();
  });

  testWidgets('an empty block leaves no gap of its own', (tester) async {
    await pumpBlocks(tester, width: 800, heights: [100, 0, 50]);

    expect(blockAt(tester, 2).top, 110);
  });
}
