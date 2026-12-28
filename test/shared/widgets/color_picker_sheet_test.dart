import 'dart:async';

import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/accent_sliders.dart';
import 'package:verqis_client/shared/widgets/color_picker_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<Color> picked;

  setUp(() => picked = <Color>[]);

  Future<void> openPicker(
    WidgetTester tester, {
    String? Function(Color color)? noticeFor,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1200);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(
                showColorPicker(
                  context: context,
                  title: 'Colour',
                  initial: const Color(0xFF112233),
                  onPicked: picked.add,
                  noticeFor: noticeFor,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.tap(find.byType(AppTextField));
    await tester.pump();
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump();
  }

  testWidgets('a code with or without the hash is reported once', (
    tester,
  ) async {
    await openPicker(tester);

    await type(tester, '#4A9EFF');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await type(tester, '336699');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(picked, [const Color(0xFF4A9EFF), const Color(0xFF336699)]);
  });

  testWidgets('a hash in the middle is an error and reports nothing', (
    tester,
  ) async {
    await openPicker(tester);

    await type(tester, '12#3456');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(picked, isEmpty);
    expect(
      find.text(
        AppLocalizations.of(tester.element(find.byType(AppTextField)))
            .appearanceHexInvalid,
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'leaving the field takes the code, and Enter before it is not repeated',
    (tester) async {
      await openPicker(tester);

      await type(tester, '4A9EFF');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(picked, [const Color(0xFF4A9EFF)]);

      await type(tester, '336699');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      expect(picked, [const Color(0xFF4A9EFF), const Color(0xFF336699)]);
    },
  );

  testWidgets('a slider moved while the field is in focus has the last word', (
    tester,
  ) async {
    await openPicker(tester);

    await type(tester, '4A9EFF');
    await tester.tap(find.byType(AppGradientSlider).first);
    await tester.pump();
    final chosen = picked.last;
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();

    expect(chosen, isNot(const Color(0xFF4A9EFF)));
    expect(picked.last, chosen);
  });

  testWidgets('the notice follows the colour entered and stops nothing', (
    tester,
  ) async {
    await openPicker(
      tester,
      noticeFor: (color) =>
          color == const Color(0xFF000000) ? 'Too dark' : null,
    );
    expect(find.text('Too dark'), findsNothing);

    await type(tester, '000000');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(find.text('Too dark'), findsOneWidget);
    expect(picked, [const Color(0xFF000000)]);
  });
}
