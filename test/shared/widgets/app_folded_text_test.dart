import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_folded_text.dart';

const TextStyle _style = TextStyle(fontSize: 10, height: 1);

const String _short = 'One line';

final String _long = List.filled(40, 'word').join(' ');

void main() {
  Future<void> pump(WidgetTester tester, String text) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(palette: AppColors.dark),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 200,
            child: AppFoldedText(text, style: _style),
          ),
        ),
      ),
    ),
  );

  int? linesOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text)).maxLines;

  testWidgets('a text that fits has nothing to unfold', (tester) async {
    await pump(tester, _short);

    expect(find.text('Show all'), findsNothing);
    expect(linesOf(tester, _short), isNull);
  });

  testWidgets('a long text shows three lines until unfolded, and folds back', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(tester, _long);

    expect(linesOf(tester, _long), 3);
    expect(
      tester.getSemantics(find.text('Show all')),
      matchesSemantics(
        label: 'Show all',
        isButton: true,
        hasExpandedState: true,
        hasTapAction: true,
        isFocusable: true,
        hasFocusAction: true,
      ),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

    await tester.tap(find.text('Show all'));
    await tester.pumpAndSettle();
    expect(linesOf(tester, _long), isNull);

    await tester.tap(find.text('Show less'));
    await tester.pumpAndSettle();
    expect(linesOf(tester, _long), 3);
    handle.dispose();
  });
}
