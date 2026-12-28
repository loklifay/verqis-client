import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/glass_providers.dart';
import 'package:verqis_client/domain/settings/glass_look.dart';
import 'package:verqis_client/domain/settings/home_list_look.dart';
import 'package:verqis_client/domain/settings/server_list_look.dart';
import 'package:verqis_client/features/servers/home_list_look_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'look_screen.dart';

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  testWidgets('a glass theme gives the list its own edge', (tester) async {
    final container = await pumpScreen(tester, AppRoutes.homeListLook);
    expect(find.text(l10n.glassEdge), findsNothing);

    await container
        .read(themeModeControllerProvider.notifier)
        .select(ThemeMode.dark);
    await container
        .read(themeSlotControllerProvider(Brightness.dark).notifier)
        .select(BuiltInTheme.glassBlack.name);
    await tester.pumpAndSettle();
    final edge = find.text(l10n.glassEdge);
    await tester.ensureVisible(edge);
    await tester.pumpAndSettle();
    await tester.tap(edge);
    await tester.pumpAndSettle();

    final glass = container.read(themeGlassProvider(Brightness.dark));
    expect(glass?.rims(GlassPart.homeList), isFalse);
    expect(glass?.rims(GlassPart.cards), isTrue);
  });

  testWidgets('rows borrowed from the servers list grey the ping, and bars '
      'alone grey its colour', (tester) async {
    final container = await pumpScreen(tester, AppRoutes.homeListLook);
    final look = container.read(homeListLookControllerProvider.notifier);
    final styles = find.byType(AppChoiceTiles<PingStyle>);
    final tint = find.widgetWithText(
      AppSwitchTile,
      l10n.serverListTintedFigure,
    );
    (bool, bool) offered() => (
      tester.widget<AppChoiceTiles<PingStyle>>(styles).onChanged != null,
      tester.widget<AppSwitchTile>(tint).onChanged != null,
    );

    await look.setSkin(HomeListSkin.serverList);
    await tester.pumpAndSettle();
    expect(offered(), (false, false));

    await look.setSkin(HomeListSkin.dense);
    await look.setPingStyle(PingStyle.mixed);
    await tester.pumpAndSettle();
    expect(offered(), (true, true));

    final bars = find.text(l10n.serverListPingBars);
    await tester.ensureVisible(bars);
    await tester.pumpAndSettle();
    await tester.tap(bars);
    await tester.pumpAndSettle();
    expect(
      container.read(homeListLookControllerProvider).pingStyle,
      PingStyle.bars,
    );
    expect(offered(), (true, false));
  });
}
