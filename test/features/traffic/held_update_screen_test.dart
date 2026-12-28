import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/domain/settings/privacy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/held_update_screen.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';

import 'control_routes_fixture.dart';

void main() {
  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<ControlRoutesFixture> open(
    WidgetTester tester, {
    bool held = true,
    double textScale = 1,
  }) async {
    final fixture = await ControlRoutesFixture.create(held: held);
    addTearDown(fixture.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 1400);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fixture.container,
        child: const VerqisApp(),
      ),
    );
    await tester.pumpAndSettle();
    fixture.container.read(routerProvider).go(AppRoutes.siteSplitTunneling);
    await tester.pumpAndSettle();
    return fixture;
  }

  Future<void> review(WidgetTester tester) async {
    await tester.tap(find.text('Shared list'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(
        AppStatusLine,
        l10n.heldUpdateLoaded(l10n.momentDaysAgo(1)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder private(String text) => find.byWidgetPredicate(
    (widget) =>
        widget is PrivateText &&
        widget.value == text &&
        widget.category == PrivacyCategory.rules,
  );

  List<TrafficRule> workRules(ControlRoutesFixture fixture) =>
      fixture.container
          .read(settingsProfilesControllerProvider)
          .value
          ?.byId(ControlRoutesFixture.work)
          ?.rules
          ?.rules ??
      const [];

  testWidgets('the category says it waits and leads to the review', (
    tester,
  ) async {
    await open(tester);
    expect(
      find.textContaining(l10n.heldUpdateAge(l10n.momentDaysAgo(2))),
      findsOneWidget,
    );

    await review(tester);

    expect(find.text(l10n.heldUpdateChange(0, 2)), findsOneWidget);
    expect(find.text(l10n.heldUpdateCounts(2, 0)), findsOneWidget);
    expect(find.text(l10n.heldUpdateByName), findsOneWidget);
    expect(
      private(
        l10n.heldUpdateNow(
          '${l10n.ruleDirectionTunnel} · ${l10n.ruleKindZone} example.org',
        ),
      ),
      findsOneWidget,
    );
    expect(
      private(
        l10n.heldUpdateThen(
          '${l10n.ruleDirectionBypass} · ${l10n.ruleKindDomain} $portal · '
          'Shared list',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('accepting takes the update into every copy', (tester) async {
    final fixture = await open(tester);
    await review(tester);

    await tester.tap(find.widgetWithText(AppButton, l10n.providerRulesAccept));
    await tester.pumpAndSettle();

    expect(find.byType(HeldUpdateScreen), findsNothing);
    expect(
      fixture.policy.rules.where((rule) => rule.kind == RuleKind.list),
      hasLength(1),
    );
    expect(
      workRules(fixture).where((rule) => rule.kind == RuleKind.list),
      hasLength(1),
    );
    expect(fixture.check, isNull);
  });

  testWidgets('keeping the old list writes no rules', (tester) async {
    final fixture = await open(tester);
    await review(tester);

    await tester.tap(find.widgetWithText(AppButton, l10n.heldUpdateKeep));
    await tester.pumpAndSettle();

    expect(find.byType(HeldUpdateScreen), findsNothing);
    expect(fixture.policyStore.saves, 0);
    expect(fixture.check?.held, isNull);
    expect(fixture.check?.skipped, isNotNull);
  });

  testWidgets('a rule of one’s own settles the name in its profile', (
    tester,
  ) async {
    final fixture = await open(tester);
    await review(tester);

    await tester.tap(find.widgetWithText(AppButton, l10n.heldUpdatePin));
    await tester.pumpAndSettle();

    expect(
      workRules(fixture).where(
        (rule) =>
            rule.kind == RuleKind.domain &&
            rule.value == portal &&
            rule.direction == RuleDirection.tunnel,
      ),
      hasLength(1),
    );
    expect(fixture.policy.rules, hasLength(1));
    expect(find.text(l10n.heldUpdateClear), findsOneWidget);
    expect(find.byType(HeldUpdateScreen), findsOneWidget);
  });

  testWidgets('an address with nothing held says so', (tester) async {
    final fixture = await open(tester, held: false);

    fixture.container
        .read(routerProvider)
        .go(heldUpdateLocation(ControlRoutesFixture.groupId));
    await tester.pumpAndSettle();

    expect(find.text(l10n.controlNamesNoneHeld), findsOneWidget);
  });

  testWidgets('the review holds a phone at twice the font', (tester) async {
    final fixture = await open(tester, textScale: 2);

    fixture.container
        .read(routerProvider)
        .go(heldUpdateLocation(ControlRoutesFixture.groupId));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(AppStageWell), findsOneWidget);
  });
}
