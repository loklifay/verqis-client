import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_reveal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const double _height = 60;

void main() {
  Future<void> pumpReveal(
    WidgetTester tester, {
    required bool folded,
    bool reduceMotion = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Align(
            alignment: Alignment.topCenter,
            child: AppReveal(
              child: folded
                  ? null
                  : const SizedBox(
                      height: _height,
                      width: _height,
                      child: Text('inside'),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  double heightOf(WidgetTester tester) =>
      tester.getSize(find.byType(AppReveal)).height;

  testWidgets('it grows to the height of the block instead of taking it', (
    tester,
  ) async {
    await pumpReveal(tester, folded: true);
    expect(heightOf(tester), 0);

    await pumpReveal(tester, folded: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final midway = heightOf(tester);

    await tester.pump(const Duration(milliseconds: 400));

    expect(midway, greaterThan(0));
    expect(midway, lessThan(_height));
    expect(heightOf(tester), _height);
  });

  testWidgets('the block stays on screen until the fold is over', (
    tester,
  ) async {
    await pumpReveal(tester, folded: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await pumpReveal(tester, folded: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(find.text('inside'), findsOneWidget);
    expect(heightOf(tester), lessThan(_height));

    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('inside'), findsNothing);
    expect(heightOf(tester), 0);
  });

  /// `AnimatedSize` breaks at the zero duration this setting asks for.
  testWidgets('reduced motion opens it without a fold', (tester) async {
    await pumpReveal(tester, folded: true, reduceMotion: true);
    await pumpReveal(tester, folded: false, reduceMotion: true);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(heightOf(tester), _height);
  });

  group('AppSliverReveal', () {
    Future<void> pumpSliver(
      WidgetTester tester, {
      required bool folded,
      bool reduceMotion = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduceMotion),
            child: CustomScrollView(
              slivers: [
                AppSliverReveal(
                  sliver: folded
                      ? null
                      : const SliverToBoxAdapter(
                          child: SizedBox(
                            height: _height,
                            child: Text('inside'),
                          ),
                        ),
                ),
                const SliverToBoxAdapter(child: Text('after')),
              ],
            ),
          ),
        ),
      );
    }

    double offsetAfter(WidgetTester tester) =>
        tester.getTopLeft(find.text('after')).dy;

    testWidgets('what follows moves down with the unfold', (tester) async {
      await pumpSliver(tester, folded: true);
      expect(offsetAfter(tester), 0);

      await pumpSliver(tester, folded: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      final midway = offsetAfter(tester);

      await tester.pump(const Duration(milliseconds: 400));

      expect(midway, greaterThan(0));
      expect(midway, lessThan(_height));
      expect(offsetAfter(tester), _height);
    });

    testWidgets('the sliver stays on screen until the fold is over', (
      tester,
    ) async {
      await pumpSliver(tester, folded: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      await pumpSliver(tester, folded: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.text('inside'), findsOneWidget);
      expect(offsetAfter(tester), lessThan(_height));

      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('inside'), findsNothing);
      expect(offsetAfter(tester), 0);
    });

    testWidgets('reduced motion opens it without a fold', (tester) async {
      await pumpSliver(tester, folded: true, reduceMotion: true);
      await pumpSliver(tester, folded: false, reduceMotion: true);
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(offsetAfter(tester), _height);
    });
  });
}
