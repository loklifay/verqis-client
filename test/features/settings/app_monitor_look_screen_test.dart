import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/domain/settings/app_monitor_look.dart';
import 'package:verqis_client/features/traffic/app_monitor_look_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'look_screen.dart';

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<ProviderContainer> open(WidgetTester tester) => pumpScreen(
    tester,
    AppRoutes.appMonitorLook,
    window: const Size(400, 4000),
  );

  Future<void> press(WidgetTester tester, String text) async {
    final found = find.text(text).last;
    await tester.ensureVisible(found);
    await tester.pumpAndSettle();
    await tester.tap(found);
    await tester.pumpAndSettle();
  }

  testWidgets('a skin is worn as it stands, and the preview draws it', (
    tester,
  ) async {
    final container = await open(tester);
    expect(find.text(l10n.appMonitorPreviewBrowser), findsOneWidget);
    // The column's switch alone: the dense grid draws no share.
    expect(find.text(l10n.appMonitorColumnShare), findsOneWidget);

    await press(tester, l10n.appMonitorSkinShare);

    expect(
      container.read(appMonitorLookControllerProvider).table,
      AppMonitorTable.sharePreset,
    );
    expect(find.text(l10n.appMonitorColumnShare), findsNWidgets(2));
  });

  testWidgets('turning a column off makes the table the user\'s own', (
    tester,
  ) async {
    final container = await open(tester);

    await press(tester, l10n.appMonitorColumnReceived);

    final look = container.read(appMonitorLookControllerProvider);
    expect(look.skin, AppMonitorSkin.custom);
    expect(
      look.custom,
      AppMonitorTable.densePreset.toggled(AppMonitorColumn.received, on: false),
    );
  });
}
