import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/domain/settings/settings_tiles_skin.dart';
import 'package:verqis_client/features/settings/settings_tiles_skin_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'look_screen.dart';

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  testWidgets('the skins section of the appearance leads to the screen', (
    tester,
  ) async {
    await pumpScreen(tester, AppRoutes.appearance);

    final row = find.text(l10n.settingsTilesLook);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text(l10n.settingsTilesSkinWells), findsOneWidget);
  });

  testWidgets('the row picked is how the tiles are drawn', (tester) async {
    final container = await pumpScreen(tester, AppRoutes.settingsTilesLook);

    await tester.tap(find.text(l10n.settingsTilesSkinFigures));
    await tester.pumpAndSettle();

    expect(
      container.read(settingsTilesSkinControllerProvider),
      SettingsTilesSkin.figures,
    );
  });

  testWidgets('every skin draws its preview within the tiles', (tester) async {
    final container = await pumpScreen(tester, AppRoutes.settingsTilesLook);

    for (final skin in SettingsTilesSkin.values) {
      await container
          .read(settingsTilesSkinControllerProvider.notifier)
          .set(skin);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: skin.name);
    }
  });
}
