import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_hint.dart';

const String _title = 'Names decide every connection';
const String _text =
    'A rule on a name is checked against the name the connection gave. Until '
    'it gives one, the connection follows the rule for its address.';

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool reduceMotion = false,
    TextDirection direction = TextDirection.ltr,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(palette: AppColors.dark),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(width: 360, child: child),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('it unfolds its paragraph in place and folds it again', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(
      tester,
      const ProviderScope(
        child: AppHint(title: _title, text: _text),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(_text), findsNothing);
    expect(
      tester.getSemantics(find.text(_title)),
      matchesSemantics(
        label: _title,
        isButton: true,
        hasExpandedState: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

    await tester.tap(find.text(_title));
    await tester.pumpAndSettle();
    expect(find.text(_text), findsOneWidget);
    expect(find.byIcon(AppIcons.collapse), findsOneWidget);
    expect(
      tester.getSemantics(find.text(_title)),
      matchesSemantics(
        label: _title,
        isButton: true,
        hasExpandedState: true,
        isExpanded: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    await tester.tap(find.text(_title));
    await tester.pumpAndSettle();
    expect(find.text(_text), findsNothing);
    handle.dispose();
  });

  testWidgets('a hint without a paragraph is a line and nothing to press', (
    tester,
  ) async {
    await pump(tester, const ProviderScope(child: AppHint(title: _title)));

    expect(find.byIcon(AppIcons.expand), findsNothing);
    expect(find.byType(InkWell), findsNothing);
  });

  testWidgets('one it was told to remember stays unfolded for the session', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    Widget hint() => UncontrolledProviderScope(
      container: container,
      child: const AppHint(title: _title, text: _text, rememberAs: 'names'),
    );

    await pump(tester, hint());
    await tester.tap(find.text(_title));
    await tester.pumpAndSettle();

    await pump(tester, const SizedBox.shrink());
    await pump(tester, hint());
    await tester.pumpAndSettle();

    expect(find.text(_text), findsOneWidget);
  });

  testWidgets('the paragraph lines up after the icon on either side', (
    tester,
  ) async {
    for (final direction in TextDirection.values) {
      await pump(
        tester,
        ProviderScope(
          child: AppHint(key: ValueKey(direction), title: _title, text: _text),
        ),
        direction: direction,
        reduceMotion: true,
      );
      await tester.tap(find.text(_title));
      await tester.pump();
      await tester.pump();

      final title = tester.getRect(find.text(_title));
      final paragraph = tester.getRect(find.text(_text));
      expect(
        direction == TextDirection.ltr
            ? paragraph.left - title.left
            : title.right - paragraph.right,
        closeTo(0, 0.5),
      );
    }
  });

  testWidgets('a paragraph of values unfolds covered by its category', (
    tester,
  ) async {
    const examples = 'youtube.com, 10.0.0.0/8';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyHidesProvider(PrivacyCategory.rules).overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          home: const Scaffold(
            body: AppHint(
              title: 'Examples',
              text: examples,
              textPrivacy: PrivacyCategory.rules,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Examples'));
    await tester.pumpAndSettle();

    expect(find.text(examples), findsNothing);
    expect(find.textContaining('•'), findsOneWidget);
  });
}
