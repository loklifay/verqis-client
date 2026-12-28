import 'package:verqis_client/app/routes.dart';
import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/app/setting_navigation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  Future<GoRouter> pump(WidgetTester tester) async {
    final router = GoRouter(
      routes: [
        for (final path in const ['/', AppRoutes.dns, AppRoutes.connection])
          GoRoute(path: path, builder: (context, state) => Text(path)),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    return router;
  }

  String locationOf(GoRouter router) => router.state.uri.toString();

  testWidgets('a setting on another screen is opened on top', (tester) async {
    final router = await pump(tester);

    router.openSetting(SettingLink.dnsTransport);
    await tester.pumpAndSettle();

    expect(locationOf(router), SettingLink.dnsTransport.location);
    router.pop();
    await tester.pumpAndSettle();
    expect(locationOf(router), '/');
  });

  testWidgets('the screen on top is not stacked a second time', (tester) async {
    final router = await pump(tester);
    router.openSetting(SettingLink.dns);
    await tester.pumpAndSettle();

    router.openSetting(SettingLink.dns);
    await tester.pumpAndSettle();
    router.pop();
    await tester.pumpAndSettle();

    expect(locationOf(router), '/');
  });

  testWidgets('another item of the screen on top replaces it', (tester) async {
    final router = await pump(tester);
    router.openSetting(SettingLink.dns);
    await tester.pumpAndSettle();

    router.openSetting(SettingLink.dnsInUse);
    await tester.pumpAndSettle();
    expect(locationOf(router), SettingLink.dnsInUse.location);

    router.pop();
    await tester.pumpAndSettle();
    expect(locationOf(router), '/');
  });
}
