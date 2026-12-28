import 'dart:async';

import 'package:verqis_client/app/desktop/window_title_bar.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const String _title = 'Press a combination';
const String _message = 'Hold the modifiers and press a key.';
const double _windowHeight = 900;

void main() {
  /// A window wide enough for the panel. Without [buttonsOnLeft] it has no
  /// caption of its own.
  Future<void> pumpWindow(
    WidgetTester tester, {
    bool? buttonsOnLeft,
    WidgetBuilder? body,
    bool scrolls = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, _windowHeight);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        builder: (context, child) {
          final content = child ?? const SizedBox.shrink();
          return switch (buttonsOnLeft) {
            final bool onLeft => WindowCaptionScope(
              buttonsOnLeft: onLeft,
              buttonsWidth: 138,
              child: content,
            ),
            null => content,
          };
        },
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(
                showAppSheet<void>(
                  context: context,
                  title: _title,
                  scrolls: scrolls,
                  builder: body ?? (_) => const Text(_message),
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Rect panelOf(WidgetTester tester) => tester.getRect(
    find.ancestor(of: find.text(_message), matching: find.byType(Material)),
  );

  testWidgets('on a window the panel runs the height of it', (tester) async {
    await pumpWindow(tester);
    await openSheet(tester);

    expect(panelOf(tester).top, 0);
    expect(panelOf(tester).bottom, _windowHeight);
  });

  testWidgets(
    'the title stands as high whether the panel clears the caption or not',
    (tester) async {
      await pumpWindow(tester, buttonsOnLeft: true);
      await openSheet(tester);
      expect(panelOf(tester).top, 0);
      final passingUnder = tester.getRect(find.text(_title)).top;

      await pumpWindow(tester, buttonsOnLeft: false);
      await tester.pumpAndSettle();

      expect(panelOf(tester).top, WindowTitleBar.height);
      expect(panelOf(tester).bottom, _windowHeight);
      expect(tester.getRect(find.text(_title)).top, passingUnder);
    },
  );

  testWidgets('a body stands on the inset and scrolls inside the sheet', (
    tester,
  ) async {
    await pumpWindow(tester);
    await openSheet(tester);

    final panel = panelOf(tester);
    final viewport = tester.getRect(
      find.ancestor(of: find.text(_message), matching: find.byType(Scrollable)),
    );
    expect(
      tester.getRect(find.text(_message)).left,
      panel.left + const AppSpacing().lg,
    );
    expect(viewport.left, panel.left);
    expect(viewport.right, panel.right);
  });

  testWidgets('a flush list overhangs the inset without being cut off', (
    tester,
  ) async {
    await pumpWindow(
      tester,
      body: (_) => AppChoiceList<int>(
        flush: true,
        choices: const [
          AppChoice(value: 0, title: _message),
          AppChoice(value: 1, title: _title),
        ],
        value: 0,
        onChanged: (_) {},
      ),
    );
    await openSheet(tester);

    final rows = find
        .descendant(
          of: find.byType(AppChoiceList<int>),
          matching: find.byType(FocusTraversalGroup),
        )
        .first;
    final viewport = tester.getRect(
      find.ancestor(of: rows, matching: find.byType(Scrollable)).first,
    );
    expect(tester.getRect(rows), viewport);
  });

  testWidgets('a body that does not scroll gets the width and a bounded '
      'height', (tester) async {
    BoxConstraints? given;
    await pumpWindow(
      tester,
      scrolls: false,
      body: (_) => LayoutBuilder(
        builder: (context, constraints) {
          given = constraints;
          return const Text(_message);
        },
      ),
    );
    await openSheet(tester);

    expect(find.byType(Scrollable), findsNothing);
    expect(given?.maxWidth, panelOf(tester).width);
    expect(given?.hasBoundedHeight, isTrue);
  });
}
