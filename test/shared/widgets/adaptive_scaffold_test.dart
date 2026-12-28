import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/desktop/window_title_bar.dart';
import 'package:verqis_client/app/navigation_tabs.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/domain/settings/panel_frame.dart';
import 'package:verqis_client/shared/widgets/app_surface.dart';
import 'package:verqis_client/shared/widgets/glass_backdrop.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/appearance_screen.dart';
import 'package:verqis_client/features/settings/settings_screen.dart';
import 'package:verqis_client/features/traffic/split_tunneling_screen.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/adaptive_scaffold.dart';
import 'package:verqis_client/shared/widgets/app_create_button.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_sheet.dart';
import 'package:verqis_client/shared/widgets/app_split_divider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../app/desktop/fake_desktop.dart';
import '../../data/desktop/test_service.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late FakeDesktopWindow window;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    window = FakeDesktopWindow();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        ...TestStores().overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        desktopWindowProvider.overrideWithValue(window),
        ...TestService(channel: channel).overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await window.dispose();
    await channel.dispose();
  });

  /// Wide enough for the full panel. With [buttonsOnLeft] the window has a caption.
  Future<void> pumpWide(WidgetTester tester, {bool? buttonsOnLeft}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.reset);

    const app = VerqisApp();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: switch (buttonsOnLeft) {
          final bool onLeft => WindowCaptionScope(
            buttonsOnLeft: onLeft,
            buttonsWidth: _iconButtonsWidth,
            child: app,
          ),
          null => app,
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Rect iconOf(WidgetTester tester, IconData icon) =>
      tester.getRect(find.byIcon(icon).first);

  Rect groundOf(WidgetTester tester) {
    final sunken = tester
        .element(find.byType(AdaptiveScaffold))
        .colors
        .surfaceSunken;
    return tester.getRect(
      find.byWidgetPredicate(
        (widget) => switch (widget) {
          DecoratedBox(decoration: BoxDecoration(color: final color)) =>
            color == sunken,
          _ => false,
        },
      ),
    );
  }

  Rect captionGroundOf(WidgetTester tester) {
    final background = tester
        .element(find.byType(AdaptiveScaffold))
        .colors
        .background;
    return tester.getRect(
      find.byWidgetPredicate(
        (widget) => switch (widget) {
          DecoratedBox(
            decoration: BoxDecoration(
              color: final color,
              borderRadius: BorderRadiusDirectional(),
            ),
          ) =>
            color == background,
          _ => false,
        },
      ),
    );
  }

  group('the navigation panel', () {
    testWidgets('folding the panel moves nothing sideways', (tester) async {
      await pumpWide(tester);

      final open = iconOf(tester, AppIcons.settings);

      await tester.tap(find.byTooltip('Collapse the panel'));
      await tester.pumpAndSettle();

      expect(iconOf(tester, AppIcons.settings).left, open.left);
    });

    testWidgets('the mark shares the axis the rows stand on', (tester) async {
      await pumpWide(tester);
      await tester.tap(find.byTooltip('Collapse the panel'));
      await tester.pumpAndSettle();

      expect(
        tester.getRect(find.byType(Image).first).center.dx,
        iconOf(tester, AppIcons.settings).center.dx,
      );
    });

    testWidgets('folding the panel moves nothing up or down', (tester) async {
      await pumpWide(tester);
      final open = <IconData, double>{
        for (final icon in const [
          AppIcons.iconHome,
          AppIcons.share,
          AppIcons.settings,
        ])
          icon: iconOf(tester, icon).top,
      };

      await tester.tap(find.byTooltip('Collapse the panel'));
      await tester.pumpAndSettle();

      for (final entry in open.entries) {
        expect(iconOf(tester, entry.key).top, entry.value);
      }
    });

    testWidgets('and asks no row for a label it has no room for', (
      tester,
    ) async {
      await pumpWide(tester);

      await tester.tap(find.byTooltip('Collapse the panel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Expand the panel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
    });

    testWidgets(
      'the button that folds it stands on the edge and takes no row',
      (tester) async {
        await pumpWide(tester);

        final toggle = tester.getRect(find.byTooltip('Collapse the panel'));
        final screen = tester.getRect(find.byType(Scaffold).first);
        expect(toggle.right, screen.left);

        final home = iconOf(tester, AppIcons.iconHome);
        final share = iconOf(tester, AppIcons.share);
        expect(
          share.top - home.top,
          lessThanOrEqualTo(_rowHeight),
          reason: 'something is standing between the two places',
        );
      },
    );

    testWidgets('rises to the top of the window beside buttons elsewhere', (
      tester,
    ) async {
      await pumpWide(tester, buttonsOnLeft: true);
      final underButtons = tester.getRect(find.byType(Image).first).top;

      await pumpWide(tester, buttonsOnLeft: false);

      expect(
        tester.getRect(find.byType(Image).first).top,
        underButtons - WindowTitleBar.height,
      );
    });

    testWidgets('the rail starts under buttons too wide for it', (
      tester,
    ) async {
      await pumpWide(tester, buttonsOnLeft: true);
      expect(groundOf(tester).top, 0);

      await tester.tap(find.byTooltip('Collapse the panel'));
      await tester.pumpAndSettle();

      expect(groundOf(tester).top, WindowTitleBar.height);
    });

    testWidgets('the screen beside the rail stops short of the buttons', (
      tester,
    ) async {
      await pumpWide(tester, buttonsOnLeft: true);
      expect(captionGroundOf(tester).height, 0);

      await tester.tap(find.byTooltip('Collapse the panel'));
      await tester.pumpAndSettle();

      expect(
        captionGroundOf(tester),
        const Rect.fromLTWH(0, 0, _iconButtonsWidth, WindowTitleBar.height),
      );
    });

    testWidgets('the screen stops short of the buttons at its far edge', (
      tester,
    ) async {
      await pumpWide(tester, buttonsOnLeft: false);

      expect(
        captionGroundOf(tester),
        const Rect.fromLTWH(
          1400 - _iconButtonsWidth,
          0,
          _iconButtonsWidth,
          WindowTitleBar.height,
        ),
      );
    });
  });

  group('the floating panel', () {
    Future<void> float(
      WidgetTester tester,
      PanelFrame frame, {
      bool? buttonsOnLeft,
    }) async {
      await container.read(panelFrameControllerProvider.notifier).select(frame);
      await pumpWide(tester, buttonsOnLeft: buttonsOnLeft);
    }

    Rect pieceOf(WidgetTester tester, Finder inside) => tester.getRect(
      find.ancestor(of: inside, matching: find.byType(AppSurface)).first,
    );

    Rect markOf(WidgetTester tester) =>
        pieceOf(tester, find.byType(Image).first);

    double gapOf(WidgetTester tester) =>
        tester.element(find.byType(AdaptiveScaffold)).spacing.md;

    testWidgets('apart keeps settings at the bottom, off the window edge', (
      tester,
    ) async {
      await float(tester, PanelFrame.apart);
      final gap = gapOf(tester);

      final tabs = pieceOf(tester, find.byIcon(AppIcons.iconHome));
      final bottom = pieceOf(tester, find.byIcon(AppIcons.settings));
      expect(tabs.left, gap);
      expect(tabs.top, markOf(tester).bottom + gap);
      expect(bottom.bottom, 900 - gap);
      expect(bottom.top, greaterThan(tabs.bottom + gap));
    });

    testWidgets('on top the pieces stand one under another', (tester) async {
      await float(tester, PanelFrame.top);

      final tabs = pieceOf(tester, find.byIcon(AppIcons.iconHome));
      final bottom = pieceOf(tester, find.byIcon(AppIcons.settings));
      expect(bottom.top, tabs.bottom + gapOf(tester));
    });

    testWidgets('in the centre the tabs and the rest stand halfway down', (
      tester,
    ) async {
      await float(tester, PanelFrame.centre);
      final gap = gapOf(tester);

      final tabs = pieceOf(tester, find.byIcon(AppIcons.iconHome));
      final bottom = pieceOf(tester, find.byIcon(AppIcons.settings));
      expect(bottom.top, tabs.bottom + gap);
      expect(
        (tabs.top + bottom.bottom) / 2,
        moreOrLessEquals((markOf(tester).bottom + gap + 900 - gap) / 2),
      );
    });

    testWidgets('folds from the mark and gives the screen the room', (
      tester,
    ) async {
      await float(tester, PanelFrame.apart);
      final open = tester.getRect(find.byType(Scaffold).first).left;

      await tester.tap(find.byTooltip('Collapse the panel'));
      await tester.pumpAndSettle();

      final folded = tester.getRect(find.byType(Scaffold).first).left;
      expect(folded, AdaptiveScaffold.railWidth + 2 * gapOf(tester));
      expect(folded, lessThan(open));
      expect(find.byTooltip('Expand the panel'), findsOneWidget);
    });

    testWidgets('the mark stands under the caption, where it can be pressed', (
      tester,
    ) async {
      await float(tester, PanelFrame.apart, buttonsOnLeft: false);

      expect(markOf(tester).top, greaterThanOrEqualTo(WindowTitleBar.height));
    });

    testWidgets('under glass the panel and the screen share one backdrop', (
      tester,
    ) async {
      await container
          .read(themeModeControllerProvider.notifier)
          .select(ThemeMode.dark);
      await container
          .read(themeSlotControllerProvider(Brightness.dark).notifier)
          .select(BuiltInTheme.glassBlack.name);
      await float(tester, PanelFrame.apart);
      await tester.pumpAndSettle();

      final spans = tester
          .widgetList<BackdropSpan>(find.byType(BackdropSpan))
          .toList();
      expect(spans.map((span) => span.size).toSet(), {const Size(1400, 900)});
      expect(
        spans.map((span) => span.offset.dx).toSet(),
        containsAll(<double>[0, AdaptiveScaffold.sidebarWidth]),
      );
    });

    testWidgets('the shortest window scrolls the pieces it cannot hold', (
      tester,
    ) async {
      final tabs = container.read(navigationTabsControllerProvider.notifier);
      await tabs.put(0, AppTab.servers);
      await tabs.put(1, AppTab.share);
      await tabs.put(2, AppTab.diagnostics);
      await float(tester, PanelFrame.top, buttonsOnLeft: false);

      tester.view.physicalSize = const Size(1400, 420);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byIcon(AppIcons.quit));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byIcon(AppIcons.quit)).bottom,
        lessThanOrEqualTo(420),
      );
    });
  });

  group('the tabs on the panel', () {
    Future<void> settled(WidgetTester tester) => tester.pumpAndSettle();

    testWidgets('either panel, folded or not, opens its tabs and quits', (
      tester,
    ) async {
      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(0, null);
      await pumpWide(tester);

      for (final frame in [PanelFrame.attached, PanelFrame.apart]) {
        await container
            .read(panelFrameControllerProvider.notifier)
            .select(frame);
        for (var pass = 0; pass < 2; pass++) {
          await container
              .read(sidebarCollapsedControllerProvider.notifier)
              .toggle();
          await settled(tester);

          await tester.tap(find.byIcon(AppIcons.settings).first);
          await settled(tester);
          expect(find.byType(SettingsScreen), findsOneWidget);

          await tester.tap(find.byIcon(AppIcons.iconHome).first);
          await settled(tester);
          expect(find.byType(SettingsScreen), findsNothing);

          await tester.tap(find.byIcon(AppIcons.quit));
          await settled(tester);
          expect(window.asked, ['close']);
          window.asked.clear();
        }
      }
    });

    testWidgets('a mouse carries a tab down the panel at once', (tester) async {
      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(1, AppTab.servers);
      await pumpWide(tester);

      final access = find.text('Access');
      final step = tester.getSize(find.byType(AppListTile).at(1)).height;
      final gesture = await tester.startGesture(
        tester.getCenter(access),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(Offset(0, step / 2));
      await tester.pump();
      await gesture.moveBy(Offset(0, step / 2));
      await settle(tester);
      await gesture.up();
      await settled(tester);

      expect(container.read(navigationTabsControllerProvider).places, [
        AppTab.servers,
        AppTab.share,
        null,
      ]);
    });

    testWidgets('a right click offers the moves the tab has room for', (
      tester,
    ) async {
      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(1, AppTab.servers);
      await pumpWide(tester);

      await tester.tap(find.text('Servers').first, buttons: kSecondaryButton);
      await settled(tester);
      expect(find.text('Move towards Settings'), findsNothing);
      await tester.tap(find.text('Move towards Home'));
      await settled(tester);

      expect(container.read(navigationTabsControllerProvider).places, [
        AppTab.servers,
        AppTab.share,
        null,
      ]);
    });
  });

  group('the floating bar', () {
    /// The servers screen offers to measure its list only once there is one.
    Future<void> addServer() => container
        .read(serversControllerProvider.notifier)
        .add(
          decodeServer(
            id: 'a',
            json: amneziaServerJson(name: 'Berlin'),
          ),
        );

    Future<void> pumpUpright(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('the servers list puts a create disc beside the bar', (
      tester,
    ) async {
      await pumpUpright(tester);
      final centred = iconOf(tester, AppIcons.settings);
      expect(find.byType(AppCreateButton), findsNothing);

      container.read(routerProvider).go(AppRoutes.servers);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final disc = tester.getRect(find.byType(AppCreateButton));
      expect(disc.left, greaterThan(iconOf(tester, AppIcons.settings).right));
      expect(iconOf(tester, AppIcons.settings).left, lessThan(centred.left));

      await tester.tap(find.byType(AppCreateButton));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Paste a key or a link'), findsOneWidget);
      expect(find.text('New group'), findsOneWidget);
    });

    testWidgets('five tabs leave a narrow phone room for a disc alone', (
      tester,
    ) async {
      for (final (index, tab) in [
        AppTab.servers,
        AppTab.splitTunneling,
      ].indexed) {
        await container
            .read(navigationTabsControllerProvider.notifier)
            .put(index + 1, tab);
      }
      await addServer();
      await pumpUpright(tester);
      tester.view.physicalSize = const Size(360, 800);
      final bar = iconOf(tester, AppIcons.settings);

      container.read(routerProvider).go(AppRoutes.dns);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.getRect(find.byType(AppCreateButton)).center.dy,
        closeTo(iconOf(tester, AppIcons.settings).center.dy, 1),
        reason: 'the disc alone fits beside the bar',
      );

      container.read(routerProvider).go(AppRoutes.servers);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byType(AppCreateButton),
        findsOneWidget,
        reason: 'the settings tab, out of sight, takes its disc along',
      );
      expect(
        tester.getRect(find.byType(AppCreateButton)).bottom,
        lessThan(bar.top),
        reason: 'a disc and a measure do not, and stay in the header',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaving the list folds the disc and centres the bar again', (
      tester,
    ) async {
      await pumpUpright(tester);
      final centred = iconOf(tester, AppIcons.settings);
      container.read(routerProvider).go(AppRoutes.servers);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      container.read(routerProvider).go(AppRoutes.home);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      expect(iconOf(tester, AppIcons.settings), centred);
      expect(find.byTooltip('Add'), findsNothing);
    });
  });

  group('the tabs', () {
    Future<void> pumpUpright(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await settle(tester);
    }

    Future<void> choose(WidgetTester tester, IconData icon) async {
      await tester.tap(find.widgetWithIcon(AppGlyphButton, icon));
      await settle(tester);
    }

    String path() => container.read(routerProvider).state.uri.path;

    testWidgets('a tab keeps the screen it was left on', (tester) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      unawaited(container.read(routerProvider).push(AppRoutes.appearance));
      await settle(tester);

      await choose(tester, AppIcons.iconHome);
      expect(path(), AppRoutes.home);
      await choose(tester, AppIcons.settings);

      expect(path(), AppRoutes.appearance);
      expect(find.byType(AppearanceScreen), findsOneWidget);
    });

    testWidgets('the open tab chosen again goes back to its root', (
      tester,
    ) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      unawaited(container.read(routerProvider).push(AppRoutes.appearance));
      await settle(tester);

      await choose(tester, AppIcons.settings);

      expect(path(), AppRoutes.settings);
      expect(find.byType(AppearanceScreen), findsNothing);
    });

    testWidgets('and from its root scrolls back to the top', (tester) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      final scrollable = find.byType(Scrollable).first;
      await tester.drag(scrollable, const Offset(0, -300));
      await settle(tester);
      double offset() =>
          tester.state<ScrollableState>(scrollable).position.pixels;
      expect(offset(), greaterThan(0));

      await choose(tester, AppIcons.settings);

      expect(offset(), 0);
    });

    testWidgets('a screen going back keeps its way back while it leaves', (
      tester,
    ) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      unawaited(container.read(routerProvider).push(AppRoutes.appearance));
      await settle(tester);

      container.read(routerProvider).pop();
      for (var frame = 0; frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (find.byType(AppearanceScreen).evaluate().isEmpty) break;
        expect(
          find.descendant(
            of: find.byType(AppearanceScreen),
            matching: find.byTooltip('Back'),
          ),
          findsOneWidget,
          reason: 'frame $frame',
        );
      }
    });

    testWidgets('a tab off the panel opens its screens in its host', (
      tester,
    ) async {
      await pumpUpright(tester);
      expect(find.byIcon(AppIcons.diagnostics), findsNothing);

      container.read(routerProvider).go(AppRoutes.diagnostics);
      await settle(tester);

      expect(find.byTooltip('Back'), findsOneWidget);
      // The snapshot asks the service with a deadline of its own.
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('sharing opened from the settings list keeps the list', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(2200, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      container.read(routerProvider).go(AppRoutes.appearance);
      await settle(tester);
      final list = find.byWidgetPredicate(
        (widget) => widget is SettingsScreen && widget.list,
      );
      expect(list, findsOneWidget);

      final access = find.descendant(of: list, matching: find.text('Access'));
      await tester.scrollUntilVisible(
        access,
        200,
        scrollable: find
            .descendant(of: list, matching: find.byType(Scrollable))
            .first,
      );
      await settle(tester);
      await tester.tap(access);
      await settle(tester);

      expect(path(), AppRoutes.settingsShare);
      expect(list, findsOneWidget);
    });

    testWidgets('a tab put on the panel holds a stack of its own', (
      tester,
    ) async {
      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(1, AppTab.diagnostics);
      await pumpUpright(tester);

      await choose(tester, AppIcons.diagnostics);

      expect(path(), AppRoutes.diagnostics);
      expect(find.byTooltip('Back'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a tab put on the panel leaves the open screen as it was', (
      tester,
    ) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      unawaited(container.read(routerProvider).push(AppRoutes.appearance));
      await settle(tester);
      final scrollable = find
          .descendant(
            of: find.byType(AppearanceScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.drag(scrollable, const Offset(0, -300));
      await settle(tester);
      final scrolled = tester.state<ScrollableState>(scrollable).position;

      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(1, AppTab.diagnostics);
      await settle(tester);

      expect(path(), AppRoutes.appearance);
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        scrolled.pixels,
      );
    });

    testWidgets('a tab put on the panel leaves the other tabs as they were', (
      tester,
    ) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      unawaited(container.read(routerProvider).push(AppRoutes.appearance));
      await settle(tester);
      await choose(tester, AppIcons.iconHome);

      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(1, AppTab.diagnostics);
      await settle(tester);
      await choose(tester, AppIcons.settings);

      expect(path(), AppRoutes.appearance);
      expect(find.byType(AppearanceScreen), findsOneWidget);
    });

    testWidgets('a screen of another tab is opened in that tab', (
      tester,
    ) async {
      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(1, AppTab.splitTunneling);
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);

      unawaited(container.read(routerProvider).push(AppRoutes.splitTunneling));
      await settle(tester);
      expect(path(), AppRoutes.splitTunneling);

      await choose(tester, AppIcons.settings);
      expect(path(), AppRoutes.settings);
    });

    testWidgets('a screen of another tab leads back to where it was opened', (
      tester,
    ) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      unawaited(container.read(routerProvider).push(AppRoutes.appearance));
      await settle(tester);

      unawaited(container.read(routerProvider).push(AppRoutes.share));
      await settle(tester);
      expect(path(), AppRoutes.share);
      await tester.tap(find.byTooltip('Back'));
      await settle(tester);

      expect(path(), AppRoutes.appearance);
      expect(find.byType(AppearanceScreen), findsOneWidget);
    });

    testWidgets('the system leaves back to the app while it leads somewhere', (
      tester,
    ) async {
      final claims = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
            claims.add(call.arguments);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpUpright(tester);
      expect(claims.lastOrNull, isNot(isTrue), reason: 'home closes the app');

      await choose(tester, AppIcons.settings);
      expect(claims.last, isTrue, reason: 'another root goes home');

      unawaited(container.read(routerProvider).push(AppRoutes.share));
      await settle(tester);
      expect(claims.last, isTrue);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(path(), AppRoutes.settings);

      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(path(), AppRoutes.home);
      expect(claims.last, isFalse);
    });

    testWidgets('a back over a sheet closes the sheet, not the tab', (
      tester,
    ) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      unawaited(
        showAppSheet<void>(
          context: tester.element(find.byType(SettingsScreen)),
          title: 'Over the tab',
          builder: (context) => const SizedBox(height: 100),
        ),
      );
      await settle(tester);
      expect(find.text('Over the tab'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text('Over the tab'), findsNothing);
      expect(path(), AppRoutes.settings);
    });

    testWidgets('a tab root gains no way back while a screen opens over it', (
      tester,
    ) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      final root = find.byType(SettingsScreen);

      unawaited(container.read(routerProvider).push(AppRoutes.appearance));
      for (var frame = 0; frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          find.descendant(of: root, matching: find.byTooltip('Back')),
          findsNothing,
          reason: 'frame $frame',
        );
      }
    });

    testWidgets('and its tab chosen on the panel forgets the way back', (
      tester,
    ) async {
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      unawaited(container.read(routerProvider).push(AppRoutes.share));
      await settle(tester);
      expect(find.byTooltip('Back'), findsOneWidget);

      await tester.tap(find.byIcon(AppIcons.share).last);
      await settle(tester);

      expect(path(), AppRoutes.share);
      expect(find.byTooltip('Back'), findsNothing);
    });

    testWidgets('a held tab is carried along the bar, the stacks kept', (
      tester,
    ) async {
      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(1, AppTab.servers);
      await pumpUpright(tester);
      await choose(tester, AppIcons.settings);
      unawaited(container.read(routerProvider).push(AppRoutes.appearance));
      await settle(tester);
      await choose(tester, AppIcons.iconHome);

      final access = find.widgetWithIcon(AppGlyphButton, AppIcons.share);
      final step = tester.getSize(access).width;
      final gesture = await tester.startGesture(tester.getCenter(access));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
      await gesture.moveBy(Offset(step / 2, 0));
      await tester.pump();
      await gesture.moveBy(Offset(step / 2, 0));
      await settle(tester);
      await gesture.up();
      await settle(tester);

      expect(container.read(navigationTabsControllerProvider).places, [
        AppTab.servers,
        AppTab.share,
        null,
      ]);
      expect(
        tester.getCenter(access).dx,
        greaterThan(
          tester
              .getCenter(find.widgetWithIcon(AppGlyphButton, AppIcons.server))
              .dx,
        ),
      );
      expect(path(), AppRoutes.home);
      await choose(tester, AppIcons.settings);
      expect(path(), AppRoutes.appearance);
    });

    testWidgets('a tab let go off the bar stays where it stood', (
      tester,
    ) async {
      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(1, AppTab.servers);
      await pumpUpright(tester);

      final access = find.widgetWithIcon(AppGlyphButton, AppIcons.share);
      final gesture = await tester.startGesture(tester.getCenter(access));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
      await gesture.moveBy(const Offset(60, -300));
      await settle(tester);
      await gesture.up();
      await settle(tester);

      expect(container.read(navigationTabsControllerProvider).places, [
        AppTab.share,
        AppTab.servers,
        null,
      ]);
    });

    testWidgets('a screen reader moves a tab without a drag', (tester) async {
      final semantics = tester.ensureSemantics();
      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(2, AppTab.servers);
      await pumpUpright(tester);

      final servers = find.semantics.byLabel('Servers');
      expect(
        servers.evaluate().single.getSemanticsData().customSemanticsActionIds,
        isNot(contains(_actionId('Move towards Settings'))),
      );
      tester.semantics.customAction(
        servers,
        const CustomSemanticsAction(label: 'Move towards Home'),
      );
      await settle(tester);

      expect(container.read(navigationTabsControllerProvider).places, [
        AppTab.servers,
        null,
        AppTab.share,
      ], reason: 'the empty place in the middle stays where it was');
      semantics.dispose();
    });
  });

  group('the list beside its screens', () {
    Future<void> pumpAt(WidgetTester tester, Size size) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await tester.pump();
      container.read(routerProvider).go(AppRoutes.settings);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> open(WidgetTester tester, String label) async {
      final row = find.text(label).first;
      await Scrollable.ensureVisible(
        tester.element(row),
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      await tester.pump();
      await tester.tap(row);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('a section opens beside the list with nothing to go back to', (
      tester,
    ) async {
      await pumpAt(tester, const Size(2560, 1440));
      expect(find.text('No section selected'), findsOneWidget);

      await open(tester, 'Appearance');

      expect(find.byType(AppearanceScreen), findsOneWidget);
      expect(find.text('No section selected'), findsNothing);
      expect(find.text('Search settings'), findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);
    });

    testWidgets('a section put on the panel still stands beside the list', (
      tester,
    ) async {
      await container
          .read(navigationTabsControllerProvider.notifier)
          .put(1, AppTab.splitTunneling);
      await pumpAt(tester, const Size(2560, 1440));

      await open(tester, 'Split tunneling');

      expect(find.byType(SplitTunnelingScreen), findsOneWidget);
      expect(find.text('Search settings'), findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);
    });

    testWidgets('no frame of the change shows a way back', (tester) async {
      await pumpAt(tester, const Size(2560, 1440));
      await open(tester, 'Appearance');

      final about = find.text('About').first;
      await Scrollable.ensureVisible(
        tester.element(about),
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      await tester.pump();
      await tester.tap(about);
      for (var frame = 0; frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.byTooltip('Back'), findsNothing, reason: 'frame $frame');
      }
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AppearanceScreen), findsNothing);
    });

    testWidgets('a section replaces the one beside the list', (tester) async {
      await pumpAt(tester, const Size(2560, 1440));
      await open(tester, 'Appearance');

      await open(tester, 'About');
      container.read(routerProvider).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(AppearanceScreen), findsNothing);
      expect(find.text('No section selected'), findsOneWidget);
    });

    testWidgets('a screen opened from a section goes back to it', (
      tester,
    ) async {
      await pumpAt(tester, const Size(2560, 1440));
      await open(tester, 'About');

      unawaited(container.read(routerProvider).push(AppRoutes.licences));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byTooltip('Back'), findsOneWidget);
    });

    testWidgets(
      'folding the panel makes room for the list in the same window',
      (tester) async {
        await pumpAt(tester, const Size(1500, 900));
        expect(find.text('No section selected'), findsNothing);

        await container
            .read(sidebarCollapsedControllerProvider.notifier)
            .toggle();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));

        expect(find.text('No section selected'), findsOneWidget);
      },
    );

    double listWidth(WidgetTester tester) => tester
        .getSize(
          find.byWidgetPredicate(
            (widget) => widget is SettingsScreen && widget.list,
          ),
        )
        .width;

    int? saved() => container
        .read(sharedPreferencesProvider)
        .getInt('appearance.paneListWidth');

    testWidgets('a double click brings a dragged border back to 360', (
      tester,
    ) async {
      await pumpAt(tester, const Size(2560, 1440));
      final border = find.byType(AppSplitDivider);

      await tester.drag(
        border,
        const Offset(120, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(listWidth(tester), greaterThan(360));
      expect(saved(), listWidth(tester).round());

      await tester.tap(border, kind: PointerDeviceKind.mouse);
      await tester.pump(kDoubleTapMinTime);
      await tester.tap(border, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(seconds: 1));
      expect(listWidth(tester), 360);
      expect(saved(), 360);
    });

    testWidgets('arrows stop where the screen keeps its width, Home resets', (
      tester,
    ) async {
      // 1700 less the 240 panel leaves the list at most 459.
      await pumpAt(tester, const Size(1700, 900));
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byType(AppSplitDivider),
            matching: find.byType(GestureDetector),
          ),
        ),
      ).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(saved(), 368);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (var press = 0; press < 3; press++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(saved(), 459);
      expect(listWidth(tester), 459);

      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(saved(), 360);
    });

    testWidgets('a narrower window opens sections over the list', (
      tester,
    ) async {
      await pumpAt(tester, const Size(1400, 900));
      expect(find.text('No section selected'), findsNothing);

      await open(tester, 'Appearance');

      expect(find.text('Search settings'), findsNothing);
      expect(find.byTooltip('Back'), findsOneWidget);
    });
  });
}

/// What one row of the panel is at most: further apart than this and there is
/// something else in the column between two of them.
const double _rowHeight = 48;

/// Three icon buttons: wider than the rail and narrower than the open panel.
const double _iconButtonsWidth = 138;

int _actionId(String label) =>
    CustomSemanticsAction.getIdentifier(CustomSemanticsAction(label: label));
