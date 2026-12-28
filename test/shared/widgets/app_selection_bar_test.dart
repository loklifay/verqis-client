import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_selection_bar.dart';

void main() {
  testWidgets('counts, selects all, acts and closes', (tester) async {
    final heard = <String>[];
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: AppSelectionBar(
              count: 2,
              onSelectAll: () => heard.add('all'),
              actions: [
                AppSelectionAction(
                  icon: AppIcons.group,
                  label: 'Move',
                  onPressed: () => heard.add('move'),
                ),
                AppSelectionAction(
                  icon: AppIcons.delete,
                  label: 'Delete',
                  danger: true,
                  onPressed: () => heard.add('delete'),
                ),
                const AppSelectionAction(
                  icon: AppIcons.share,
                  label: 'Share',
                  onPressed: null,
                ),
              ],
              onClose: () => heard.add('close'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('2'), findsOneWidget);
    expect(find.bySemanticsLabel(l10n.commonSelectedCount(2)), findsOneWidget);
    for (final tooltip in [
      l10n.commonSelectAllShown,
      'Move',
      'Delete',
      'Share',
      l10n.commonCancel,
    ]) {
      await tester.tap(find.byTooltip(tooltip));
    }

    expect(heard, ['all', 'move', 'delete', 'close']);
    expect(
      tester.widget<Icon>(find.byIcon(AppIcons.delete)).color,
      tester.element(find.byIcon(AppIcons.delete)).colors.danger,
    );
  });

  Future<List<String>> pumpKeys(WidgetTester tester) async {
    final heard = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                const TextField(),
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => const Text('Dialog'),
                  ),
                  child: const Text('Open'),
                ),
                AppSelectionBar(
                  count: 1,
                  onSelectAll: () => heard.add('all'),
                  onExtend: (step) => heard.add('extend $step'),
                  actions: const [],
                  onClose: () => heard.add('close'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return heard;
  }

  Future<void> selectAll(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  }

  testWidgets('Ctrl+A selects everything shown and Esc leaves', (tester) async {
    final heard = await pumpKeys(tester);

    await selectAll(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);

    expect(heard, ['all', 'close']);
  });

  testWidgets('Shift arrows move the range and plain arrows do not', (
    tester,
  ) async {
    final heard = await pumpKeys(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);

    expect(heard, ['extend 1', 'extend -1']);
  });

  testWidgets('typing keeps Ctrl+A and Esc for the field', (tester) async {
    final heard = await pumpKeys(tester);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    await selectAll(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);

    expect(heard, isEmpty);
  });

  testWidgets('Esc over a dialog closes the dialog, not the picking', (
    tester,
  ) async {
    final heard = await pumpKeys(tester);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Dialog'), findsNothing);
    expect(heard, isEmpty);
  });
}
