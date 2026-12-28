import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';

enum _Mode { always, connected, off, never }

const List<AppChoice<_Mode>> _modes = [
  AppChoice(
    value: _Mode.always,
    title: 'Always',
    icon: AppIcons.server,
    description: 'Blocked until the tunnel is up',
  ),
  AppChoice(
    value: _Mode.connected,
    title: 'Linked',
    icon: AppIcons.security,
    description: 'A broken tunnel blocks traffic',
  ),
  AppChoice(value: _Mode.off, title: 'Off', icon: AppIcons.close),
];

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    double width = 400,
    double textScale = 1,
    bool reduceMotion = false,
    TextDirection direction = TextDirection.ltr,
  }) => tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: MediaQuery(
          data: MediaQueryData(
            disableAnimations: reduceMotion,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Directionality(
            textDirection: direction,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(width: width, child: child),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// Every rounded rectangle [finder]'s painter draws in [color].
  List<RRect> filled(WidgetTester tester, Finder finder, Color color) {
    final rects = <RRect>[];
    expect(
      tester.renderObject(finder),
      paints..everything((method, arguments) {
        if (method != #drawRRect) return true;
        if (arguments case [final RRect rect, Paint(color: final paint)]
            when paint.toARGB32() == color.toARGB32()) {
          rects.add(rect);
        }
        return true;
      }),
    );
    return rects;
  }

  group('a list of choices', () {
    Widget list(_Mode value, ValueChanged<_Mode> onChanged) =>
        AppChoiceList<_Mode>(
          choices: [
            ..._modes,
            const AppChoice(
              value: _Mode.never,
              title: 'Never',
              description: 'Needs the service',
              enabled: false,
            ),
          ],
          value: value,
          onChanged: onChanged,
        );

    testWidgets('picks one, and only the chosen one says more', (tester) async {
      final heard = <_Mode>[];
      await pump(tester, list(_Mode.connected, heard.add));
      await tester.pumpAndSettle();

      expect(find.text('A broken tunnel blocks traffic'), findsOneWidget);
      expect(find.text('Blocked until the tunnel is up'), findsNothing);
      expect(find.text('Needs the service'), findsOneWidget);

      await tester.tap(find.text('Always'));
      await tester.tap(find.text('Never'));
      expect(heard, [_Mode.always]);
    });

    testWidgets('a caption stands under every title, chosen or not', (
      tester,
    ) async {
      await pump(
        tester,
        AppChoiceList<_Mode>(
          choices: const [
            AppChoice(value: _Mode.always, title: 'Always', caption: 'No. 1'),
            AppChoice(
              value: _Mode.off,
              title: 'Off',
              caption: 'Loses routing',
              description: 'Only for the chosen',
            ),
          ],
          value: _Mode.always,
          onChanged: (_) {},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No. 1'), findsOneWidget);
      expect(find.text('Loses routing'), findsOneWidget);
      expect(find.text('Only for the chosen'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Loses routing')).dy,
        greaterThan(tester.getBottomLeft(find.text('Off')).dy - 1),
      );
    });

    testWidgets('a figure ends the title line in the secondary ink and '
        'never wraps', (tester) async {
      await pump(
        tester,
        AppChoiceList<_Mode>(
          choices: const [
            AppChoice(
              value: _Mode.always,
              title: 'A resolver whose name runs on past the end of its row',
              caption: '9.9.9.9',
              figure: '12 ms',
            ),
            AppChoice(value: _Mode.off, title: 'Off', figure: '140 ms'),
          ],
          value: _Mode.always,
          onChanged: (_) {},
        ),
        width: 280,
      );
      await tester.pumpAndSettle();

      final figure = tester.getRect(find.text('12 ms'));
      final title = tester.getRect(find.textContaining('A resolver whose'));
      expect(title.height, greaterThan(figure.height * 1.5));
      expect(figure.top, lessThan(title.top + title.height / 2));
      expect(
        figure.right,
        lessThanOrEqualTo(
          tester.getRect(find.byType(AppChoiceList<_Mode>)).right,
        ),
      );
      expect(figure.left, greaterThanOrEqualTo(title.right));
      expect(
        tester.getSize(find.text('12 ms')).height,
        lessThan(tester.getSize(find.text('9.9.9.9')).height * 1.5),
      );

      final colors = tester.element(find.text('12 ms')).colors;
      expect(
        tester.widget<Text>(find.text('12 ms')).style?.color,
        colors.textSecondary,
      );
      expect(
        tester.widget<Text>(find.text('140 ms')).style?.color,
        colors.textSecondary,
      );
    });

    testWidgets('each row is one of a group, with its state said', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester, list(_Mode.connected, (_) {}));
      await tester.pumpAndSettle();

      expect(
        tester.getSemantics(find.text('Linked')),
        matchesSemantics(
          label: 'Linked\nA broken tunnel blocks traffic',
          isInMutuallyExclusiveGroup: true,
          hasCheckedState: true,
          isChecked: true,
          hasSelectedState: true,
          isSelected: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      expect(
        tester.getSemantics(find.text('Never')),
        matchesSemantics(
          label: 'Never\nNeeds the service',
          isInMutuallyExclusiveGroup: true,
          hasCheckedState: true,
          hasSelectedState: true,
          hasEnabledState: true,
        ),
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('the fill travels to the chosen row', (tester) async {
      var value = _Mode.always;
      await pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) =>
              list(value, (chosen) => setState(() => value = chosen)),
        ),
      );
      await tester.pumpAndSettle();
      final fill = find.byType(AppChoiceList<_Mode>);
      final raised = tester.element(fill).colors.surfaceRaised;
      final start = filled(tester, fill, raised).single;

      await tester.tap(find.text('Off'));
      await tester.pump();
      await tester.pump(const AppMotion().select ~/ 2);
      final midway = filled(tester, fill, raised).single;

      await tester.pumpAndSettle();
      final end = filled(tester, fill, raised).single;

      expect(end.top, greaterThan(start.top));
      expect(midway.top, inExclusiveRange(start.top, end.top));
      expect(
        end.outerRect.center.dy,
        closeTo(tester.getCenter(find.text('Off')).dy, 1),
      );
    });

    testWidgets('under reduced motion the fill is there at once', (
      tester,
    ) async {
      var value = _Mode.always;
      await pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) =>
              list(value, (chosen) => setState(() => value = chosen)),
        ),
        reduceMotion: true,
      );
      await tester.tap(find.text('Off'));
      await tester.pump();
      await tester.pump();

      final rows = find.byType(AppChoiceList<_Mode>);
      final fill = filled(
        tester,
        rows,
        tester.element(rows).colors.surfaceRaised,
      ).single;
      expect(
        fill.outerRect.center.dy,
        closeTo(tester.getCenter(find.text('Off')).dy, 1),
      );
    });

    testWidgets('flush rows reach across the inset around them', (
      tester,
    ) async {
      final heard = <_Mode>[];
      await pump(
        tester,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AppChoiceList<_Mode>(
            choices: _modes,
            value: _Mode.always,
            onChanged: heard.add,
            flush: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final rows = find.byType(AppChoiceList<_Mode>);
      final spacing = tester.element(rows).spacing;
      final list = tester.getRect(rows);
      final fill = filled(
        tester,
        rows,
        tester.element(rows).colors.surfaceRaised,
      ).single.outerRect;

      expect(tester.getTopLeft(find.byIcon(AppIcons.server)).dx, list.left);
      expect(fill.left, spacing.xs - spacing.lg);
      expect(fill.right, list.width + spacing.lg - spacing.xs);

      await tester.tap(find.text('Off'));
      expect(heard, [_Mode.off]);
    });

    testWidgets('the accent bar stands at the reading start of the chosen '
        'row', (tester) async {
      for (final direction in TextDirection.values) {
        await pump(tester, list(_Mode.connected, (_) {}), direction: direction);
        await tester.pumpAndSettle();
        final rows = find.byType(AppChoiceList<_Mode>);
        final colors = tester.element(rows).colors;
        final row = filled(tester, rows, colors.surfaceRaised).single;
        final bar = filled(tester, rows, colors.accent).single;

        expect(bar.width, lessThan(row.width / 10), reason: '$direction');
        expect(
          bar.outerRect.center.dy,
          closeTo(row.outerRect.center.dy, 0.5),
          reason: '$direction',
        );
        expect(
          direction == TextDirection.ltr ? bar.left : bar.right,
          direction == TextDirection.ltr ? row.left : row.right,
          reason: '$direction',
        );
      }
    });

    testWidgets('arrows move between rows and Enter picks', (tester) async {
      final heard = <_Mode>[];
      await pump(tester, list(_Mode.always, heard.add));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(heard, [_Mode.connected]);
    });
  });

  group('a single choice row', () {
    testWidgets('raises itself when chosen and dims when disabled', (
      tester,
    ) async {
      await pump(
        tester,
        Column(
          children: [
            AppChoiceRow<_Mode>(
              choice: _modes.first,
              selected: true,
              onTap: () {},
            ),
            const AppChoiceRow<_Mode>(
              choice: AppChoice(
                value: _Mode.never,
                title: 'Never',
                enabled: false,
              ),
              selected: false,
              onTap: null,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final fills = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(AppChoiceRow<_Mode>).first,
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((decoration) => decoration.color);
      expect(
        fills,
        contains(
          tester
              .element(find.byType(AppChoiceRow<_Mode>).first)
              .colors
              .surfaceRaised,
        ),
      );
      expect(
        tester
            .widget<Opacity>(
              find
                  .ancestor(
                    of: find.text('Never'),
                    matching: find.byType(Opacity),
                  )
                  .last,
            )
            .opacity,
        controlDisabledOpacity,
      );
    });

    testWidgets('a chosen row that can no longer be chosen keeps its '
        'contrast', (tester) async {
      await pump(
        tester,
        const AppChoiceRow<_Mode>(
          choice: AppChoice(
            value: _Mode.never,
            title: 'Never',
            description: 'Not on this server',
            enabled: false,
          ),
          selected: true,
          onTap: null,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Not on this server'), findsOneWidget);
      expect(
        tester
            .widgetList<Opacity>(
              find.ancestor(
                of: find.text('Never'),
                matching: find.byType(Opacity),
              ),
            )
            .map((opacity) => opacity.opacity),
        everyElement(1),
      );
    });

    testWidgets('a chosen picture takes the accent a chosen icon does', (
      tester,
    ) async {
      final picture = Builder(
        builder: (context) => ColoredBox(
          key: const ValueKey('mark'),
          color: IconTheme.of(context).color ?? const Color(0x00000000),
          child: const Text('mark'),
        ),
      );
      await pump(
        tester,
        Column(
          children: [
            AppChoiceRow<_Mode>(
              choice: AppChoice(
                value: _Mode.always,
                title: 'Always',
                leading: picture,
              ),
              selected: true,
              onTap: () {},
            ),
            AppChoiceRow<_Mode>(
              choice: AppChoice(
                value: _Mode.off,
                title: 'Off',
                leading: picture,
              ),
              selected: false,
              onTap: () {},
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final colors = tester
          .element(find.byType(AppChoiceRow<_Mode>).first)
          .colors;
      Finder inRow(int row, Finder finder) => find.descendant(
        of: find.byType(AppChoiceRow<_Mode>).at(row),
        matching: finder,
      );
      Color? iconOf(int row) => tester
          .widget<ColoredBox>(inRow(row, find.byKey(const ValueKey('mark'))))
          .color;
      Color? textOf(int row) => tester
          .widget<RichText>(
            inRow(
              row,
              find.descendant(
                of: find.text('mark'),
                matching: find.byType(RichText),
                matchRoot: true,
              ),
            ),
          )
          .text
          .style
          ?.color;

      expect(iconOf(0), colors.accentText);
      expect(textOf(0), colors.accentText);
      expect(iconOf(1), colors.textSecondary);
      expect(textOf(1), colors.textSecondary);
    });

    testWidgets('a flush row stands its text on the edge it is given', (
      tester,
    ) async {
      await pump(
        tester,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AppChoiceRow<_Mode>(
            choice: _modes.first,
            selected: false,
            onTap: () {},
            flush: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getTopLeft(find.byIcon(AppIcons.server)).dx,
        tester.getTopLeft(find.byType(AppChoiceRow<_Mode>)).dx,
      );
    });
  });

  group('tiles', () {
    Widget tiles(_Mode value, ValueChanged<_Mode> onChanged, {int count = 3}) =>
        AppChoiceTiles<_Mode>(
          choices: _modes.take(count).toList(),
          value: value,
          onChanged: onChanged,
        );

    testWidgets('stand in a row of equal tiles, the description under it', (
      tester,
    ) async {
      final heard = <_Mode>[];
      await pump(tester, tiles(_Mode.connected, heard.add));
      await tester.pumpAndSettle();

      final widths = [
        for (final mode in _modes)
          tester
              .getSize(
                find
                    .ancestor(
                      of: find.text(mode.title),
                      matching: find.byType(KeyedSubtree),
                    )
                    .first,
              )
              .width,
      ];
      expect(widths.toSet(), hasLength(1));
      expect(
        tester.getTopLeft(find.text('Always')).dy,
        tester.getTopLeft(find.text('Off')).dy,
      );
      expect(find.text('A broken tunnel blocks traffic'), findsOneWidget);
      expect(find.text('Blocked until the tunnel is up'), findsNothing);

      await tester.tap(find.text('Off'));
      expect(heard, [_Mode.off]);
    });

    testWidgets('flush tiles reach the edges they are given', (tester) async {
      await pump(
        tester,
        AppChoiceTiles<_Mode>(
          choices: _modes,
          value: _Mode.connected,
          onChanged: (_) {},
          flush: true,
        ),
      );
      await tester.pumpAndSettle();

      final row = tester.getRect(find.byType(AppChoiceTiles<_Mode>));
      final first = tester.getRect(
        find
            .ancestor(
              of: find.text('Always'),
              matching: find.byType(KeyedSubtree),
            )
            .first,
      );
      expect(first.left, row.left);
      expect(first.top, row.top);
    });

    testWidgets('two carry the icon beside the title, three above it', (
      tester,
    ) async {
      await pump(tester, tiles(_Mode.always, (_) {}, count: 2));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byIcon(AppIcons.server)).dy,
        closeTo(tester.getCenter(find.text('Always')).dy, 1),
      );

      await pump(tester, tiles(_Mode.always, (_) {}));
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(find.byIcon(AppIcons.server)).dy,
        lessThan(tester.getTopLeft(find.text('Always')).dy),
      );
    });

    testWidgets('three without icons keep no room for one above the title', (
      tester,
    ) async {
      await pump(
        tester,
        AppChoiceTiles<_Mode>(
          choices: [
            for (final choice in _modes.take(3))
              AppChoice(value: choice.value, title: choice.title),
          ],
          value: _Mode.always,
          onChanged: (_) {},
          flush: true,
        ),
      );
      await tester.pumpAndSettle();

      final tile = tester.getRect(
        find
            .ancestor(
              of: find.text('Always'),
              matching: find.byType(KeyedSubtree),
            )
            .first,
      );
      final title = tester.getRect(find.text('Always'));
      expect(
        title.top - tile.top,
        closeTo(tile.bottom - title.bottom, 1),
        reason: 'the title sits low, under room kept for a missing icon',
      );
    });

    testWidgets('become a list when narrow or under large text', (
      tester,
    ) async {
      await pump(tester, tiles(_Mode.always, (_) {}), width: 240);
      expect(find.byType(AppChoiceList<_Mode>), findsOneWidget);

      await pump(tester, tiles(_Mode.always, (_) {}), textScale: 1.5);
      expect(find.byType(AppChoiceList<_Mode>), findsOneWidget);

      await pump(tester, tiles(_Mode.always, (_) {}));
      expect(find.byType(AppChoiceList<_Mode>), findsNothing);

      await pump(
        tester,
        AppChoiceTiles<_Mode>(
          choices: [
            ..._modes.take(2),
            const AppChoice(value: _Mode.off, title: 'Switched off'),
          ],
          value: _Mode.always,
          onChanged: (_) {},
        ),
      );
      expect(
        find.byType(AppChoiceList<_Mode>),
        findsOneWidget,
        reason: 'a title that would wrap in its tile',
      );

      await pump(
        tester,
        AppChoiceTiles<_Mode>(
          choices: _modes,
          value: _Mode.always,
          onChanged: (_) {},
          flush: true,
        ),
        width: 240,
      );
      expect(
        tester.widget<AppChoiceList<_Mode>>(find.byType(AppChoiceList<_Mode>)),
        isA<AppChoiceList<_Mode>>().having((list) => list.flush, 'flush', true),
      );
    });

    testWidgets('start from the reading edge in a right-to-left layout', (
      tester,
    ) async {
      await pump(
        tester,
        tiles(_Mode.always, (_) {}),
        direction: TextDirection.rtl,
      );
      expect(
        tester.getCenter(find.text('Always')).dx,
        greaterThan(tester.getCenter(find.text('Off')).dx),
      );
    });

    testWidgets('only the chosen tile is raised, and the raise moves across '
        'with its leading edge first', (tester) async {
      var value = _Mode.always;
      await pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) =>
              tiles(value, (chosen) => setState(() => value = chosen)),
        ),
      );
      await tester.pumpAndSettle();
      final fill = find.byType(AppChoiceTiles<_Mode>);
      final raised = tester.element(fill).colors.surfaceRaised;
      final start = filled(tester, fill, raised).single;
      expect(
        filled(tester, fill, tester.element(fill).colors.accent),
        hasLength(1),
        reason: 'the bar, and no fill in the accent',
      );

      await tester.tap(find.text('Off'));
      await tester.pump();
      await tester.pump(const AppMotion().flow * 0.3);
      final early = filled(tester, fill, raised).single;

      expect(early.right, greaterThan(start.right));
      expect(early.left, closeTo(start.left, 1));
      expect(early.width, greaterThan(start.width));
      expect(
        early.height,
        lessThan(start.height),
        reason: 'it thins while stretched',
      );
      await tester.pumpAndSettle();
    });

    testWidgets('each tile is a 48 dp target', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, tiles(_Mode.always, (_) {}, count: 2));
      await tester.pumpAndSettle();
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      handle.dispose();
    });
  });

  group('toggle tiles', () {
    testWidgets('turn over on a press and say so', (tester) async {
      final handle = tester.ensureSemantics();
      final heard = <bool>[];
      await pump(
        tester,
        AppToggleTile(
          icon: AppIcons.iconVideo,
          title: 'YouTube',
          description: 'Video and its previews',
          value: true,
          onChanged: heard.add,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('YouTube'));
      expect(heard, [false]);
      expect(
        tester.getSemantics(find.text('YouTube')),
        matchesSemantics(
          label: 'YouTube\nVideo and its previews',
          hasToggledState: true,
          isToggled: true,
          hasEnabledState: true,
          isEnabled: true,
          isFocusable: true,
          hasTapAction: true,
          hasFocusAction: true,
        ),
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('a grid is two across on a phone, more wide, one large', (
      tester,
    ) async {
      final grid = AppToggleGrid(
        children: [
          for (final name in ['YouTube', 'Discord', 'Telegram', 'X', 'Meta'])
            AppToggleTile(
              icon: AppIcons.site,
              title: name,
              value: false,
              onChanged: (_) {},
            ),
        ],
      );
      Future<int> across(double width, {double textScale = 1}) async {
        await pump(tester, grid, width: width, textScale: textScale);
        final top = tester.getTopLeft(find.text('YouTube')).dy;
        return [
          'YouTube',
          'Discord',
          'Telegram',
          'X',
          'Meta',
        ].where((name) => tester.getTopLeft(find.text(name)).dy == top).length;
      }

      expect(await across(340), 2);
      expect(await across(760), 4);
      expect(await across(760, textScale: 1.5), 1);
    });
  });
}
