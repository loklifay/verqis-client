import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_create_button.dart';
import 'package:verqis_client/shared/widgets/app_menu.dart';
import 'package:verqis_client/shared/widgets/interface_scale.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<String>> pumpButton(
    WidgetTester tester, {
    Alignment at = Alignment.bottomRight,
  }) async {
    final chosen = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: at,
            child: AppCreateButton(
              items: [
                for (final label in const ['Server', 'Group'])
                  AppMenuItem(
                    label: label,
                    onSelected: () => chosen.add(label),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return chosen;
  }

  testWidgets('a press unfolds the items and a choice runs once it closes', (
    tester,
  ) async {
    final chosen = await pumpButton(tester);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Group'));
    await tester.pumpAndSettle();

    expect(chosen, ['Group']);
    expect(find.text('Server'), findsNothing);
  });

  testWidgets('the items rise above a disc low in the window', (tester) async {
    await pumpButton(tester);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();

    final disc = tester.getRect(find.byTooltip('Add'));
    expect(tester.getRect(find.text('Group')).bottom, lessThan(disc.top));
    expect(
      tester.getRect(find.text('Server')).bottom,
      lessThan(tester.getRect(find.text('Group')).top),
    );
  });

  testWidgets('the items drop below a disc high in the window', (tester) async {
    await pumpButton(tester, at: Alignment.topRight);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();

    expect(
      tester.getRect(find.text('Server')).top,
      greaterThan(tester.getRect(find.byTooltip('Add')).bottom),
    );
  });

  testWidgets('the rows stand in one card in line with the disc', (
    tester,
  ) async {
    await pumpButton(tester);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();

    Rect card(String label) => tester.getRect(
      find
          .ancestor(of: find.text(label), matching: find.byType(Material))
          .first,
    );
    final disc = tester.getRect(find.byTooltip('Add'));
    expect(card('Group'), card('Server'));
    expect(card('Group').right, disc.right);
    expect(card('Group').bottom, disc.top - const AppSpacing().xs);
  });

  testWidgets('a single item runs on the press and names the disc', (
    tester,
  ) async {
    final chosen = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: AppCreateButton(
            items: [
              AppMenuItem(label: 'Rule', onSelected: () => chosen.add('Rule')),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('Rule'));
    await tester.pumpAndSettle();

    expect(chosen, ['Rule']);
  });

  testWidgets('escape folds the items without a choice', (tester) async {
    final chosen = await pumpButton(tester);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Server'), findsNothing);
    expect(chosen, isEmpty);
  });

  Future<List<String>> pumpGrouped(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    final chosen = <String>[];
    AppMenuItem item(String label) =>
        AppMenuItem(label: label, onSelected: () => chosen.add(label));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark)
            .copyWith(platform: platform),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: AppCreateButton(
              items: [
                item('Rule'),
                item('Group'),
                const AppMenuDivider(),
                item('From a file'),
              ],
            ),
          ),
        ),
      ),
    );
    return chosen;
  }

  testWidgets('a divider parts the kinds of item', (tester) async {
    await pumpGrouped(tester);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();

    final divider = tester.getRect(find.byType(Divider));
    expect(divider.top, greaterThan(tester.getRect(find.text('Group')).bottom));
    expect(
      divider.bottom,
      lessThan(tester.getRect(find.text('From a file')).top),
    );
    final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
    expect(barrier.color?.a ?? 0, greaterThan(0));
  });

  testWidgets('a digit picks its row on the desktop, where the rows show it', (
    tester,
  ) async {
    final chosen = await pumpGrouped(tester, platform: TargetPlatform.windows);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.pumpAndSettle();
    expect(chosen, ['From a file']);
  });

  testWidgets('the desktop does not dim the window under the card', (
    tester,
  ) async {
    await pumpGrouped(tester, platform: TargetPlatform.windows);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();

    final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
    expect(barrier.color?.a ?? 0, 0);
  });

  testWidgets('control and N open it from the keyboard', (tester) async {
    await pumpGrouped(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(find.text('Rule'), findsOneWidget);
  });

  Future<void> pumpPhone(
    WidgetTester tester, {
    required int count,
    double scale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 420);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => InterfaceScale(
          scale: scale,
          child: child ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: AppCreateButton(
                items: [
                  for (var index = 1; index <= count; index++)
                    AppMenuItem(label: 'Item $index', onSelected: () {}),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Rect cardOf(WidgetTester tester, String label) => tester.getRect(
    find.ancestor(of: find.text(label), matching: find.byType(Material)).first,
  );

  testWidgets('the card is as wide as its rows, not the room beside the disc', (
    tester,
  ) async {
    await pumpPhone(tester, count: 2);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();

    final card = cardOf(tester, 'Item 1');
    expect(card.left, greaterThan(100));
    expect(card.right, tester.getRect(find.byTooltip('Add')).right);
  });

  testWidgets('a card taller than the room stops short of the status bar', (
    tester,
  ) async {
    await pumpPhone(tester, count: 12);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();

    final card = cardOf(tester, 'Item 1');
    final disc = tester.getRect(find.byTooltip('Add'));
    expect(card.top, 24 + const AppSpacing().sm);
    expect(card.bottom, disc.top - const AppSpacing().xs);
    await tester.drag(find.text('Item 1'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Item 12')).bottom, lessThan(disc.top));
  });

  testWidgets('a scaled interface still unfolds the card at the disc', (
    tester,
  ) async {
    await pumpPhone(tester, count: 2, scale: 1.25);

    final disc = tester.getRect(find.byTooltip('Add'));
    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();

    final card = cardOf(tester, 'Item 1');
    expect(card.right, disc.right);
    expect(card.bottom, disc.top - const AppSpacing().xs * 1.25);
  });
}
