import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/link_opener.dart';
import 'package:verqis_client/data/premium/premium_gateway.dart';
import 'package:verqis_client/domain/server/premium_account.dart';
import 'package:verqis_client/domain/server/premium_servers.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/features/servers/premium_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/premium/fake_gateway_transport.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

void main() {
  late FakeTunnelChannel channel;
  late FakeGatewayTransport gateway;
  late ProviderContainer container;
  late AppLocalizations l10n;
  late List<Uri> opened;

  /// Turned off once a group is in: a build without the gateway's key could
  /// not have added one.
  late bool offered;

  setUp(() async {
    rootBundle.clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    channel = FakeTunnelChannel();
    gateway = FakeGatewayTransport();
    opened = [];
    offered = true;
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        ...TestService(channel: channel).overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestStores().overrides,
        premiumGatewayProvider.overrideWithValue(
          PremiumGateway(gateway, os: 'windows', language: () => 'en'),
        ),
        premiumInstallationProvider.overrideWith((ref) async => installationId),
        premiumOfferedProvider.overrideWith((ref) => offered),
        linkOpenerProvider.overrideWithValue((url) async {
          opened.add(url);
          return true;
        }),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
  }

  Future<void> openWithKey(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.premiumConnect);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(AppTextField).first, premiumKey);
    await tester.pump();
    await tester.tap(find.widgetWithText(AppButton, l10n.premiumConnect));
    await tester.pumpAndSettle();
  }

  Future<void> accepted(WidgetTester tester) async {
    await openWithKey(tester);
    await tester.tap(
      find.widgetWithText(AppButton, l10n.experimentalPremiumConfirm),
    );
    await settle(tester);
  }

  testWidgets('the risk is asked before the gateway hears anything', (
    tester,
  ) async {
    await openWithKey(tester);

    expect(find.text(l10n.experimentalPremiumTitle), findsOneWidget);
    expect(find.text(l10n.experimentalPremiumMessage), findsOneWidget);
    expect(gateway.sent, isEmpty);

    await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
    await settle(tester);

    expect(gateway.sent, isEmpty);
  });

  testWidgets('an accepted risk connects and lists the countries as servers', (
    tester,
  ) async {
    gateway.answerAccount();
    await accepted(tester);

    final group = container
        .read(serversControllerProvider)
        .requireValue
        .catalog
        .groups
        .single;
    expect(group.source, isA<PremiumSource>());
    expect(group.serverIds, hasLength(2));
    expect(find.text('Frankfurt'), findsOneWidget);
    expect(find.text('Netherlands'), findsOneWidget);
    expect(find.text(l10n.premiumIssuedOnConnect), findsNWidgets(2));
    expect(find.byTooltip(l10n.serverMenuSettings), findsNothing);
  });

  testWidgets('a build without the gateway key shows the group and no action', (
    tester,
  ) async {
    gateway.answerAccount();
    await accepted(tester);

    offered = false;
    container.invalidate(premiumOfferedProvider);
    await settle(tester);

    expect(find.text(l10n.failurePremiumNotOffered), findsOneWidget);
    expect(find.text('Frankfurt'), findsOneWidget);
    expect(find.text(l10n.subscriptionUpdate), findsNothing);
    expect(find.text(l10n.premiumProtocol), findsNothing);
  });

  testWidgets('the countries stand in alphabetical order', (tester) async {
    gateway.answerAccount();
    await accepted(tester);

    expect(
      tester.getTopLeft(find.text('Frankfurt')).dy,
      lessThan(tester.getTopLeft(find.text('Netherlands')).dy),
    );
  });

  testWidgets('the country filter names the countries the gateway names', (
    tester,
  ) async {
    gateway.answerAccount();
    await accepted(tester);

    await tester.tap(find.byTooltip(l10n.subscriptionView));
    await tester.pumpAndSettle();

    // The group's own rows stand behind the sheet.
    expect(find.text('Frankfurt'), findsNWidgets(2));
    expect(find.text('Netherlands'), findsNWidgets(2));
    expect(find.text('DE'), findsNothing);
  });

  testWidgets('a country tapped is chosen, and nothing issued before a '
      'connection', (tester) async {
    gateway.answerAccount();
    await accepted(tester);
    final group = container
        .read(serversControllerProvider)
        .requireValue
        .catalog
        .groups
        .single;

    await tester.tap(find.text('Netherlands'));
    await settle(tester);

    expect(
      container.read(activeServerProvider)?.id,
      premiumServerId(group.id, 'nl'),
    );
    expect(gateway.pathsSent(), isNot(contains('v1/config')));
  });

  testWidgets('the protocol opens on a tap and waits for a connection', (
    tester,
  ) async {
    gateway.answerAccount();
    await accepted(tester);

    await tester.tap(find.text(l10n.premiumProtocol));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VLESS'));
    await settle(tester);

    final source = container
        .read(serversControllerProvider)
        .requireValue
        .catalog
        .groups
        .single
        .source;
    expect(
      source,
      isA<PremiumSource>().having(
        (source) => source.protocol,
        'protocol',
        PremiumProtocol.vless,
      ),
    );
    expect(gateway.pathsSent(), isNot(contains('v1/config')));
  });

  testWidgets('an ended subscription offers the gateway\'s renewal', (
    tester,
  ) async {
    gateway
      ..answerAccount(
        '{"subscription_end_date": "2020-01-01T00:00:00Z", '
        '"is_renewal_available": true, "available_countries": []}',
      )
      ..answerJson('v1/renewal_link', {
        'renewal_url': 'https://pay.example.org/renew',
      });
    await accepted(tester);

    expect(find.text(l10n.premiumEnded('Jan 1, 2020')), findsOneWidget);
    expect(find.text(l10n.premiumRenewNote), findsOneWidget);
    await tester.tap(find.widgetWithText(AppButton, l10n.premiumRenew));
    await settle(tester);

    expect(opened, [Uri.parse('https://pay.example.org/renew')]);
    expect(gateway.sent.last.request['subscription_status'], 'expired');
  });

  testWidgets('a handed-out access is a key and a file, kept on screen until '
      'closed and named in its row', (tester) async {
    gateway
      ..answerAccount()
      ..answerJson('v1/native_config', routerFileAnswer())
      ..answerAccount(_withNetherlandsFile);
    await accepted(tester);

    await tester.tap(find.text(l10n.subscriptionDetails));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.premiumRouterFileGet));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Netherlands').last);
    await tester.pumpAndSettle();
    expect(gateway.pathsSent(), isNot(contains('v1/native_config')));

    await tester.enterText(find.byType(AppTextField).last, 'Masha');
    await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
    await settle(tester);

    expect(find.text(l10n.shareResultTitle), findsOneWidget);
    expect(find.text('Netherlands · Masha'), findsOneWidget);
    expect(find.textContaining('vpn://'), findsOneWidget);
    expect(find.textContaining(premiumKey), findsNothing);
    expect(
      gateway.pathsSent().where((path) => path == 'v1/native_config'),
      hasLength(1),
    );

    await tester.tap(find.text(l10n.premiumAccessAsFile));
    await tester.pumpAndSettle();
    expect(find.textContaining('[Interface]'), findsOneWidget);

    await tester.tap(find.widgetWithText(AppButton, l10n.commonClose));
    await settle(tester);

    expect(find.text(l10n.shareResultTitle), findsNothing);
    expect(find.text('Masha'), findsOneWidget);
  });

  testWidgets('a country shares a file of its own, asked for whom first', (
    tester,
  ) async {
    gateway.answerAccount();
    await accepted(tester);

    await tester.longPress(find.text('Netherlands'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.serverMenuCopyLink), findsNothing);
    await tester.tap(find.text(l10n.serverMenuShare));
    await tester.pumpAndSettle();

    expect(find.text(l10n.premiumAccessWhom), findsOneWidget);
    expect(find.text(l10n.premiumRouterFileMessage), findsOneWidget);
    expect(gateway.pathsSent(), isNot(contains('v1/native_config')));
  });

  testWidgets('a device is unlinked by a hold its row unfolds', (tester) async {
    gateway
      ..answerAccount()
      ..answerJson('v1/revoke_config', {'http_status': 200})
      ..answerAccount();
    await accepted(tester);
    await tester.tap(find.text(l10n.subscriptionDetails));
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(AppHoldButton, l10n.premiumRevokeDevice),
      findsNothing,
    );
    await tester.tap(find.text('android'));
    await tester.pumpAndSettle();
    final unlink = find.widgetWithText(AppHoldButton, l10n.premiumRevokeDevice);
    expect(unlink, findsOneWidget);
    expect(find.text(l10n.premiumRevokeDeviceMessage), findsOneWidget);

    await tester.tap(unlink);
    await settle(tester);
    expect(gateway.pathsSent(), isNot(contains('v1/revoke_config')));

    await tester.holdToConfirm(unlink);
    await settle(tester);

    expect(gateway.pathsSent(), contains('v1/revoke_config'));
  });

  testWidgets('the support tag copies the id of this installation', (
    tester,
  ) async {
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    gateway.answerAccount();
    await accepted(tester);
    await tester.tap(find.text(l10n.subscriptionDetails));
    await tester.pumpAndSettle();

    await tester.tap(find.text(l10n.premiumSupportTag));
    await settle(tester);

    expect(copied, [
      {'text': installationId},
    ]);
  });

  testWidgets('a router file is revoked by the hold its menu unfolds', (
    tester,
  ) async {
    gateway
      ..answerAccount(_withNetherlandsFile)
      ..answerJson('v1/revoke_native_config', {'http_status': 200})
      ..answerAccount();
    await accepted(tester);
    await tester.tap(find.text(l10n.subscriptionDetails));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Netherlands').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.premiumRouterFileRevoke));
    await tester.pumpAndSettle();

    final revoke = find.widgetWithText(
      AppHoldButton,
      l10n.premiumRouterFileRevoke,
    );
    expect(revoke, findsOneWidget);
    expect(find.text(l10n.premiumRouterFileRevokeMessage), findsOneWidget);
    expect(gateway.pathsSent(), isNot(contains('v1/revoke_native_config')));

    await tester.holdToConfirm(revoke);
    await settle(tester);

    expect(gateway.pathsSent(), contains('v1/revoke_native_config'));
  });

  testWidgets('the countries for a router file narrow to what is searched', (
    tester,
  ) async {
    gateway.answerAccount();
    await accepted(tester);
    await tester.tap(find.text(l10n.subscriptionDetails));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.premiumRouterFileGet));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(AppTextField, l10n.premiumCountriesSearch),
      'frank',
    );
    await tester.pumpAndSettle();

    // The group's own rows stand behind the sheet.
    expect(find.text('Frankfurt'), findsNWidgets(2));
    expect(find.text('Netherlands'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(AppTextField, l10n.premiumCountriesSearch),
      'japan',
    );
    await tester.pumpAndSettle();

    expect(find.text(l10n.commonNothingFound), findsOneWidget);
  });

  testWidgets('a key the import recognised waits in the field', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();

    unawaited(
      container
          .read(routerProvider)
          .push(AppRoutes.premiumConnect, extra: premiumKey),
    );
    await tester.pumpAndSettle();

    expect(find.text(premiumKey), findsOneWidget);
    expect(
      tester
          .widget<AppButton>(
            find.widgetWithText(AppButton, l10n.premiumConnect),
          )
          .onPressed,
      isNotNull,
    );
    expect(gateway.sent, isEmpty);
  });

  testWidgets('a refused key is said under the field', (tester) async {
    await accepted(tester);

    expect(find.text(l10n.failurePremiumKeyRejected), findsOneWidget);
    expect(
      container.read(serversControllerProvider).requireValue.catalog.groups,
      isEmpty,
    );
  });

  testWidgets('a clipboard that answers after the screen closed is dropped', (
    tester,
  ) async {
    final clipboard = Completer<Object?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) => call.method == 'Clipboard.getData'
          ? clipboard.future
          : Future.value(),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    unawaited(container.read(routerProvider).push(AppRoutes.premiumConnect));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(AppButton, l10n.commonPaste));
    await tester.pump();
    container.read(routerProvider).pop();
    await tester.pumpAndSettle();
    clipboard.complete(<String, Object?>{'text': premiumKey});
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}

final String _withNetherlandsFile = premiumAccountJson.replaceFirst(
  '"issued_configs": [',
  '"issued_configs": [{"server_country_code": "nl", '
      '"server_country_name": "Netherlands", '
      '"source_type": "country_config", '
      '"last_downloaded": "2026-11-01T10:00:00Z"}, ',
);
