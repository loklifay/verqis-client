import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/platform/haptics.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';

import 'hold.dart';

const String _label = 'Delete 2 copies';

class _HeardHaptics extends HapticsController {
  final List<AppHaptic> played = [];

  @override
  bool build() => true;

  @override
  void play(AppHaptic haptic) => played.add(haptic);
}

void main() {
  late List<String> confirmed;
  late _HeardHaptics haptics;

  setUp(() {
    confirmed = [];
    haptics = _HeardHaptics();
  });

  Future<void> pumpButton(
    WidgetTester tester, {
    bool reduceMotion = false,
    bool scrolled = false,
    bool loading = false,
    TextDirection direction = TextDirection.ltr,
  }) async {
    final button = AppHoldButton(
      label: _label,
      loading: loading,
      onConfirmed: () => confirmed.add('confirmed'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [hapticsControllerProvider.overrideWith(() => haptics)],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduceMotion),
            child: Directionality(
              textDirection: direction,
              child: Scaffold(
                body: scrolled
                    ? ListView(children: [button])
                    : Center(child: SizedBox(width: 320, child: button)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder button() => find.text(_label);

  double filled(WidgetTester tester) =>
      tester
          .widget<FractionallySizedBox>(find.byType(FractionallySizedBox))
          .widthFactor ??
      0;

  testWidgets('a full hold confirms once and plays the haptic', (tester) async {
    await pumpButton(tester);

    await tester.holdToConfirm(button());
    await tester.pumpAndSettle();

    expect(confirmed, ['confirmed']);
    expect(haptics.played, [AppHaptic.press]);
    expect(filled(tester), 0);
  });

  testWidgets('holding past the end confirms only once', (tester) async {
    await pumpButton(tester);

    await tester.holdToConfirm(
      button(),
      duration: AppHoldButton.holdDuration * 3,
    );
    await tester.pumpAndSettle();

    expect(confirmed, ['confirmed']);
  });

  testWidgets('inside a scrollable a full hold confirms all the same', (
    tester,
  ) async {
    await pumpButton(tester, scrolled: true);

    await tester.holdToConfirm(button());
    await tester.pumpAndSettle();

    expect(confirmed, ['confirmed']);
  });

  testWidgets('let go early, it drains, does nothing and says to hold', (
    tester,
  ) async {
    await pumpButton(tester);
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));

    final gesture = await tester.startGesture(tester.getCenter(button()));
    await tester.pump();
    await tester.pump(AppHoldButton.holdDuration ~/ 2);
    expect(filled(tester), closeTo(0.5, 0.05));

    await gesture.up();
    await tester.pumpAndSettle();

    expect(confirmed, isEmpty);
    expect(filled(tester), 0);
    expect(find.text(l10n.commonHoldToConfirm), findsOneWidget);
  });

  testWidgets('taken out of the tree under a finger, it goes quietly', (
    tester,
  ) async {
    await pumpButton(tester);
    final gesture = await tester.startGesture(tester.getCenter(button()));
    await tester.pump();
    await tester.pump(AppHoldButton.holdDuration ~/ 2);

    await tester.pumpWidget(const SizedBox.shrink());
    await gesture.up();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(confirmed, isEmpty);
  });

  testWidgets('the fill starts from the start edge on either side', (
    tester,
  ) async {
    for (final direction in TextDirection.values) {
      await pumpButton(tester, direction: direction);
      final gesture = await tester.startGesture(tester.getCenter(button()));
      await tester.pump();
      await tester.pump(AppHoldButton.holdDuration ~/ 2);

      final fill = find.descendant(
        of: find.byType(FractionallySizedBox),
        matching: find.byType(ColoredBox),
      );
      final track = find.byType(FractionallySizedBox);
      final edge = direction == TextDirection.ltr
          ? tester.getTopLeft(fill).dx - tester.getTopLeft(track).dx
          : tester.getTopRight(track).dx - tester.getTopRight(fill).dx;
      expect(edge, closeTo(0, 0.01));

      await gesture.up();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('reduced motion keeps the delay: it is safety, not motion', (
    tester,
  ) async {
    await pumpButton(tester, reduceMotion: true);

    await tester.holdToConfirm(
      button(),
      duration: AppHoldButton.holdDuration ~/ 2,
    );
    expect(confirmed, isEmpty);

    await tester.holdToConfirm(button());
    expect(confirmed, ['confirmed']);
  });

  testWidgets('a held key confirms, its repeats count for nothing', (
    tester,
  ) async {
    await pumpButton(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.pump();
    await tester.pump(AppHoldButton.holdDuration ~/ 2);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(confirmed, isEmpty);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    for (var repeat = 0; repeat < 4; repeat++) {
      await tester.pump(AppHoldButton.holdDuration ~/ 3);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(confirmed, ['confirmed']);
  });

  testWidgets('while its work runs it spins and takes no hold', (tester) async {
    await pumpButton(tester, loading: true);

    expect(find.byType(AppButtonSpinner), findsOneWidget);

    await tester.holdToConfirm(button());
    await tester.pump();

    expect(confirmed, isEmpty);
    expect(filled(tester), 0);
  });

  testWidgets('a screen reader asks in a dialog instead of holding', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpButton(tester);

    expect(
      tester.getSemantics(find.bySemanticsLabel(_label)),
      matchesSemantics(
        label: _label,
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
      ),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

    tester.semantics.tap(find.semantics.byLabel(_label));
    await tester.pumpAndSettle();
    expect(find.byType(AppDialog), findsOneWidget);

    // The dialog is the question already: its own hold takes a reader's tap.
    tester.semantics.tap(find.semantics.byLabel(_label).last);
    await tester.pumpAndSettle();

    expect(confirmed, ['confirmed']);
    expect(find.byType(AppDialog), findsNothing);
    handle.dispose();
  });
}
