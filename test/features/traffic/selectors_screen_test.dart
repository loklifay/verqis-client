import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/traffic/traffic_selector.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/traffic/selector_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// `Home` active on AmneziaWG, two XRay servers to lead a selector.
Map<String, Object?> _servers() => <String, Object?>{
  StorageKeys.serversList: <Object?>[
    amneziaServerJson(name: 'Home')..[storedServerIdKey] = 'home',
    xrayIssuedServerJson()
      ..['description'] = 'Frankfurt'
      ..[storedServerIdKey] = 'fra',
    xrayIssuedServerJson()
      ..['description'] = 'Helsinki'
      ..[storedServerIdKey] = 'hel',
  ],
  StorageKeys.defaultServerId: 'home',
};

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(
          servers: InMemorySecureStore(entries: _servers()),
          localCopies: InMemorySecureStore(),
        ).overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pump(WidgetTester tester, String route) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(route);
    await tester.pumpAndSettle();
  }

  List<TrafficSelector> selectors() =>
      container.read(activeTrafficPolicyProvider).selectors;

  group('the selectors', () {
    testWidgets('a new one is made and opened for editing', (tester) async {
      await pump(tester, AppRoutes.selectors);
      expect(find.text('No selectors yet'), findsOneWidget);

      await tester.tap(find.text('New selector').last);
      await tester.pumpAndSettle();

      expect(selectors().single.name, 'Selector');
      expect(
        container.read(routerProvider).state.uri.path,
        AppRoutes.selectorEditor,
      );
    });

    testWidgets('the editor sets where it leads and removes it', (
      tester,
    ) async {
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .saveSelector(const TrafficSelector(id: 's', name: 'Video'));
      await pump(tester, AppRoutes.selectors);
      await tester.tap(find.text('Video'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Block'));
      await tester.pumpAndSettle();
      expect(selectors().single.mode, SelectorMode.block);

      await tester.ensureVisible(find.text('Delete selector'));
      await tester.tap(find.text('Delete selector'));
      // Frames only, a settle would run out the toast's timer.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(selectors(), isEmpty);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pumpAndSettle();
      expect(selectors().single.name, 'Video');
    });

    for (final match in SelectorMatch.values) {
      testWidgets('one whose applications are all of another platform says it '
          'takes nothing where it holds its sites to them, ${match.name}', (
        tester,
      ) async {
        await container
            .read(trafficPolicyControllerProvider.notifier)
            .saveSelector(
              TrafficSelector(
                id: 's',
                name: 'Video',
                match: match,
                appPackages: container.read(onDesktopHostProvider)
                    ? const ['org.example.app']
                    : const [],
                appPaths: container.read(onDesktopHostProvider)
                    ? const []
                    : const [r'C:\app.exe'],
              ),
            );
        await pump(tester, AppRoutes.selectors);
        await tester.tap(find.text('Video'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('chosen on another platform only'),
          match == SelectorMatch.all ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('only XRay servers are offered as its members', (tester) async {
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .saveSelector(const TrafficSelector(id: 's', name: 'Video'));
      await pump(tester, AppRoutes.selectors);
      await tester.tap(find.text('Video'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('None chosen'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AppCheckboxTile),
          matching: find.text('Home'),
        ),
        findsNothing,
      );
      await tester.tap(find.text('Helsinki'));
      await tester.pumpAndSettle();
      expect(selectors().single.serverIds, ['hel']);
    });

    testWidgets('a long list of servers builds only the rows in view', (
      tester,
    ) async {
      await container.read(serversControllerProvider.future);
      for (var index = 0; index < 100; index++) {
        await container
            .read(serversControllerProvider.notifier)
            .add(
              decodeServer(
                id: 'x$index',
                json: xrayIssuedServerJson()..['description'] = 'Exit $index',
              ),
            );
      }
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .saveSelector(
            const TrafficSelector(
              id: 's',
              name: 'Video',
              serverIds: ['x99', 'fra'],
            ),
          );
      await pump(tester, AppRoutes.selectors);
      await tester.tap(find.text('Video'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chosen: 2'));
      await tester.pumpAndSettle();

      final rows = find.byType(AppCheckboxTile);
      expect(rows.evaluate().length, lessThan(80));
      expect(find.text('Exit 99'), findsNothing);

      await tester.scrollUntilVisible(
        find.text('Exit 98'),
        600,
        scrollable: find
            .ancestor(of: rows.first, matching: find.byType(Scrollable))
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exit 98'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exit 99'));
      await tester.pumpAndSettle();
      expect(selectors().single.serverIds, ['fra', 'x98']);
    });
  });

  group('the line under the server on the home screen', () {
    testWidgets('stays away until a selector is on', (tester) async {
      await pump(tester, AppRoutes.home);

      expect(find.text('Selectors'), findsNothing);
    });

    testWidgets('picks a member by hand on this device', (tester) async {
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .saveSelector(
            const TrafficSelector(
              id: 's',
              name: 'Video',
              serverIds: ['fra', 'hel'],
            ),
          );
      await pump(tester, AppRoutes.home);

      await tester.tap(find.text('Selectors'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Video').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Helsinki').last);
      await tester.pumpAndSettle();

      expect(container.read(selectorChoicesProvider), {'s': 'hel'});
      expect(selectors().single.mode, SelectorMode.manual);
    });
  });

  group('under the streamer mode', () {
    final video = find.text(PrivateText.dotsFor('Video'));
    final shops = find.text(PrivateText.dotsFor('Stores'));

    /// Not the value of a covered field, which a text finder sees.
    Finder written(String text) => find.byWidgetPredicate(
      (widget) => widget is Text && widget.data == text,
    );

    Future<void> cover({required bool grouped}) async {
      final policy = container.read(trafficPolicyControllerProvider.notifier);
      await policy.saveSelector(
        const TrafficSelector(
          id: 's',
          name: 'Video',
          enabled: true,
          serverIds: ['fra', 'hel'],
        ),
      );
      await policy.addGroup('Stores');
      if (grouped) {
        final group = container.read(activeTrafficPolicyProvider).groups.single;
        await policy.setGroupSelector(group.id, 's');
      }
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setCategories({
        PrivacyCategory.rules,
        PrivacyCategory.names,
      });
      await privacy.setEnabled(enabled: true);
    }

    testWidgets('a selector hides its name, its servers and its categories', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await cover(grouped: true);
      await pump(tester, AppRoutes.selectors);
      expect(find.text('Video'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Video')), findsNothing);

      await tester.tap(video);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Where to'), findsOneWidget, reason: 'the editor');
      expect(written('Video'), findsNothing);
      expect(find.text('Stores'), findsNothing);
      expect(
        tester.widget<AppTextField>(find.byType(AppTextField)).privacy,
        PrivacyCategory.names,
      );

      await tester.tap(find.text('Site categories'));
      await tester.pumpAndSettle();
      expect(find.text('Stores'), findsNothing);
      expect(shops, findsNWidgets(2));
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Chosen: 2'));
      await tester.pumpAndSettle();
      expect(find.byType(AppCheckboxTile), findsNWidgets(2));
      expect(find.text('Helsinki'), findsNothing);
      semantics.dispose();
    });

    testWidgets('a selector without categories still says so', (tester) async {
      await cover(grouped: false);
      await pump(tester, AppRoutes.selectors);
      await tester.tap(video);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.widgetWithText(AppListTile, 'Site categories'),
          matching: find.text('None'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the sheet of the home screen hides them too', (tester) async {
      final semantics = tester.ensureSemantics();
      await cover(grouped: false);
      await pump(tester, AppRoutes.home);
      await tester.ensureVisible(find.text('Selectors'));
      await tester.tap(find.text('Selectors'));
      await tester.pumpAndSettle();

      expect(video, findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Video|Frankfurt')), findsNothing);
      semantics.dispose();
    });
  });
}
