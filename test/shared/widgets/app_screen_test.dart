import 'dart:async';

import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_create_button.dart';
import 'package:verqis_client/shared/widgets/screen_bar.dart';
import 'package:verqis_client/shared/widgets/app_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const double _window = 1400;

void main() {
  /// Wider than the column, so the margins on both sides are not empty.
  Future<void> pumpWide(
    WidgetTester tester, {
    Widget screen = const AppScreen(
      title: 'Appearance',
      showBack: false,
      child: SizedBox(height: 2000, child: Placeholder()),
    ),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(_window, 900);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: screen,
      ),
    );
    await tester.pump();
  }

  testWidgets('the scroll view spans the window and the rows keep the column', (
    tester,
  ) async {
    await pumpWide(tester);

    expect(tester.getSize(find.byType(Scrollable)).width, _window);
    final rows = tester.getRect(find.byType(Placeholder));
    expect(
      rows.width,
      AppScreen.defaultContentWidth - 2 * const AppSpacing().lg,
    );
    expect(rows.center.dx, _window / 2);
  });

  testWidgets('section columns get two columns of width only where two fit', (
    tester,
  ) async {
    const screen = AppScreen(
      title: 'Kill switch',
      showBack: false,
      wide: true,
      child: SizedBox(height: 2000, child: Placeholder()),
    );

    await pumpWide(tester, screen: screen);
    expect(
      tester.getSize(find.byType(Placeholder)).width,
      _window - 2 * const AppSpacing().lg,
    );

    tester.view.physicalSize = const Size(1000, 900);
    await tester.pump();
    expect(
      tester.getSize(find.byType(Placeholder)).width,
      AppScreen.defaultContentWidth - 2 * const AppSpacing().lg,
    );
  });

  testWidgets('the title stands over the rows, not at the edge of the window', (
    tester,
  ) async {
    await pumpWide(tester);

    expect(
      tester.getRect(find.text('Appearance')).left,
      tester.getRect(find.byType(Placeholder)).left,
    );
  });

  testWidgets('a body across the window hands its rows the column', (
    tester,
  ) async {
    await pumpWide(
      tester,
      screen: AppScreen(
        title: 'Servers',
        showBack: false,
        edgeToEdge: (context, column, end) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: column,
              child: const SizedBox(height: 48, child: Placeholder()),
            ),
            Expanded(
              child: ListView(
                padding: column,
                children: const [SizedBox(height: 2000, child: FlutterLogo())],
              ),
            ),
          ],
        ),
      ),
    );

    final width = AppScreen.defaultContentWidth - 2 * const AppSpacing().lg;
    expect(tester.getSize(find.byType(Scrollable)).width, _window);
    expect(tester.getSize(find.byType(Placeholder)).width, width);
    expect(tester.getSize(find.byType(FlutterLogo)).width, width);
    expect(tester.getRect(find.byType(FlutterLogo)).center.dx, _window / 2);
  });

  testWidgets('a body across the window scrolls under the bottom inset', (
    tester,
  ) async {
    const inset = 80.0;
    await pumpWide(
      tester,
      screen: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(padding: const EdgeInsets.only(bottom: inset)),
          child: AppScreen(
            title: 'Servers',
            showBack: false,
            edgeToEdge: (context, column, end) => ListView(
              padding: column + end,
              children: const [SizedBox(height: 2000, child: FlutterLogo())],
            ),
          ),
        ),
      ),
    );

    expect(tester.getRect(find.byType(Scrollable)).bottom, 900);
    await tester.drag(find.byType(Scrollable), const Offset(0, -4000));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(FlutterLogo)).bottom,
      900 - inset - const AppSpacing().sm,
    );
  });

  testWidgets('rows scrolled past the header are not pressed through it', (
    tester,
  ) async {
    var backs = 0;
    final pressed = <int>[];
    await pumpWide(
      tester,
      screen: AppScreen(
        title: 'Split tunneling',
        onBack: () => backs++,
        edgeToEdge: (context, column, end) => ListView.builder(
          padding: column + end,
          itemCount: 100,
          itemBuilder: (context, index) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => pressed.add(index),
            child: SizedBox(height: 56, child: Text('Row $index')),
          ),
        ),
      ),
    );

    await tester.drag(find.byType(Scrollable), const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.tap(find.text('Split tunneling'));
    await tester.pump();

    expect(backs, 1);
    expect(pressed, isEmpty);
  });

  group('the bar offer', () {
    late BarBoard board;

    setUp(() => board = BarBoard());
    tearDown(() => board.dispose());

    Future<GlobalKey<NavigatorState>> pumpWithBoard(
      WidgetTester tester, {
      required Size size,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final navigator = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => BarBoardScope(
            board: board,
            room: double.infinity,
            child: child ?? const SizedBox(),
          ),
          home: AppScreen(
            title: 'Sites',
            showBack: false,
            quickActions: [
              AppScreenAction(
                icon: AppIcons.measure,
                tooltip: 'Measure',
                onPressed: () {},
              ),
            ],
            create: [AppMenuItem(label: 'Rule', onSelected: () {})],
            child: const SizedBox(height: 100),
          ),
        ),
      );
      await tester.pump();
      return navigator;
    }

    testWidgets('a phone held upright hands them to the bar', (tester) async {
      await pumpWithBoard(tester, size: const Size(400, 800));

      expect(
        board.offer?.create.single,
        isA<AppMenuItem>().having((item) => item.label, 'label', 'Rule'),
      );
      expect(board.offer?.actions.single.tooltip, 'Measure');
      expect(find.byType(AppCreateButton), findsNothing);
      expect(find.byTooltip('Measure'), findsNothing);
    });

    testWidgets('a wide window keeps them in the header', (tester) async {
      await pumpWithBoard(tester, size: const Size(1400, 900));

      expect(board.offer, isNull);
      expect(find.byTooltip('Rule'), findsOneWidget);
      expect(find.byTooltip('Measure'), findsOneWidget);
    });

    testWidgets('a screen pushed over this one takes them off the bar', (
      tester,
    ) async {
      final navigator = await pumpWithBoard(tester, size: const Size(400, 800));

      unawaited(
        navigator.currentState?.push(
          MaterialPageRoute<void>(builder: (context) => const Scaffold()),
        ),
      );
      await tester.pumpAndSettle();
      expect(board.offer, isNull);

      navigator.currentState?.pop();
      await tester.pumpAndSettle();
      expect(
        board.offer?.create.single,
        isA<AppMenuItem>().having((item) => item.label, 'label', 'Rule'),
      );
    });
  });

  group('the header', () {
    final pressed = <String>[];

    setUp(pressed.clear);

    AppScreenAction action(String name) => AppScreenAction(
      icon: AppIcons.share,
      tooltip: name,
      onPressed: () => pressed.add(name),
    );

    Future<void> pumpHeader(
      WidgetTester tester, {
      required List<AppScreenAction> actions,
      List<AppMenuEntry> menu = const <AppMenuEntry>[],
      String? subtitle,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppScreen(
            title: 'Server',
            subtitle: subtitle,
            showBack: false,
            actions: actions,
            menu: menu,
            child: const SizedBox(height: 100),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('two actions stand as glyphs and no dots are drawn', (
      tester,
    ) async {
      await pumpHeader(tester, actions: [action('Share'), action('Rename')]);

      expect(find.byTooltip('Share'), findsOneWidget);
      expect(find.byTooltip('Rename'), findsOneWidget);
      expect(find.byTooltip('More'), findsNothing);
    });

    testWidgets('the third folds into the dots, ahead of the menu', (
      tester,
    ) async {
      await pumpHeader(
        tester,
        actions: [action('Share'), action('Rename'), action('Copy')],
        menu: [AppMenuItem(label: 'Delete', onSelected: () {})],
      );

      expect(find.byTooltip('Copy'), findsNothing);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Copy')).dy,
        lessThan(tester.getTopLeft(find.text('Delete')).dy),
      );

      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(pressed, ['Copy']);
    });

    testWidgets('the title and the body stay put as an action comes and goes', (
      tester,
    ) async {
      Future<(double, double)> places(List<AppScreenAction> actions) async {
        await pumpHeader(tester, actions: actions);
        return (
          tester.getCenter(find.text('Server')).dy,
          tester.getTopLeft(find.byType(SingleChildScrollView)).dy,
        );
      }

      final bare = await places(const []);
      expect(await places([action('Refresh')]), bare);
    });

    testWidgets('a subtitle stands under the title and moves no body', (
      tester,
    ) async {
      double bodyTop() =>
          tester.getTopLeft(find.byType(SingleChildScrollView)).dy;

      await pumpHeader(tester, actions: const []);
      final bare = bodyTop();
      await pumpHeader(tester, actions: const [], subtitle: 'XRay');

      expect(
        tester.getTopLeft(find.text('XRay')).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.text('Server')).dy),
      );
      expect(bodyTop(), bare);
    });

    testWidgets('a menu alone is behind the dots', (tester) async {
      await pumpHeader(
        tester,
        actions: const [],
        menu: [AppMenuItem(label: 'Delete', onSelected: () {})],
      );

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsOneWidget);
    });
  });
}
