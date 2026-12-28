import 'dart:typed_data';

import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/xray_fingerprint.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/features/protocols/xray_sets_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// The route the server card opens for the first container of [protocol].
String _routeOf(
  ProviderContainer container,
  String path,
  VpnProtocol protocol,
) {
  final server = container.read(serversControllerProvider).value!.servers.last;
  final held = server.containers.firstWhere(
    (entry) => entry.container?.protocol == protocol,
  );
  return '$path?id=${server.id}&container=${held.containerName}';
}

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late ProviderContainer container;
  late FakeSshSession session;
  late FakeFileExchange files;

  setUp(() async {
    session = FakeSshSession();
    files = FakeFileExchange();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store).overrides,
        fileExchangeProvider.overrideWithValue(files),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(
          ({required hostName, required credentials, checkHostKey}) async =>
              session,
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    double textScale = 1,
    Size size = const Size(1200, 1600),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: const VerqisApp(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    required Map<String, Object?> json,
  }) async {
    await pumpApp(tester);
    await container
        .read(serversControllerProvider.notifier)
        .add(decodeServer(id: 'x', json: json));
    container
        .read(routerProvider)
        .go(_routeOf(container, AppRoutes.protocolXray, VpnProtocol.xray));
    await tester.pumpAndSettle();
  }

  Future<void> openSets(WidgetTester tester) async {
    final sets = find.text('Setting sets');
    await tester.ensureVisible(sets);
    await tester.tap(sets);
    await tester.pumpAndSettle();
  }

  /// Tiles or rows: the form picks by the number of options.
  final choices = find.byWidgetPredicate(
    (widget) =>
        widget is AppChoiceList<String> || widget is AppChoiceTiles<String>,
  );

  Finder choice(String title) =>
      find.descendant(of: choices, matching: find.text(title));

  bool chosen(WidgetTester tester, String title) {
    final (options, value) = switch (tester.widget(
      find.ancestor(of: choice(title), matching: choices).first,
    )) {
      AppChoiceList<String>(:final choices, :final value) => (choices, value),
      AppChoiceTiles<String>(:final choices, :final value) => (choices, value),
      final other => fail('not a choice: $other'),
    };
    return options.any(
      (option) => option.title == title && option.value == value,
    );
  }

  Finder apply() => find.widgetWithText(AppHoldButton, 'Apply on the server');

  VoidCallback? applies(WidgetTester tester) =>
      tester.widget<AppHoldButton>(apply()).onConfirmed;

  group('the sections', () {
    testWidgets('open on security and transport, closed on advanced', (
      tester,
    ) async {
      await open(tester, json: xrayIssuedServerJson());

      expect(find.text('Security'), findsOneWidget);
      expect(find.text('Transport'), findsWidgets);
      expect(find.text('Advanced'), findsOneWidget);
      // Closed, so its own fields are not on screen.
      expect(find.text('Padding'), findsNothing);
    });

    testWidgets('advanced says whether anything under it was touched', (
      tester,
    ) async {
      await open(tester, json: xrayIssuedServerJson());

      expect(find.text('Defaults'), findsOneWidget);
      expect(find.text('Changed'), findsNothing);
    });

    testWidgets('advanced says «changed» once one of its keys is set', (
      tester,
    ) async {
      await open(tester, json: _withXhttpPadding());

      expect(find.text('Changed'), findsOneWidget);
      expect(find.text('Defaults'), findsNothing);
    });

    testWidgets('the transport section shows what is selected', (tester) async {
      await open(tester, json: xrayIssuedServerJson());

      expect(find.text('raw'), findsWidgets);
      expect(find.text('xhttp'), findsWidgets);
      expect(find.text('mkcp'), findsWidgets);
    });
  });

  group('choosing a transport', () {
    testWidgets('shows the fields of that transport and no others', (
      tester,
    ) async {
      await open(tester, json: _selfHostedXray());

      // raw to begin with: no XHTTP mode, no mKCP buffers.
      expect(find.text('Mode'), findsNothing);
      expect(find.text('cwnd multiplier'), findsNothing);

      await tester.tap(choice('xhttp'));
      await tester.pumpAndSettle();

      expect(find.text('Mode'), findsOneWidget);
      expect(find.text('Uplink method'), findsOneWidget);
      expect(find.text('cwnd multiplier'), findsNothing);

      await tester.tap(choice('mkcp'));
      await tester.pumpAndSettle();

      expect(find.text('Mode'), findsNothing);
      expect(find.text('cwnd multiplier'), findsOneWidget);
    });

    testWidgets('mkcp with reality says what will happen', (tester) async {
      await open(tester, json: _selfHostedXray());

      await tester.tap(choice('mkcp'));
      await tester.pumpAndSettle();

      expect(find.textContaining('mKCP runs over UDP'), findsOneWidget);
    });
  });

  group('the masking site', () {
    testWidgets('says nothing while the SNI answers for it', (tester) async {
      await open(tester, json: _selfHostedXray());

      expect(find.textContaining('masking site and the SNI'), findsNothing);
    });

    testWidgets('says so once the SNI names somewhere else', (tester) async {
      await open(tester, json: _withPartedSni());

      expect(find.textContaining('masking site and the SNI'), findsOneWidget);
    });
  });

  group('the post-quantum options', () {
    testWidgets('ML-DSA-65 is offered under reality and not under tls', (
      tester,
    ) async {
      await open(tester, json: _selfHostedXray());

      expect(find.text('ML-DSA-65 signature'), findsOneWidget);

      await tester.tap(choice('tls'));
      await tester.pumpAndSettle();

      expect(find.text('ML-DSA-65 signature'), findsNothing);
      expect(find.text('VLESS Encryption'), findsOneWidget);
    });

    testWidgets('VLESS Encryption warns about the accesses it breaks', (
      tester,
    ) async {
      await open(tester, json: _selfHostedXray());

      expect(find.textContaining('stop connecting'), findsNothing);

      final toggle = find.widgetWithText(AppSwitchTile, 'VLESS Encryption');
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(find.textContaining('stop connecting'), findsOneWidget);
    });
  });

  group('the TLS fingerprint', () {
    testWidgets('offers only the profiles that keep up with uTLS', (
      tester,
    ) async {
      await open(tester, json: _selfHostedXray());

      for (final moving in const ['chrome', 'firefox', 'safari']) {
        expect(choice(moving), findsOneWidget);
      }
      for (final aged in const ['edge', 'ios', 'android', 'random']) {
        expect(choice(aged), findsNothing);
      }
    });

    testWidgets('keeps the one the config already carries', (tester) async {
      await open(tester, json: _withFingerprint('edge'));

      final tile = choice('edge');
      expect(tile, findsOneWidget);
      expect(chosen(tester, 'edge'), isTrue);
      expect(chosen(tester, 'chrome'), isFalse);
    });

    String? stored() {
      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .last;
      final config =
          server.containers.single.protocolConfig as XrayProtocolConfig;
      return xrayFingerprintOf(config.clientConfig!.nativeConfig);
    }

    Future<void> choose(WidgetTester tester, String fingerprint) async {
      final tile = choice(fingerprint);
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    testWidgets('an access issued without SSH changes it on this device', (
      tester,
    ) async {
      await open(tester, json: xrayIssuedServerJson());

      await choose(tester, 'firefox');

      expect(stored(), 'firefox');
      expect(chosen(tester, 'firefox'), isTrue);
      expect(find.textContaining('the server does not read it'), findsOne);
    });

    testWidgets('an imported config changes it too', (tester) async {
      await open(tester, json: xrayImportedServerJson());

      await choose(tester, 'safari');

      expect(stored(), 'safari');
    });

    testWidgets('on a server of ours it is not one more change to apply', (
      tester,
    ) async {
      await open(tester, json: _selfHostedXray());

      await choose(tester, 'firefox');

      expect(stored(), 'firefox');
      expect(applies(tester), isNull);
    });
  });

  group('the flow', () {
    testWidgets('«no flow» stays chosen once picked', (tester) async {
      await open(tester, json: _selfHostedXray());

      final none = choice('—');
      await tester.ensureVisible(none);
      await tester.tap(none);
      await tester.pumpAndSettle();

      expect(chosen(tester, '—'), isTrue);
      expect(chosen(tester, 'xtls-rprx-vision'), isFalse);
    });

    testWidgets('an empty flow from the original reads as no flow', (
      tester,
    ) async {
      await open(tester, json: _withFlow(''));

      expect(chosen(tester, '—'), isTrue);
    });
  });

  group('the JSON', () {
    /// Written on another isolate, which a fake clock never lets arrive.
    Future<void> showJson(WidgetTester tester) async {
      final button = find.text('Show JSON');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      for (
        var attempt = 0;
        attempt < 200 && find.textContaining('"outbounds"').evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    testWidgets('shows the document the tunnel is handed', (tester) async {
      await open(tester, json: xrayIssuedServerJson());

      await showJson(tester);

      expect(find.text('Client config'), findsOneWidget);
      expect(find.textContaining('"outbounds"'), findsOneWidget);
      expect(find.textContaining('vpn.example.org'), findsNothing);
    });

    testWidgets('hides the access identifier', (tester) async {
      await open(tester, json: xrayIssuedServerJson());

      await showJson(tester);

      expect(find.textContaining('"id": "<redacted>"'), findsOneWidget);
      expect(
        find.textContaining('4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31'),
        findsNothing,
      );
    });
  });

  group('an imported config', () {
    testWidgets('is shown but not edited', (tester) async {
      await open(tester, json: xrayImportedServerJson());

      expect(find.textContaining('came from a link or a file'), findsOneWidget);
      expect(find.text('Show JSON'), findsOneWidget);
      expect(find.text('Apply on the server'), findsNothing);

      final field = tester.widget<AppTextField>(
        find.byType(AppTextField).first,
      );
      expect(field.enabled, isFalse);
    });
  });

  group('an access issued without SSH', () {
    testWidgets('is shown but not edited', (tester) async {
      await open(tester, json: xrayIssuedServerJson());

      expect(find.textContaining('came from a link or a file'), findsOneWidget);
      expect(find.text('Show JSON'), findsOneWidget);
      expect(find.text('Apply on the server'), findsNothing);

      final field = tester.widget<AppTextField>(
        find.byType(AppTextField).first,
      );
      expect(field.enabled, isFalse);
    });
  });

  group('a 200% system font', () {
    testWidgets('does not overflow the sections', (tester) async {
      await pumpApp(tester, textScale: 2, size: const Size(360, 1600));
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'x', json: _selfHostedXray()));
      container
          .read(routerProvider)
          .go(_routeOf(container, AppRoutes.protocolXray, VpnProtocol.xray));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Advanced'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('setting sets', () {
    testWidgets('the form saved as a set fills it back at once, with undo', (
      tester,
    ) async {
      await open(tester, json: _selfHostedXray());
      await tester.tap(choice('xhttp'));
      await tester.pumpAndSettle();

      await openSets(tester);
      await tester.tap(find.text('Save the form as a set'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();
      expect(find.text('XHTTP Reality'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.ensureVisible(choice('mkcp'));
      await tester.pumpAndSettle();
      await tester.tap(choice('mkcp'));
      await tester.pumpAndSettle();
      expect(find.text('Mode'), findsNothing);

      await openSets(tester);
      await tester.tap(find.text('XHTTP Reality'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AppDialog), findsNothing);
      expect(find.text('The set filled the form'), findsOneWidget);
      expect(find.textContaining('Fields the set changes: 1'), findsOneWidget);
      expect(find.text('Mode'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Mode'), findsNothing);
    });

    testWidgets('a set the form already matches only says so', (tester) async {
      await open(tester, json: _selfHostedXray());
      await tester.tap(choice('xhttp'));
      await tester.pumpAndSettle();
      await openSets(tester);
      await tester.tap(find.text('Save the form as a set'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('XHTTP Reality'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('The set matches the form; there is nothing to change'),
        findsOneWidget,
      );
      expect(find.byType(AppDialog), findsNothing);
    });

    testWidgets('a deleted set goes at once and comes back with undo', (
      tester,
    ) async {
      await open(tester, json: _selfHostedXray());
      await openSets(tester);
      await tester.tap(find.text('Save the form as a set'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      List<Object> kept() =>
          container.read(savedXraySetsControllerProvider).value?.sets ?? [];
      expect(kept(), isEmpty);
      expect(find.text('The set is deleted'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(kept(), hasLength(1));
    });

    testWidgets('are not offered where the form cannot be applied', (
      tester,
    ) async {
      await open(tester, json: xrayIssuedServerJson());

      expect(find.text('Setting sets'), findsNothing);
    });
  });

  group("the owner's site", () {
    final own = find.widgetWithText(AppChoiceTiles<bool>, 'Own site');
    final domain = find.widgetWithText(AppTextField, 'Domain');

    Future<void> chooseOwn(WidgetTester tester) async {
      await tester.ensureVisible(own);
      await tester.tap(
        find.descendant(of: own, matching: find.text('Own site')),
      );
      await tester.pumpAndSettle();
    }

    Future<void> typeDomain(WidgetTester tester, String name) async {
      await tester.enterText(
        find.descendant(of: domain, matching: find.byType(EditableText)),
        name,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('takes the place of the borrowed one, and waits for a domain', (
      tester,
    ) async {
      await open(tester, json: _selfHostedXray());
      expect(
        find.widgetWithText(AppTextField, 'Masquerade site'),
        findsOneWidget,
      );

      await chooseOwn(tester);
      expect(
        find.widgetWithText(AppTextField, 'Masquerade site'),
        findsNothing,
      );
      expect(find.text('Empty, answers 404'), findsOneWidget);
      expect(applies(tester), isNull);

      await typeDomain(tester, '203.0.113.7');
      expect(find.textContaining('A domain name is needed'), findsOneWidget);
      expect(applies(tester), isNull);

      await typeDomain(tester, 'site.example.org');
      expect(find.textContaining('A domain name is needed'), findsNothing);
      expect(applies(tester), isNotNull);
    });

    testWidgets('is refused on another port, which it says', (tester) async {
      final json = _selfHostedXray();
      final container =
          (json['containers']! as List).first as Map<String, Object?>;
      (container['xray']! as Map<String, Object?>)['port'] = '8443';
      await open(tester, json: json);

      await chooseOwn(tester);
      await typeDomain(tester, 'site.example.org');

      expect(find.textContaining('only with XRay on port 443'), findsOneWidget);
      expect(applies(tester), isNull);
    });

    testWidgets('takes its page at once and gives it back', (tester) async {
      session.answerEach('own_site_files', [
        'own_site_pages=up\nown_site_files=2\nown_site_bytes=2048\n',
        'own_site_files=0\nown_site_bytes=0\n',
      ]);
      files.pickedFiles = [
        (name: 'index.html', bytes: Uint8List.fromList([1])),
        (name: 'a.css', bytes: Uint8List.fromList([1])),
      ];
      await open(tester, json: _selfHostedXray());
      await chooseOwn(tester);

      final page = find.widgetWithText(AppListTile, 'Site page');
      await tester.ensureVisible(page);
      await tester.tap(page);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 files, 2'), findsOneWidget);

      await tester.tap(
        find.descendant(of: page, matching: find.byType(AppGlyphButton)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Empty, answers 404'), findsOneWidget);
    });

    testWidgets('is not offered where the form cannot be applied', (
      tester,
    ) async {
      await open(tester, json: xrayIssuedServerJson());

      expect(own, findsNothing);
    });
  });

  group('applying', () {
    testWidgets('is offered only once something changed', (tester) async {
      await open(tester, json: _selfHostedXray());

      expect(applies(tester), isNull);

      await tester.tap(choice('xhttp'));
      await tester.pumpAndSettle();

      expect(applies(tester), isNotNull);
    });

    testWidgets('picking what the server already does is no change', (
      tester,
    ) async {
      await open(tester, json: _withTransport('xhttp'));

      final already = choice(XrayDefaults.xhttpMode);
      await tester.ensureVisible(already);
      await tester.tap(already);
      await tester.pumpAndSettle();

      expect(applies(tester), isNull);

      final other = choice('Packet-up');
      await tester.ensureVisible(other);
      await tester.tap(other);
      await tester.pumpAndSettle();

      expect(applies(tester), isNotNull);
    });

    testWidgets('is not offered while REALITY would be greeted by an address', (
      tester,
    ) async {
      await open(tester, json: _selfHostedXray());

      final sni = find.widgetWithText(AppTextField, 'Server name (SNI)');
      await tester.ensureVisible(sni);
      await tester.enterText(
        find.descendant(of: sni, matching: find.byType(EditableText)),
        '203.0.113.7',
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('REALITY needs a domain name here'),
        findsOneWidget,
      );
      expect(applies(tester), isNull);
    });

    testWidgets('says that the port cannot change here', (tester) async {
      await open(tester, json: _selfHostedXray());

      expect(
        find.textContaining('The port is fixed when the container is created'),
        findsOneWidget,
      );
    });
  });
}

/// With the credentials that make the container ours to reconfigure.
Map<String, Object?> _selfHostedXray() => xrayIssuedServerJson()
  ..['userName'] = 'root'
  ..['password'] = 'secret';

/// A handshake that answers to one name and hands over to another site.
Map<String, Object?> _withPartedSni() {
  final json = _selfHostedXray();
  final container = (json['containers']! as List).first as Map<String, Object?>;
  (container['xray']! as Map<String, Object?>)['xray_sni'] =
      'www.microsoft.com';
  return json;
}

Map<String, Object?> _withTransport(String value) {
  final json = _selfHostedXray();
  final container = (json['containers']! as List).first as Map<String, Object?>;
  (container['xray']! as Map<String, Object?>)['xray_transport'] = value;
  return json;
}

Map<String, Object?> _withFlow(String value) {
  final json = _selfHostedXray();
  final container = (json['containers']! as List).first as Map<String, Object?>;
  (container['xray']! as Map<String, Object?>)['xray_flow'] = value;
  return json;
}

/// A container carrying a fingerprint the form no longer offers.
/// The document carries it as well: that is what the screen reads.
Map<String, Object?> _withFingerprint(String value) {
  final document = xrayDocument();
  final outbound = (document['outbounds']! as List).first as Map;
  ((outbound['streamSettings']! as Map)['realitySettings']!
          as Map)['fingerprint'] =
      value;
  final json = xrayIssuedServerJson(document: document)
    ..['userName'] = 'root'
    ..['password'] = 'secret';
  final container = (json['containers']! as List).first as Map<String, Object?>;
  (container['xray']! as Map<String, Object?>)['xray_fingerprint'] = value;
  return json;
}

/// A container whose «Advanced» section is no longer at its defaults.
Map<String, Object?> _withXhttpPadding() {
  final json = xrayIssuedServerJson();
  final container = (json['containers']! as List).first as Map<String, Object?>;
  (container['xray']! as Map<String, Object?>)['xpadding_key'] = 'mine';
  return json;
}
