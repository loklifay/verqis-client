import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/features/icons/icon_picker.dart';
import 'package:verqis_client/features/icons/chosen_icon_view.dart';
import 'package:verqis_client/shared/widgets/app_empty_state.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [
        flagCountriesProvider.overrideWith((ref) async => ['de', 'fr', 'gb']),
      ],
    );
  });

  tearDown(() => container.dispose());

  /// A phone, where the picker comes up as a bottom sheet.
  Future<void> openPicker(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  showIconPicker(
                    context: context,
                    title: 'Icon',
                    selected: null,
                    onPicked: (_) async => const Result.success(null),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> showKeyboard(WidgetTester tester, {required bool shown}) async {
    tester.view.viewInsets = shown
        ? const FakeViewPadding(bottom: 320)
        : FakeViewPadding.zero;
    await tester.pumpAndSettle();
  }

  double fieldTop(WidgetTester tester) =>
      tester.getRect(find.byType(AppTextField)).top;

  double flagTop(WidgetTester tester, String country) => tester
      .getRect(
        find.byWidgetPredicate(
          (widget) => widget is FlagView && widget.countryCode == country,
        ),
      )
      .top;

  bool fieldFocused(WidgetTester tester) =>
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus;

  testWidgets(
    'with the keyboard up the flags found stand alone above the search',
    (tester) async {
      await openPicker(tester);
      expect(find.byType(ChosenIconView), findsWidgets);
      expect(fieldTop(tester), lessThan(flagTop(tester, 'de')));

      await tester.tap(find.byType(AppTextField));
      await showKeyboard(tester, shown: true);
      expect(fieldFocused(tester), isTrue);
      await tester.enterText(find.byType(AppTextField), 'f');
      await tester.pumpAndSettle();

      expect(find.byType(ChosenIconView), findsNothing);
      expect(find.byType(FlagView), findsOneWidget);
      expect(flagTop(tester, 'fr'), lessThan(fieldTop(tester)));
    },
  );

  testWidgets(
    'narrowing the search down to nothing leaves the sheet in place',
    (tester) async {
      await openPicker(tester);
      await tester.tap(find.byType(AppTextField));
      await showKeyboard(tester, shown: true);
      final titleTop = tester.getRect(find.text('Icon')).top;

      await tester.enterText(find.byType(AppTextField), 'x');
      await tester.pumpAndSettle();

      expect(find.byType(FlagView), findsNothing);
      expect(find.byType(AppEmptyState), findsOneWidget);
      expect(tester.getRect(find.text('Icon')).top, titleTop);
    },
  );

  testWidgets('the keyboard going away brings the symbols back, search kept', (
    tester,
  ) async {
    await openPicker(tester);
    await tester.tap(find.byType(AppTextField));
    await showKeyboard(tester, shown: true);
    await tester.enterText(find.byType(AppTextField), 'g');
    await tester.pumpAndSettle();

    await showKeyboard(tester, shown: false);

    expect(find.byType(ChosenIconView), findsWidgets);
    expect(find.byType(FlagView), findsOneWidget);
    expect(fieldTop(tester), lessThan(flagTop(tester, 'gb')));
    expect(find.text('g'), findsOneWidget);
  });
}
