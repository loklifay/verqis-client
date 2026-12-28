import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/traffic/route_explainer.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/route_check_providers.dart';
import 'package:verqis_client/features/settings/route_check_screen.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/rule_labels.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late SharedPreferencesWithCache preferences;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  /// [bypass] is the master switch of the DPI bypass, off on a fresh device.
  Future<void> open(WidgetTester tester, {bool bypass = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    if (bypass) {
      await container
          .read(dpiBypassEnabledControllerProvider.notifier)
          .set(enabled: true);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.siteSplitTunneling);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Finder fieldNamed(String header) => find.byWidgetPredicate(
    (widget) => widget is AppTextField && widget.header == header,
  );

  String? errorOf(WidgetTester tester, Finder field) =>
      tester.widget<AppTextField>(field).errorText;

  Future<void> type(WidgetTester tester, Finder field, String text) async {
    await tester.enterText(field, text);
    await tester.pumpAndSettle();
  }

  AppCheckboxTile bypassDpiSwitch(WidgetTester tester) =>
      tester.widget<AppCheckboxTile>(
        find.byWidgetPredicate(
          (widget) =>
              widget is AppCheckboxTile && widget.title == l10n.ruleBypassDpi,
        ),
      );

  group('writing a pattern', () {
    Future<Finder> openValueField(WidgetTester tester) async {
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddRule));
      await tap(tester, find.text(l10n.ruleKindRegex));
      return fieldNamed(l10n.ruleValue);
    }

    testWidgets('a construct no engine shares reddens without the button', (
      tester,
    ) async {
      final value = await openValueField(tester);

      await type(tester, value, r'^(?!www\.)\.example\.com$');

      expect(errorOf(tester, value), l10n.ruleRegexUnsupported);
    });

    testWidgets('a pattern halfway to being written says nothing', (
      tester,
    ) async {
      final value = await openValueField(tester);

      for (final halfway in ['^(', '^(?', r'[a-z', r'example\']) {
        await type(tester, value, halfway);
        expect(errorOf(tester, value), isNull, reason: halfway);
      }

      await type(tester, value, r'^.+\.googlevideo\.com$');
      expect(errorOf(tester, value), isNull);
    });
  });

  group('the kinds of a rule', () {
    testWidgets('overhang the form without the scrolling cutting them off', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddRule));

      final rows = find
          .descendant(
            of: find.byType(AppChoiceList<RuleKind>),
            matching: find.byType(FocusTraversalGroup),
          )
          .first;
      final viewport = tester.getRect(
        find.ancestor(of: rows, matching: find.byType(Scrollable)).first,
      );
      final overhang = tester.getRect(rows);

      expect(overhang.left, greaterThanOrEqualTo(viewport.left));
      expect(overhang.right, lessThanOrEqualTo(viewport.right));
    });
  });

  testWidgets('the streamer mode covers the categories a rule is filed in and '
      'the name of a new one', (tester) async {
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .addGroup('Work');
    await container
        .read(privacyControllerProvider.notifier)
        .setEnabled(enabled: true);
    await open(tester);
    await tap(tester, find.byTooltip(l10n.commonAdd));
    await tap(tester, find.text(l10n.splitAddRule));
    expect(find.text(l10n.ruleGroup), findsOneWidget);
    expect(find.text('Work'), findsNothing);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip(l10n.commonAdd));
    await tap(tester, find.text(l10n.splitAddSource));
    expect(
      tester.widget<AppTextField>(fieldNamed(l10n.splitGroupName)).privacy,
      PrivacyCategory.rules,
    );
  });

  group('the direction of a list', () {
    testWidgets('is three tiles and a switch, not four tiles', (tester) async {
      await open(tester, bypass: true);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddSource));

      final tiles = tester.widget<AppChoiceTiles<RuleDirection>>(
        find.byType(AppChoiceTiles<RuleDirection>),
      );
      expect(tiles.choices.map((choice) => choice.value), [
        RuleDirection.tunnel,
        RuleDirection.bypass,
        RuleDirection.block,
      ]);
      expect(find.text(l10n.ruleBypassDpi), findsOneWidget);
    });

    testWidgets('the switch is what the fourth direction is written with', (
      tester,
    ) async {
      await open(tester, bypass: true);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddSource));

      expect(bypassDpiSwitch(tester).value, isFalse);
      await tap(tester, find.text(l10n.ruleBypassDpi));
      expect(bypassDpiSwitch(tester).value, isTrue);

      final tiles = tester.widget<AppChoiceTiles<RuleDirection>>(
        find.byType(AppChoiceTiles<RuleDirection>),
      );
      expect(
        tiles.value,
        RuleDirection.bypass,
        reason: 'the tile stays on the direction it shares a route with',
      );
    });

    testWidgets('taking the tunnel takes the switch away with it', (
      tester,
    ) async {
      await open(tester, bypass: true);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddSource));
      await tap(tester, find.text(l10n.ruleBypassDpi));
      await tap(tester, find.text(l10n.ruleDirectionTunnel));

      expect(find.text(l10n.ruleBypassDpi), findsNothing);
    });

    testWidgets('and so does switching the bypass off altogether', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddSource));

      expect(find.text(l10n.ruleBypassDpi), findsNothing);
    });
  });

  group('the direction a form starts in', () {
    RuleDirection shown(WidgetTester tester) => tester
        .widget<AppChoiceTiles<RuleDirection>>(
          find.byType(AppChoiceTiles<RuleDirection>),
        )
        .value;

    Future<void> sendEverythingElse(RuleDirection direction) async {
      await container.read(trafficPolicyControllerProvider.future);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setDefaultDirection(direction);
    }

    testWidgets('a rule goes past the tunnel the rest goes through', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddRule));

      expect(shown(tester), RuleDirection.bypass);
    });

    testWidgets('and through the tunnel the rest goes past', (tester) async {
      await sendEverythingElse(RuleDirection.bypass);
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddRule));

      expect(shown(tester), RuleDirection.tunnel);
    });

    testWidgets('a list starts against the rest as well', (tester) async {
      await sendEverythingElse(RuleDirection.bypass);
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddSource));

      expect(shown(tester), RuleDirection.tunnel);
    });
  });

  group('a protocol and a port', () {
    Future<void> openRule(
      WidgetTester tester, {
      required bool advanced,
      bool bypass = false,
    }) async {
      await container
          .read(ruleFlowConditionsControllerProvider.notifier)
          .set(enabled: advanced);
      await open(tester, bypass: bypass);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddRule));
    }

    testWidgets('are not offered until the advanced rules are on', (
      tester,
    ) async {
      await openRule(tester, advanced: false);

      expect(fieldNamed(l10n.ruleFlowPort), findsNothing);
      expect(find.text('QUIC'), findsNothing);
    });

    testWidgets('QUIC is added as UDP port 443 beside the name', (
      tester,
    ) async {
      await openRule(tester, advanced: true);
      await type(tester, fieldNamed(l10n.ruleValue), 'youtube.com');
      await tap(tester, find.text('QUIC'));

      expect(
        tester.widget<AppTextField>(fieldNamed(l10n.ruleFlowPort)).enabled,
        isFalse,
      );
      await tap(tester, find.widgetWithText(AppButton, l10n.commonAdd));

      final rule = container
          .read(trafficPolicyControllerProvider)
          .value!
          .rules
          .single;
      expect(rule.value, 'youtube.com');
      expect(rule.flow?.network, RuleNetwork.udp);
      expect(rule.flow?.portsText, '443');
    });

    testWidgets('ports past the reach of the bypass are said on a computer', (
      tester,
    ) async {
      await openRule(tester, advanced: true, bypass: true);
      await type(tester, fieldNamed(l10n.ruleValue), 'example.com');
      await type(tester, fieldNamed(l10n.ruleFlowPort), '1000-5000');
      expect(find.text(l10n.ruleFlowWidePorts), findsNothing);

      await tap(tester, find.text(l10n.ruleBypassDpi));
      expect(
        find.text(l10n.ruleFlowWidePorts),
        container.read(onDesktopHostProvider) ? findsOneWidget : findsNothing,
      );

      await type(tester, fieldNamed(l10n.ruleFlowPort), '1000-1255');
      expect(find.text(l10n.ruleFlowWidePorts), findsNothing);
    });

    testWidgets('a port that does not read is said and nothing is added', (
      tester,
    ) async {
      await openRule(tester, advanced: true);
      await type(tester, fieldNamed(l10n.ruleValue), 'youtube.com');
      final port = fieldNamed(l10n.ruleFlowPort);
      await type(tester, port, '70000');
      await tap(tester, find.widgetWithText(AppButton, l10n.commonAdd));

      expect(errorOf(tester, port), l10n.portListErrorOutOfRange('70000'));
      expect(
        container.read(trafficPolicyControllerProvider).value!.rules,
        isEmpty,
      );
    });
  });

  group('a pasted list', () {
    testWidgets('is read line by line and added at once', (tester) async {
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddRule));
      await tap(tester, find.text(l10n.ruleMany));

      await type(
        tester,
        fieldNamed(l10n.ruleValue),
        [
          'a.example',
          '*.b.example',
          '10.0.0.0/8',
          'not a rule at all',
        ].join(String.fromCharCode(10)),
      );
      expect(
        find.text('${l10n.ruleManyRead(3)} · ${l10n.ruleManySkipped(1)}'),
        findsOneWidget,
      );

      await tap(tester, find.widgetWithText(AppButton, l10n.commonAdd));

      final rules = container
          .read(trafficPolicyControllerProvider)
          .value!
          .rules;
      expect(
        {for (final rule in rules) (rule.kind, rule.value)},
        {
          (RuleKind.zone, 'a.example'),
          (RuleKind.zone, 'b.example'),
          (RuleKind.ip, '10.0.0.0/8'),
        },
      );
    });

    testWidgets('with nothing readable says so instead of adding', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitAddRule));
      await tap(tester, find.text(l10n.ruleMany));

      await type(tester, fieldNamed(l10n.ruleValue), 'nothing here');
      await tap(tester, find.widgetWithText(AppButton, l10n.commonAdd));

      expect(
        errorOf(tester, fieldNamed(l10n.ruleValue)),
        l10n.ruleValueInvalid,
      );
    });
  });

  group('a name typed into the search', () {
    testWidgets('says where it goes and turns it the other way', (
      tester,
    ) async {
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.zone,
              value: 'other.example',
              direction: RuleDirection.bypass,
            ),
          );
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setRulesEnabled(enabled: true);
      await open(tester);
      await type(tester, find.byType(TextField).first, 'video.example.com');

      expect(find.text(l10n.splitAnswerDefault), findsOneWidget);
      await tap(
        tester,
        find.widgetWithText(AppButton, l10n.splitAnswerToBypass),
      );

      final rule = container
          .read(trafficPolicyControllerProvider)
          .value!
          .rules
          .last;
      expect(rule.kind, RuleKind.zone);
      expect(rule.value, 'video.example.com');
      expect(rule.direction, RuleDirection.bypass);
      expect(
        find.text(l10n.splitAnswerRule('*.video.example.com')),
        findsOneWidget,
      );
    });
  });

  group('a name asked of the running tunnel', () {
    testWidgets('opens the address check with the name, only while connected', (
      tester,
    ) async {
      final looked = <String>[];
      container.dispose();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          ...TestService(channel: channel).overrides,
          ...TestStores().overrides,
          routeExplainerProvider.overrideWith(
            (ref) => RouteExplainer(
              channel,
              lookup: (name) async {
                looked.add(name);
                return ['198.51.100.7'];
              },
            ),
          ),
        ],
      );
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .addRule(
            const TrafficRule(
              kind: RuleKind.zone,
              value: 'other.example',
              direction: RuleDirection.bypass,
            ),
          );
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setRulesEnabled(enabled: true);
      await open(tester);
      await type(tester, find.byType(TextField).first, 'video.example.com');
      final askLive = find.widgetWithText(AppButton, l10n.splitAnswerCheckLive);
      expect(askLive, findsNothing);

      channel.emitStatus(ConnectionStatus.connected);
      await tester.pumpAndSettle();
      await tap(tester, askLive);

      expect(find.byType(RouteCheckScreen), findsOneWidget);
      expect(looked, ['video.example.com']);
      // A live session's clock would outlive the test.
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });
  });

  group('the names of recent connections', () {
    /// A session that sorts flows by name, the only kind whose engine sees them.
    void classify() {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          ...TestService(channel: channel).overrides,
          ...TestStores().overrides,
          classifyingSessionProvider.overrideWithValue(true),
        ],
      );
    }

    testWidgets('are offered only where the session sorts by name', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));

      expect(find.text(l10n.splitRecentTitle), findsNothing);
    });

    testWidgets('become rules for the ticked ones, the way chosen', (
      tester,
    ) async {
      classify();
      channel.recentNamesAnswer = ['video.example', 'mail.example'];
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitRecentTitle));

      await tap(tester, find.text('mail.example'));
      await tap(tester, find.text(l10n.splitDefaultBypass).last);
      await tap(tester, find.widgetWithText(AppButton, l10n.splitRecentAdd(1)));

      final rule = container
          .read(trafficPolicyControllerProvider)
          .value!
          .rules
          .single;
      expect(rule.kind, RuleKind.zone);
      expect(rule.value, 'mail.example');
      expect(rule.direction, RuleDirection.bypass);
    });

    testWidgets('say which way each goes, into the tunnel while the rules are '
        'off', (tester) async {
      classify();
      channel.recentNamesAnswer = ['video.example', 'mail.example'];
      await open(tester);
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setDefaultDirection(RuleDirection.bypass);
      await controller.addRule(
        const TrafficRule(
          kind: RuleKind.zone,
          value: 'video.example',
          direction: RuleDirection.block,
        ),
      );
      await controller.setRulesEnabled(enabled: true);
      await tester.pumpAndSettle();
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitRecentTitle));

      Finder goes(String name, RuleDirection direction) => find.descendant(
        of: find.widgetWithText(AppCheckboxTile, name),
        matching: find.text(ruleDirectionLabel(direction, l10n)),
      );
      expect(goes('video.example', RuleDirection.block), findsOneWidget);
      expect(goes('mail.example', RuleDirection.bypass), findsOneWidget);

      await controller.setRulesEnabled(enabled: false);
      await tester.pumpAndSettle();

      expect(goes('video.example', RuleDirection.tunnel), findsOneWidget);
      expect(goes('mail.example', RuleDirection.tunnel), findsOneWidget);
    });

    testWidgets('say why there are none when the engine sees no names', (
      tester,
    ) async {
      classify();
      await open(tester);
      await tap(tester, find.byTooltip(l10n.commonAdd));
      await tap(tester, find.text(l10n.splitRecentTitle));

      expect(find.text(l10n.splitRecentUnavailable), findsOneWidget);
    });
  });
}
