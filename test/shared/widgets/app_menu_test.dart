import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_menu.dart';
import 'package:verqis_client/shared/widgets/interface_scale.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<String>> pumpRow(
    WidgetTester tester, {
    bool opensOnTap = false,
  }) async {
    final chosen = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Scaffold(
          body: AppMenuAnchor(
            opensOnTap: opensOnTap,
            entries: [
              AppMenuItem(
                label: 'Daily',
                onSelected: () => chosen.add('Daily'),
              ),
            ],
            child: const AppListTile(title: 'Interval'),
          ),
        ),
      ),
    );
    return chosen;
  }

  testWidgets('a row whose action is the menu opens it on a press', (
    tester,
  ) async {
    final chosen = await pumpRow(tester, opensOnTap: true);

    await tester.tap(find.text('Interval'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Daily'));
    await tester.pumpAndSettle();

    expect(chosen, ['Daily']);
  });

  testWidgets('such a row opens the menu from the keyboard', (tester) async {
    await pumpRow(tester, opensOnTap: true);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('Daily'), findsOneWidget);
  });

  testWidgets('a dialog a row opens from the keyboard keeps the focus', (
    tester,
  ) async {
    final inDialog = FocusNode();
    addTearDown(inDialog.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => AppMenuAnchor(
              opensOnTap: true,
              entries: [
                AppMenuItem(
                  label: 'Rename',
                  onSelected: () => showDialog<void>(
                    context: context,
                    builder: (_) => Dialog(
                      child: Focus(
                        focusNode: inDialog,
                        autofocus: true,
                        child: const Text('Name'),
                      ),
                    ),
                  ),
                ),
              ],
              child: const AppListTile(title: 'Server'),
            ),
          ),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('Name'), findsOneWidget);
    expect(inDialog.hasPrimaryFocus, isTrue);
  });

  testWidgets('a choice row shows a chevron and opens on a press', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Scaffold(
          body: AppMenuTile(
            title: 'Interval',
            entries: [AppMenuItem(label: 'Daily', onSelected: () {})],
          ),
        ),
      ),
    );

    expect(find.byIcon(AppIcons.expand), findsOneWidget);

    await tester.tap(find.text('Interval'));
    await tester.pumpAndSettle();

    expect(find.text('Daily'), findsOneWidget);
  });

  testWidgets('a plain row keeps the menu for a long press', (tester) async {
    await pumpRow(tester);

    await tester.tap(find.text('Interval'));
    await tester.pumpAndSettle();
    expect(find.text('Daily'), findsNothing);

    await tester.longPress(find.text('Interval'));
    await tester.pumpAndSettle();
    expect(find.text('Daily'), findsOneWidget);
  });

  Future<void> pumpCorner(WidgetTester tester, {double scale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        builder: (context, child) => InterfaceScale(
          scale: scale,
          child: child ?? const SizedBox.shrink(),
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: SizedBox.square(
              dimension: 40,
              child: AppMenuAnchor(
                entries: [
                  for (final label in const ['Copy', 'Move', 'Delete'])
                    AppMenuItem(label: label, onSelected: () {}),
                ],
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Rect menuOf(WidgetTester tester) => tester.getRect(
    find.ancestor(of: find.text('Copy'), matching: find.byType(Material)).first,
  );

  testWidgets('a menu pressed in the corner opens back toward the room', (
    tester,
  ) async {
    await pumpCorner(tester);
    final press = tester.getCenter(find.byType(AppMenuAnchor));

    await tester.longPressAt(press);
    await tester.pumpAndSettle();

    final menu = menuOf(tester);
    expect(menu.bottomRight, press);
    expect(menu.left, greaterThanOrEqualTo(0));
    expect(menu.top, greaterThanOrEqualTo(0));
  });

  testWidgets('a scaled interface opens the menu at the press', (tester) async {
    await pumpCorner(tester, scale: 1.5);
    final press = tester.getCenter(find.byType(AppMenuAnchor));

    await tester.longPressAt(press);
    await tester.pumpAndSettle();

    final corner = menuOf(tester).bottomRight;
    expect(corner.dx, moreOrLessEquals(press.dx));
    expect(corner.dy, moreOrLessEquals(press.dy));
  });
}
