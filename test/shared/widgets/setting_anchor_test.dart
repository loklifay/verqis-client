import 'package:verqis_client/app/routes.dart';
import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/setting_anchor.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  late ScrollController scroll;
  late ValueNotifier<int> generation;

  setUp(() {
    scroll = ScrollController();
    generation = ValueNotifier<int>(0);
  });

  tearDown(() {
    scroll.dispose();
    generation.dispose();
  });

  /// A new [generation] builds the anchor as a new element, as a reopened section
  /// does.
  Widget screen() => Scaffold(
    body: SingleChildScrollView(
      controller: scroll,
      child: Column(
        children: [
          for (var row = 0; row < 20; row++)
            SizedBox(height: 100, child: Text('row $row')),
          ValueListenableBuilder<int>(
            valueListenable: generation,
            builder: (context, value, child) => SettingAnchor(
              key: ValueKey<int>(value),
              link: SettingLink.dnsResolverRules,
              child: const SizedBox(height: 80, child: Text('target')),
            ),
          ),
          for (var row = 20; row < 30; row++)
            SizedBox(height: 100, child: Text('row $row')),
        ],
      ),
    ),
  );

  Future<GoRouter> pump(WidgetTester tester, Widget Function() page) async {
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (context, state) => const SizedBox()),
        GoRoute(path: AppRoutes.dns, builder: (context, state) => page()),
        GoRoute(path: AppRoutes.dpiManual, builder: (context, state) => page()),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: buildAppTheme(palette: AppColors.dark),
        routerConfig: router,
      ),
    );
    return router;
  }

  Color? tint(WidgetTester tester) {
    final boxes = find.descendant(
      of: find.byType(SettingAnchor),
      matching: find.byType(DecoratedBox),
    );
    if (boxes.evaluate().isEmpty) return null;
    final decoration = tester.widget<DecoratedBox>(boxes.first).decoration;
    return decoration is BoxDecoration ? decoration.color : null;
  }

  testWidgets(
    'a screen opened for a setting brings it into view and lights it',
    (tester) async {
      final router = await pump(tester, screen);

      router.go(SettingLink.dnsResolverRules.location);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final window = tester.getRect(find.byType(Scaffold));
      final target = tester.getRect(find.text('target'));
      expect(window.contains(target.topLeft), isTrue);
      expect(window.contains(target.bottomRight), isTrue);
      expect(tint(tester)?.a, greaterThan(0));

      await tester.pumpAndSettle();
      expect(tint(tester)?.a, 0);
    },
  );

  testWidgets('a screen opened as itself stays at its top', (tester) async {
    final router = await pump(tester, screen);

    router.go(AppRoutes.dns);
    await tester.pumpAndSettle();

    expect(scroll.offset, 0);
    expect(tint(tester), isNull);
  });

  testWidgets('a reveal on the open screen brings the anchor in and lights '
      'it', (tester) async {
    final router = await pump(tester, screen);
    router.go(AppRoutes.dns);
    await tester.pumpAndSettle();

    expect(SettingAnchor.reveal(SettingLink.dnsResolverRules), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(scroll.offset, greaterThan(0));
    expect(tint(tester)?.a, greaterThan(0));
    await tester.pumpAndSettle();
    expect(tint(tester)?.a, 0);
  });

  testWidgets('a reveal of an anchor no screen holds says so', (tester) async {
    final router = await pump(tester, screen);
    router.go(AppRoutes.dns);
    await tester.pumpAndSettle();

    expect(SettingAnchor.reveal(SettingLink.dnsSystem), isFalse);
  });

  testWidgets('a page shows its target once', (tester) async {
    final router = await pump(tester, screen);
    router.go(SettingLink.dnsResolverRules.location);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));

    scroll.jumpTo(0);
    generation.value++;
    await tester.pumpAndSettle();

    expect(scroll.offset, 0);
    expect(tint(tester), isNull);
  });

  testWidgets('a section knows the target lies inside it', (tester) async {
    final answers = <SettingLink, bool>{};
    final router = await pump(
      tester,
      () => Builder(
        builder: (context) {
          for (final link in const [
            SettingLink.dpiBypassTls,
            SettingLink.dpiBypassTlsDisorder,
            SettingLink.dpiBypassDatagram,
          ]) {
            answers[link] = SettingTarget.inside(context, link);
          }
          return const SizedBox();
        },
      ),
    );

    router.go(SettingLink.dpiBypassTlsDisorder.location);
    await tester.pumpAndSettle();

    expect(answers, {
      SettingLink.dpiBypassTls: true,
      SettingLink.dpiBypassTlsDisorder: true,
      SettingLink.dpiBypassDatagram: false,
    });
  });

  testWidgets('outside a router there is no target', (tester) async {
    SettingLink? target = SettingLink.dns;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Builder(
          builder: (context) {
            target = SettingTarget.of(context);
            return const SettingAnchor(
              link: SettingLink.dns,
              child: SizedBox(),
            );
          },
        ),
      ),
    );

    expect(target, isNull);
    expect(tint(tester), isNull);
  });
}
