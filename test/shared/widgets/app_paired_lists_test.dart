import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_paired_lists.dart';

void main() {
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late AppLocalizations l10n;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  tearDown(() => container.dispose());

  /// Room for two lists of 520 and some to spare: the split runs 33..67.
  Future<void> pumpLists(
    WidgetTester tester, {
    TextDirection direction = TextDirection.ltr,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 600);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Directionality(
            textDirection: direction,
            child: const Scaffold(
              body: AppPairedLists(
                start: [SliverToBoxAdapter(child: Text('outside'))],
                end: [SliverToBoxAdapter(child: Text('categories'))],
                column: EdgeInsets.zero,
                bottom: EdgeInsets.zero,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Finder divider() => find.bySemanticsLabel(l10n.pairedListsDivider);

  double startWidth(WidgetTester tester) =>
      tester.getSize(find.byType(CustomScrollView).first).width;

  int? saved() => preferences.getInt('appearance.pairedListsSplit');

  testWidgets('a double click brings a dragged divider back to the middle', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpLists(tester);
    final middle = startWidth(tester);

    await tester.drag(
      divider(),
      const Offset(-800, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(startWidth(tester), lessThan(middle));
    expect(saved(), 33);

    await tester.tap(divider(), kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(divider(), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(startWidth(tester), middle);
    expect(saved(), 50);
    expect(container.read(pairedListsSplitControllerProvider), 50);
    handle.dispose();
  });

  testWidgets('arrows move a focused divider by the reading side, Home and '
      'Enter centre it', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpLists(tester, direction: TextDirection.rtl);
    expect(
      tester.getSemantics(divider()),
      matchesSemantics(
        label: l10n.pairedListsDivider,
        value: '50%',
        increasedValue: '52%',
        decreasedValue: '48%',
        isSlider: true,
        isFocusable: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        hasFocusAction: true,
        customActions: [
          CustomSemanticsAction(label: l10n.pairedListsDividerCenter),
        ],
      ),
    );

    Focus.of(
      tester.element(
        find.descendant(
          of: find.byType(FocusableActionDetector),
          matching: find.byType(GestureDetector),
        ),
      ),
    ).requestFocus();
    await tester.pump();

    // The start list stands on the right, so going right narrows it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(saved(), 48);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(saved(), 58);

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(saved(), 50);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(saved(), 50);
    handle.dispose();
  });
}
