import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/desktop/window_title_bar.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/panel_frame.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_surface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fake_desktop.dart';

void main() {
  late ProviderContainer container;
  late FakeDesktopWindow window;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    window = FakeDesktopWindow();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        desktopWindowProvider.overrideWithValue(window),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await window.dispose();
  });

  Future<void> pumpTitleBar(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: WindowTitleBar()),
        ),
      ),
    );
    await tester.pump();
  }

  double closeButtonCentre(WidgetTester tester) =>
      tester.getCenter(find.byIcon(AppIcons.windowClose)).dx;

  testWidgets('the buttons follow the placement', (tester) async {
    await pumpTitleBar(tester);
    final onTheLeft = closeButtonCentre(tester);
    final width = tester.getSize(find.byType(WindowTitleBar)).width;

    await container
        .read(windowButtonsPlacementControllerProvider.notifier)
        .select(WindowButtonsPlacement.right);
    await tester.pump();

    expect(onTheLeft, lessThan(width / 2));
    expect(closeButtonCentre(tester), greaterThan(width / 2));
  });

  testWidgets('the caption paints no ground of its own', (tester) async {
    await pumpTitleBar(tester);

    expect(
      find.descendant(
        of: find.byType(WindowTitleBar),
        matching: find.byType(ColoredBox),
      ),
      findsNothing,
    );
  });

  testWidgets('the icon style shows the same three buttons', (tester) async {
    await container
        .read(windowButtonsStyleControllerProvider.notifier)
        .select(WindowButtonsStyle.icons);
    await pumpTitleBar(tester);

    expect(find.byIcon(AppIcons.windowClose), findsOneWidget);
    expect(find.byIcon(AppIcons.windowMinimize), findsOneWidget);
    expect(find.byIcon(AppIcons.windowMaximize), findsOneWidget);
  });

  testWidgets('the width a panel needs is the width the buttons take', (
    tester,
  ) async {
    for (final frame in [PanelFrame.attached, PanelFrame.apart]) {
      await container.read(panelFrameControllerProvider.notifier).select(frame);
      for (final style in WindowButtonsStyle.values) {
        await container
            .read(windowButtonsStyleControllerProvider.notifier)
            .select(style);
        await pumpTitleBar(tester);

        final bar = tester.getSize(find.byType(WindowTitleBar)).width;
        final dragArea = tester
            .getSize(find.byKey(WindowTitleBar.dragArea))
            .width;
        expect(
          bar - dragArea,
          WindowTitleBar.buttonsWidth(
            tester.element(find.byType(WindowTitleBar)),
            style,
            floating: frame.floating,
          ),
          reason: '${frame.name} ${style.name}',
        );
      }
    }
  });

  testWidgets('a floating panel floats the buttons off the top edge', (
    tester,
  ) async {
    await container
        .read(windowButtonsStyleControllerProvider.notifier)
        .select(WindowButtonsStyle.icons);
    await container
        .read(panelFrameControllerProvider.notifier)
        .select(PanelFrame.top);
    await pumpTitleBar(tester);

    final close = tester.getRect(find.byIcon(AppIcons.windowClose));
    final pill = tester.getRect(
      find.ancestor(
        of: find.byIcon(AppIcons.windowClose),
        matching: find.byType(AppSurface),
      ),
    );
    expect(pill.top, greaterThan(0));
    expect(pill.bottom, lessThan(WindowTitleBar.height));
    expect(pill.contains(close.center), isTrue);
  });

  testWidgets('closing asks the window to close, not to be destroyed', (
    tester,
  ) async {
    await container
        .read(windowButtonsStyleControllerProvider.notifier)
        .select(WindowButtonsStyle.icons);
    await pumpTitleBar(tester);

    await tester.tap(find.byIcon(AppIcons.windowClose));
    await tester.pump();

    expect(window.asked, contains('close'));
    expect(window.asked, isNot(contains('destroy')));
  });

  testWidgets('the zoom button follows the window into and out of maximized', (
    tester,
  ) async {
    await container
        .read(windowButtonsStyleControllerProvider.notifier)
        .select(WindowButtonsStyle.icons);
    await pumpTitleBar(tester);

    await tester.tap(find.byIcon(AppIcons.windowMaximize));
    await tester.pump();
    await tester.pump();

    expect(window.asked, contains('maximize'));
    expect(find.byIcon(AppIcons.windowRestore), findsOneWidget);

    await tester.tap(find.byIcon(AppIcons.windowRestore));
    await tester.pump();
    await tester.pump();

    expect(window.asked, contains('unmaximize'));
    expect(find.byIcon(AppIcons.windowMaximize), findsOneWidget);
  });
}
