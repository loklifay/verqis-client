import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/share/file_exchange.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/site_list_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/server/local_session.dart';
import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/icons/icon_images_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/traffic/category_icon.dart';
import 'package:verqis_client/features/traffic/split_driver_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/sites_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/features/traffic/rule_draft_screen.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/features/traffic/installed_app_row.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_paired_lists.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_section_columns.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/app_selection_bar.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/features/traffic/program_row.dart';
import 'package:verqis_client/shared/widgets/app_drag.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';
import 'package:verqis_client/shared/widgets/app_screen.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/desktop/fake_service.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/traffic/fake_browser_catalog.dart';
import '../../data/traffic/fake_program_files.dart';
import '../../data/traffic/fake_split_driver.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';
import '../wait_for.dart';

/// The fold of a session fact: the line itself unfolds its reason.
Finder _unfolding(IconData glyph) => find.descendant(
  of: find.byType(AppStatusLine),
  matching: find.byIcon(glyph),
);

final class _EmptySystemChannel extends SystemChannelDefaults {
  int settingsOpened = 0;

  List<InstalledApp> apps = const [];

  Map<String, String> installers = const {};

  @override
  Future<List<InstalledApp>> installedApps() async => apps;

  @override
  Future<Map<String, String>> installersOf(List<String> packages) async => {
    for (final MapEntry(:key, :value) in installers.entries)
      if (packages.contains(key)) key: value,
  };

  @override
  Future<Null> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> openVpnSettings() async {
    settingsOpened++;
    return true;
  }
}

/// The draft an import or a category edit opens, applied as it stands.
Future<void> applyDraft(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(AppButton, 'Apply'));
  await tester.pumpAndSettle();
}

Future<void> fromTheMenu(WidgetTester tester, String item) async {
  await tester.tap(find.byTooltip('More'));
  await tester.pumpAndSettle();
  // The last: the menu stands over the screen, which may name it too.
  await tester.tap(find.text(item).last);
}

/// The handle of the movable row [row] stands in.
Finder gripOf(Finder row) => find.descendant(
  of: find
      .ancestor(
        of: row,
        matching: find.byWidgetPredicate((widget) => widget is AppDragRow),
      )
      .first,
  matching: find.byIcon(AppIcons.dragHandle),
);

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore policyStore;
  late FakeService service;
  late _EmptySystemChannel system;
  late FakeFileExchange picker;
  late FakeSplitDriver driver;
  late FakeProgramFiles disk;
  late FakeBrowserCatalog browsers;
  late ProviderContainer container;
  late bool desktop;
  late bool routesNames;
  late Map<String, List<String>> resolved;
  late List<String> looked;

  Future<void> build({List<Override> overrides = const []}) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, service: service).overrides,
        ...TestStores(trafficPolicy: policyStore).overrides,
        systemChannelProvider.overrideWithValue(system),
        onDesktopHostProvider.overrideWithValue(desktop),
        nameRoutingProvider.overrideWithValue(routesNames),
        hostResolverProvider.overrideWithValue((host) async {
          looked.add(host);
          return resolved[host] ?? const <String>[];
        }),
        fileExchangeProvider.overrideWithValue(picker),
        splitDriverProvider.overrideWithValue(driver),
        programFilesProvider.overrideWithValue(disk),
        browserCatalogProvider.overrideWithValue(browsers),
        ...overrides,
      ],
    );
  }

  setUp(() async {
    channel = FakeTunnelChannel();
    policyStore = InMemorySecureStore();
    service = FakeService();
    system = _EmptySystemChannel();
    picker = FakeFileExchange();
    driver = FakeSplitDriver();
    disk = FakeProgramFiles(const []);
    browsers = FakeBrowserCatalog();
    desktop = true;
    routesNames = true;
    resolved = <String, List<String>>{};
    looked = [];
    await build();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  /// Two lists side by side fit even beside the settings list.
  Future<void> pumpWide(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(2600, 1400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String location) async {
    container.read(routerProvider).go(location);
    await tester.pumpAndSettle();
  }

  TrafficPolicy policy() =>
      container.read(trafficPolicyControllerProvider).value ??
      TrafficPolicy.empty;

  /// Edits a new profile whose [section] is its own, and hands back how it
  /// stands.
  Future<SettingsProfile? Function()> editProfileWith(
    ProfileSection section,
  ) async {
    await container
        .read(profilesEnabledControllerProvider.notifier)
        .set(enabled: true);
    final profiles = container.read(
      settingsProfilesControllerProvider.notifier,
    );
    final created = await profiles.create('Work');
    final id = (created as Success<SettingsProfile>).value.id;
    await container
        .read(profileDraftsProvider.notifier)
        .setSectionOwned(
          id,
          section,
          own: true,
          standard: policy().session,
          standardNetwork: const SessionNetwork(),
        );
    container.read(editedProfileIdProvider.notifier).edit(id);
    return () =>
        container.read(settingsProfilesControllerProvider).value?.byId(id);
  }

  Future<void> addServer(WidgetTester tester) async {
    await container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: 'a',
            json: amneziaServerJson(name: 'Berlin'),
          ),
        );
    await tester.pumpAndSettle();
  }

  Future<void> raiseClassifier(WidgetTester tester) async {
    desktop = false;
    container.dispose();
    await build();
    await pumpApp(tester);
    await addServer(tester);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .addRule(
          const TrafficRule(
            kind: RuleKind.zone,
            value: 'ru',
            direction: RuleDirection.tunnel,
          ),
        );
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setRulesEnabled(enabled: true);
    await tester.pumpAndSettle();
  }

  group('split tunneling', () {
    testWidgets('an empty policy says so instead of showing a blank list', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      expect(find.text('No rules'), findsOneWidget);
    });

    testWidgets('a zone typed in Cyrillic is stored in punycode', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add a rule'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'рф');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pumpAndSettle();

      expect(policy().rules.single.value, 'xn--p1ai');
      expect(find.text('рф'), findsOneWidget);
    });

    testWidgets('a subnet with host bits names its network while it is typed', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add a rule'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Address'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '192.168.1.5/16');
      await tester.pumpAndSettle();

      expect(find.textContaining('192.168.0.0/16'), findsOneWidget);
    });

    testWidgets('a name is a rule about the name, with no addresses', (
      tester,
    ) async {
      resolved['example.ru'] = const ['198.51.100.1'];
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.domain,
              value: 'example.ru',
              direction: RuleDirection.tunnel,
            ),
          );
      await tester.pumpAndSettle();

      expect(find.text('example.ru'), findsOneWidget);
      expect(find.textContaining('198.51.100.1'), findsNothing);
      final stored = switch (await policyStore.load()) {
        Success(:final value) => jsonEncode(value),
        Failure() => '',
      };
      expect(stored, contains('example.ru'));
      expect(
        stored,
        isNot(contains('198.51.100.1')),
        reason: 'what a name resolved to once is not kept',
      );
    });

    testWidgets('a value of the wrong kind is refused under the field', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add a rule'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Address'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'not an address');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pumpAndSettle();

      expect(
        find.text('This is not a value of the chosen kind.'),
        findsOneWidget,
      );
      expect(policy().rules, isEmpty);
    });

    testWidgets('a category acts without XRay', (tester) async {
      desktop = false;
      container.dispose();
      await build();
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.geosite,
              value: 'category-ads',
              direction: RuleDirection.bypass,
            ),
          );
      await tester.pumpAndSettle();

      expect(
        find.text('Sets of names need a newer system service'),
        findsNothing,
      );
    });

    testWidgets('a country is not one of them', (tester) async {
      desktop = false;
      container.dispose();
      await build();
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.geoip,
              value: 'ru',
              direction: RuleDirection.bypass,
            ),
          );
      await tester.pumpAndSettle();

      expect(
        find.text('Sets of names need a newer system service'),
        findsNothing,
      );
    });

    testWidgets('the default direction is remembered', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.splitTunneling);

      await tester.tap(find.text('Past the tunnel').first);
      await tester.pumpAndSettle();

      expect(policy().defaultDirection, RuleDirection.bypass);
    });
  });

  group('rule categories', () {
    Future<void> dragRule(
      WidgetTester tester,
      String rule, {
      required String onto,
    }) async {
      final gesture = await tester.startGesture(
        tester.getCenter(gripOf(find.text(rule))),
      );
      await gesture.moveBy(const Offset(0, 20));
      await gesture.moveTo(tester.getCenter(find.text(onto)));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Future<void> addCategory(WidgetTester tester, String name) async {
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add category'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, name);
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();
    }

    testWidgets('a wide window stands the categories beside the rules', (
      tester,
    ) async {
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.addRule(
        const TrafficRule(
          kind: RuleKind.domain,
          value: 'loose.example',
          direction: RuleDirection.bypass,
        ),
      );
      await pumpWide(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      expect(
        find.byType(AppPairedLists),
        findsNothing,
        reason: 'without a category the rules take the whole measure',
      );

      await controller.addGroup('Work');
      await tester.pumpAndSettle();

      expect(
        tester.getRect(find.text('Work')).left,
        greaterThan(tester.getRect(find.text('loose.example')).right),
      );
      expect(
        tester.getRect(find.text('Categories')).left,
        greaterThan(tester.getRect(find.text('Outside categories')).right),
      );
      expect(
        tester.getRect(find.text('Categories')).top,
        tester.getRect(find.text('Outside categories')).top,
        reason: 'both lists start level',
      );
    });

    testWidgets('a rule filed under a category is hidden until it opens', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add a rule'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'intranet.example');
      await tester.tap(find.text('Work').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pumpAndSettle();

      expect(policy().rulesOf(policy().groups.single.id), hasLength(1));
      expect(find.text('intranet.example'), findsNothing);

      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();

      expect(find.text('intranet.example'), findsOneWidget);
    });

    testWidgets('switching a category off holds back everything inside it '
        'at once, without a draft', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            TrafficRule(
              kind: RuleKind.domain,
              value: 'intranet.example',
              direction: RuleDirection.tunnel,
              groupId: policy().groups.single.id,
            ),
          );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(AppSwitch).last);
      await tester.pumpAndSettle();

      expect(find.byType(RuleDraftScreen), findsNothing);
      expect(policy().groups.single.enabled, isFalse);
      expect(policy().activeRules, isEmpty);
      expect(policy().rules.single.enabled, isTrue);
    });

    testWidgets('a rule is dragged into a category and back out', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.domain,
              value: 'intranet.example',
              direction: RuleDirection.tunnel,
            ),
          );
      await tester.pumpAndSettle();
      final group = policy().groups.single.id;

      await dragRule(tester, 'intranet.example', onto: 'Work');
      expect(policy().rulesOf(group).single.value, 'intranet.example');

      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      await dragRule(
        tester,
        'intranet.example',
        onto: 'Drag a rule here to take it out of its category',
      );

      expect(policy().rulesOf(group), isEmpty);
      expect(policy().ungroupedRules.single.value, 'intranet.example');
    });

    Future<String> ruleAndOpenCategory(WidgetTester tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      final group = policy().groups.single.id;
      for (final (value, groupId) in [
        ('intranet.example', null),
        ('wiki.example', group),
      ]) {
        await controller.addRule(
          TrafficRule(
            kind: RuleKind.domain,
            value: value,
            direction: RuleDirection.tunnel,
            groupId: groupId,
          ),
        );
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      return group;
    }

    testWidgets('a rule let go into a category goes back on undo', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.domain,
              value: 'intranet.example',
              direction: RuleDirection.tunnel,
            ),
          );
      await tester.pumpAndSettle();
      final group = policy().groups.single.id;

      // Settling would run the toast's countdown out.
      final finger = await tester.startGesture(
        tester.getCenter(gripOf(find.text('intranet.example'))),
      );
      await finger.moveBy(const Offset(0, 20));
      await finger.moveTo(tester.getCenter(find.text('Work')));
      await tester.pump();
      await finger.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(policy().rulesOf(group), hasLength(1));

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().rulesOf(group), isEmpty);
      expect(policy().ungroupedRules.single.value, 'intranet.example');
      await tester.pumpAndSettle();
    });

    testWidgets('picked rules are carried into a category together', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      for (final value in ['a.example', 'b.example', 'c.example']) {
        await controller.addRule(
          TrafficRule(
            kind: RuleKind.domain,
            value: value,
            direction: RuleDirection.tunnel,
          ),
        );
      }
      await tester.pumpAndSettle();
      final group = policy().groups.single.id;

      await tester.tap(find.byTooltip('Select rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('a.example'));
      await tester.tap(find.text('c.example'));
      await tester.pumpAndSettle();
      await dragRule(tester, 'a.example', onto: 'Work');

      expect(policy().rulesOf(group).map((rule) => rule.value), [
        'a.example',
        'c.example',
      ]);
      expect(policy().ungroupedRules.single.value, 'b.example');
    });

    testWidgets('a covered rule is covered in its switch and when lifted', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.domain,
              value: 'intranet.example',
              direction: RuleDirection.tunnel,
            ),
          );
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: true);
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel(RegExp('intranet')), findsNothing);
      expect(find.bySemanticsLabel('Name'), findsOneWidget);

      final dots = PrivateText.dotsFor('intranet.example');
      final mouse = await tester.startGesture(
        tester.getCenter(gripOf(find.text(dots))),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, -24));
      await tester.pump();

      // The lifted copy is a picture of the covered row.
      expect(find.byType(AppLift), findsOneWidget);
      expect(find.textContaining('intranet'), findsNothing);

      await mouse.up();
      await tester.pumpAndSettle();
      await privacy.setEnabled(enabled: false);
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('intranet.example'), findsWidgets);
      semantics.dispose();
    });

    testWidgets('a mouse drops a rule anywhere on an open category', (
      tester,
    ) async {
      final group = await ruleAndOpenCategory(tester);

      final mouse = await tester.startGesture(
        tester.getCenter(gripOf(find.text('intranet.example'))),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, -24));
      await mouse.moveTo(tester.getCenter(find.text('wiki.example')));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();

      expect(policy().rulesOf(group), hasLength(2));
    });

    testWidgets('an open category builds only the rows in view', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .importRules(
            [
              for (var index = 0; index < 500; index++)
                TrafficRule(
                  kind: RuleKind.domain,
                  value: 'site$index.example',
                  direction: RuleDirection.tunnel,
                ),
            ],
            replace: false,
            into: RuleGroup.named('Work'),
          );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();

      expect(find.text('site0.example'), findsOneWidget);
      expect(find.text('site499.example'), findsNothing);

      final list = tester.state<ScrollableState>(
        find
            .ancestor(
              of: find.text('site0.example'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.text('site499.example'), findsOneWidget);
      expect(find.text('site0.example'), findsNothing);
    });

    Future<void> mouseDrag(WidgetTester tester, Finder from, Finder to) async {
      final target = tester.getTopLeft(to) + const Offset(4, 2);
      final mouse = await tester.startGesture(
        tester.getCenter(gripOf(from)),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, -24));
      await mouse.moveTo(target);
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
    }

    testWidgets('rules and categories are put in their own order', (
      tester,
    ) async {
      final group = await ruleAndOpenCategory(tester);

      await mouseDrag(
        tester,
        find.text('intranet.example'),
        find.text('wiki.example'),
      );
      expect(policy().rulesOf(group).map((rule) => rule.value), [
        'intranet.example',
        'wiki.example',
      ]);

      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addGroup('Home');
      await tester.pumpAndSettle();
      await mouseDrag(
        tester,
        find.descendant(
          of: find.byType(AppDragRow<RuleGroup>),
          matching: find.text('Home'),
        ),
        find.text('Work'),
      );
      expect(policy().groups.map((group) => group.name), ['Home', 'Work']);
    });

    testWidgets('a rule held and let go offers to leave its category', (
      tester,
    ) async {
      final group = await ruleAndOpenCategory(tester);

      await tester.longPress(find.text('wiki.example'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take out of the category'));
      await tester.pumpAndSettle();

      expect(policy().rulesOf(group), isEmpty);
      expect(policy().ungroupedRules, hasLength(2));
    });

    testWidgets('deleting a category asks first and takes its rules along', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            TrafficRule(
              kind: RuleKind.domain,
              value: 'intranet.example',
              direction: RuleDirection.tunnel,
              groupId: policy().groups.single.id,
            ),
          );
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(policy().groups, hasLength(1));

      await applyDraft(tester);

      expect(policy().groups, isEmpty);
      expect(policy().rules, isEmpty);
    });

    testWidgets('a category wears the icon picked from its menu', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      expect(
        find.descendant(
          of: find.byType(CategoryIcon),
          matching: find.byIcon(AppIcons.group),
        ),
        findsOneWidget,
      );

      await tester.longPress(find.text('Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Category icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(AppIcons.iconWork).first);
      await tester.pumpAndSettle();

      expect(policy().groups.single.icon, const SymbolIcon(IconSymbol.work));
      expect(
        find.descendant(
          of: find.byType(CategoryIcon),
          matching: find.byIcon(AppIcons.iconWork),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a picture a category wears outlives the next one stored', (
      tester,
    ) async {
      await pumpApp(tester);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.addGroup('Work');
      final repository = await container.read(
        iconImagesRepositoryProvider.future,
      );
      Future<String> stored(int byte) async => switch (await repository.put(
        Uint8List.fromList([byte]),
        keep: null,
      )) {
        Success(:final value) => value,
        Failure(:final failure) => throw StateError('$failure'),
      };
      final worn = await stored(1);
      final unworn = await stored(2);
      await controller.setGroupIcon(
        policy().groups.single.id,
        PictureIcon(worn),
      );

      final png = (await tester.runAsync(
        () => _picture(const ui.Color(0xFF3366CC)),
      ))!;
      Result<PictureIcon>? added;
      unawaited(
        container
            .read(iconImagesControllerProvider.notifier)
            .add(png)
            .then((result) => added = result),
      );
      await waitFor(
        tester,
        () => added != null,
        reason: 'the picture to be stored',
      );
      final latest = (added! as Success<PictureIcon>).value.digest;

      final kept = switch (await repository.load()) {
        Success(:final value) => value.keys,
        Failure(:final failure) => throw StateError('$failure'),
      };
      expect(kept, unorderedEquals([worn, latest]));
      expect(kept, isNot(contains(unworn)), reason: 'nothing wears it');
    });

    testWidgets('the list goes out as the original writes it', (tester) async {
      resolved['example.ru'] = const ['198.51.100.1'];
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      final rules = container.read(trafficPolicyControllerProvider.notifier);
      await rules.addRule(
        const TrafficRule(
          kind: RuleKind.domain,
          value: 'example.ru',
          direction: RuleDirection.bypass,
        ),
      );
      await rules.addRule(
        const TrafficRule(
          kind: RuleKind.zone,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
      );
      await rules.addRule(
        const TrafficRule(
          kind: RuleKind.domain,
          value: 'example.com',
          direction: RuleDirection.bypass,
          enabled: false,
        ),
      );
      await tester.pumpAndSettle();

      await fromTheMenu(tester, 'Export rules');
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Left out of the file: 1\n\n'
          'Switched off here, on for whoever imports the file: 1',
        ),
        findsOneWidget,
      );
      expect(picker.saved, isEmpty);
      await tester.tap(find.widgetWithText(AppButton, 'Export all'));
      await tester.pumpAndSettle();

      expect(picker.saved.single.fileName, 'verqis-sites.json');
      final written = jsonDecode(picker.saved.single.text) as List<Object?>;
      expect(written, hasLength(2));
      expect(
        written.first,
        containsPair('ips', ['198.51.100.1']),
        reason: 'the original routes a name by these and never asks itself',
      );
    });

    testWidgets('the switched-off ones stay behind, or nothing goes at all', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      final group = policy().groups.single.id;
      final rules = container.read(trafficPolicyControllerProvider.notifier);
      for (final (value, groupId) in [
        ('example.ru', null),
        ('office.example', group),
      ]) {
        await rules.addRule(
          TrafficRule(
            kind: RuleKind.domain,
            value: value,
            direction: RuleDirection.bypass,
            groupId: groupId,
          ),
        );
      }
      await rules.toggleGroup(group, enabled: false);
      await tester.pumpAndSettle();
      looked.clear();

      await fromTheMenu(tester, 'Share');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(looked, isEmpty);
      expect(picker.sentFiles, isEmpty);

      await fromTheMenu(tester, 'Share');
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(AppButton, 'Without the switched-off ones'),
      );
      await tester.pumpAndSettle();

      expect(looked, ['example.ru']);
      final sent = jsonDecode(picker.sentFiles.single.text) as List<Object?>;
      expect(sent.single, containsPair('hostname', 'example.ru'));
    });

    testWidgets('and can be handed over instead of put somewhere', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.domain,
              value: 'example.ru',
              direction: RuleDirection.bypass,
            ),
          );
      await tester.pumpAndSettle();

      await fromTheMenu(tester, 'Share');
      await tester.pumpAndSettle();

      expect(picker.sentFiles.single.fileName, 'verqis-sites.json');
      expect(picker.saved, isEmpty);
    });

    testWidgets('an imported list is folded in, category and all', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      final group = policy().groups.single.id;
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            TrafficRule(
              kind: RuleKind.zone,
              value: 'example.ru',
              direction: RuleDirection.bypass,
              groupId: group,
            ),
          );
      await tester.pumpAndSettle();

      picker.pickedText =
          '[{"hostname": "example.ru", "ips": ["198.51.100.9"]},'
          ' {"hostname": "example.com"}]';
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add to the list'));
      await tester.pumpAndSettle();
      await applyDraft(tester);

      expect(policy().rules, hasLength(2));
      final kept = policy().rules.firstWhere(
        (rule) => rule.value == 'example.ru',
      );
      expect(kept.groupId, group, reason: 'the import unfiled a rule');
    });

    testWidgets('under a profile the rules are the profile\'s', (tester) async {
      await pumpApp(tester);
      final policies = container.read(trafficPolicyControllerProvider.notifier);
      const standard = TrafficRule(
        kind: RuleKind.zone,
        value: 'standard.example',
        direction: RuleDirection.bypass,
      );
      await policies.addRule(standard);
      final rules = await editProfileWith(ProfileSection.rules);
      await policies.removeRules({standard});
      await policies.setDefaultDirection(RuleDirection.bypass);
      await policies.addRule(
        const TrafficRule(
          kind: RuleKind.zone,
          value: 'own.example',
          direction: RuleDirection.tunnel,
        ),
      );
      await go(tester, AppRoutes.siteSplitTunneling);

      await fromTheMenu(tester, 'Export rules');
      await tester.pumpAndSettle();

      expect(picker.saved.single.text, contains('own.example'));
      expect(picker.saved.single.text, isNot(contains('standard.example')));

      picker.pickedText = 'new.example\n';
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add to the list'));
      await tester.pumpAndSettle();
      container.read(editedProfileIdProvider.notifier).edit(null);
      await tester.pumpAndSettle();
      await applyDraft(tester);

      expect(
        rules()?.rules?.rules.map((rule) => (rule.value, rule.direction)),
        [
          ('own.example', RuleDirection.tunnel),
          ('new.example', RuleDirection.tunnel),
        ],
      );
      expect(policy().rules, [standard]);
    });

    testWidgets('a plain text list is read line by line', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      picker.pickedText = '# a list\nexample.ru\n203.0.113.0/24\n*.com\n';
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add to the list'));
      await tester.pumpAndSettle();
      await applyDraft(tester);

      expect(policy().rules.map((rule) => (rule.kind, rule.displayValue)), [
        (RuleKind.zone, 'example.ru'),
        (RuleKind.ip, '203.0.113.0/24'),
        (RuleKind.zone, 'com'),
      ]);
    });

    testWidgets('a list can leave its addresses behind and keeps its names '
        'in a category of their own', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      picker.pickedText = 'example.ru\n203.0.113.0/24\n';
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import rules'));
      await tester.pumpAndSettle();
      expect(find.text('Names and zones: 1'), findsOneWidget);
      expect(find.text('example.ru'), findsNothing);
      await tester.tap(find.byTooltip('Examples').first);
      await tester.pumpAndSettle();
      expect(
        find.text('example.ru'),
        findsOneWidget,
        reason: 'the names behind the box are there to look at',
      );
      await tester.tap(
        find.widgetWithText(AppCheckboxTile, 'Addresses and networks: 1'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add to the list'));
      await tester.pumpAndSettle();
      await applyDraft(tester);

      expect(policy().rules.map((rule) => rule.value), ['example.ru']);
      expect(policy().groups.single.name, startsWith('Import '));
      expect(policy().rules.single.groupId, policy().groups.single.id);
    });

    testWidgets('the examples stop at ten and count the rest', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      picker.pickedText = [
        for (var index = 0; index < 12; index++) 'site$index.example',
        '203.0.113.0/24',
      ].join('\n');
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Examples').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('site9.example'), findsOneWidget);
      expect(find.textContaining('site10.example'), findsNothing);
      expect(find.text('...and more: 2'), findsOneWidget);
    });

    testWidgets('a list big enough to cost something says so first', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      picker.pickedText = [
        for (var index = 0; index <= siteListWarnAbove; index++)
          '10.${index ~/ 256}.${index % 256}.0/24',
      ].join('\n');
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import rules'));
      await tester.pumpAndSettle();

      expect(find.textContaining('slows every connection'), findsOneWidget);

      await tester.tap(find.widgetWithText(AppButton, 'Add to the list'));
      await tester.pumpAndSettle();
      await applyDraft(tester);

      expect(policy().rules, hasLength(siteListWarnAbove + 1));
    });

    testWidgets('an including list of programs says what the rules still do', (
      tester,
    ) async {
      driver.installed = true;
      await pumpApp(tester);
      await addServer(tester);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPaths([r'C:\Program Files\Bank\bank.exe']);
      await controller.setAppsEnabled(enabled: true);
      await go(tester, AppRoutes.siteSplitTunneling);

      expect(find.textContaining('do not act on the chosen'), findsNothing);

      await controller.setAppsMode(AppsMode.onlyListed);
      await tester.pumpAndSettle();

      expect(find.textContaining('do not act on the chosen'), findsOneWidget);
    });

    testWidgets('replacing the list leaves the categories standing', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
      await addCategory(tester, 'Work');
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            TrafficRule(
              kind: RuleKind.domain,
              value: 'example.ru',
              direction: RuleDirection.bypass,
              groupId: policy().groups.single.id,
            ),
          );
      await tester.pumpAndSettle();

      picker.pickedText = '[{"hostname": "example.com"}]';
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Replace the list'));
      await tester.pumpAndSettle();
      await applyDraft(tester);

      expect(policy().rules.single.value, 'example.com');
      expect(
        policy().rules.single.direction,
        RuleDirection.bypass,
        reason: 'a list means the way the default does not go',
      );
      expect(policy().groups.map((group) => group.name), [
        'Work',
        startsWith('Import '),
      ]);
      expect(policy().rules.single.groupId, policy().groups.last.id);
    });

    testWidgets('a file too large to read says so', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      picker.pickFailure = const FileFailure(FileFailureReason.tooLarge);
      // One pump and not a settle, for the same reason as the export above.
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import rules'));
      await tester.pump();

      expect(find.textContaining('too large'), findsOneWidget);
      expect(policy().rules, isEmpty);
      await tester.pumpAndSettle();
    });
  });

  group('reading the list of rules', () {
    Future<void> openSites(WidgetTester tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.siteSplitTunneling);
    }

    Future<void> addRule(
      WidgetTester tester,
      RuleKind kind,
      String value, {
      RuleDirection direction = RuleDirection.tunnel,
      String? groupId,
    }) async {
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            TrafficRule(
              kind: kind,
              value: value,
              direction: direction,
              groupId: groupId,
            ),
          );
      await tester.pumpAndSettle();
    }

    Future<void> search(WidgetTester tester, String query) async {
      await tester.enterText(find.byType(TextField).first, query);
      await tester.pumpAndSettle();
    }

    testWidgets('a search opens a category to show its match', (tester) async {
      await openSites(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addGroup('Work');
      await addRule(
        tester,
        RuleKind.domain,
        'intranet.example',
        groupId: policy().groups.single.id,
      );
      expect(find.text('intranet.example'), findsNothing);

      await search(tester, 'intranet');

      expect(find.text('Work'), findsOneWidget);
      expect(find.text('intranet.example'), findsOneWidget);
    });

    testWidgets('a search hides a category with no match left in it', (
      tester,
    ) async {
      await openSites(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addGroup('Work');
      await addRule(
        tester,
        RuleKind.domain,
        'intranet.example',
        groupId: policy().groups.single.id,
      );
      await addRule(tester, RuleKind.domain, 'zeta.example');

      await search(tester, 'zeta');
      expect(find.text('zeta.example'), findsOneWidget);
      expect(find.text('Work'), findsNothing);

      await search(tester, 'nothing of the sort');
      expect(find.text('Nothing found'), findsOneWidget);

      await tester.tap(find.widgetWithText(AppButton, 'Clear the filters'));
      await tester.pumpAndSettle();

      expect(find.text('zeta.example'), findsOneWidget);
      expect(find.text('Work'), findsOneWidget);
    });

    testWidgets('a category named by the search keeps everything in it', (
      tester,
    ) async {
      await openSites(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addGroup('Work');
      await addRule(
        tester,
        RuleKind.domain,
        'intranet.example',
        groupId: policy().groups.single.id,
      );

      await search(tester, 'wor');
      expect(find.text('Work'), findsOneWidget);

      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      expect(find.text('intranet.example'), findsOneWidget);
    });

    testWidgets('a filter ticked in the sheet lands on the list at once', (
      tester,
    ) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');
      await addRule(
        tester,
        RuleKind.ip,
        '1.1.1.1/32',
        direction: RuleDirection.bypass,
      );

      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppCheckboxTile, 'Address'));
      await tester.pumpAndSettle();

      expect(find.text('zeta.example'), findsNothing);
      expect(find.text('1.1.1.1/32'), findsOneWidget);
      expect(
        find.widgetWithText(AppCheckboxTile, 'Name'),
        findsOneWidget,
        reason: 'the sheet closed on the first box ticked',
      );

      await tester.tap(find.widgetWithText(AppCheckboxTile, 'Address'));
      await tester.pumpAndSettle();

      expect(
        find.text('zeta.example'),
        findsOneWidget,
        reason: 'an empty set of filters has to mean every one of them',
      );
    });

    testWidgets('a reason not to act is a filter while it stops a rule', (
      tester,
    ) async {
      await openSites(tester);
      await addRule(tester, RuleKind.ip, '1.1.1.1/32');
      final rules = container.read(trafficPolicyControllerProvider.notifier);

      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      final off = find.widgetWithText(AppCheckboxTile, 'Switched off by hand');
      expect(off, findsNothing);
      await tester.tap(find.byIcon(AppIcons.close).first);
      await tester.pumpAndSettle();

      await addRule(tester, RuleKind.ip, '2.2.2.2/32');
      await rules.toggleRule(policy().rules.first, enabled: false);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(off);
      await tester.pumpAndSettle();

      expect(find.text('1.1.1.1/32'), findsOneWidget);
      expect(find.text('2.2.2.2/32'), findsNothing);

      await tester.tap(
        find.widgetWithText(AppButton, 'Delete the rules shown (1)'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('• Switched off by hand'), findsOneWidget);
      expect(policy().rules, hasLength(2));
    });

    testWidgets('the order is chosen once and remembered', (tester) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');
      await addRule(tester, RuleKind.domain, 'alpha.example');

      double top(String value) => tester.getTopLeft(find.text(value)).dy;
      expect(top('zeta.example'), lessThan(top('alpha.example')));

      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('By value'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(AppIcons.close).first);
      await tester.pumpAndSettle();

      expect(top('alpha.example'), lessThan(top('zeta.example')));
      expect(
        container.read(sharedPreferencesProvider).getString(sitesOrderKey),
        RulesOrder.value.name,
      );
    });

    testWidgets('what a filter leaves goes at once and comes back on undo', (
      tester,
    ) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');
      await addRule(
        tester,
        RuleKind.ip,
        '1.1.1.1/32',
        direction: RuleDirection.bypass,
      );
      await addRule(
        tester,
        RuleKind.ip,
        '2.2.2.2/32',
        direction: RuleDirection.bypass,
      );

      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppCheckboxTile, 'Address'));
      await tester.pumpAndSettle();
      // One pump and not a settle: settling runs the clock past the toast.
      await tester.tap(
        find.widgetWithText(AppButton, 'Delete the rules shown (2)'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().rules.map((rule) => rule.value), ['zeta.example']);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().rules.map((rule) => rule.value), [
        'zeta.example',
        '1.1.1.1/32',
        '2.2.2.2/32',
      ]);
      await tester.pumpAndSettle();
    });

    testWidgets('a rule goes from its bin at once and comes back on undo', (
      tester,
    ) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');
      await addRule(tester, RuleKind.domain, 'alpha.example');

      await tester.longPress(find.text('zeta.example'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().rules.map((rule) => rule.value), ['alpha.example']);
      expect(find.text('1 rule deleted'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().rules.map((rule) => rule.value), [
        'zeta.example',
        'alpha.example',
      ]);
      await tester.pumpAndSettle();
    });

    testWidgets('picked rules go at once and come back on undo', (
      tester,
    ) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');
      await addRule(tester, RuleKind.domain, 'alpha.example');

      await tester.tap(find.byTooltip('Select rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all shown'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().rules, isEmpty);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().rules.map((rule) => rule.value), [
        'zeta.example',
        'alpha.example',
      ]);
      await tester.pumpAndSettle();
    });

    testWidgets('picked rules move into a category made for them', (
      tester,
    ) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');
      await addRule(tester, RuleKind.domain, 'alpha.example');

      await tester.tap(find.byTooltip('Select rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all shown'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move to a category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New category...'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Work');
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().groups.single.name, 'Work');
      expect(policy().rules.map((rule) => rule.value), [
        'zeta.example',
        'alpha.example',
      ]);
      expect(
        policy().rules.every(
          (rule) => rule.groupId == policy().groups.single.id,
        ),
        isTrue,
      );
      expect(find.byType(AppSelectionBar), findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('selected rules change direction through a draft, and the '
        'selection goes once it is applied', (tester) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');
      await addRule(tester, RuleKind.domain, 'alpha.example');
      final before = policy().rules.first.direction;
      Future<void> redirect() async {
        await tester.tap(find.byTooltip('Change direction'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nowhere').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(AppButton, 'Next'));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('Select rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all shown'));
      await tester.pumpAndSettle();
      await redirect();
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(policy().rules.map((rule) => rule.direction), [before, before]);
      expect(find.byType(AppSelectionBar), findsOneWidget);

      await redirect();
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();

      expect(policy().rules.map((rule) => rule.direction), [
        RuleDirection.block,
        RuleDirection.block,
      ]);
      expect(find.byType(AppSelectionBar), findsNothing);
    });

    testWidgets('the streamer mode covers the name of a category on its card, '
        'in the sheet and in the dialog', (tester) async {
      final semantics = tester.ensureSemantics();
      await openSites(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addGroup('Work');
      await addRule(tester, RuleKind.domain, 'zeta.example');
      expect(find.text('Work'), findsOneWidget);
      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pumpAndSettle();
      final dots = find.text(PrivateText.dotsFor('Work'));

      expect(find.text('Work'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Work')), findsNothing);
      expect(dots, findsOneWidget);

      await tester.tap(find.byTooltip('Select rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all shown'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move to a category'));
      await tester.pumpAndSettle();
      expect(find.text('Work'), findsNothing);
      expect(dots, findsNWidgets(2));

      await tester.tap(find.text('New category...'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<AppTextField>(find.byType(AppTextField).last).privacy,
        PrivacyCategory.rules,
      );
      semantics.dispose();
    });

    testWidgets('the streamer mode covers the rule a name is answered by', (
      tester,
    ) async {
      await openSites(tester);
      await addRule(tester, RuleKind.zone, 'example.com');
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setRulesEnabled(enabled: true);
      await tester.pumpAndSettle();
      await search(tester, 'shop.example.com');
      expect(find.text('By the rule *.example.com'), findsOneWidget);

      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pumpAndSettle();
      expect(find.text('By the rule *.example.com'), findsNothing);
    });

    testWidgets('a category left without a name is not made', (tester) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add category'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();
      expect(policy().groups, isEmpty);

      await tester.tap(find.byTooltip('Select rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all shown'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move to a category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New category...'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '  ');
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();
      expect(policy().groups, isEmpty);
      expect(policy().rules.single.groupId, isNull);
      expect(find.byType(AppSelectionBar), findsOneWidget);
    });

    testWidgets('a category keeps its name when the new one is empty', (
      tester,
    ) async {
      await openSites(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addGroup('Work');
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename the category'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '');
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();

      expect(policy().groups.single.name, 'Work');
    });

    testWidgets('a fetched category is no place to move a rule to', (
      tester,
    ) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');
      await addRule(tester, RuleKind.domain, 'fetched.example');
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.addGroup('Work');
      await controller.moveRules(
        {policy().rules.last},
        RuleGroup.named(
          'Feed',
          source: RuleSource(
            url: 'https://lists.example/feed',
            direction: RuleDirection.tunnel,
            updatedAt: DateTime.now(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Select rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('zeta.example'));
      await tester.pumpAndSettle();
      final feeds = find.text('Feed').evaluate().length;
      final works = find.text('Work').evaluate().length;
      await tester.tap(find.byTooltip('Move to a category'));
      await tester.pumpAndSettle();

      expect(find.text('Feed'), findsNWidgets(feeds));
      expect(find.text('Work'), findsNWidgets(works + 1));
      await tester.tap(find.text('Work').last);
      await tester.pumpAndSettle();
      expect(
        policy().rules
            .singleWhere((rule) => rule.value == 'zeta.example')
            .groupId,
        policy().groups.singleWhere((group) => group.name == 'Work').id,
      );
    });

    testWidgets('rules picked one by one go together', (tester) async {
      await openSites(tester);
      await addRule(tester, RuleKind.domain, 'zeta.example');
      await addRule(tester, RuleKind.domain, 'alpha.example');

      await tester.tap(find.byTooltip('Select rules'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppSelectionBar),
          matching: find.text('0'),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<AppIconButton>(
              find.ancestor(
                of: find.byTooltip('Delete'),
                matching: find.byType(AppIconButton),
              ),
            )
            .onPressed,
        isNull,
        reason: 'nothing picked, nothing to delete',
      );

      await tester.tap(find.text('zeta.example'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppSelectionBar),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().rules.map((rule) => rule.value), ['alpha.example']);
      expect(find.byType(AppSelectionBar), findsNothing);
      await tester.pumpAndSettle();
    });
  });

  group('application groups', () {
    const bank = 'ru.example.bank';
    const shop = 'ru.example.shop';
    const path = r'C:\Program Files\Bank\bank.exe';

    InstalledApp app(String packageName, String name) => InstalledApp(
      packageName: packageName,
      name: name,
      hasIcon: false,
      isLaunchable: true,
      isSystem: false,
    );

    Future<void> fileUnderNewGroup(WidgetTester tester, String name) async {
      await tester.tap(find.text('Move to a category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New category...'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, name);
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();
    }

    testWidgets('the add menu makes an empty category on either list', (
      tester,
    ) async {
      driver.installed = true;
      await pumpApp(tester);

      for (final (route, name) in [
        (AppRoutes.appSplitTunneling, 'Money'),
        (AppRoutes.appBlock, 'Games'),
      ]) {
        await go(tester, route);
        await tester.tap(find.byTooltip('Add'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add category'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, name);
        await tester.tap(find.widgetWithText(AppButton, 'Apply'));
        await tester.pumpAndSettle();

        expect(find.text(name), findsOneWidget);
      }
      expect(
        [for (final group in policy().appGroups) group.name],
        ['Money', 'Games'],
      );
    });

    testWidgets('a wide window stands the categories beside the programs', (
      tester,
    ) async {
      driver.installed = true;
      const money = AppGroup(id: 'g', name: 'Money');
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPaths([path]);
      await controller.fileApps(const {}, money, onDesktop: true);
      await pumpWide(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(
        tester
            .getRect(find.widgetWithText(AppCard, 'Split by application'))
            .width,
        greaterThan(2 * AppSectionColumns.minColumnWidth),
        reason: 'the switches stand above both',
      );
      expect(
        tester.getRect(find.text('Money')).left,
        greaterThan(tester.getRect(find.text('bank.exe').first).right),
      );
      expect(
        tester.getRect(find.text('Categories')).left,
        greaterThan(tester.getRect(find.text('Outside categories')).right),
      );
      expect(
        tester.getRect(find.text('Categories')).top,
        tester.getRect(find.text('Outside categories')).top,
        reason: 'both lists start level',
      );
    });

    testWidgets('a wide window stands the categories beside the apps', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = [app(bank, 'A Bank'), app(shop, 'A Shop')];
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPackages([bank]);
      await controller.fileApps(
        {bank},
        AppGroup.named('Banks'),
        onDesktop: false,
      );
      await pumpWide(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(
        tester.getRect(find.text('Banks')).left,
        greaterThan(tester.getRect(find.text('A Shop')).right),
      );
      expect(
        tester.getRect(find.text('Categories')).left,
        greaterThan(tester.getRect(find.text('Outside categories')).right),
      );
      expect(
        tester.getRect(find.text('Categories')).top,
        tester.getRect(find.text('Outside categories')).top,
        reason: 'both lists start level',
      );
      expect(
        tester.getRect(find.widgetWithText(AppTextField, 'Search')).width,
        greaterThan(2 * AppSectionColumns.minColumnWidth),
        reason: 'the search stands above both',
      );
    });

    testWidgets('an app category wears the icon picked from its menu', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = [app(bank, 'A Bank')];
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPackages([bank]);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);
      await tester.longPress(find.text('A Bank'));
      await tester.pumpAndSettle();
      await fileUnderNewGroup(tester, 'Banks');

      await tester.longPress(find.text('Banks'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Category icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(AppIcons.iconBank).first);
      await tester.pumpAndSettle();

      expect(policy().appGroups.single.icon, const SymbolIcon(IconSymbol.bank));
      expect(
        find.descendant(
          of: find.byType(CategoryIcon),
          matching: find.byIcon(AppIcons.iconBank),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a phone app goes into a group that switches it off as one', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = [app(bank, 'A Bank'), app(shop, 'A Shop')];
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPackages([bank, shop]);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.longPress(find.text('A Bank'));
      await tester.pumpAndSettle();
      await fileUnderNewGroup(tester, 'Banks');

      expect(policy().appGroups.single.name, 'Banks');
      expect(policy().appGroupOf, {bank: policy().appGroups.single.id});
      expect(find.text('1 app'), findsOneWidget);
      expect(find.text('A Bank'), findsNothing, reason: 'only in the group');

      await tester.tap(find.text('Banks'));
      await tester.pumpAndSettle();
      expect(find.text('A Bank'), findsOneWidget);

      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is AppSwitch && widget.label == 'Banks',
        ),
      );
      await tester.pumpAndSettle();

      expect(policy().appPackages, [bank, shop]);
      expect(policy().activeAppPackages, [shop]);
      expect(find.text('Off'), findsOneWidget);
    });

    testWidgets('a phone app dragged into a group is chosen with it', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = [app(bank, 'A Bank'), app(shop, 'A Shop')];
      const banks = AppGroup(id: 'g', name: 'Banks');
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .fileApps(const {}, banks, onDesktop: false);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      final finger = await tester.startGesture(
        tester.getCenter(gripOf(find.text('A Shop'))),
      );
      await finger.moveBy(const Offset(0, 20));
      await finger.moveTo(tester.getCenter(find.text('Banks')));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();

      expect(policy().appPackages, [shop]);
      expect(policy().appGroupOf, {shop: 'g'});
      expect(find.text('A Shop'), findsNothing, reason: 'only in the group');
    });

    testWidgets('picked-out phone apps go into a new group together', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = [
        app(bank, 'A Bank'),
        app(shop, 'A Shop'),
        app('ru.example.taxi', 'A Taxi'),
      ];
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPackages([bank, shop]);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.byTooltip('Select apps'));
      await tester.pumpAndSettle();

      expect(find.text('A Taxi'), findsNothing, reason: 'not chosen');
      await tester.tap(find.text('A Bank'));
      await tester.pump();
      await tester.tap(find.text('A Shop'));
      await tester.pumpAndSettle();
      expect(find.text('Selected: 2'), findsOneWidget);
      expect(policy().appPackages, [bank, shop], reason: 'a tap picks out');

      await tester.tap(find.widgetWithText(AppButton, 'Move to a category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New category...'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Money');
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pump();

      final group = policy().appGroups.single;
      expect(policy().appGroupOf, {bank: group.id, shop: group.id});
      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        ['Moved: 2'],
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Selected:'), findsNothing);
      expect(find.text('A Taxi'), findsOneWidget);
    });

    testWidgets('every program is picked out at once into a group there', (
      tester,
    ) async {
      driver.installed = true;
      const other = r'C:\Program Files\Shop\shop.exe';
      const money = AppGroup(id: 'g', name: 'Money');
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPaths([path, other]);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .fileApps(const {}, money, onDesktop: true);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.byTooltip('Select apps'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(AppButton, 'Select every chosen app'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Selected: 2'), findsOneWidget);

      await tester.tap(find.widgetWithText(AppButton, 'Move to a category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Money').last);
      await tester.pumpAndSettle();

      expect(policy().appGroupOf, {path: 'g', other: 'g'});
      expect(policy().appPaths, [path, other]);
    });

    testWidgets('the category every picked app is in is not offered again, the '
        'way out is', (tester) async {
      driver.installed = true;
      const other = r'C:\Program Files\Shop\shop.exe';
      const money = AppGroup(id: 'g', name: 'Money');
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPaths([path, other]);
      await controller.fileApps(
        {other},
        const AppGroup(id: 'h', name: 'Games'),
        onDesktop: true,
      );
      await controller.fileApps({path}, money, onDesktop: true);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);
      await tester.tap(find.text('Money'));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('bank.exe'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to a category'));
      await tester.pumpAndSettle();
      expect(find.text('Money'), findsOneWidget, reason: 'the card alone');
      expect(find.text('Games'), findsNWidgets(2));

      await tester.tap(find.text('Outside categories').last);
      await tester.pumpAndSettle();
      expect(policy().appGroupOf, {other: 'h'});
    });

    testWidgets('the streamer mode keeps the name of a category out of its '
        'switch', (tester) async {
      final semantics = tester.ensureSemantics();
      driver.installed = true;
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .fileApps(
            const {},
            const AppGroup(id: 'g', name: 'Money'),
            onDesktop: true,
          );
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);
      expect(find.bySemanticsLabel(RegExp('Money')), findsWidgets);

      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel(RegExp('Money')), findsNothing);
      semantics.dispose();
    });

    testWidgets('an empty category waits on both lists', (tester) async {
      driver.installed = true;
      const money = AppGroup(id: 'g', name: 'Money');
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.fileApps(const {}, money, onDesktop: true);
      await pumpApp(tester);

      await go(tester, AppRoutes.appSplitTunneling);
      expect(find.text('Money'), findsOneWidget);
      expect(find.text('No programs chosen'), findsOneWidget);

      await go(tester, AppRoutes.appBlock);
      expect(find.text('Money'), findsOneWidget);
      expect(find.text('No programs chosen'), findsOneWidget);
    });

    testWidgets('a category of chosen apps alone stays off the blocked list', (
      tester,
    ) async {
      driver.installed = true;
      const money = AppGroup(id: 'g', name: 'Money');
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPaths([path]);
      await controller.fileApps({path}, money, onDesktop: true);
      await pumpApp(tester);

      await go(tester, AppRoutes.appBlock);
      expect(find.text('Money'), findsNothing);
    });

    testWidgets('with every program filed both lists keep a place to drop', (
      tester,
    ) async {
      driver.installed = true;
      const money = AppGroup(id: 'g', name: 'Money');
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPaths([path]);
      await controller.fileApps({path}, money, onDesktop: true);
      await pumpApp(tester);
      const dropOut = 'Drag an app here to take it out of its category';

      await go(tester, AppRoutes.appSplitTunneling);
      expect(find.text('Money'), findsOneWidget);
      expect(find.text(dropOut), findsOneWidget);

      await controller.setBlockedApps([path], onDesktop: true);
      await go(tester, AppRoutes.appBlock);
      expect(find.text('Money'), findsOneWidget);
      expect(find.text(dropOut), findsOneWidget);
    });

    testWidgets('a program is filed from its menu, dissolving keeps it, and '
        'the way back files it again', (tester) async {
      driver.installed = true;
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPaths([path]);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.text(path), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await fileUnderNewGroup(tester, 'Money');

      expect(find.text('1 app'), findsOneWidget);
      expect(find.text(path), findsNothing, reason: 'only in the group');

      await tester.longPress(find.text('Money'));
      await tester.pumpAndSettle();
      final money = policy().appGroups.single;
      await tester.tap(find.text('Dissolve the category'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().appGroups, isEmpty);
      expect(policy().appGroupOf, isEmpty);
      expect(policy().appPaths, [path]);
      expect(find.text(path), findsOneWidget);
      expect(
        find.text(
          'The category is dissolved, its applications stay in the '
          'list',
        ),
        findsOneWidget,
      );

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(policy().appGroups, [money]);
      expect(policy().appGroupOf, {path: money.id});
      expect(find.text(path), findsNothing, reason: 'only in the group');
      await tester.pumpAndSettle();
    });

    testWidgets('a mouse puts program categories in their own order', (
      tester,
    ) async {
      driver.installed = true;
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPaths([path]);
      for (final group in const [
        AppGroup(id: 'g1', name: 'Money'),
        AppGroup(id: 'g2', name: 'Games'),
      ]) {
        await controller.fileApps(const {}, group, onDesktop: true);
      }
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      final mouse = await tester.startGesture(
        tester.getCenter(gripOf(find.text('Games'))),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, -24));
      await mouse.moveTo(tester.getTopLeft(find.text('Money')));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();

      expect(policy().appGroups.map((group) => group.name), ['Games', 'Money']);
    });

    testWidgets('a mouse drags a program into a group and back out', (
      tester,
    ) async {
      driver.installed = true;
      const other = r'C:\Program Files\Shop\shop.exe';
      const money = AppGroup(id: 'g', name: 'Money');
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPaths([path, other]);
      await controller.fileApps(const {}, money, onDesktop: true);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      // The top of the name: over the upper half of its row.
      Future<void> drag(Finder from, Finder to) async {
        final mouse = await tester.startGesture(
          tester.getCenter(gripOf(from)),
          kind: PointerDeviceKind.mouse,
        );
        await mouse.moveBy(const Offset(0, 24));
        await mouse.moveTo(tester.getTopLeft(to) + const Offset(4, 2));
        await tester.pump();
        await mouse.up();
        await tester.pumpAndSettle();
      }

      await drag(find.text(path), find.text('Money'));
      expect(policy().appGroupOf, {path: 'g'});
      expect(find.text(path), findsNothing);

      await tester.tap(find.text('Money'));
      await tester.pumpAndSettle();
      await drag(find.text(path), find.text('shop.exe'));

      expect(policy().appGroupOf, isEmpty);
      expect(policy().appPaths, [path, other]);
    });
  });

  group('applications', () {
    testWidgets('the desktop offers the driver before anything else', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('Split tunnel driver'), findsOneWidget);
      expect(
        find.widgetWithText(AppButton, 'Install the driver'),
        findsOneWidget,
      );
      expect(find.byTooltip('Add'), findsOneWidget);
    });

    testWidgets('a driver held by another client names the client', (
      tester,
    ) async {
      driver.reason = SplitDriverReason.original;
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(
        find.text('Split tunneling by application is unavailable'),
        findsOneWidget,
      );
      expect(find.textContaining('original AmneziaVPN client'), findsOneWidget);
      expect(
        find.widgetWithText(AppButton, 'Install the driver'),
        findsNothing,
      );
    });

    Finder button(String label) => find.widgetWithText(AppButton, label);

    Future<void> openTakeover(WidgetTester tester) async {
      await tester.tap(button('Take the driver'));
      await tester.pumpAndSettle();
    }

    Future<void> confirmTakeover(WidgetTester tester) async {
      await tester.tap(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.text('Take the driver'),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'the original gives the driver up when asked, and gets it back',
      (tester) async {
        driver.reason = SplitDriverReason.original;
        await pumpApp(tester);
        await go(tester, AppRoutes.appSplitTunneling);

        await openTakeover(tester);
        expect(
          find.textContaining('its tunnel and kill switch will turn off'),
          findsOneWidget,
        );
        expect(driver.takes, isEmpty);
        await confirmTakeover(tester);

        expect(driver.takes, [false]);
        expect(button('Install the driver'), findsOneWidget);
        await tester.tap(button('Put it back as it was'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('original AmneziaVPN client'),
          findsOneWidget,
        );
        expect(button('Put it back as it was'), findsNothing);
      },
    );

    testWidgets('the original stays off with Windows only when ticked', (
      tester,
    ) async {
      driver.reason = SplitDriverReason.original;
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await openTakeover(tester);
      await tester.tap(find.text('Do not start it with Windows'));
      await tester.pumpAndSettle();
      await confirmTakeover(tester);

      expect(driver.takes, [true]);
    });

    testWidgets('a driver the original left loaded is taken without a choice', (
      tester,
    ) async {
      driver.reason = SplitDriverReason.originalDriver;
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await openTakeover(tester);
      expect(find.text('Do not start it with Windows'), findsNothing);
      await confirmTakeover(tester);

      expect(driver.takes, [false]);
      expect(button('Put it back as it was'), findsNothing);
    });

    testWidgets('an original that would not let go is said', (tester) async {
      driver
        ..reason = SplitDriverReason.original
        ..nextFailure = const TunnelFailure(
          TunnelFailureReason.splitDriverFailed,
        );
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await openTakeover(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.text('Take the driver'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.textContaining('did not let the driver go'), findsOneWidget);
      expect(button('Take the driver'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a driver at work is not given back', (tester) async {
      driver
        ..installed = true
        ..active = true
        ..returnable = true;
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.textContaining('Disconnect to give it back'), findsOneWidget);
      expect(
        tester.widget<AppButton>(button('Put it back as it was')).onPressed,
        isNull,
      );
    });

    testWidgets('only AmneziaVPN is asked for the driver', (tester) async {
      for (final reason in [
        SplitDriverReason.mullvad,
        SplitDriverReason.foreign,
      ]) {
        driver.reason = reason;
        container.invalidate(splitDriverControllerProvider);
        await pumpApp(tester);
        await go(tester, AppRoutes.appSplitTunneling);

        expect(button('Take the driver'), findsNothing, reason: '$reason');
      }
    });

    testWidgets('a driver stuck mid-unload asks for a restart', (tester) async {
      driver.reason = SplitDriverReason.unloading;
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(
        find.textContaining('unavailable until a restart'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(AppButton, 'Install the driver'),
        findsNothing,
      );
    });

    testWidgets('an installed driver takes programs from the picker', (
      tester,
    ) async {
      driver.installed = true;
      picker.pickedPath = r'C:\Program Files\Bank\bank.exe';
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('No programs chosen'), findsOneWidget);
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add a program'));
      await tester.pumpAndSettle();

      expect(policy().appPaths, [r'C:\Program Files\Bank\bank.exe']);
      expect(find.text('bank.exe'), findsOneWidget);
    });

    testWidgets('a browser added to an excluding list is said, with the way '
        'back', (tester) async {
      driver.installed = true;
      browsers.apps = const [r'C:\Program Files\Mozilla Firefox\firefox.exe'];
      picker.pickedPath = r'c:\program files\mozilla firefox\FIREFOX.EXE';
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add a program'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('The browser goes past the tunnel'), findsOneWidget);
      expect(policy().appPaths, [
        r'c:\program files\mozilla firefox\FIREFOX.EXE',
      ]);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(policy().appPaths, isEmpty);
      await tester.pumpAndSettle();
    });

    testWidgets('a browser removed from an including list is said, with the '
        'way back to its place', (tester) async {
      driver.installed = true;
      browsers.apps = const [r'C:\Program Files\Mozilla Firefox\firefox.exe'];
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppsMode(AppsMode.onlyListed);
      await controller.setAppPaths([
        r'C:\Program Files\Mozilla Firefox\firefox.exe',
        r'C:\Tools	ool.exe',
      ]);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      Future<void> remove(Finder row) async {
        await tester.longPress(
          find.descendant(of: row, matching: find.byType(Text)).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
      }

      await remove(find.byType(ProgramRow).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('The browser goes past the tunnel'), findsOneWidget);
      expect(policy().appPaths, hasLength(1));

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        policy().appPaths.first,
        r'C:\Program Files\Mozilla Firefox\firefox.exe',
      );
      await tester.pumpAndSettle();

      await remove(find.byType(ProgramRow).last);
      await tester.pumpAndSettle();
      expect(find.text('The browser goes past the tunnel'), findsNothing);
      expect(policy().appPaths, [
        r'C:\Program Files\Mozilla Firefox\firefox.exe',
      ]);
    });

    testWidgets('the screen menu unfolds the hold that removes the driver', (
      tester,
    ) async {
      driver.installed = true;
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('Remove the driver'), findsNothing);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove the driver'));
      await tester.pumpAndSettle();
      expect(driver.uninstalls, 0, reason: 'the menu only unfolds the hold');
      expect(find.byType(AppDialog), findsNothing);
      final hold = find.widgetWithText(AppHoldButton, 'Remove the driver');
      expect(hold, findsOneWidget);
      expect(
        find.text(
          'Only a new install with administrator rights brings it back',
        ),
        findsOneWidget,
      );

      await tester.tap(hold);
      await tester.pumpAndSettle();
      expect(driver.uninstalls, 0, reason: 'a tap is not a hold');

      await tester.holdToConfirm(hold);
      await tester.pumpAndSettle();

      expect(driver.installed, isFalse);
      expect(find.byType(AppHoldButton), findsNothing);
      expect(
        find.widgetWithText(AppButton, 'Install the driver'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Remove the driver'), findsNothing);
    }, skip: !Platform.isWindows);

    testWidgets('a chosen program wears the name the system knows', (
      tester,
    ) async {
      driver.installed = true;
      system.apps = const [
        InstalledApp(
          packageName: r'C:\Program Files\Bank\bank.exe',
          name: 'A Bank',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
      ];
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPaths([r'C:\Program Files\Bank\bank.exe']);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('A Bank'), findsOneWidget);
      expect(find.text('bank.exe'), findsNothing);
    });

    testWidgets('a program nothing holds says so, and stays chosen', (
      tester,
    ) async {
      driver.installed = true;
      driver.rejected = const [r'E:\Portable\tool.exe'];
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPaths([r'E:\Portable\tool.exe']);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(
        find.text('Not applied: the file cannot be reached'),
        findsOneWidget,
      );
      expect(policy().appPaths, [r'E:\Portable\tool.exe']);
    });

    testWidgets('a program nothing holds takes the file pointed at instead', (
      tester,
    ) async {
      driver.installed = true;
      driver.rejected = const [r'C:\App\1.0\app.exe'];
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPaths([r'C:\App\1.0\app.exe', r'C:\Tools\tool.exe']);
      picker.pickedPath = r'C:\App\2.0\app.exe';
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.text('Choose the new file'));
      await tester.pumpAndSettle();

      expect(policy().appPaths, [r'C:\App\2.0\app.exe', r'C:\Tools\tool.exe']);
    });

    testWidgets('a program an update moved is offered at its new place', (
      tester,
    ) async {
      driver.installed = true;
      driver.rejected = const [r'C:\App\1.0\app.exe'];
      disk = FakeProgramFiles(const [r'C:\App\1.1\app.exe']);
      await build();
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPaths([r'C:\App\1.0\app.exe', r'C:\Tools\tool.exe']);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text(r'C:\App\1.1\app.exe'), findsOneWidget);
      expect(policy().appPaths.first, r'C:\App\1.0\app.exe');

      await tester.tap(find.text('Use the file found'));
      await tester.pumpAndSettle();

      expect(policy().appPaths, [r'C:\App\1.1\app.exe', r'C:\Tools\tool.exe']);
    });

    testWidgets('nothing found leaves only the choice of a file', (
      tester,
    ) async {
      driver.installed = true;
      driver.rejected = const [r'C:\App\1.0\app.exe'];
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPaths([r'C:\App\1.0\app.exe']);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('Choose the new file'), findsOneWidget);
      expect(find.text('Use the file found'), findsNothing);
    });

    testWidgets('another VPN out of reach of the chosen programs is named', (
      tester,
    ) async {
      driver.installed = true;
      driver.unreached = const ['NetBird', 'Tailscale'];
      final traffic = container.read(trafficPolicyControllerProvider.notifier);
      await traffic.setAppPaths([r'C:\Program Files\Bank\bank.exe']);
      await traffic.setAppsEnabled(enabled: true);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(
        find.text("Another VPN's network is out of reach"),
        findsOneWidget,
      );
      expect(find.textContaining('NetBird, Tailscale'), findsOneWidget);

      await traffic.setAppsEnabled(enabled: false);
      await tester.pumpAndSettle();
      expect(find.text("Another VPN's network is out of reach"), findsNothing);
    });

    testWidgets(
      'new starts the service misses are named until it hears them again',
      (tester) async {
        driver
          ..installed = true
          ..active = true
          ..partial = true;
        final traffic = container.read(
          trafficPolicyControllerProvider.notifier,
        );
        await traffic.setAppPaths(['/opt/bank/bank']);
        await traffic.setAppsEnabled(enabled: true);
        await pumpApp(tester);
        await go(tester, AppRoutes.appSplitTunneling);

        expect(find.text('New starts may miss the list'), findsOneWidget);

        driver.partial = false;
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(find.text('New starts may miss the list'), findsNothing);
      },
    );

    testWidgets('the picker adds a program the system lists', (tester) async {
      driver.installed = true;
      system.apps = const [
        InstalledApp(
          packageName: r'C:\Program Files\Bank\bank.exe',
          name: 'A Bank',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
      ];
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a program'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A Bank'));
      await tester.pumpAndSettle();

      expect(policy().appPaths, [r'C:\Program Files\Bank\bank.exe']);
    });

    testWidgets('a program can be chosen out of what is running', (
      tester,
    ) async {
      driver.installed = true;
      driver.running = const [
        InstalledApp(
          packageName: r'D:\Games\portable\launcher.exe',
          name: 'launcher.exe',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
      ];
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a program'));
      await tester.pumpAndSettle();
      expect(find.text('launcher.exe'), findsNothing);

      await tester.tap(find.text('Running'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('launcher.exe'));
      await tester.pumpAndSettle();

      expect(policy().appPaths, [r'D:\Games\portable\launcher.exe']);
    });

    testWidgets('an empty running list says the service did not answer', (
      tester,
    ) async {
      driver.installed = true;
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a program'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Running'));
      await tester.pumpAndSettle();

      expect(find.text('The service did not answer'), findsOneWidget);
    });

    testWidgets('the include mode is offered on the desktop', (tester) async {
      driver.installed = true;
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.text('Only the chosen'));
      await tester.pumpAndSettle();

      expect(policy().appsMode, AppsMode.onlyListed);
    });

    testWidgets('an including list on the desktop offers the strict mode and '
        'names the resolver of the machine', (tester) async {
      driver.installed = true;
      await pumpApp(tester);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPaths([r'C:\Program Files\Bank\bank.exe']);
      await controller.setAppsEnabled(enabled: true);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('Strict mode'), findsNothing);

      await controller.setAppsMode(AppsMode.onlyListed);
      await tester.pumpAndSettle();

      expect(find.text('Strict mode'), findsOneWidget);
      expect(find.textContaining("the tunnel's DNS"), findsOneWidget);
    });

    for (final (json, covered) in [
      (amneziaServerJson(), true),
      (xrayServerJson(), true),
      (openVpnServerJson(), false),
    ]) {
      testWidgets('the strict mode says whether the protocol has it '
          '(covered: $covered)', (tester) async {
        desktop = false;
        container.dispose();
        await build();
        await container
            .read(serversControllerProvider.notifier)
            .add(decodeServer(id: 'a', json: json));
        await container
            .read(trafficPolicyControllerProvider.notifier)
            .setAppsEnabled(enabled: true);
        await pumpApp(tester);
        await go(tester, AppRoutes.appSplitTunneling);

        expect(find.text('Strict mode'), findsOneWidget);
        expect(
          find.textContaining('has no strict mode yet'),
          covered ? findsNothing : findsOneWidget,
        );
      });
    }

    testWidgets('a session without a server says nothing about strict mode', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build(
        overrides: [localSessionSupportedProvider.overrideWithValue(true)],
      );
      await container
          .read(serversControllerProvider.notifier)
          .activate(localSessionId);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppsEnabled(enabled: true);
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('Strict mode'), findsOneWidget);
      expect(find.textContaining('has no strict mode yet'), findsNothing);
    });

    testWidgets('the list holds up on a narrow screen at 200% font', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = const [
        InstalledApp(
          packageName: 'com.example.banking.mobile.application',
          name: 'A Bank With A Rather Long Name',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
        InstalledApp(
          packageName: 'org.example.browser',
          name: null,
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
      ];

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: VerqisApp(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await go(tester, AppRoutes.appSplitTunneling);

      expect(tester.takeException(), isNull);
      // The suggestion over an empty choice pushes the rows below the fold.
      await tester.scrollUntilVisible(
        find.text('A Bank With A Rather Long Name'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('A Bank With A Rather Long Name'), findsOneWidget);

      await tester.tap(find.text('Split by application'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // The header outgrows the window at this size and scrolls away.
      await tester.scrollUntilVisible(
        find.byType(TextField),
        200,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.enterText(find.byType(TextField).first, 'browser');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('org.example.browser'), findsOneWidget);
    });

    testWidgets('the grid draws icons alone, sized to the row', (tester) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = const [
        InstalledApp(
          packageName: 'org.example.browser',
          name: 'Browser',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
      ];
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('Browser'), findsOneWidget);

      await container
          .read(appsViewControllerProvider.notifier)
          .select(AppsView.grid);
      await tester.pumpAndSettle();

      expect(find.byType(CustomScrollView), findsOneWidget);
      expect(find.text('Browser'), findsNothing);
      expect(
        find.bySemanticsLabel('Browser'),
        findsOneWidget,
        reason: 'the name is still what a screen reader is told',
      );

      // Two «Browser» apps on one phone are told apart only by the package.
      final tooltip = tester.widget<Tooltip>(
        find.descendant(
          of: find.byType(SliverGrid),
          matching: find.byType(Tooltip),
        ),
      );

      expect(tooltip.preferBelow, isFalse);
      expect(
        tooltip.richMessage?.toPlainText(),
        'Browser\norg.example.browser',
      );
    });

    testWidgets('the header scrolls away with the apps, the search stays', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = [
        for (var index = 0; index < 40; index++)
          InstalledApp(
            packageName: 'org.example.app$index',
            name: 'App $index',
            hasIcon: false,
            isLaunchable: true,
            isSystem: false,
          ),
      ];
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);
      await tester.tap(find.text('Split by application'));
      await tester.pumpAndSettle();

      final strict = find.text('Strict mode');
      final search = find.widgetWithText(TextField, 'Search');
      expect(strict, findsOneWidget);
      expect(
        tester.getTopLeft(strict).dy,
        lessThan(tester.getTopLeft(search).dy),
        reason: 'above the apps rather than after the last of them',
      );

      final searchTop = tester.getTopLeft(search).dy;
      await tester.drag(
        find.text('Split by application'),
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();

      expect(strict.hitTestable(), findsNothing);
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(search).dy, lessThan(searchTop));
    });

    testWidgets('an empty choice offers the suggestion as a card', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      final card = find.text('Applications to send outside the tunnel');
      expect(card, findsOneWidget);
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(card, findsNWidgets(2), reason: 'the card and the sheet title');

      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPackages(const ['org.example.browser']);
      await tester.pumpAndSettle();
      expect(card, findsOneWidget, reason: 'the sheet title alone');
    });

    testWidgets('only what is ticked in the suggestion goes around', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = const [
        InstalledApp(
          packageName: 'ru.example.bank',
          name: 'Bank',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
        InstalledApp(
          packageName: 'org.example.shop',
          name: 'Shop',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
        InstalledApp(
          packageName: 'org.example.browser',
          name: 'Browser',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
      ];
      system.installers = const {'org.example.shop': 'ru.vk.store'};
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await fromTheMenu(tester, 'Applications to send outside the tunnel');
      await tester.pumpAndSettle();

      final bank = find.widgetWithText(
        InstalledAppRow,
        'Package of a Russian service',
      );
      expect(find.text('Bank'), findsNWidgets(2));
      expect(bank, findsOneWidget);
      expect(find.text('Installed from RuStore'), findsOneWidget);
      expect(
        find.text('Browser'),
        findsOneWidget,
        reason: 'the list behind the sheet has it, the sheet does not',
      );
      expect(
        find.textContaining('it will be turned on as «All but the chosen»'),
        findsOneWidget,
      );
      final apply = find.widgetWithText(AppButton, 'Send outside the tunnel');
      expect(tester.widget<AppButton>(apply).onPressed, isNull);

      await tester.tap(bank);
      await tester.pumpAndSettle();
      await tester.tap(apply);
      await tester.pumpAndSettle();

      expect(policy().appsEnabled, isTrue);
      expect(policy().appsMode, AppsMode.allExceptListed);
      expect(policy().appPackages, ['ru.example.bank']);
      expect(bank, findsNothing);
    });

    testWidgets('an «only the chosen» list loses what is sent around', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = const [
        InstalledApp(
          packageName: 'ru.example.bank',
          name: 'Bank',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
        InstalledApp(
          packageName: 'org.example.browser',
          name: 'Browser',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
      ];
      await pumpApp(tester);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppsMode(AppsMode.onlyListed);
      await controller.setAppPackages([
        'ru.example.bank',
        'org.example.browser',
      ]);
      await controller.setAppsEnabled(enabled: true);
      await go(tester, AppRoutes.appSplitTunneling);

      await fromTheMenu(tester, 'Applications to send outside the tunnel');
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(InstalledAppRow, 'Package of a Russian service'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send outside the tunnel'));
      await tester.pumpAndSettle();

      expect(policy().appsMode, AppsMode.onlyListed);
      expect(policy().appPackages, ['org.example.browser']);
    });

    testWidgets('the suggestion holds up on a narrow screen at 200% font', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = [
        for (var index = 0; index < 12; index++)
          InstalledApp(
            packageName: 'ru.example.service$index',
            name: 'A Service With A Rather Long Name $index',
            hasIcon: false,
            isLaunchable: true,
            isSystem: false,
          ),
      ];
      system.installers = {
        for (final app in system.apps) app.packageName: 'ru.vk.store',
      };

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(2)),
            child: VerqisApp(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await go(tester, AppRoutes.appSplitTunneling);

      await fromTheMenu(tester, 'Applications to send outside the tunnel');
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Send outside the tunnel'), findsOneWidget);
    });

    testWidgets('the desktop has no packages to suggest', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(
        find.text('Applications to send outside the tunnel'),
        findsNothing,
      );
    });

    testWidgets('a system with no applications says so', (tester) async {
      desktop = false;
      container.dispose();
      await build();
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('Nothing found'), findsOneWidget);
    });
  });

  group('exchanging the choice of applications', () {
    const InstalledApp browser = InstalledApp(
      packageName: 'org.example.browser',
      name: 'Browser',
      hasIcon: false,
      isLaunchable: true,
      isSystem: false,
    );

    Future<void> onAPhone(WidgetTester tester) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = const [browser];
      await pumpApp(tester);
      await go(tester, AppRoutes.appSplitTunneling);
    }

    testWidgets('the choice goes out with the mode it was made in', (
      tester,
    ) async {
      await onAPhone(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPackages(const ['org.example.browser']);
      await tester.pumpAndSettle();

      await fromTheMenu(tester, 'Export the choice');
      await tester.pump();

      expect(picker.saved.single.fileName, 'verqis-apps.json');
      final written =
          jsonDecode(picker.saved.single.text) as Map<String, Object?>;
      expect(written['appPackages'], ['org.example.browser']);
      expect(written['appsMode'], 'allExceptListed');
      await tester.pumpAndSettle();
    });

    testWidgets('an empty choice has nothing to write', (tester) async {
      await onAPhone(tester);

      await fromTheMenu(tester, 'Export the choice');
      await tester.pump();

      expect(picker.saved, isEmpty);
      expect(
        find.text('No application is chosen, so there is nothing to write.'),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
    });

    testWidgets('an imported choice names what is not installed here', (
      tester,
    ) async {
      await onAPhone(tester);

      picker.pickedText =
          '{"appPackages": ["org.example.browser", "com.bank.app"]}';
      await fromTheMenu(tester, 'Import a choice');
      await tester.pumpAndSettle();

      expect(
        find.text('1 of them was not found here and will not be added:'),
        findsOneWidget,
      );
      expect(
        find.text('com.bank.app'),
        findsOneWidget,
        reason: 'a package dropped in silence is a rule nobody made',
      );

      await tester.tap(find.widgetWithText(AppButton, 'Add to the choice'));
      await tester.pumpAndSettle();

      expect(policy().appPackages, ['org.example.browser']);
    });

    testWidgets(
      'replacing the choice takes the mode along and adding does not',
      (tester) async {
        await onAPhone(tester);

        picker.pickedText =
            '{"appsMode": "onlyListed",'
            ' "appPackages": ["org.example.browser"]}';
        await fromTheMenu(tester, 'Import a choice');
        await tester.pumpAndSettle();

        expect(
          find.textContaining('The file was written for «Only the chosen»'),
          findsOneWidget,
        );

        await tester.tap(find.widgetWithText(AppButton, 'Add to the choice'));
        await tester.pumpAndSettle();

        expect(policy().appPackages, ['org.example.browser']);
        expect(policy().appsMode, AppsMode.allExceptListed);

        picker.pickedText =
            '{"appsMode": "onlyListed",'
            ' "appPackages": ["org.example.browser"]}';
        await fromTheMenu(tester, 'Import a choice');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(AppButton, 'Replace the choice'));
        await tester.pumpAndSettle();

        expect(policy().appsMode, AppsMode.onlyListed);
      },
    );

    testWidgets('under a profile the choice is the profile\'s', (tester) async {
      await onAPhone(tester);
      final policies = container.read(trafficPolicyControllerProvider.notifier);
      await policies.setAppPackages(const ['org.example.standard']);
      final apps = await editProfileWith(ProfileSection.apps);
      await policies.setAppsMode(AppsMode.onlyListed);
      await policies.setAppPackages(const ['org.example.own']);
      await tester.pumpAndSettle();

      await fromTheMenu(tester, 'Export the choice');
      await tester.pump();

      final written =
          jsonDecode(picker.saved.single.text) as Map<String, Object?>;
      expect(written['appPackages'], ['org.example.own']);
      expect(written['appsMode'], 'onlyListed');
      await tester.pumpAndSettle();

      picker.pickedText =
          '{"appsMode": "allExceptListed",'
          ' "appPackages": ["org.example.browser"]}';
      await fromTheMenu(tester, 'Import a choice');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The file was written for «All but the chosen»'),
        findsOneWidget,
      );
      // The screens turn to the standard settings under the open question.
      container.read(editedProfileIdProvider.notifier).edit(null);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add to the choice'));
      await tester.pumpAndSettle();

      expect(apps()?.apps?.appPackages, [
        'org.example.own',
        'org.example.browser',
      ]);
      expect(apps()?.apps?.appsMode, AppsMode.onlyListed);
      expect(policy().appPackages, ['org.example.standard']);

      container.read(editedProfileIdProvider.notifier).edit(apps()?.id);
      await tester.pumpAndSettle();
      await fromTheMenu(tester, 'Import a choice');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Replace the choice'));
      await tester.pumpAndSettle();

      expect(apps()?.apps?.appPackages, ['org.example.browser']);
      expect(apps()?.apps?.appsMode, AppsMode.allExceptListed);
      expect(policy().appPackages, ['org.example.standard']);
    });

    testWidgets(
      'a file that names none of the installed ones applies nothing',
      (tester) async {
        await onAPhone(tester);

        picker.pickedText = '{"appPackages": ["com.bank.app"]}';
        await fromTheMenu(tester, 'Import a choice');
        await tester.pumpAndSettle();

        expect(find.text('com.bank.app'), findsOneWidget);
        expect(
          find.widgetWithText(AppButton, 'Add to the choice'),
          findsNothing,
        );

        await tester.tap(find.widgetWithText(AppButton, 'Close'));
        await tester.pumpAndSettle();

        expect(policy().appPackages, isEmpty);
      },
    );

    testWidgets('a file holding only the other half of the format says so', (
      tester,
    ) async {
      await onAPhone(tester);

      picker.pickedText = '{"appPaths": ["/usr/bin/browser"]}';
      await fromTheMenu(tester, 'Import a choice');
      await tester.pump();

      expect(
        find.textContaining('the choice of another platform'),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
    });

    testWidgets('the choice is handed over as a file, not only saved', (
      tester,
    ) async {
      await onAPhone(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setAppPackages(const ['org.example.browser']);
      await tester.pumpAndSettle();

      await fromTheMenu(tester, 'Share');
      await tester.pumpAndSettle();

      expect(picker.sentFiles.single.fileName, 'verqis-apps.json');
      expect(picker.saved, isEmpty);
    });

    testWidgets(
      'a path that is gone goes, and one on a volume that is out stays',
      (tester) async {
        driver.installed = true;
        await pumpApp(tester);
        await go(tester, AppRoutes.appSplitTunneling);

        const here = r'C:\Program Files\Browser\browser.exe';
        const gone = r'C:\Program Files\Old\old.exe';
        const elsewhere = r'E:\Portable\app.exe';
        picker.presence[gone] = PathPresence.gone;
        picker.presence[elsewhere] = PathPresence.volumeAway;

        picker.pickedText = jsonEncode(<String, Object?>{
          'appPaths': <String>[here, gone, elsewhere],
        });
        await fromTheMenu(tester, 'Import a choice');
        await tester.pumpAndSettle();

        expect(find.textContaining('was not found here'), findsOneWidget);
        expect(find.textContaining('not attached'), findsOneWidget);

        await tester.tap(find.widgetWithText(AppButton, 'Replace the choice'));
        await tester.pumpAndSettle();

        expect(policy().appPaths, [here, elsewhere]);
      },
    );
  });

  group('kill switch', () {
    testWidgets('the strict mode blocks at once and is undone back to off', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);

      await tester.tap(find.text('Always'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(policy().killSwitch, KillSwitchMode.strict);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pumpAndSettle();

      expect(policy().killSwitch, KillSwitchMode.off);
    });

    testWidgets('an including list of programs is said to narrow the switch', (
      tester,
    ) async {
      driver.installed = true;
      await pumpApp(tester);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppPaths([r'C:\Program Files\Bank\bank.exe']);
      await controller.setAppsEnabled(enabled: true);
      await go(tester, AppRoutes.killSwitch);

      expect(find.textContaining('blocks only them'), findsNothing);

      await controller.setAppsMode(AppsMode.onlyListed);
      await tester.pumpAndSettle();

      expect(find.textContaining('blocks only them'), findsOneWidget);
    });

    testWidgets('the strict mode says it outlasts the service', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);

      expect(find.text('«Always» outlasts the service'), findsNothing);

      await tester.tap(find.text('Always'));
      await tester.pumpAndSettle();

      expect(find.text('«Always» outlasts the service'), findsOneWidget);
    });

    testWidgets('filters nobody asked for say how to take them off', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);
      channel.emitStatus(
        ConnectionStatus.disconnected,
        killSwitch: KillSwitchState.orphaned,
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Filters are blocking and no mode asks for them'),
        findsNWidgets(2),
        reason: 'on the stage and in the card',
      );

      await tester.tap(_unfolding(AppIcons.expand));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('verqis-service killswitch release'),
        findsOneWidget,
      );
    });

    testWidgets('filters kept over an unread mode say what decides them', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);
      channel.emitStatus(
        ConnectionStatus.disconnected,
        killSwitch: KillSwitchState.kept,
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Filters are blocking: the saved mode could not be read'),
        findsNWidgets(2),
        reason: 'on the stage and in the card',
      );

      await tester.tap(_unfolding(AppIcons.expand));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('The next mode the application sends'),
        findsOneWidget,
      );
    });

    testWidgets('filters Windows switched off say what turns them on', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);
      channel.emitStatus(
        ConnectionStatus.disconnected,
        killSwitch: KillSwitchState.switchedOff,
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'The kill switch filters are in place and Windows switched them off',
        ),
        findsNWidgets(2),
        reason: 'on the stage and in the card',
      );

      await tester.tap(_unfolding(AppIcons.expand));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Set the Verqis service to start automatically'),
        findsOneWidget,
      );
    });

    testWidgets('a block that falls short of «Always» says what it lacks', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);
      channel.emitStatus(
        ConnectionStatus.disconnected,
        killSwitch: KillSwitchState.blocking,
        killSwitchShortfall: KillSwitchShortfall.bootTime,
      );
      await tester.pumpAndSettle();

      await tester.tap(_unfolding(AppIcons.expand));
      await tester.pumpAndSettle();

      expect(find.textContaining('Early in Windows startup'), findsOneWidget);
    });

    testWidgets('a change that did not go in says the set before it blocks', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);
      channel.emitStatus(
        ConnectionStatus.disconnected,
        killSwitch: KillSwitchState.blocking,
        killSwitchShortfall: KillSwitchShortfall.outdated,
      );
      await tester.pumpAndSettle();

      await tester.tap(_unfolding(AppIcons.expand));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('The last change did not go in'),
        findsOneWidget,
      );
    });

    testWidgets('a block that does not hold what the chosen start says why', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);
      for (final (shortfall, said) in [
        (KillSwitchShortfall.children, 'the split tunneling driver refused'),
        (KillSwitchShortfall.driver, 'is not installed or is taken'),
      ]) {
        channel.emitStatus(
          ConnectionStatus.disconnected,
          killSwitch: KillSwitchState.blocking,
          killSwitchShortfall: shortfall,
        );
        await tester.pumpAndSettle();

        await tester.tap(_unfolding(AppIcons.expand));
        await tester.pumpAndSettle();

        expect(find.textContaining(said), findsOneWidget, reason: '$shortfall');
        await tester.tap(_unfolding(AppIcons.collapse));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('a family sent past the tunnel is said on this screen', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester);
      await go(tester, AppRoutes.killSwitch);

      expect(find.text('IPv6 goes past the tunnel'), findsNothing);

      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.bypass);
      await tester.pumpAndSettle();

      expect(find.text('IPv6 goes past the tunnel'), findsOneWidget);
    });

    testWidgets('blocking the family says nothing here', (tester) async {
      await pumpApp(tester);
      await addServer(tester);
      await container
          .read(ipv6ModeControllerProvider.notifier)
          .select(Ipv6Mode.block);
      await go(tester, AppRoutes.killSwitch);

      expect(find.text('IPv6 goes past the tunnel'), findsNothing);
    });

    testWidgets('the LAN bypass leaves «while connected» alone', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(localNetworkControllerProvider.notifier)
          .set(enabled: true);
      await go(tester, AppRoutes.killSwitch);

      // The kill switch filters permit the local network, so blocking is harmless.
      await tester.tap(find.text('While connected'));
      await tester.pumpAndSettle();

      expect(policy().killSwitch, KillSwitchMode.soft);
    });

    testWidgets('«always» offers to drop the LAN bypass rather than refusing', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(localNetworkControllerProvider.notifier)
          .set(enabled: true);
      await go(tester, AppRoutes.killSwitch);

      await tester.tap(find.text('Always'));
      await tester.pumpAndSettle();

      expect(find.text('Turn off the LAN bypass?'), findsOneWidget);
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();

      expect(policy().killSwitch, KillSwitchMode.strict);
      expect(container.read(localNetworkControllerProvider), isFalse);
    });

    testWidgets('and cancelling that question changes neither', (tester) async {
      await pumpApp(tester);
      await container
          .read(localNetworkControllerProvider.notifier)
          .set(enabled: true);
      await go(tester, AppRoutes.killSwitch);

      await tester.tap(find.text('Always'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(policy().killSwitch, KillSwitchMode.off);
      expect(container.read(localNetworkControllerProvider), isTrue);
    });

    testWidgets('the chosen mode reaches the service', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);

      await tester.tap(find.text('While connected'));
      await tester.pumpAndSettle();
      Iterable<Object?> modes() => service.requests
          .where(
            (request) => request['method'] == ServiceProtocol.methodKillSwitch,
          )
          .map(
            (request) => (request['params']! as Map<String, Object?>)['mode'],
          );
      await waitFor(
        tester,
        () => modes().contains('soft'),
        reason: 'the kill switch request',
      );
      await tester.pumpAndSettle();

      expect(modes().last, 'soft');
    });

    testWidgets('a resolver that is not an address is refused', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);

      await tester.enterText(find.byType(TextField).last, 'not-a-resolver');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pumpAndSettle();

      expect(
        find.text('This is not an address of a resolver.'),
        findsOneWidget,
      );
      expect(policy().allowedDnsServers, isEmpty);
    });

    testWidgets('a resolver is added and taken away again', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);

      await tester.enterText(find.byType(TextField).last, '1.1.1.1');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pumpAndSettle();

      expect(policy().allowedDnsServers, ['1.1.1.1']);

      await tester.tap(find.byTooltip('Delete'));
      await tester.pumpAndSettle();

      expect(policy().allowedDnsServers, isEmpty);
    });

    testWidgets('on Android it points at the system setting', (tester) async {
      desktop = false;
      container.dispose();
      await build();
      await pumpApp(tester);
      await go(tester, AppRoutes.killSwitch);

      expect(find.text('Set in the system settings'), findsOneWidget);

      await tester.tap(find.widgetWithText(AppButton, 'Open the VPN settings'));
      await tester.pumpAndSettle();

      expect(system.settingsOpened, 1);
    });

    /// The system leaves the VPN app itself out of the block, and a rule by name
    /// sends traffic past the tunnel through that app.
    testWidgets('a rule by name changes what the system setting means', (
      tester,
    ) async {
      await raiseClassifier(tester);
      await go(tester, AppRoutes.killSwitch);

      expect(
        find.text('Rules by name change what blocking means'),
        findsOneWidget,
      );
    });

    testWidgets('and without one the screen keeps quiet about it', (
      tester,
    ) async {
      desktop = false;
      container.dispose();
      await build();
      await pumpApp(tester);
      await addServer(tester);
      await go(tester, AppRoutes.killSwitch);

      expect(
        find.text('Rules by name change what blocking means'),
        findsNothing,
      );
    });
  });

  group('what the classifier changes', () {
    testWidgets('the rules screen says how names are decided and when not', (
      tester,
    ) async {
      await raiseClassifier(tester);
      await go(tester, AppRoutes.splitTunneling);

      expect(find.text('Name rules act on new connections'), findsOneWidget);
      await tester.ensureVisible(
        find.text('Name rules act on new connections'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Name rules act on new connections'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('If encryption hides the name'),
        findsOneWidget,
      );
    });

    testWidgets('and says nothing where nothing classifies', (tester) async {
      await pumpApp(tester);
      await addServer(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.tunnel,
            ),
          );
      await go(tester, AppRoutes.splitTunneling);

      expect(find.text('Name rules act on new connections'), findsNothing);
    });
  });

  group('what a name past the tunnel costs', () {
    Future<void> raiseNameBypass(
      WidgetTester tester, {
      RuleDirection direction = RuleDirection.bypass,
    }) async {
      await pumpApp(tester);
      await addServer(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            TrafficRule(kind: RuleKind.zone, value: 'ru', direction: direction),
          );
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setRulesEnabled(enabled: true);
      await tester.pumpAndSettle();
      await go(tester, AppRoutes.splitTunneling);
    }

    testWidgets('the screen says the app manages the routes', (tester) async {
      await raiseNameBypass(tester);

      expect(find.text('This app manages the routes'), findsOneWidget);
      expect(
        find.textContaining('it also keeps DNS inside the tunnel'),
        findsNothing,
      );
      await tester.tap(_unfolding(AppIcons.expand).first);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('it also keeps DNS inside the tunnel'),
        findsOneWidget,
      );
      expect(find.textContaining('blocked entirely'), findsNothing);
    });

    testWidgets('a name that agrees with the default costs nothing', (
      tester,
    ) async {
      await raiseNameBypass(tester, direction: RuleDirection.tunnel);

      expect(find.text('This app manages the routes'), findsNothing);
    });

    testWidgets('filters that did not go in are said out loud', (tester) async {
      await raiseNameBypass(tester);
      channel.emitStatus(ConnectionStatus.connected, dnsGuard: DnsGuard.failed);
      await tester.pumpAndSettle();

      expect(find.text('Names are leaving past the tunnel'), findsOneWidget);
      expect(find.text('This app manages the routes'), findsNothing);

      // A tunnel left up keeps the session clock ticking past the test.
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('and filters that did go in say so instead', (tester) async {
      await raiseNameBypass(tester);
      channel.emitStatus(ConnectionStatus.connected, dnsGuard: DnsGuard.active);
      await tester.pumpAndSettle();

      expect(find.text('Names are leaving past the tunnel'), findsNothing);
      expect(find.text('Names are resolved inside the tunnel'), findsOneWidget);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('and the reason says which resolvers are closed', (
      tester,
    ) async {
      await raiseNameBypass(tester);
      channel.emitStatus(
        ConnectionStatus.connected,
        dnsGuard: DnsGuard.active,
        session: const RunningSession(ipv6: Ipv6Mode.block),
      );
      await tester.pumpAndSettle();

      await tester.tap(_unfolding(AppIcons.expand).first);
      await tester.pumpAndSettle();

      expect(find.textContaining('blocked entirely'), findsOneWidget);
      expect(
        find.textContaining('A resolver on its own address still works'),
        findsOneWidget,
      );

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });
  });

  group('when a rule by name does not act', () {
    Future<void> raiseRule(WidgetTester tester, RuleDirection direction) async {
      await pumpApp(tester);
      await addServer(tester);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            TrafficRule(kind: RuleKind.zone, value: 'ru', direction: direction),
          );
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setRulesEnabled(enabled: true);
      await tester.pumpAndSettle();
      await go(tester, AppRoutes.splitTunneling);
    }

    testWidgets('a rule into the tunnel says so with no banner of its own', (
      tester,
    ) async {
      await raiseRule(tester, RuleDirection.tunnel);
      channel.emitStatus(
        ConnectionStatus.connected,
        nameRouting: NameRoutingState.failed,
      );
      await tester.pumpAndSettle();

      expect(find.text('Rules by name are not acting'), findsOneWidget);
      expect(find.text('This app manages the routes'), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('private names and a dead rule are said separately', (
      tester,
    ) async {
      await raiseRule(tester, RuleDirection.bypass);
      channel.emitStatus(
        ConnectionStatus.connected,
        dnsGuard: DnsGuard.active,
        nameRouting: NameRoutingState.failed,
      );
      await tester.pumpAndSettle();

      expect(find.text('Rules by name are not acting'), findsOneWidget);
      expect(find.text('Names are resolved inside the tunnel'), findsOneWidget);
      expect(find.text('Names are leaving past the tunnel'), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });

    testWidgets('a rule that acts is not commented on', (tester) async {
      await raiseRule(tester, RuleDirection.bypass);
      channel.emitStatus(
        ConnectionStatus.connected,
        dnsGuard: DnsGuard.active,
        nameRouting: NameRoutingState.active,
      );
      await tester.pumpAndSettle();

      expect(find.text('Rules by name are not acting'), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
    });
  });

  group('rules that arrived with the key', () {
    Future<void> addIssuedServer(
      WidgetTester tester, {
      required KeyBoundRules rules,
    }) async {
      final server = decodeServer(
        id: 'a',
        json: amneziaServerJson(name: 'Berlin'),
      );
      await container
          .read(serversControllerProvider.notifier)
          .add(
            server.withContainer(
              server.containers.single.copyWith(keyBoundRules: rules),
            ),
          );
      await tester.pumpAndSettle();
    }

    const KeyBoundRules zoneOut = KeyBoundRules(
      issuedBy: 'Office',
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
      ],
    );

    testWidgets('are shown with who set them and what that does not promise', (
      tester,
    ) async {
      await pumpApp(tester);
      await addIssuedServer(tester, rules: zoneOut);
      await go(tester, AppRoutes.siteSplitTunneling);

      expect(find.text('Rules of this key'), findsOneWidget);
      expect(find.text('Set by Office'), findsOneWidget);
      expect(
        find.textContaining('This is a condition and not a ban'),
        findsOneWidget,
      );
    });

    for (final (where, pumpAt) in [
      ('in one column', pumpApp),
      ('beside the rules', pumpWide),
    ]) {
      testWidgets('are built only in view, $where', (tester) async {
        await pumpAt(tester);
        await addIssuedServer(
          tester,
          rules: KeyBoundRules(
            issuedBy: 'Office',
            rules: [
              for (var index = 0; index < 500; index++)
                TrafficRule(
                  kind: RuleKind.zone,
                  value: 'site$index.example',
                  direction: RuleDirection.bypass,
                ),
            ],
          ),
        );
        await go(tester, AppRoutes.siteSplitTunneling);

        expect(find.text('site0.example'), findsOneWidget);
        expect(find.text('site499.example'), findsNothing);

        final list = tester.state<ScrollableState>(
          find
              .ancestor(
                of: find.text('site0.example'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(find.text('site499.example'), findsOneWidget);
        expect(find.text('site0.example'), findsNothing);
        expect(
          find.textContaining('This is a condition and not a ban'),
          findsOneWidget,
        );
      });
    }

    testWidgets('are never described as impossible to turn off', (
      tester,
    ) async {
      await pumpApp(tester);
      await addIssuedServer(tester, rules: zoneOut);
      await go(tester, AppRoutes.siteSplitTunneling);

      expect(find.textContaining('cannot be changed here'), findsOneWidget);
      expect(find.textContaining('a condition and not a ban'), findsOneWidget);
    });

    testWidgets('leave the rule they overrode on the screen, marked', (
      tester,
    ) async {
      await pumpApp(tester);
      await addIssuedServer(tester, rules: zoneOut);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.tunnel,
            ),
          );
      await go(tester, AppRoutes.siteSplitTunneling);

      expect(find.text('Overridden by a rule of Office'), findsOneWidget);
    });

    testWidgets('hide who set them with the names, or with the addresses', (
      tester,
    ) async {
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: true);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.tunnel,
            ),
          );
      await pumpApp(tester);
      await addIssuedServer(tester, rules: zoneOut);

      await privacy.setCategories({PrivacyCategory.names});
      await go(tester, AppRoutes.siteSplitTunneling);

      expect(find.text('Set by ••••••'), findsOneWidget);
      expect(find.text('Overridden by a rule of ••••••'), findsOneWidget);
      expect(find.textContaining('Office'), findsNothing);

      await privacy.setCategories({PrivacyCategory.addresses});
      await tester.pumpAndSettle();

      expect(find.text('Set by Office'), findsOneWidget);
    });

    testWidgets('are searched together with the device rules', (tester) async {
      await pumpApp(tester);
      await addIssuedServer(tester, rules: zoneOut);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.domain,
              value: 'example.com',
              direction: RuleDirection.tunnel,
            ),
          );
      await go(tester, AppRoutes.siteSplitTunneling);
      final search = find.widgetWithText(TextField, 'Search');

      await tester.enterText(search, 'ru');
      await tester.pumpAndSettle();

      expect(find.text('Rules of this key'), findsOneWidget);
      expect(find.text('example.com'), findsNothing);
      expect(find.text('Nothing found'), findsNothing);

      await tester.enterText(search, 'example');
      await tester.pumpAndSettle();

      expect(find.text('Rules of this key'), findsNothing);
      expect(find.text('example.com'), findsOneWidget);

      await tester.enterText(search, 'nowhere');
      await tester.pumpAndSettle();

      expect(find.text('Nothing found'), findsOneWidget);
    });

    testWidgets('nothing is said on a config that carried no condition', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester);
      await go(tester, AppRoutes.siteSplitTunneling);

      expect(find.text('Rules of this key'), findsNothing);
    });

    testWidgets('a package that is not installed says so', (tester) async {
      desktop = false;
      container.dispose();
      await build();
      system.apps = const [
        InstalledApp(
          packageName: 'com.example.here',
          name: 'Here',
          hasIcon: false,
          isLaunchable: true,
          isSystem: false,
        ),
      ];
      await pumpApp(tester);
      await addIssuedServer(
        tester,
        rules: const KeyBoundRules(
          issuedBy: 'Office',
          apps: ['com.example.here', 'com.example.gone'],
        ),
      );
      await go(tester, AppRoutes.appSplitTunneling);

      expect(find.text('Applications of this key'), findsOneWidget);
      // The catalogue names the installed one too, so the uninstalled row is counted.
      expect(find.text('com.example.here'), findsWidgets);
      expect(
        find.text('com.example.gone \u00b7 not installed'),
        findsOneWidget,
      );
    });
  });
}

/// A small PNG of one [colour].
Future<Uint8List> _picture(ui.Color colour) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(
    recorder,
  ).drawRect(const ui.Rect.fromLTWH(0, 0, 64, 64), ui.Paint()..color = colour);
  final image = await recorder.endRecording().toImage(64, 64);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}
