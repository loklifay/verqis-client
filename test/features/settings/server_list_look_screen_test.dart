import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/domain/settings/server_list_look.dart';
import 'package:verqis_client/features/servers/server_list_look_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'look_screen.dart';

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  testWidgets('the ping picked is how the rows draw it, its colour only with '
      'a figure', (tester) async {
    final container = await pumpScreen(tester, AppRoutes.serverListLook);
    AppSwitchTile tint() => tester.widget<AppSwitchTile>(
      find.widgetWithText(AppSwitchTile, l10n.serverListTintedFigure),
    );
    ServerListLook look() => container.read(serverListLookControllerProvider);
    Future<void> press(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await press(l10n.serverListPingFigure);
    expect(look().pingStyle, PingStyle.figure);
    final tinted = look().tintedFigure;
    await press(l10n.serverListTintedFigure);
    expect(look().tintedFigure, !tinted);

    await press(l10n.serverListPingBars);
    expect(look().pingStyle, PingStyle.bars);
    expect(tint().onChanged, isNull);
  });
}
