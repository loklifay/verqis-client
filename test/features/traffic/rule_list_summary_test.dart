import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_index.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/traffic/rule_list_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final RuleListWrite _listed = writeRuleList(
  names: ['cdn.example', 'mail.example'],
  zones: ['ads.example'],
);

final RuleListWrite _excepted = writeRuleList(
  names: ['good.ads.example'],
  zones: const [],
);

final RuleGroup _ads = RuleGroup.named(
  'Ads',
  source: RuleSource(
    url: 'https://lists.example/ads.txt',
    direction: RuleDirection.bypass,
    schedule: RuleSourceSchedule.manual,
    updatedAt: DateTime.now(),
    lists: [_listed.description, _excepted.description],
  ),
);

/// A fetched category as a fetch leaves it: two files and an address.
TrafficPolicy _fetched(RuleListWrite listed) => TrafficPolicy(
  rulesEnabled: true,
  groups: [_ads],
  rules: [
    TrafficRule(
      kind: RuleKind.list,
      value: listed.description.digest,
      direction: RuleDirection.bypass,
      groupId: _ads.id,
      table: listed.tableDigest,
    ),
    TrafficRule(
      kind: RuleKind.list,
      value: _excepted.description.digest,
      direction: RuleDirection.tunnel,
      groupId: _ads.id,
      table: _excepted.tableDigest,
    ),
    TrafficRule(
      kind: RuleKind.ip,
      value: '203.0.113.0/24',
      direction: RuleDirection.bypass,
      groupId: _ads.id,
    ),
  ],
);

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  /// The search answers on this isolate, capped at [limit] entries.
  Future<void> start({
    int limit = ruleListMatchLimit,
    RuleListWrite? holding,
  }) async {
    final listed = holding ?? _listed;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final policy = InMemorySecureStore();
    await policy.save({
      PolicyKeys.policy: encodeTrafficPolicy(_fetched(listed)),
    });
    channel = FakeTunnelChannel();
    final files = {
      listed.description.digest: listed.file,
      _excepted.description.digest: _excepted.file,
    };
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(trafficPolicy: policy).overrides,
        onDesktopHostProvider.overrideWithValue(false),
        nameRoutingProvider.overrideWithValue(true),
        ruleListIndexProvider.overrideWith(
          (ref, digest) async => switch (files[digest]) {
            final file? => parseRuleList(file),
            null => null,
          },
        ),
        ruleListSearchProvider.overrideWithValue(
          (index, query) async => matchRuleList(index, query, limit: limit),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await channel.dispose();
    });
  }

  Future<void> openScreen(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.siteSplitTunneling);
    await tester.pumpAndSettle();
  }

  Future<void> openCategory(WidgetTester tester) async {
    await openScreen(tester);
    await tester.tap(find.text('Ads'));
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(
      find.widgetWithText(TextField, 'Search the list').first,
      query,
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  TrafficPolicy policy() =>
      container.read(trafficPolicyControllerProvider).value ??
      TrafficPolicy.empty;

  group('a category filled from a list', () {
    testWidgets('shows each file as one summary and counts what they hold', (
      tester,
    ) async {
      await start();
      await openCategory(tester);

      expect(find.text('List by link'), findsOneWidget);
      expect(find.text('2 names · 1 zone · Past the tunnel'), findsOneWidget);
      expect(find.text('Exceptions from the list'), findsOneWidget);
      expect(find.text('1 name · Through the tunnel'), findsOneWidget);
      expect(find.textContaining('5 rules'), findsOneWidget);
      expect(find.text('203.0.113.0/24'), findsOneWidget);
    });

    testWidgets('shows the first lines of a list, zones first', (tester) async {
      await start();
      await openCategory(tester);

      expect(find.text('ads.example'), findsOneWidget);
      expect(find.text('cdn.example'), findsOneWidget);
      expect(find.text('good.ads.example'), findsOneWidget);
    });

    testWidgets('a search reads the whole list and says when it found none', (
      tester,
    ) async {
      await start();
      await openCategory(tester);

      await search(tester, 'mail');
      expect(find.text('mail.example'), findsOneWidget);
      expect(find.text('cdn.example'), findsNothing);

      await search(tester, 'absent');
      expect(find.text('No such name in the list'), findsOneWidget);
    });

    testWidgets('a search past the cap says how much is left out', (
      tester,
    ) async {
      await start(limit: 1);
      await openCategory(tester);

      await search(tester, 'example');

      expect(find.text('Showing 1 of 3'), findsOneWidget);
    });

    testWidgets('a name of the list is turned the other way by a rule', (
      tester,
    ) async {
      await start();
      await openCategory(tester);

      await tester.tap(find.text('cdn.example'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send it through the tunnel'));
      await tester.pumpAndSettle();

      expect(policy().rules.where((rule) => rule.groupId == null), [
        const TrafficRule(
          kind: RuleKind.domain,
          value: 'cdn.example',
          direction: RuleDirection.tunnel,
        ),
      ]);
    });

    testWidgets('a name typed in the search is answered by the list', (
      tester,
    ) async {
      await start();
      await openCategory(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Search').first,
        'cdn.example',
      );
      await tester.pumpAndSettle();

      expect(find.text('By the rule Ads'), findsOneWidget);
    });

    testWidgets('a name no list decides offers no way into a list', (
      tester,
    ) async {
      await start();
      await openScreen(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Search').first,
        'other.example',
      );
      await tester.pumpAndSettle();

      expect(find.text('Show in the list'), findsNothing);
    });

    testWidgets('a name a list decides opens the list searched for its zone', (
      tester,
    ) async {
      await start();
      await openScreen(tester);
      expect(find.text('Search the list'), findsNothing);

      await tester.enterText(
        find.widgetWithText(TextField, 'Search').first,
        'www.ads.example',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show in the list'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final field = find.widgetWithText(TextField, 'ads.example');
      expect(field, findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(find.text('www.ads.example'), findsNothing);
      expect(find.text('cdn.example'), findsNothing);
    });

    testWidgets('the entry that decides leads the matches, however many', (
      tester,
    ) async {
      await start(
        limit: 2,
        holding: writeRuleList(
          names: ['cdn.example', 'other.example'],
          zones: ['a.cdn.example', 'b.cdn.example', 'c.cdn.example'],
        ),
      );
      await openScreen(tester);

      await tester.enterText(
        find.widgetWithText(TextField, 'Search').first,
        'cdn.example',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show in the list'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        tester.getSemantics(find.text('cdn.example').last),
        isSemantics(isSelected: true),
      );
      expect(find.text('a.cdn.example'), findsOneWidget);
      expect(find.text('b.cdn.example'), findsNothing);
      expect(find.text('Showing 2 of 4'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'cdn.example'),
        'cdn.exampl',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.text('cdn.example'), findsNothing);
      expect(find.text('b.cdn.example'), findsOneWidget);
    });
  });
}
