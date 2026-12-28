import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_date_picker.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const Size _phone = Size(400, 800);

final DateTime _first = DateTime(2026, 3, 10);
final DateTime _initial = DateTime(2026, 3, 15);
final DateTime _last = DateTime(2026, 5, 20);

class _Answer {
  bool closed = false;
  DateTime? day;
}

void main() {
  /// A phone with the calendar open on the fifteenth of March, which may be
  /// picked from the tenth of March to the twentieth of May.
  Future<_Answer> pumpOpen(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _phone;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SizedBox.expand()),
        ),
      ),
    );

    final answer = _Answer();
    unawaited(
      showAppDatePicker(
        context: tester.element(find.byType(Scaffold)),
        initialDate: _initial,
        firstDate: _first,
        lastDate: _last,
      ).then((day) {
        answer
          ..closed = true
          ..day = day;
      }),
    );
    await tester.pumpAndSettle();
    return answer;
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  AppGlyphButton monthButton(WidgetTester tester, String tooltip) =>
      tester.widget<AppGlyphButton>(
        find.ancestor(
          of: find.byTooltip(tooltip),
          matching: find.byType(AppGlyphButton),
        ),
      );

  group('picking a day', () {
    testWidgets('the day tapped is the day answered', (tester) async {
      final answer = await pumpOpen(tester);
      await tap(tester, find.text('20'));
      await tap(tester, find.text('Done'));

      expect(answer.day, DateTime(2026, 3, 20));
      expect(find.byType(AppDialog), findsNothing);
    });

    testWidgets('a day before the range cannot be chosen', (tester) async {
      final answer = await pumpOpen(tester);
      await tap(tester, find.text('5'));
      await tap(tester, find.text('Done'));

      expect(answer.day, _initial);
    });

    testWidgets('cancel answers nothing', (tester) async {
      final answer = await pumpOpen(tester);
      await tap(tester, find.text('20'));
      await tap(tester, find.text('Cancel'));

      expect(answer.closed, isTrue);
      expect(answer.day, isNull);
    });
  });

  group('turning months', () {
    testWidgets('stops at the months of the range', (tester) async {
      await pumpOpen(tester);
      expect(find.text('March 2026'), findsOneWidget);
      expect(monthButton(tester, 'Previous month').onPressed, isNull);

      await tap(tester, find.byTooltip('Next month'));
      await tap(tester, find.byTooltip('Next month'));

      expect(find.text('May 2026'), findsOneWidget);
      expect(monthButton(tester, 'Next month').onPressed, isNull);
    });

    testWidgets('a day after the range cannot be chosen', (tester) async {
      final answer = await pumpOpen(tester);
      await tap(tester, find.byTooltip('Next month'));
      await tap(tester, find.byTooltip('Next month'));
      await tap(tester, find.text('25'));
      await tap(tester, find.text('Done'));

      expect(answer.day, _initial);
    });
  });

  group('from the keyboard', () {
    testWidgets('arrows move the day and Enter picks it', (tester) async {
      final answer = await pumpOpen(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.enter);

      expect(answer.day, DateTime(2026, 3, 23));
    });

    testWidgets('an arrow out of the range leaves the day', (tester) async {
      final answer = await pumpOpen(tester);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await tap(tester, find.text('Done'));

      expect(answer.day, _initial);
    });

    testWidgets('a step into the next month turns the page', (tester) async {
      await pumpOpen(tester);
      for (var week = 0; week < 3; week++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }

      expect(find.text('April 2026'), findsOneWidget);
    });
  });

  testWidgets('every day is named in full and the chosen one says so', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpOpen(tester);

    expect(
      tester.getSemantics(find.bySemanticsLabel('Sunday, March 15, 2026')),
      matchesSemantics(
        label: 'Sunday, March 15, 2026',
        isButton: true,
        isSelected: true,
        hasSelectedState: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Thursday, March 5, 2026')),
      matchesSemantics(
        label: 'Thursday, March 5, 2026',
        isButton: true,
        hasSelectedState: true,
        hasEnabledState: true,
      ),
    );
    semantics.dispose();
  });
}
