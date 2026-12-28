import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/domain/settings/modal_look.dart';
import 'package:verqis_client/features/settings/modal_look_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_modal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'look_screen.dart';

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  tearDown(ModalAnchors.forget);

  testWidgets('the skins section of the appearance leads to the screen', (
    tester,
  ) async {
    await pumpScreen(tester, AppRoutes.appearance);

    final row = find.text(l10n.modalLookSettings);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text(l10n.modalLookCommon), findsOneWidget);
  });

  testWidgets('a skin picked brings its own choices in place of the last', (
    tester,
  ) async {
    final container = await pumpScreen(tester, AppRoutes.modalLook);
    expect(find.text(l10n.modalDockFullWidth), findsOneWidget);

    final glass = find.text(l10n.modalSkinGlass);
    await tester.ensureVisible(glass);
    await tester.pumpAndSettle();
    await tester.tap(glass);
    await tester.pumpAndSettle();

    expect(container.read(modalLookControllerProvider).skin, ModalSkin.glass);
    expect(find.text(l10n.modalGlassBlur), findsOneWidget);
    expect(find.text(l10n.modalDockFullWidth), findsNothing);
  });

  testWidgets('a wide window offers no shape its dock does not take', (
    tester,
  ) async {
    AppSwitchTile tile(String title) =>
        tester.widget<AppSwitchTile>(find.widgetWithText(AppSwitchTile, title));
    await pumpScreen(tester, AppRoutes.modalLook);
    expect(tile(l10n.modalDockFullWidth).onChanged, isNotNull);

    tester.view.physicalSize = const Size(1400, 2400);
    await tester.pumpAndSettle();

    expect(tile(l10n.modalDockFullWidth).onChanged, isNull);
    expect(tile(l10n.modalDockToBottom).onChanged, isNull);
    expect(tile(l10n.modalDockSubject).onChanged, isNotNull);
  });

  testWidgets('a tried confirmation is a real dialog and closes on cancel', (
    tester,
  ) async {
    await pumpScreen(tester, AppRoutes.modalLook);
    final drawn = find.byType(AppDialog).evaluate().length;

    final tried = find.text(l10n.modalTryConfirm);
    await tester.ensureVisible(tried);
    await tester.pumpAndSettle();
    await tester.tap(tried);
    await tester.pumpAndSettle();
    expect(find.byType(AppDialog), findsNWidgets(drawn + 1));

    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(find.byType(AppDialog), findsNWidgets(drawn));
  });
}
