import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/held_update_screen.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_create_button.dart';
import 'package:verqis_client/shared/widgets/app_status_pill.dart';

import 'control_routes_fixture.dart';

void main() {
  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<ControlRoutesFixture> open(
    WidgetTester tester, {
    Size size = const Size(400, 1400),
    double textScale = 1,
    bool profiles = true,
    bool held = true,
    int moreProfiles = 0,
    AppLanguage? language,
  }) async {
    final fixture = await ControlRoutesFixture.create(
      profiles: profiles,
      held: held,
      moreProfiles: moreProfiles,
    );
    addTearDown(fixture.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    if (language != null) {
      await fixture.container
          .read(languageControllerProvider.notifier)
          .select(language);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fixture.container,
        child: const VerqisApp(),
      ),
    );
    await tester.pumpAndSettle();
    fixture.container.read(routerProvider).go(AppRoutes.controlNames);
    await tester.pumpAndSettle();
    return fixture;
  }

  testWidgets('a held update breaks the cell it would turn', (tester) async {
    await open(tester);

    expect(find.text(l10n.controlNamesWaiting(1, 1)), findsOneWidget);
    expect(find.text(portal), findsOneWidget);
    expect(find.text('bank.example'), findsOneWidget);
    expect(
      tester.widget<AppStatusPill>(find.byType(AppStatusPill)).text,
      l10n.appMonitorFilterBypassing,
    );
    expect(find.text(l10n.controlNamesUnset), findsNWidgets(2));
    expect(
      find.text(
        'Work · ${l10n.controlNamesExpected(l10n.ruleDirectionTunnel)} · '
        '${l10n.controlNamesByUpdate('Shared list')}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('the streamer mode covers the profile at its column', (
    tester,
  ) async {
    final fixture = await open(tester);
    expect(find.text('Work'), findsOneWidget);

    final privacy = fixture.container.read(privacyControllerProvider.notifier);
    await privacy.setCategory(PrivacyCategory.groupNames, hidden: true);
    await privacy.setEnabled(enabled: true);
    await tester.pumpAndSettle();

    expect(find.textContaining('Work'), findsNothing);
  });

  testWidgets('the held update is answered from its row', (tester) async {
    await open(tester);

    await tester.tap(find.widgetWithText(AppButton, l10n.heldUpdateDecide));
    await tester.pumpAndSettle();

    expect(find.byType(HeldUpdateScreen), findsOneWidget);
  });

  testWidgets('a name is added to the column it is given a way in', (
    tester,
  ) async {
    final fixture = await open(tester);

    await tester.tap(find.byType(AppCreateButton));
    await tester.pumpAndSettle();
    final add = find.widgetWithText(AppButton, l10n.commonAdd);
    expect(tester.widget<AppButton>(add).onPressed, isNull);

    await tester.enterText(find.byType(EditableText).last, '*.example.com');
    await tester.tap(find.text(l10n.controlNamesUnset).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.ruleDirectionBlock).last);
    await tester.pumpAndSettle();
    await tester.tap(add);
    await tester.pumpAndSettle();

    final work = fixture.container
        .read(settingsProfilesControllerProvider)
        .value
        ?.byId(ControlRoutesFixture.work);
    expect(work?.rules?.controlRoutes['*.example.com'], RuleDirection.block);
    expect(fixture.policy.favorites, ['bank.example']);
    expect(find.text('*.example.com'), findsOneWidget);
  });

  testWidgets('a name taken off leaves every column', (tester) async {
    final fixture = await open(tester, profiles: false, held: false);

    await tester.tap(find.text('bank.example'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(AppButton, l10n.ruleDraftFavoriteRemove),
    );
    await tester.pumpAndSettle();

    expect(fixture.policy.favorites, isEmpty);
    expect(fixture.policy.controlRoutes, isEmpty);
    expect(find.text(l10n.controlNamesEmpty), findsOneWidget);
  });

  testWidgets('the check is switched off for every profile', (tester) async {
    final fixture = await open(tester, held: false);

    await tester.tap(find.text(l10n.controlNamesCheck));
    await tester.pumpAndSettle();

    expect(fixture.policy.checksListUpdates, isFalse);
    expect(find.text(l10n.splitOff), findsOneWidget);
  });

  testWidgets('on a phone the names stay while more columns scroll', (
    tester,
  ) async {
    await open(tester, moreProfiles: 3);

    final name = find.text(portal).first;
    final before = tester.getTopLeft(name);
    final head = find.text('Work');
    final column = tester.getTopLeft(head);
    await tester.drag(head, const Offset(-120, 0));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(name), before);
    expect(tester.getTopLeft(head).dx, lessThan(column.dx));
    expect(tester.takeException(), isNull);
  });

  for (final (name, size, language) in [
    ('a narrow screen at twice the font', const Size(320, 2400), null),
    (
      'a right-to-left screen at twice the font',
      const Size(360, 2400),
      AppLanguage.arabic,
    ),
    ('a wide window', const Size(1400, 1400), null),
  ]) {
    testWidgets('the table holds on $name', (tester) async {
      await open(
        tester,
        size: size,
        language: language,
        textScale: size.width < 1000 ? 2 : 1,
        moreProfiles: 2,
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(AppStatusPill), findsOneWidget);
    });
  }
}
