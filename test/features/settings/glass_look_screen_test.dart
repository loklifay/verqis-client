import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/glass_providers.dart';
import 'package:verqis_client/domain/settings/glass_look.dart';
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

    final row = find.text(l10n.glassLookSettingsMessage);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text(l10n.glassRecipeClearCaption), findsOneWidget);
  });

  testWidgets('a recipe and the edges picked are what Glass wears', (
    tester,
  ) async {
    final container = await pumpScreen(tester, AppRoutes.glassLook);
    await container
        .read(themeSlotControllerProvider(Brightness.dark).notifier)
        .select(BuiltInTheme.glassBlack.name);
    await tester.pumpAndSettle();

    final liquid = find.text(l10n.glassRecipeLiquid);
    await tester.ensureVisible(liquid);
    await tester.pumpAndSettle();
    await tester.tap(liquid);
    await tester.pumpAndSettle();
    final cards = find.text(l10n.glassPartCards);
    await tester.ensureVisible(cards);
    await tester.pumpAndSettle();
    await tester.tap(cards);
    await tester.pumpAndSettle();

    expect(
      container.read(themeGlassProvider(Brightness.dark)),
      const GlassLook(recipe: GlassRecipe.liquid)
          .withEdge(GlassPart.cards, on: false),
    );
  });
}
