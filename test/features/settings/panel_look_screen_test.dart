import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/panel_frame.dart';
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

    final row = find.text(l10n.panelLookSettingsMessage);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text(l10n.panelFrameApart), findsOneWidget);
  });

  testWidgets('the tile picked is how the panel stands', (tester) async {
    final container = await pumpScreen(tester, AppRoutes.panelLook);
    expect(container.read(panelFrameControllerProvider), PanelFrame.attached);

    await tester.tap(find.text(l10n.panelFrameCentre));
    await tester.pumpAndSettle();

    expect(container.read(panelFrameControllerProvider), PanelFrame.centre);
    expect(
      tester.getSemantics(find.bySemanticsLabel(l10n.panelFrameCentre)),
      isSemantics(
        label: l10n.panelFrameCentre,
        isButton: true,
        isSelected: true,
        hasTapAction: true,
      ),
    );
  });

  testWidgets('the labels switch is the panel folded', (tester) async {
    final container = await pumpScreen(tester, AppRoutes.panelLook);

    await tester.tap(find.text(l10n.panelLookLabels));
    await tester.pumpAndSettle();

    expect(container.read(sidebarCollapsedControllerProvider), isTrue);
  });

  testWidgets('the width slider is the list beside the screen, reset to 360', (
    tester,
  ) async {
    final container = await pumpScreen(tester, AppRoutes.panelLook);
    final slider = find.byType(Slider);
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    expect(find.text(l10n.paneListWidthReset), findsNothing);

    await tester.drag(slider, const Offset(1000, 0));
    await tester.pumpAndSettle();
    expect(container.read(paneListWidthControllerProvider), 600);
    expect(find.text('600'), findsOneWidget);

    await tester.tap(find.text(l10n.paneListWidthReset));
    await tester.pumpAndSettle();
    expect(container.read(paneListWidthControllerProvider), 360);
    expect(find.text(l10n.paneListWidthReset), findsNothing);
  });
}
