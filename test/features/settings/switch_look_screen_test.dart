import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/domain/settings/switch_style.dart';
import 'package:verqis_client/features/settings/switch_style_providers.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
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

  Future<ProviderContainer> open(WidgetTester tester) =>
      pumpScreen(tester, AppRoutes.switchLook, window: const Size(400, 4000));

  Future<void> press(WidgetTester tester, String text) async {
    final found = find.text(text).last;
    await tester.ensureVisible(found);
    await tester.pumpAndSettle();
    await tester.tap(found);
    await tester.pumpAndSettle();
  }

  testWidgets('a skin is worn as it stands', (tester) async {
    final container = await open(tester);

    await press(tester, l10n.switchStyleMarked);

    final style = container.read(switchStyleControllerProvider);
    expect(style.skin, SwitchSkin.marked);
    expect(style.look, SwitchLook.markedPreset);
  });

  testWidgets('a change to a choice makes the look the user\'s own', (
    tester,
  ) async {
    final container = await open(tester);

    await press(tester, l10n.switchShapeRound);

    final style = container.read(switchStyleControllerProvider);
    expect(style.skin, SwitchSkin.custom);
    expect(
      style.custom,
      SwitchLook.rockerPreset.copyWith(shape: SwitchShape.round),
    );
  });

  testWidgets('a thin track dims what it has no room for and keeps it', (
    tester,
  ) async {
    final container = await open(tester);
    await press(tester, l10n.switchStyleLabelled);

    await press(tester, l10n.switchTrackThin);
    await press(tester, l10n.switchMarksNone);
    await press(tester, l10n.switchMarksTrack);

    final look = container.read(switchStyleControllerProvider).look;
    expect(look.track, SwitchTrack.thin);
    expect(look.marks, SwitchMarks.none);
    final fill = tester.widget<AppSwitchTile>(
      find.widgetWithText(AppSwitchTile, l10n.switchLookFilled),
    );
    expect(fill.onChanged, isNull);
  });

  testWidgets('the half-width thumb waits for O and I on the track', (
    tester,
  ) async {
    final container = await open(tester);

    await press(tester, l10n.switchThumbHalf);
    expect(
      container.read(switchStyleControllerProvider).look.thumb,
      SwitchThumb.knob,
    );

    await press(tester, l10n.switchMarksTrack);
    await press(tester, l10n.switchThumbHalf);
    expect(
      container.read(switchStyleControllerProvider).look.thumb,
      SwitchThumb.half,
    );
  });

  testWidgets('the glow is dimmed outside the Glass theme', (tester) async {
    await open(tester);

    final glow = tester.widget<AppSwitchTile>(
      find.widgetWithText(AppSwitchTile, l10n.switchLookGlow),
    );
    expect(glow.onChanged, isNull);
  });
}
