import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_create_button.dart';
import 'package:verqis_client/shared/widgets/app_menu.dart';
import 'package:verqis_client/shared/widgets/screen_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<String>> pumpBlock(
    WidgetTester tester, {
    bool busy = false,
  }) async {
    final pressed = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: ScreenBarBlock(
              offer: BarOffer(
                actions: [
                  AppScreenAction(
                    icon: AppIcons.measure,
                    tooltip: 'Measure',
                    busy: busy,
                    onPressed: () => pressed.add('Measure'),
                  ),
                ],
                create: [
                  AppMenuItem(label: 'Server', onSelected: () {}),
                  AppMenuItem(label: 'Group', onSelected: () {}),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return pressed;
  }

  testWidgets('the actions come first and the create disc closes the pill', (
    tester,
  ) async {
    final pressed = await pumpBlock(tester);

    expect(
      tester.getRect(find.byTooltip('Measure')).right,
      tester.getRect(find.byType(AppCreateButton)).left,
    );
    await tester.tap(find.byTooltip('Measure'));
    expect(pressed, ['Measure']);
  });

  testWidgets('a busy action turns and takes no press', (tester) async {
    final pressed = await pumpBlock(tester, busy: true);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byIcon(AppIcons.measure), findsNothing);
    await tester.tap(find.byTooltip('Measure'));
    expect(pressed, isEmpty);
  });
}
