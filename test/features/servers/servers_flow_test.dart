import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:ui' show Tristate;

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/share/share_export.dart';
import 'package:verqis_client/data/platform/link_opener.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/data/ssh/private_key.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/local_copies.dart';
import 'package:verqis_client/data/net/https_fetch.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/subscription/device_identity.dart';
import 'package:verqis_client/data/subscription/provider_rules_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/domain/server/subscription_view.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/traffic/managed_rules.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';
import 'package:verqis_client/data/icons/icon_picture.dart';
import 'package:verqis_client/features/icons/icon_images_providers.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/servers/server_details_screen.dart';
import 'package:verqis_client/features/servers/servers_screen.dart';
import 'package:verqis_client/features/servers/provider_rules_providers.dart';
import 'package:verqis_client/features/servers/subscription_providers.dart';
import 'package:verqis_client/features/servers/skipped_nodes.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/features/servers/catalog_drag_list.dart';
import 'package:verqis_client/features/servers/servers_list.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_drag.dart';
import 'package:verqis_client/shared/widgets/app_selection_bar.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/domain/settings/server_list_look.dart';
import 'package:verqis_client/features/servers/active_server_card.dart';
import 'package:verqis_client/features/servers/protocol_chip.dart';
import 'package:verqis_client/shared/widgets/app_progress.dart';
import 'package:verqis_client/features/servers/group_list_rows.dart';
import 'package:verqis_client/features/servers/server_list_look_providers.dart';
import 'package:verqis_client/shared/widgets/app_hold_fan.dart';
import 'package:verqis_client/features/servers/server_list_row.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/chosen_row.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/ssh/closed_key_fixture.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';
import '../wait_for.dart';

void main() {
  late FakeTunnelChannel channel;
  late List<ProbeTarget> probed;

  /// By host, the rest stay silent.
  late Map<String, Duration> pings;

  /// Holds every probe until completed, null answers at once.
  Completer<void>? probeGate;
  late InMemorySecureStore store;
  late InMemorySecureStore copies;
  late FakeSshSession session;
  late FakeFileExchange files;
  late String subscriptionBody;
  late Map<String, String> announced;
  late List<Uri> opened;
  late bool countsDevices;
  late ProviderContainer container;
  AppFailure? connectFailure;

  setUp(() async {
    // A cached read of the country tables belongs to the test that made it.
    rootBundle.clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    copies = InMemorySecureStore();
    session = FakeSshSession();
    files = FakeFileExchange();
    subscriptionBody =
        'trojan://a@nl.example.org:443?security=tls#A\n'
        'trojan://b@nl.example.org:443?security=tls#B';
    announced = const {};
    opened = [];
    probed = [];
    pings = const {};
    probeGate = null;
    countsDevices = false;
    connectFailure = null;
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        fileExchangeProvider.overrideWithValue(files),
        subscriptionFetchProvider.overrideWithValue(
          (url, device, {required limit, hostHeaders = const {}}) async =>
              countsDevices && device.isEmpty
              ? (
                  body: null,
                  headers: const <String, String>{},
                  failure: HttpsFetchFailure.refused,
                )
              : (
                  body: subscriptionBody,
                  headers: {
                    'profile-title': 'Provider',
                    'support-url': 'https://t.me/provider',
                    ...announced,
                  },
                  failure: null,
                ),
        ),
        deviceIdentityProvider.overrideWith(
          (ref) async => Result.success(
            DeviceIdentity(secret: List<int>.filled(32, 7), system: 'Android'),
          ),
        ),
        linkOpenerProvider.overrideWithValue((url) async {
          opened.add(url);
          return true;
        }),
        ...TestStores(servers: store, localCopies: copies).overrides,
        probeRunnerProvider.overrideWithValue((target, {until}) async {
          probed.add(target);
          await probeGate?.future;
          return switch (target) {
            HandshakeTarget(:final host) when pings.containsKey(host) =>
              ProbeAnswered(pings[host]!),
            _ => const ProbeSilence(),
          };
        }),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          checkHostKey,
        }) async {
          final failure = connectFailure;
          if (failure != null) throw failure;
          return session;
        }),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String location) async {
    container.read(routerProvider).go(location);
    await tester.pumpAndSettle();
  }

  /// Real event-loop turns, and long enough for the closing toast's timer to end.
  Future<void> settle(WidgetTester tester, {int frames = 120}) async {
    for (var frame = 0; frame < frames; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    await tester.pump();
  }

  /// The red, green and blue of a pixel of the active server's picture icon.
  Future<List<int>> storedIconColour(
    WidgetTester tester, {
    required int x,
    required int y,
  }) async {
    final icon = container.read(activeServerProvider)?.icon;
    final png = container
        .read(iconImagesControllerProvider)
        .value?[(icon! as PictureIcon).digest];
    final pixels = (await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(png!);
      return (await codec.getNextFrame()).image.toByteData();
    }))!;
    final offset = (y * iconPictureSide + x) * 4;
    return [
      for (var channel = 0; channel < 3; channel++)
        pixels.getUint8(offset + channel),
    ];
  }

  Future<void> seedKeyedServer() async {
    final decoded = decodeServer(
      id: 'a',
      json: amneziaServerJson(name: 'First'),
    );
    await container
        .read(serversControllerProvider.notifier)
        .add(
          Server(
            id: decoded.id,
            name: decoded.name,
            hostName: decoded.hostName,
            containers: decoded.containers,
            defaultContainerName: decoded.defaultContainerName,
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: 'secret',
            ),
            accessKey: _accessKey,
          ),
        );
  }

  String link({String name = 'Test server'}) => exportServerLink(
    decodeServer(
      id: 'ignored',
      json: amneziaServerJson(name: name),
    ),
  );

  group('import', () {
    testWidgets('a pasted link is previewed and then stored', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.importTextKey);

      await tester.enterText(find.byType(AppTextField).first, link());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Test server'), findsWidgets);
      expect(find.text('203.0.113.10'), findsOneWidget);
      expect(find.text('AmneziaWG'), findsOneWidget);
      expect(container.read(activeServerProvider), isNull);

      await tester.tap(find.widgetWithText(AppButton, 'Add server'));
      await tester.pumpAndSettle();

      expect(container.read(activeServerProvider)!.name, 'Test server');
      expect(store.saves, 1);
    });

    testWidgets('a broken link is explained under the field', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.importTextKey);

      await tester.enterText(find.byType(AppTextField).first, 'vpn://ZZZZ');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('The configuration could not be read.'), findsOneWidget);
      expect(container.read(activeServerProvider), isNull);
    });

    testWidgets('a full access with a closed key is stored open', (
      tester,
    ) async {
      final shared = decodeServer(id: 'ignored', json: amneziaAdminServerJson())
          .copyWith(
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: closedKey,
            ),
          );
      await pumpApp(tester);
      await go(tester, AppRoutes.importTextKey);

      await tester.enterText(
        find.byType(AppTextField).first,
        amneziaPayload(shared, includeCredentials: true).text,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      final add = find.widgetWithText(AppButton, 'Add server');
      final passphrase = find.widgetWithText(AppTextField, 'Passphrase');
      expect(tester.widget<AppButton>(add).onPressed, isNull);

      await tester.enterText(passphrase, 'not it');
      await tester.pumpAndSettle();
      await tester.tap(add);
      await settle(tester);

      expect(
        find.text(
          'The private key could not be read. Check the key and the passphrase.',
        ),
        findsOneWidget,
      );
      expect(container.read(activeServerProvider), isNull);

      await tester.enterText(passphrase, closedKeyPassphrase);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await waitFor(tester, () => container.read(activeServerProvider) != null);
      await tester.pumpAndSettle();

      final stored = container.read(activeServerProvider)?.credentials;
      expect(isPrivateKey(stored?.secretData ?? ''), isTrue);
      expect(isEncryptedPrivateKey(stored?.secretData ?? ''), isFalse);
    });

    testWidgets('an openvpn config is previewed with a warning', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.importTextKey);

      await tester.enterText(
        find.byType(AppTextField).first,
        encodeVpnLink(utf8.encode(jsonEncode(openVpnServerJson()))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('This configuration contains OpenVPN'), findsOneWidget);
      expect(find.textContaining('up /tmp/pwn.sh'), findsOneWidget);
    });
  });

  group('the server list', () {
    testWidgets('shows what storage holds and marks the active one', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'First'),
            ),
          );
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'b',
              json: amneziaServerJson(name: 'Second'),
            ),
          );
      await go(tester, AppRoutes.servers);

      expect(find.text('First'), findsWidgets);
      expect(find.text('Second'), findsWidgets);
      expect(container.read(activeServerProvider)!.name, 'Second');

      Tristate selection(String name) => tester
          .getSemantics(
            find.descendant(
              of: find.byType(ServerListRow),
              matching: find.text(name),
            ),
          )
          .getSemanticsData()
          .flagsCollection
          .isSelected;
      expect(selection('Second'), Tristate.isTrue);
      expect(selection('First'), Tristate.isFalse);
      handle.dispose();
    });

    testWidgets('tapping another server makes it the active one', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'First'),
            ),
          );
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'b',
              json: amneziaServerJson(name: 'Second'),
            ),
          );
      await go(tester, AppRoutes.servers);

      await tester.tap(find.text('First').first);
      await tester.pumpAndSettle();

      expect(container.read(activeServerProvider)!.id, 'a');
    });

    testWidgets('the settings button stays inside its row', (tester) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'First'),
            ),
          );
      await go(tester, AppRoutes.servers);

      final row = tester.getRect(find.widgetWithText(ServerListRow, 'First'));
      final button = tester.getRect(
        find.descendant(
          of: find.widgetWithText(ServerListRow, 'First'),
          matching: find.byTooltip('Server settings'),
        ),
      );
      expect(button.right, lessThanOrEqualTo(row.right));
      expect(button.left, greaterThanOrEqualTo(row.left));
    });

    testWidgets('a machine added with no protocol opens its settings', (
      tester,
    ) async {
      await pumpApp(tester);
      await container.read(serversControllerProvider.notifier).add(_bareServer);
      await go(tester, AppRoutes.servers);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ServerListRow, 'Bare'),
          matching: find.byTooltip('Server settings'),
        ),
      );
      await settle(tester);

      expect(find.byType(ServerDetailsScreen), findsOneWidget);
      expect(find.text('Add a protocol'), findsOneWidget);
    });

    testWidgets(
      'the menu of a machine with no protocol leads to its settings',
      (tester) async {
        await pumpApp(tester);
        await container
            .read(serversControllerProvider.notifier)
            .add(_bareServer);
        await go(tester, AppRoutes.servers);

        await tester.longPress(find.text('Bare'));
        await tester.pumpAndSettle();
        expect(find.text('Measure'), findsNothing);
        await tester.tap(find.text('Server settings'));
        await settle(tester);

        expect(find.byType(ServerDetailsScreen), findsOneWidget);
      },
    );

    testWidgets('an empty store offers the import screen', (tester) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.servers);

      expect(find.text('No servers yet'), findsOneWidget);
    });

    testWidgets('an unreadable store is explained and keeps the app alive', (
      tester,
    ) async {
      store.loadFailure = const StorageFailure(StorageFailureReason.unreadable);
      await pumpApp(tester);
      await go(tester, AppRoutes.servers);

      expect(find.text('Saved servers cannot be read'), findsOneWidget);
      expect(container.read(activeServerProvider), isNull);
      expect(
        find.widgetWithText(AppButton, 'Reset'),
        findsNothing,
        reason: 'a keychain that may answer later is not worth a reset',
      );
    });

    testWidgets('a store whose key is gone offers the reset', (tester) async {
      store.loadFailure = const StorageFailure(StorageFailureReason.lost);
      await pumpApp(tester);
      await go(tester, AppRoutes.servers);

      expect(find.text('Saved servers are lost'), findsOneWidget);

      await tester.tap(find.widgetWithText(AppButton, 'Reset'));
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(AppHoldButton, 'Reset and delete all data'),
        findsOneWidget,
        reason: 'what cannot be taken back is held, not asked',
      );
      expect(find.byType(AppDialog), findsNothing);
    });

    testWidgets('a server no probe can ask about says it is not checked', (
      tester,
    ) async {
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      // Active but with no tunnel up, the row shows its liveness like any other.
      await servers.add(
        decodeServer(
          id: 'x',
          json: xrayIssuedServerJson(document: {'outbounds': <Object?>[]}),
        ),
      );
      await go(tester, AppRoutes.servers);
      await tester.tap(find.byTooltip('Check servers'));
      await tester.pumpAndSettle();
      // Written beside the bars, on the name's baseline.
      expect(
        find.textContaining('Not checked', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('No answer', findRichText: true),
        findsNothing,
      );
    });

    testWidgets('a measurement under way stops at a press of its button', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      await go(tester, AppRoutes.servers);
      final gate = probeGate = Completer<void>();

      await tester.tap(find.byTooltip('Check servers'));
      await tester.pump();
      await tester.tap(find.byTooltip('Stop measuring'));
      await tester.pump();

      expect(container.read(serverLivenessControllerProvider).running, isFalse);
      expect(find.byTooltip('Check servers'), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(
        container.read(serverLivenessControllerProvider).ofServer('a'),
        isNull,
        reason: 'an answer after the stop is not heard',
      );
    });

    testWidgets('a server measured from its menu is measured alone', (
      tester,
    ) async {
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      await servers.add(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'First'),
        ),
      );
      await servers.add(
        decodeServer(
          id: 'b',
          json: amneziaServerJson(name: 'Second', host: '203.0.113.11'),
        ),
      );
      await go(tester, AppRoutes.servers);
      probed.clear();

      await tester.longPress(find.text('Second'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Measure'));
      await tester.pumpAndSettle();

      expect(
        [
          for (final target in probed)
            if (target case HandshakeTarget(:final host)) host,
        ],
        ['203.0.113.11'],
      );
    });

    testWidgets('a measurement asked for through the tunnel is refused aloud', (
      tester,
    ) async {
      const refusal = 'Measured only while the tunnel is off';
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      channel.emitStatus(ConnectionStatus.connected);
      await go(tester, AppRoutes.servers);

      expect(find.textContaining(refusal), findsNothing);

      await tester.tap(find.byTooltip('Check servers'));
      await tester.pump();

      expect(find.textContaining(refusal), findsOneWidget);
      expect(
        container.read(serverLivenessControllerProvider).checkedAt,
        isNull,
      );

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets('the settings of another server open under a live tunnel', (
      tester,
    ) async {
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      await servers.add(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'First'),
        ),
      );
      await servers.add(
        decodeServer(
          id: 'b',
          json: amneziaServerJson(name: 'Second'),
        ),
      );
      await servers.activate('a');
      channel.emitStatus(ConnectionStatus.connected);
      await go(tester, AppRoutes.servers);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ServerListRow, 'Second'),
          matching: find.byTooltip('Server settings'),
        ),
      );
      await tester.pumpAndSettle();

      // The fake never completes a handshake, so the guard takes it down.
      expect(find.text('Second'), findsWidgets);
      expect(find.textContaining('Switch to'), findsNothing);
      expect(container.read(activeServerProvider)!.id, 'a');

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });
  });

  group('beside the list', () {
    Future<void> openSettingsOf(WidgetTester tester, String name) async {
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ServerListRow, name),
          matching: find.byTooltip('Server settings'),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('the next server replaces the one opened beside the list', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(2560, 1440));
      final servers = container.read(serversControllerProvider.notifier);
      await servers.add(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'First'),
        ),
      );
      await servers.add(
        decodeServer(
          id: 'b',
          json: amneziaServerJson(name: 'Second'),
        ),
      );
      await go(tester, AppRoutes.servers);
      expect(find.text('No server selected'), findsOneWidget);

      await openSettingsOf(tester, 'First');
      await openSettingsOf(tester, 'Second');

      expect(find.byType(ServerDetailsScreen), findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);

      container.read(routerProvider).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ServerDetailsScreen), findsNothing);
      expect(find.text('No server selected'), findsOneWidget);
    });
  });

  group('searching the list', () {
    Future<void> addServers(int count) async {
      final servers = container.read(serversControllerProvider.notifier);
      for (var index = 0; index < count; index++) {
        await servers.add(
          decodeServer(
            id: '$index',
            json: amneziaServerJson(name: 'Server $index'),
          ),
        );
      }
    }

    testWidgets('a short list is offered without a search field', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(ServersScreen.searchFrom - 1);
      await go(tester, AppRoutes.servers);

      expect(find.byType(AppTextField), findsNothing);
    });

    testWidgets('a long list is filtered by name and says when nothing fits', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(ServersScreen.searchFrom);
      await go(tester, AppRoutes.servers);

      expect(find.widgetWithText(ServerListRow, 'Server 3'), findsOneWidget);

      await tester.enterText(find.byType(AppTextField).first, 'Server 1');
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ServerListRow, 'Server 1'), findsOneWidget);
      expect(find.widgetWithText(ServerListRow, 'Server 3'), findsNothing);

      await tester.enterText(find.byType(AppTextField).first, 'Reykjavik');
      await tester.pumpAndSettle();

      expect(find.text('Nothing found'), findsOneWidget);
    });

    testWidgets('a search measures only the servers it found', (tester) async {
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      for (var index = 0; index < ServersScreen.searchFrom; index++) {
        await servers.add(
          decodeServer(
            id: '$index',
            json: amneziaServerJson(
              name: 'Server $index',
              host: '203.0.113.${10 + index}',
            ),
          ),
        );
      }
      await go(tester, AppRoutes.servers);
      await tester.enterText(find.byType(AppTextField).first, 'Server 3');
      await tester.pumpAndSettle();
      probed.clear();

      await tester.tap(find.byTooltip('Check servers'));
      await tester.pumpAndSettle();

      expect(
        [
          for (final target in probed)
            if (target case HandshakeTarget(:final host)) host,
        ],
        ['203.0.113.13'],
      );
    });

    testWidgets('a row dragged by its grip changes the stored order', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(3);
      await go(tester, AppRoutes.servers);

      final grip = find.descendant(
        of: find.byType(CatalogDragList),
        matching: find.byIcon(AppIcons.dragHandle),
      );
      expect(grip, findsNWidgets(3), reason: 'no mode to enter first');
      store.saves = 0;

      // Into the lower half of the next row: its upper half is the old place.
      final row = tester.getSize(find.byType(ServerListRow).first).height;
      await tester.drag(grip.first, Offset(0, row * 1.25));
      await tester.pumpAndSettle();

      expect(
        container
            .read(serversControllerProvider)
            .value!
            .servers
            .map((server) => server.name),
        ['Server 1', 'Server 0', 'Server 2'],
      );
      expect(store.saves, 1);
    });

    testWidgets('the rows part where a dragged server would land', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(3);
      await go(tester, AppRoutes.servers);

      final grip = find.descendant(
        of: find.byType(CatalogDragList),
        matching: find.byIcon(AppIcons.dragHandle),
      );
      Rect rowOf(String name) =>
          tester.getRect(find.widgetWithText(ServerListRow, name));
      final first = rowOf('Server 0');
      final third = rowOf('Server 2');

      final finger = await tester.startGesture(tester.getCenter(grip.first));
      await finger.moveBy(const Offset(0, 20));
      await finger.moveTo(
        Offset(rowOf('Server 1').center.dx, rowOf('Server 1').bottom - 4),
      );
      await tester.pumpAndSettle();

      // Its own place closes up and the gap opens under Server 1.
      expect(rowOf('Server 1').top, first.top);
      expect(rowOf('Server 2').top, third.top);

      await finger.up();
      await tester.pumpAndSettle();

      expect(
        container
            .read(serversControllerProvider)
            .value!
            .servers
            .map((server) => server.name),
        ['Server 1', 'Server 0', 'Server 2'],
      );
    });

    testWidgets('the menu moves a row a step for whoever cannot drag', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(3);
      await go(tester, AppRoutes.servers);

      await tester.longPress(find.text('Server 0'));
      await tester.pumpAndSettle();
      expect(find.text('Move up'), findsNothing, reason: 'already first');
      await tester.tap(find.text('Move down'));
      await tester.pumpAndSettle();

      expect(
        container
            .read(serversControllerProvider)
            .value!
            .servers
            .map((server) => server.name),
        ['Server 1', 'Server 0', 'Server 2'],
      );
    });

    testWidgets('sorting by ping shows the fastest first and stores nothing', (
      tester,
    ) async {
      pings = const {
        '203.0.113.2': Duration(milliseconds: 90),
        '203.0.113.3': Duration(milliseconds: 20),
      };
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      for (final index in [1, 2, 3]) {
        await servers.add(
          decodeServer(
            id: '$index',
            json: amneziaServerJson(
              name: 'Server $index',
              host: '203.0.113.$index',
            ),
          ),
        );
      }
      await go(tester, AppRoutes.servers);
      List<String> shown() => [
        for (final row in tester.widgetList<ServerListRow>(
          find.byType(ServerListRow),
        ))
          row.server.name,
      ];
      expect(shown(), ['Server 1', 'Server 2', 'Server 3']);

      await container
          .read(serverListLookControllerProvider.notifier)
          .setByPing(true);
      await tester.pumpAndSettle();

      expect(shown(), ['Server 3', 'Server 2', 'Server 1']);
      expect(find.byIcon(AppIcons.dragHandle), findsNothing);
      expect(
        container
            .read(serversControllerProvider)
            .value!
            .servers
            .map((server) => server.name),
        ['Server 1', 'Server 2', 'Server 3'],
      );
      await settle(tester);
    });

    testWidgets('a search has no grips: a found subset has no order', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(ServersScreen.searchFrom);
      await go(tester, AppRoutes.servers);

      await tester.enterText(find.byType(AppTextField).first, 'Server 1');
      await tester.pumpAndSettle();

      expect(find.byIcon(AppIcons.dragHandle), findsNothing);
    });

    testWidgets('the server in use is marked by a bar, not a fill', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServers(2);
      await container.read(serversControllerProvider.notifier).activate('1');
      await go(tester, AppRoutes.servers);

      Iterable<Color?> fillsOf(String name) => tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.widgetWithText(ServerListRow, name),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => (box.decoration as BoxDecoration).color);

      Finder barOf(String name) => find
          .descendant(
            of: find.descendant(
              of: find.widgetWithText(ServerListRow, name),
              matching: find.byType(ChosenRow),
            ),
            matching: find.byType(CustomPaint),
          )
          .first;

      final colors = tester.element(find.byType(ServersList)).colors;
      expect(
        barOf('Server 1'),
        paints
          ..save()
          ..rrect(color: colors.accent),
      );
      expect(fillsOf('Server 1'), contains(colors.surface));
      expect(fillsOf('Server 1'), isNot(contains(colors.accent)));
      expect(
        barOf('Server 0'),
        isNot(
          paints
            ..save()
            ..rrect(color: colors.accent),
        ),
      );
    });
  });

  group('the look of the server list', () {
    Map<String, Object?> balanced() => xrayIssuedServerJson(
      document: {
        'outbounds': [
          {
            'protocol': 'vless',
            'settings': {'address': '203.0.113.20', 'port': 443},
            'streamSettings': {'network': 'raw', 'security': 'reality'},
          },
          {'protocol': 'vless'},
          {'protocol': 'trojan'},
        ],
        'routing': {
          'balancers': [
            {'tag': 'auto'},
          ],
        },
      },
    );

    testWidgets('a press on the protocol tells it in full, a hold the menu', (
      tester,
    ) async {
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      await servers.add(decodeServer(id: 'a', json: amneziaServerJson()));
      await servers.add(decodeServer(id: 'x', json: balanced()));
      await servers.activate('a');
      await go(tester, AppRoutes.servers);

      await tester.tap(find.text('VLESS +2'));
      await tester.pumpAndSettle();
      expect(find.text('VLESS · TCP · REALITY'), findsOneWidget);
      expect(find.text('Servers in the balancer: 3'), findsOneWidget);
      expect(
        container.read(activeServerProvider)?.id,
        'a',
        reason: 'the chip is not the row',
      );

      await tester.longPress(find.text('VLESS +2'));
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
    });

    testWidgets(
      'the compact chips stand in one column, as wide as the widest',
      (tester) async {
        await pumpApp(tester);
        final servers = container.read(serversControllerProvider.notifier);
        await servers.add(decodeServer(id: 'a', json: amneziaServerJson()));
        await servers.add(decodeServer(id: 'x', json: balanced()));
        await container
            .read(serverListLookControllerProvider.notifier)
            .setSkin(ServerListSkin.compact);
        await go(tester, AppRoutes.servers);

        final chips = find.byType(ProtocolChip);
        expect(chips, findsNWidgets(2));
        final first = tester.getRect(chips.first);
        final second = tester.getRect(chips.last);
        expect(first.width, second.width);
        expect(first.right, second.right);
        expect(find.text('203.0.113.20'), findsNothing);
      },
    );

    testWidgets('a subscription carries its traffic bar until it is off', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .settleSubscription(
            ServerGroup(
              id: 'provider',
              name: 'Provider',
              source: SubscriptionSource(
                url: 'https://panel.example/sub',
                arrival: SubscriptionArrival(
                  usage: const SubscriptionUsage(
                    download: 12 << 30,
                    total: 50 << 30,
                  ),
                  updatedAt: DateTime(2026, 11, 20),
                ),
              ),
            ),
            [
              decodeServer(
                id: 'de',
                json: amneziaServerJson(name: 'Berlin'),
              ),
            ],
          );
      await go(tester, AppRoutes.servers);

      final bar = find.descendant(
        of: find.byType(ManagedGroupListRow),
        matching: find.byType(AppProgress),
      );
      expect(bar, findsOneWidget);

      await container
          .read(serverListLookControllerProvider.notifier)
          .setUsageBar(false);
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
    });

    testWidgets('the active server card stands over the list when asked for', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'First'),
            ),
          );
      await go(tester, AppRoutes.servers);
      expect(find.byType(ActiveServerCard), findsNothing);

      await container
          .read(serverListLookControllerProvider.notifier)
          .setActiveCard(true);
      await tester.pumpAndSettle();
      expect(find.byType(ActiveServerCard), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ActiveServerCard),
          matching: find.text('First'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the active server card opens a machine with no protocol', (
      tester,
    ) async {
      await pumpApp(tester);
      await container.read(serversControllerProvider.notifier).add(_bareServer);
      await container
          .read(serverListLookControllerProvider.notifier)
          .setActiveCard(true);
      await go(tester, AppRoutes.servers);

      await tester.tap(
        find.descendant(
          of: find.byType(ActiveServerCard),
          matching: find.byTooltip('Server settings'),
        ),
      );
      await settle(tester);

      expect(find.byType(ServerDetailsScreen), findsOneWidget);
    });

    testWidgets('an active server out of sight is a press away', (
      tester,
    ) async {
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      for (var index = 0; index < 30; index++) {
        await servers.add(
          decodeServer(
            id: '$index',
            json: amneziaServerJson(name: 'Server $index'),
          ),
        );
      }
      await servers.activate('29');
      await go(tester, AppRoutes.servers);

      final row = find
          .descendant(
            of: find.byType(ServerListRow),
            matching: find.text('Server 29'),
          )
          .hitTestable();
      final jump = find.byIcon(AppIcons.moveDown);
      expect(jump, findsOneWidget);
      expect(row, findsNothing);

      await tester.tap(jump);
      await tester.pumpAndSettle();
      expect(row, findsOneWidget);
      expect(jump, findsNothing);
    });
  });

  group('server actions', () {
    testWidgets('Delete removes the active server at once and offers it back', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'First'),
            ),
          );
      await go(tester, AppRoutes.servers);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settle(tester, frames: 20);

      expect(find.byType(AppDialog), findsNothing);
      expect(container.read(activeServerProvider), isNull);
      expect(find.bySemanticsLabel('Undo'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('an XRay server copies its link and says what it leaves out', (
      tester,
    ) async {
      final copied = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await pumpApp(tester);
      final document = xrayDocument()
        ..['routing'] = <String, Object?>{'rules': <Object?>[]};
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'x',
              json: xrayIssuedServerJson(document: document),
            ),
          );
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'First'),
            ),
          );
      await go(tester, AppRoutes.servers);

      await tester.longPress(find.text('First'));
      await tester.pumpAndSettle();
      expect(find.text('Copy XRay link'), findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await tester.longPress(find.text('XRay server'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy XRay link'));
      // Settling would run the toast's countdown out.
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(copied.single, startsWith('vless://'));
      expect(find.text('Left out of the link: routing'), findsOneWidget);
    });

    testWidgets('undo puts the deleted server back as the active one', (
      tester,
    ) async {
      await pumpApp(tester);
      final controller = container.read(serversControllerProvider.notifier);
      await controller.add(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'First'),
        ),
      );
      await controller.add(
        decodeServer(
          id: 'b',
          json: amneziaServerJson(name: 'Second'),
        ),
      );
      await controller.activate('a');
      await go(tester, AppRoutes.servers);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await settle(tester, frames: 20);
      expect(container.read(activeServerProvider)?.id, 'b');

      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester);

      expect(
        [
          for (final server
              in container.read(serversControllerProvider).requireValue.servers)
            server.id,
        ],
        ['a', 'b'],
      );
      expect(container.read(activeServerProvider)?.id, 'a');
    });

    testWidgets('deleting keeps a local copy with the server still in it', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'First'),
            ),
          );
      await go(tester, AppRoutes.servers);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();

      final [copy] =
          (await LocalCopies(copies).read() as Success<List<LocalCopy>>).value;
      expect(copy.subject, 'First');
      expect(
        readObjectList(copy.entries, StorageKeys.serversList),
        hasLength(1),
      );
    });

    testWidgets('deleting offers to take the access key off the machine', (
      tester,
    ) async {
      await pumpApp(tester);
      await seedKeyedServer();
      await go(tester, AppRoutes.servers);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(find.text('Take the access key off the machine'), findsOneWidget);

      await tester.holdToConfirm(find.byType(AppHoldButton));
      await settle(tester);

      expect(session.commands.join('\n'), contains('grep -vxF'));
      expect(session.commands.join('\n'), contains(_accessKey));
      expect(container.read(activeServerProvider), isNull);
    });

    testWidgets('a key taken off the machine leaves nothing to undo', (
      tester,
    ) async {
      await pumpApp(tester);
      await seedKeyedServer();
      await go(tester, AppRoutes.servers);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      await tester.holdToConfirm(find.byType(AppHoldButton));
      await settle(tester, frames: 40);

      expect(find.text('Server deleted'), findsOneWidget);
      expect(find.bySemanticsLabel('Undo'), findsNothing);
    });

    testWidgets('unticking it leaves the line and still deletes the record', (
      tester,
    ) async {
      await pumpApp(tester);
      await seedKeyedServer();
      await go(tester, AppRoutes.servers);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take the access key off the machine'));
      await tester.pumpAndSettle();
      await tester.holdToConfirm(find.byType(AppHoldButton));
      await settle(tester);

      expect(session.commands, isEmpty);
      expect(container.read(activeServerProvider), isNull);
    });

    testWidgets('a server with no key of ours is not asked about one', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(name: 'First'),
            ),
          );
      await go(tester, AppRoutes.servers);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();

      expect(find.text('Take the access key off the machine'), findsNothing);
    });

    testWidgets('a machine that cannot be reached still loses its record', (
      tester,
    ) async {
      await pumpApp(tester);
      await seedKeyedServer();
      await go(tester, AppRoutes.servers);
      connectFailure = const SshFailure(SshFailureReason.unreachable);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      await tester.holdToConfirm(find.byType(AppHoldButton));
      // Short of the whole run: the toast is gone once everything has settled.
      await settle(tester, frames: 20);
      expect(find.text('The access key was left on the machine'), findsWidgets);

      await settle(tester);
      expect(container.read(activeServerProvider), isNull);
    });

    testWidgets('the details screen covers the keys under the streamer mode', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      await go(tester, '${AppRoutes.serverDetails}?id=a');
      await tester.ensureVisible(find.text('Tunnel keys'));
      await tester.tap(find.text('Tunnel keys'));
      await tester.pumpAndSettle();

      expect(find.text(serverPublicKey), findsOneWidget);

      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pumpAndSettle();

      expect(find.text(serverPublicKey), findsNothing);
    });

    testWidgets('a config without client keys says what it needs', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaAdminServerJson()));
      await go(tester, AppRoutes.servers);

      expect(find.text('AWG'), findsWidgets);
      expect(find.text('Requires installation'), findsWidgets);

      await go(tester, '${AppRoutes.serverDetails}?id=a');
      expect(
        find.textContaining('Client keys are created on the server'),
        findsOneWidget,
      );
    });

    testWidgets('an unsupported protocol is named as such', (tester) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'x', json: openVpnServerJson()));
      await go(tester, AppRoutes.servers);

      expect(find.text('OpenVPN'), findsWidgets);
      expect(find.text('Not supported yet'), findsWidgets);
    });

    testWidgets(
      'the obfuscation parameters are listed as the server names them',
      (tester) async {
        await pumpApp(tester);
        await container
            .read(serversControllerProvider.notifier)
            .add(decodeServer(id: 'a', json: amneziaServerJson()));
        await go(tester, '${AppRoutes.serverDetails}?id=a');
        await tester.ensureVisible(find.text('Obfuscation'));
        await tester.tap(find.text('Obfuscation'));
        await tester.pumpAndSettle();

        for (final name in ['Jc', 'Jmin', 'Jmax', 'S1', 'H1', 'H4']) {
          expect(find.text(name), findsOneWidget, reason: name);
        }
        expect(find.text('40'), findsOneWidget);
      },
    );

    testWidgets('an icon chosen in the details reaches the stored server', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      await tester.tap(find.byTooltip('Server icon'));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(AppIcons.iconWork).first);
      await tester.pumpAndSettle();

      expect(
        container.read(activeServerProvider)?.icon,
        const SymbolIcon(IconSymbol.work),
      );
    });

    testWidgets('a picture from a file becomes the icon, squared and kept', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      files.pickedPictures = [
        (await tester.runAsync(() => _picture(600, 300)))!,
      ];
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      await tester.tap(find.byTooltip('Server icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From a file...'));
      await settle(tester, frames: 20);
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await settle(tester, frames: 20);

      final icon = container.read(activeServerProvider)?.icon;
      expect(icon, isA<PictureIcon>());
      final stored = container.read(iconImagesControllerProvider).value ?? {};
      expect(stored.keys, [(icon! as PictureIcon).digest]);
    });

    testWidgets('a crop dropped keeps the icon and stores no picture', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      files.pickedPictures = [
        (await tester.runAsync(() => _picture(600, 300)))!,
      ];
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      await tester.tap(find.byTooltip('Server icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From a file...'));
      await settle(tester, frames: 20);
      await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
      await settle(tester, frames: 20);

      expect(container.read(activeServerProvider)?.icon, isNull);
      expect(container.read(iconImagesControllerProvider).value, isEmpty);
    });

    testWidgets('a free frame dragged aside keeps that side of the picture', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      files.pickedPictures = [
        (await tester.runAsync(() => _picture(600, 300, right: _blue)))!,
      ];
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      await tester.tap(find.byTooltip('Server icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From a file...'));
      await settle(tester, frames: 20);
      await tester.tap(find.text('Free'));
      await tester.pump();
      await tester.drag(
        find.byWidgetPredicate(
          (widget) => widget is GestureDetector && widget.onScaleUpdate != null,
        ),
        const Offset(500, 0),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await settle(tester, frames: 20);

      expect(await storedIconColour(tester, x: 10, y: 0), [
        0,
        0,
        255,
      ], reason: 'the left of the icon is the blue right half');
    });

    testWidgets('arrows move a free frame once it has the focus', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      files.pickedPictures = [
        (await tester.runAsync(() => _picture(600, 300, right: _blue)))!,
      ];
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      await tester.tap(find.byTooltip('Server icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From a file...'));
      await settle(tester, frames: 20);
      await tester.tap(find.text('Free'));
      await tester.pump();
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byType(AppDialog),
            matching: find.byWidgetPredicate(
              (widget) => widget is Listener && widget.onPointerSignal != null,
            ),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      for (var press = 0; press < 30; press++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      }
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await settle(tester, frames: 20);

      expect(await storedIconColour(tester, x: 10, y: 0), [
        0,
        0,
        255,
      ], reason: 'the left of the icon is the blue right half');
    });

    testWidgets('Shift moves a free frame five steps a press', (tester) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      files.pickedPictures = [
        (await tester.runAsync(() => _picture(600, 300, right: _blue)))!,
      ];
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      await tester.tap(find.byTooltip('Server icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From a file...'));
      await settle(tester, frames: 20);
      await tester.tap(find.text('Free'));
      await tester.pump();
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byType(AppDialog),
            matching: find.byWidgetPredicate(
              (widget) => widget is Listener && widget.onPointerSignal != null,
            ),
          ),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (var press = 0; press < 5; press++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await settle(tester, frames: 20);

      expect(await storedIconColour(tester, x: 10, y: 0), [
        0,
        0,
        255,
      ], reason: 'five presses carried the frame to the blue right half');
    });

    testWidgets('a double tap puts the frame back whole and centred', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      files.pickedPictures = [
        (await tester.runAsync(() => _picture(600, 300, right: _blue)))!,
      ];
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      await tester.tap(find.byTooltip('Server icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From a file...'));
      await settle(tester, frames: 20);
      await tester.tap(find.text('Free'));
      await tester.pump();
      final area = find.byWidgetPredicate(
        (widget) => widget is GestureDetector && widget.onScaleUpdate != null,
      );
      await tester.drag(area, const Offset(500, 0));
      await tester.tap(area);
      await tester.pump(kDoubleTapMinTime);
      await tester.tap(area);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await settle(tester, frames: 20);

      expect(await storedIconColour(tester, x: 10, y: 0), [
        0x33,
        0x66,
        0xCC,
      ], reason: 'the centre square starts on the left half');
    });

    testWidgets('a turned picture is cropped as it is shown', (tester) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      files.pickedPictures = [
        (await tester.runAsync(() => _picture(600, 300, right: _blue)))!,
      ];
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      await tester.tap(find.byTooltip('Server icon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From a file...'));
      await settle(tester, frames: 20);
      await tester.tap(find.byTooltip('Rotate'));
      await tester.pump();
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await settle(tester, frames: 20);

      expect(await storedIconColour(tester, x: 10, y: 245), [
        0,
        0,
        255,
      ], reason: 'turned clockwise, the right half is the bottom');
    });

    testWidgets('the streamer mode covers the address in the details', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      await go(tester, '${AppRoutes.serverDetails}?id=a');
      expect(find.text('203.0.113.10:55424'), findsOneWidget);

      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pumpAndSettle();

      expect(find.text('203.0.113.10:55424'), findsNothing);
      expect(
        find.text('Test server'),
        findsWidgets,
        reason: 'names are not covered by default',
      );

      await container
          .read(privacyControllerProvider.notifier)
          .setCategory(PrivacyCategory.names, hidden: true);
      await tester.pumpAndSettle();

      expect(find.text('Test server'), findsNothing);
    });

    testWidgets('a live session moves to another server without asking', (
      tester,
    ) async {
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      await servers.add(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'First'),
        ),
      );
      await servers.add(
        decodeServer(
          id: 'b',
          json: amneziaServerJson(name: 'Second'),
        ),
      );
      await servers.activate('a');
      await go(tester, AppRoutes.servers);
      channel.emitStatus(ConnectionStatus.connected);
      channel.reconfigureAnswer = true;
      await tester.pump();

      await tester.tap(find.byType(ServerListRow).at(1));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();

      expect(find.byType(AppDialog), findsNothing);
      expect(container.read(activeServerProvider)?.id, 'b');
      expect(channel.reconfiguredWith.last['sessionServerId'], 'b');
      expect(channel.stopCalls, 0);

      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets('a key stored closed is opened once from the card', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(id: 'a', json: amneziaServerJson()).copyWith(
              credentials: const ServerCredentials(
                userName: 'root',
                secretData: closedKey,
              ),
            ),
          );
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      expect(find.text('The SSH key is closed with a passphrase'), findsOne);

      await tester.tap(find.widgetWithText(AppButton, 'Enter passphrase'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(AppTextField, 'Passphrase'),
        closedKeyPassphrase,
      );
      await tester.tap(find.text('Apply'));
      await waitFor(tester, () {
        final stored = container.read(activeServerProvider)?.credentials;
        return !isEncryptedPrivateKey(stored?.secretData ?? closedKey);
      });
      await settle(tester);

      expect(
        find.text('The SSH key is closed with a passphrase'),
        findsNothing,
      );
    });

    testWidgets(
      'a client half that could not be fetched says why on the card',
      (tester) async {
        await pumpApp(tester);
        await container
            .read(serversControllerProvider.notifier)
            .add(decodeServer(id: 'a', json: amneziaAdminServerJson()));
        await go(tester, '${AppRoutes.serverDetails}?id=a');
        connectFailure = const SshFailure(SshFailureReason.authentication);

        await tester.tap(
          find.widgetWithText(AppButton, 'Get a client configuration'),
        );
        await settle(tester);

        expect(find.text('The installation stopped'), findsOneWidget);
        expect(find.textContaining('Could not sign in'), findsOneWidget);
      },
    );

    testWidgets('renaming reaches the list and the tunnel config', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(serversControllerProvider.notifier)
          .add(decodeServer(id: 'a', json: amneziaServerJson()));
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      await tester.tap(find.byTooltip('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(AppTextField).first, 'Berlin');
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      expect(container.read(activeServerProvider)!.name, 'Berlin');
    });
  });

  group('favorites', () {
    /// Office holds Server 1, Travel holds Server 2, each starred.
    Future<void> seed({bool starred = true}) async {
      final controller = container.read(serversControllerProvider.notifier);
      for (var index = 0; index < 3; index++) {
        await controller.add(
          decodeServer(
            id: '$index',
            json: amneziaServerJson(name: 'Server $index'),
          ),
        );
      }
      final office = (await controller.createGroup(
        'Office',
        serverId: '1',
      ) as Success<String>).value;
      final travel = (await controller.createGroup(
        'Travel',
        serverId: '2',
      ) as Success<String>).value;
      if (!starred) return;
      await controller.setPinned(office, '1', pinned: true);
      await controller.setPinned(travel, '2', pinned: true);
    }

    Future<TestGesture> holdOnto(WidgetTester tester, String folder) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.byTooltip('Favorites')),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      await gesture.moveTo(tester.getCenter(find.text(folder).last));
      await tester.pump();
      return gesture;
    }

    testWidgets('the button waits for a first star', (tester) async {
      await pumpApp(tester);
      await seed(starred: false);
      await go(tester, AppRoutes.servers);

      expect(find.byTooltip('Favorites'), findsNothing);
    });

    testWidgets('a press shows every group favourites and a second leaves', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      await tester.tap(find.byTooltip('Favorites'));
      await tester.pumpAndSettle();

      expect(find.text('All favorites'), findsOneWidget);
      expect(find.widgetWithText(ServerListRow, 'Server 1'), findsOneWidget);
      expect(find.widgetWithText(ServerListRow, 'Server 2'), findsOneWidget);
      expect(find.widgetWithText(ServerListRow, 'Server 0'), findsNothing);

      await tester.tap(find.byTooltip('Favorites'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ServerListRow, 'Server 0'), findsOneWidget);
    });

    testWidgets('a hold slid onto a folder shows its favourites alone', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      final gesture = await holdOnto(tester, 'Travel');
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('Favorites · Travel'), findsOneWidget);
      expect(find.widgetWithText(ServerListRow, 'Server 2'), findsOneWidget);
      expect(find.widgetWithText(ServerListRow, 'Server 1'), findsNothing);
      expect(container.read(favoritesFolderControllerProvider), isNull);
    });

    testWidgets('a folder held until its ring fills opens at a press', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      final gesture = await holdOnto(tester, 'Office');
      await tester.pump(AppFan.rememberAfter);
      await gesture.up();
      await tester.pump();
      expect(find.text('A tap now opens “Office”'), findsOneWidget);
      await tester.tap(find.byTooltip('Close favorites'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Favorites · Office'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ServerListRow, 'Server 1'), findsOneWidget);
      expect(find.widgetWithText(ServerListRow, 'Server 2'), findsNothing);
    });

    testWidgets('a remembered folder whose last star went opens them all', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      final catalog = container
          .read(serversControllerProvider)
          .requireValue
          .catalog;
      final office = catalog.groups.firstWhere((g) => g.name == 'Office').id;
      await container
          .read(favoritesFolderControllerProvider.notifier)
          .remember(office);
      await container
          .read(serversControllerProvider.notifier)
          .setPinned(office, '1', pinned: false);
      await go(tester, AppRoutes.servers);

      await tester.tap(find.byTooltip('Favorites'));
      await tester.pumpAndSettle();

      expect(find.text('All favorites'), findsOneWidget);
      expect(container.read(favoritesFolderControllerProvider), isNull);
    });
  });

  group('groups', () {
    Future<void> seed({int servers = 3}) async {
      final controller = container.read(serversControllerProvider.notifier);
      for (var index = 0; index < servers; index++) {
        await controller.add(
          decodeServer(
            id: '$index',
            json: amneziaServerJson(name: 'Server $index'),
          ),
        );
      }
      await controller.activate('0');
      await controller.createGroup('Work', serverId: '1');
    }

    String? serverGroupIdOf(String groupName) => [
      for (final group
          in container
              .read(serversControllerProvider)
              .requireValue
              .catalog
              .groups)
        if (group.name == groupName) group.id,
    ].firstOrNull;

    List<String> serverIdsOf(String groupName) => [
      for (final group
          in container
              .read(serversControllerProvider)
              .requireValue
              .catalog
              .groups)
        if (group.name == groupName) ...group.serverIds,
    ];

    Finder gripOf(String name) => find.descendant(
      of: find.widgetWithText(ServerListRow, name),
      matching: find.byIcon(AppIcons.dragHandle),
    );

    Future<void> pick(WidgetTester tester, List<String> names) async {
      await tester.longPress(find.text(names.first));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      for (final name in names.skip(1)) {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('picked servers are carried into a group together', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);
      await pick(tester, ['Server 2', 'Server 0']);

      final finger = await tester.startGesture(
        tester.getCenter(gripOf('Server 2')),
      );
      await finger.moveBy(const Offset(0, 20));
      await tester.pumpAndSettle();
      expect(
        find.text('Server 0').hitTestable(),
        findsNothing,
        reason: 'it goes along',
      );
      await finger.moveTo(tester.getCenter(find.text('Work')));
      await tester.pumpAndSettle();
      await finger.up();
      await tester.pumpAndSettle();

      expect(serverIdsOf('Work'), ['1', '0', '2']);
    });

    testWidgets('a tap of the other hand gathers a server into the drag', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      final finger = await tester.startGesture(
        tester.getCenter(gripOf('Server 0')),
      );
      await finger.moveBy(const Offset(0, 20));
      await tester.pumpAndSettle();
      final other = await tester.startGesture(
        tester.getCenter(find.text('Server 2')),
      );
      await other.up();
      await tester.pumpAndSettle();
      await finger.moveTo(tester.getCenter(find.text('Work')));
      await tester.pumpAndSettle();
      await finger.up();
      await tester.pumpAndSettle();

      expect(serverIdsOf('Work'), ['1', '0', '2']);
    });

    testWidgets('a closed folder opens under a server held over it', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      final finger = await tester.startGesture(
        tester.getCenter(gripOf('Server 0')),
      );
      await finger.moveBy(const Offset(0, 20));
      await finger.moveTo(tester.getCenter(find.text('Work')));
      await tester.pump();
      await tester.pump(appDragLinger + const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(container.read(openFoldersControllerProvider), {
        serverGroupIdOf('Work'),
      });
      expect(find.text('Server 1'), findsOneWidget);

      await finger.up();
      await tester.pumpAndSettle();
    });

    testWidgets('Ctrl starts picking and Shift takes the rows between', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text('Server 0'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppSelectionBar),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );

      // The open folder's server stands last: the range runs through it.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tap(find.text('Server 1'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppSelectionBar),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
      expect(
        container.read(serversControllerProvider).requireValue.activeServer?.id,
        '0',
        reason: 'a modified press picks rather than connects',
      );
    });

    testWidgets('Ctrl+A picks every server and Esc stops picking', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);
      await pick(tester, ['Server 0']);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppSelectionBar),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AppSelectionBar), findsNothing);
    });

    testWidgets('Shift and the arrows grow the picked range', (tester) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      await pick(tester, ['Server 0']);

      // The open folder's server stands last.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AppSelectionBar),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a server let go into a group goes back on undo', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      final from = tester.getCenter(gripOf('Server 2'));
      final to = tester.getCenter(find.text('Work'));
      // Settling would run the toast's countdown out.
      await tester.dragFrom(from, to - from);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(serverIdsOf('Work'), ['1', '2']);
      expect(find.text('Moved: 1'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(serverIdsOf('Work'), ['1']);
      expect(
        container
            .read(serversControllerProvider)
            .requireValue
            .catalog
            .serverIds,
        ['0', '2', '1'],
      );
      await tester.pumpAndSettle();
    });

    testWidgets('picked servers are measured from the selection bar', (
      tester,
    ) async {
      await pumpApp(tester);
      final servers = container.read(serversControllerProvider.notifier);
      for (final (index, host) in [
        '203.0.113.10',
        '203.0.113.11',
        '203.0.113.12',
      ].indexed) {
        await servers.add(
          decodeServer(
            id: '$index',
            json: amneziaServerJson(name: 'Server $index', host: host),
          ),
        );
      }
      await go(tester, AppRoutes.servers);
      probed.clear();

      await pick(tester, ['Server 0', 'Server 2']);

      await tester.tap(find.byTooltip('Measure'));
      await tester.pumpAndSettle();

      expect([
        for (final target in probed)
          if (target case HandshakeTarget(:final host)) host,
      ], unorderedEquals(['203.0.113.10', '203.0.113.12']));
    });

    testWidgets('picked servers group together where the first stood', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);
      await pick(tester, ['Server 2', 'Server 0']);

      await tester.tap(find.byTooltip('Group together'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Pair');
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      expect(serverIdsOf('Pair'), ['0', '2']);
      final catalog = container.read(serversControllerProvider).requireValue;
      expect(catalog.catalog.groups.map((group) => group.name), [
        'Pair',
        'Work',
      ]);
      expect(find.byType(AppSelectionBar), findsNothing);
    });

    testWidgets('picked servers go at once and come back on undo', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);
      await pick(tester, ['Server 0', 'Server 2']);

      await tester.tap(find.byTooltip('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      List<String> names() => [
        for (final server
            in container.read(serversControllerProvider).requireValue.servers)
          server.name,
      ];
      expect(names(), ['Server 1']);
      expect(find.text('2 servers deleted'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(names(), unorderedEquals(['Server 0', 'Server 1', 'Server 2']));
      await tester.pumpAndSettle();
    });

    testWidgets('a folder opens in place and stays open', (tester) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      expect(find.text('Work'), findsOneWidget);
      expect(find.text('Server 1'), findsNothing);
      expect(find.text('1 server'), findsOneWidget);

      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();

      expect(find.text('Server 1'), findsOneWidget);
      expect(find.text('Server 0'), findsOneWidget, reason: 'no new screen');
      expect(container.read(openFoldersControllerProvider), {
        serverGroupIdOf('Work'),
      });

      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      expect(find.text('Server 1'), findsNothing);
    });

    testWidgets('beside the list a folder stays open by the opened server', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(2560, 1440));
      await seed();
      await go(tester, AppRoutes.servers);

      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();
      expect(find.text('No server selected'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ServerListRow, 'Server 1'),
          matching: find.byTooltip('Server settings'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ServerDetailsScreen), findsOneWidget);
      expect(find.text('Server 0'), findsOneWidget);
      expect(find.text('Server 1'), findsWidgets);
    });

    testWidgets('a folder asked for from elsewhere opens in the list', (
      tester,
    ) async {
      await pumpApp(tester, size: const Size(2560, 1440));
      await seed();

      await go(
        tester,
        '${AppRoutes.serverGroup}?id=${serverGroupIdOf('Work')}',
      );

      expect(container.read(routerProvider).state.uri.path, AppRoutes.servers);
      expect(find.text('Server 1'), findsOneWidget);
      expect(find.text('Server 0'), findsOneWidget);
    });

    testWidgets('a new group is named from the create button', (tester) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New group'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Family');
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      expect(find.text('Family'), findsOneWidget);
      expect(serverIdsOf('Family'), isEmpty);
    });

    testWidgets('a server let go over a group goes into it', (tester) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      // The rows stand as Server 0, Server 2, then the group made last.
      final grip = find
          .descendant(
            of: find.byType(CatalogDragList),
            matching: find.byIcon(AppIcons.dragHandle),
          )
          .at(1);
      final from = tester.getCenter(grip);
      final to = tester.getCenter(find.text('Work'));
      await tester.dragFrom(from, to - from);
      await tester.pumpAndSettle();

      expect(serverIdsOf('Work'), ['1', '2']);
    });

    testWidgets('a server let go under an open folder heads it', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();

      // The rows stand as Server 0, Server 2, the open folder and its server.
      final grip = find
          .descendant(
            of: find.byType(CatalogDragList),
            matching: find.byIcon(AppIcons.dragHandle),
          )
          .at(1);
      final folder = tester.getRect(find.byType(FolderListRow));
      final from = tester.getCenter(grip);
      final to = Offset(folder.center.dx, folder.bottom - 2);
      await tester.dragFrom(from, to - from);
      await tester.pumpAndSettle();

      expect(serverIdsOf('Work'), ['2', '1']);
    });

    testWidgets('the menu moves a server into a group', (tester) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      await tester.longPress(find.text('Server 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to a group...'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Work').last);
      await tester.pumpAndSettle();

      expect(serverIdsOf('Work'), ['1', '2']);
    });

    testWidgets("a folder's server moves a step within it from its menu", (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await container.read(serversControllerProvider.notifier).moveServer('2', (
        groupId: serverGroupIdOf('Work'),
        index: 1,
      ));
      await go(tester, AppRoutes.servers);
      await tester.tap(find.text('Work'));
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Server 2'));
      await tester.pumpAndSettle();
      expect(find.text('Move down'), findsNothing, reason: 'last in it');
      await tester.tap(find.text('Move up'));
      await tester.pumpAndSettle();

      expect(serverIdsOf('Work'), ['2', '1']);
    });

    testWidgets(
      'a server added to favourites from its menu stands first in the group',
      (tester) async {
        await pumpApp(tester);
        await seed();
        await container.read(serversControllerProvider.notifier).moveServer(
          '2',
          (groupId: serverGroupIdOf('Work'), index: 1),
        );
        await go(tester, AppRoutes.servers);
        await tester.tap(find.text('Work'));
        await tester.pumpAndSettle();

        await tester.longPress(find.text('Server 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add to favorites'));
        await tester.pumpAndSettle();

        expect(serverIdsOf('Work'), ['2', '1']);
        expect(
          tester.getTopLeft(find.text('Server 2')).dy,
          lessThan(tester.getTopLeft(find.text('Server 1')).dy),
        );

        await tester.longPress(find.text('Server 2'));
        await tester.pumpAndSettle();
        expect(find.text('Remove from favorites'), findsOneWidget);
      },
    );

    testWidgets('a search opens the groups and names the one a match is in', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed(servers: ServersScreen.searchFrom);
      await go(tester, AppRoutes.servers);

      await tester.enterText(find.byType(AppTextField), 'Server 1');
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(ServerListRow),
          matching: find.text('Server 1'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ServerListRow),
          matching: find.text('Work'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('renaming a group or a server covers the name in the field', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);
      AppTextField field() =>
          tester.widget<AppTextField>(find.byType(AppTextField).last);

      await tester.longPress(find.text('Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(field().privacy, PrivacyCategory.groupNames);
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Server 2').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(field().privacy, PrivacyCategory.names);
    });

    testWidgets('a group deleted with its servers comes back with them', (
      tester,
    ) async {
      await pumpApp(tester);
      await seed();
      await go(tester, AppRoutes.servers);

      await tester.longPress(find.text('Work'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete with its servers'));
      await settle(tester, frames: 20);

      expect(container.read(serverByIdProvider('1')), isNull);
      expect(serverIdsOf('Work'), isEmpty);
      expect(find.byType(FolderListRow), findsNothing);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester);

      expect(serverIdsOf('Work'), ['1']);
      expect(container.read(serverByIdProvider('1'))?.name, 'Server 1');
    });
  });

  group('subscriptions', () {
    Future<void> addFromSetup(
      WidgetTester tester, {
      String link = 'https://panel.example/sub/token',
    }) async {
      await go(tester, AppRoutes.setupSource);
      await tester.enterText(find.byType(TextField).first, link);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Continue'));
      await settle(tester, frames: 10);
      await tester.pumpAndSettle();
    }

    Future<void> openDetails(WidgetTester tester) async {
      await tester.tap(find.text('Details'));
      await tester.pumpAndSettle();
    }

    final update = find.byWidgetPredicate(
      (widget) => widget is AppSquareButton && widget.label == 'Update',
    );

    for (final (layout, size) in const [
      ('a narrow window', Size(400, 900)),
      ('a wide one', Size(1600, 900)),
    ]) {
      testWidgets('links pasted together say once what was left out in '
          '$layout', (tester) async {
        await pumpApp(tester, size: size);
        await addFromSetup(
          tester,
          link:
              '$subscriptionBody\n'
              'socks://dXNlcjpwYXNz@203.0.113.9:1080#Proxy',
        );

        final group = container
            .read(serversControllerProvider)
            .requireValue
            .catalog
            .groups
            .single;
        expect(group.serverIds, hasLength(2));
        expect(find.text('1 server left out: not supported'), findsOneWidget);
        expect(find.textContaining('Proxy · '), findsOneWidget);

        final privacy = container.read(privacyControllerProvider.notifier);
        await privacy.setEnabled(enabled: true);
        await privacy.setCategories({PrivacyCategory.names});
        await tester.pumpAndSettle();
        expect(find.textContaining('Proxy'), findsNothing);
        expect(find.textContaining('••••• · '), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byType(ImportSkipsCard),
            matching: find.byIcon(AppIcons.close),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ImportSkipsCard), findsNothing);

        await go(tester, AppRoutes.home);
        await go(tester, '${AppRoutes.serverGroup}?id=${group.id}');
        expect(find.byType(ImportSkipsCard), findsNothing);
      });
    }

    testWidgets('an expired one is offered for deletion and comes back on '
        'undo', (tester) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      final servers = container.read(serversControllerProvider.notifier);
      final id = container
          .read(serversControllerProvider)
          .requireValue
          .catalog
          .groups
          .single
          .id;
      await servers.updateGroup(
        id,
        (group) => group.copyWith(
          source: group.subscription?.copyWith(
            arrival: SubscriptionArrival(
              usage: SubscriptionUsage(expire: DateTime(2026, 1, 1)),
            ),
          ),
        ),
      );
      await go(tester, AppRoutes.servers);

      expect(find.text('Inactive subscriptions'), findsOneWidget);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(find.text('ended Jan 1, 2026'), findsOneWidget);

      await tester.tap(find.widgetWithText(AppButton, 'Delete'));
      await settle(tester, frames: 10);
      expect(
        container.read(serversControllerProvider).requireValue.catalog.groups,
        isEmpty,
      );
      expect(find.text('Subscriptions deleted: 1'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester, frames: 10);
      expect(
        container
            .read(serversControllerProvider)
            .requireValue
            .catalog
            .groups
            .single
            .id,
        id,
      );
    });

    testWidgets('several expired ones go and come back as one', (tester) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      await addFromSetup(tester, link: 'https://panel.example/sub/other');
      final servers = container.read(serversControllerProvider.notifier);
      List<String> ids() => [
        for (final group
            in container
                .read(serversControllerProvider)
                .requireValue
                .catalog
                .groups)
          group.id,
      ];
      final added = ids();
      expect(added, hasLength(2));
      for (final id in added) {
        await servers.updateGroup(
          id,
          (group) => group.copyWith(
            source: group.subscription?.copyWith(
              arrival: SubscriptionArrival(
                usage: SubscriptionUsage(expire: DateTime(2026, 1, 1)),
              ),
            ),
          ),
        );
      }
      await go(tester, AppRoutes.servers);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(AppButton, 'Delete'));
      await settle(tester, frames: 10);
      expect(ids(), isEmpty);
      expect(find.text('Subscriptions deleted: 2'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester, frames: 10);
      expect(ids(), added);
    });

    testWidgets('the list of expired ones covers their names as their cards '
        'do', (tester) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      final id = container
          .read(serversControllerProvider)
          .requireValue
          .catalog
          .groups
          .single
          .id;
      await container
          .read(serversControllerProvider.notifier)
          .updateGroup(
            id,
            (group) => group.copyWith(
              source: group.subscription?.copyWith(
                arrival: SubscriptionArrival(
                  usage: SubscriptionUsage(expire: DateTime(2026, 1, 1)),
                ),
              ),
            ),
          );
      await go(tester, AppRoutes.servers);
      final tile = find.byType(AppCheckboxTile);

      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: tile, matching: find.text('Provider')),
        findsOneWidget,
      );

      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setCategory(
        PrivacyCategory.subscriptionNames,
        hidden: true,
      );
      await privacy.setEnabled(enabled: true);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: tile, matching: find.text('Provider')),
        findsNothing,
      );
    });

    testWidgets('the title of a subscription goes with the subscriptions, not '
        'with the groups', (tester) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      await openDetails(tester);
      final title = find.text('Provider · from the provider');
      await tester.ensureVisible(title);
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setCategories({PrivacyCategory.groupNames});
      await privacy.setEnabled(enabled: true);
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);

      await privacy.setCategories({PrivacyCategory.subscriptionNames});
      await tester.pumpAndSettle();
      expect(title, findsNothing);
    });

    testWidgets('a card says when failing updates paused it', (tester) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      final id = container
          .read(serversControllerProvider)
          .requireValue
          .catalog
          .groups
          .single
          .id;
      await container
          .read(serversControllerProvider.notifier)
          .updateGroup(
            id,
            (group) => group.copyWith(
              source: group.subscription?.failedAt(
                const SubscriptionFailure(
                  SubscriptionFailureReason.unreachable,
                ),
                DateTime(2026, 1, 1),
              ),
            ),
          );
      await tester.pumpAndSettle();

      expect(find.text('Automatic updates paused'), findsOneWidget);
      expect(find.textContaining('since Jan 1, 2026'), findsOneWidget);
    });

    Future<void> arrive(
      WidgetTester tester,
      SubscriptionArrival Function(DateTime now) arrival,
    ) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      final id = container
          .read(serversControllerProvider)
          .requireValue
          .catalog
          .groups
          .single
          .id;
      await container
          .read(serversControllerProvider.notifier)
          .updateGroup(
            id,
            (group) => group.copyWith(
              source: group.subscription?.copyWith(
                arrival: arrival(DateTime.now()),
              ),
            ),
          );
      await tester.pumpAndSettle();
    }

    testWidgets('a card leads with the volume, then the term and the next '
        'update', (tester) async {
      final handle = tester.ensureSemantics();
      await arrive(
        tester,
        (now) => SubscriptionArrival(
          usage: SubscriptionUsage(
            download: 9 << 30,
            upload: 3 << 30,
            total: 48 << 30,
            expire: now.add(const Duration(days: 10)),
            refill: now.add(const Duration(days: 4)),
          ),
          updatedAt: now.subtract(const Duration(hours: 1)),
        ),
      );

      expect(find.text('Active'), findsOneWidget);
      expect(find.text('12 GB of 48 GB'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('36 GB left'), findsOneWidget);
      expect(find.bySemanticsLabel('Downloaded 9 GB'), findsOneWidget);
      expect(find.bySemanticsLabel('Uploaded 3 GB'), findsOneWidget);
      expect(find.text('10 days left'), findsOneWidget);
      expect(find.textContaining('Traffic resets '), findsOneWidget);
      expect(find.text('4 days left'), findsOneWidget);
      expect(find.text('Next in 11 h'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a card without a cap counts what is used and draws no bar', (
      tester,
    ) async {
      await arrive(
        tester,
        (now) => SubscriptionArrival(
          usage: const SubscriptionUsage(download: 5 << 30),
          updatedAt: now,
        ),
      );

      expect(find.text('5 GB no limit'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(find.textContaining('left'), findsNothing);
      expect(find.byType(FractionallySizedBox), findsNothing);
    });

    testWidgets('one added by link opens on its screen with its card', (
      tester,
    ) async {
      await pumpApp(tester);

      await addFromSetup(tester);

      expect(find.text('Provider'), findsWidgets);
      expect(find.text('A'), findsOneWidget);
      expect(find.text('B'), findsOneWidget);
      expect(update, findsOneWidget);
      expect(find.byIcon(AppIcons.dragHandle), findsNothing);
    });

    testWidgets('a provider rule set waits on the card and acts once '
        'accepted', (tester) async {
      final profile = base64Encode(
        utf8.encode(
          jsonEncode({
            'DirectSites': ['domain:example.com'],
          }),
        ),
      );
      subscriptionBody =
          'trojan://a@nl.example.org:443?security=tls#A\n'
          'happ://routing/add/$profile';
      await pumpApp(tester);

      await addFromSetup(tester);
      expect(find.text('A new version of the provider rules'), findsOneWidget);
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();

      expect(find.text('example.com'), findsOneWidget);
      expect(find.text('Past the tunnel · 1'), findsOneWidget);
      await tester.tap(find.text('Accept'));
      await settle(tester, frames: 10);
      await tester.pumpAndSettle();

      expect(find.text('A new version of the provider rules'), findsNothing);
      final group = container
          .read(serversControllerProvider)
          .requireValue
          .catalog
          .groups
          .single;
      expect(
        container
            .read(providerRulesControllerProvider)
            .value?[group.id]
            ?.inForce
            .single
            .value,
        'example.com',
      );
    });

    testWidgets('the rule set a server offers waits on its card and acts '
        'once accepted', (tester) async {
      final decoded = decodeServer(id: 'a', json: amneziaServerJson());
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decoded.withContainer(
              decoded.containers.single.copyWith(
                managedRules: const ManagedRulesSource(
                  address: '10.8.1.0',
                  port: 8453,
                ),
              ),
            ),
          );
      final key = const ServerRuleSet('a').key;
      await container
          .read(providerRulesControllerProvider.notifier)
          .offer(
            key,
            parseProviderRuleSet(
              '{"version":1,"rules":[{"kind":"zone","value":"example.ru",'
              '"direction":"bypass"}]}',
            ),
          );
      await pumpApp(tester);
      await go(tester, '${AppRoutes.serverDetails}?id=a');

      expect(find.text('A new version awaits your answer'), findsOneWidget);
      await tester.ensureVisible(find.text('Server rules'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Server rules'));
      await tester.pumpAndSettle();

      expect(find.text('A new version'), findsOneWidget);
      expect(
        find.textContaining('acts on this server only once accepted'),
        findsOneWidget,
      );
      expect(find.text('example.ru'), findsOneWidget);
      await tester.tap(find.text('Accept'));
      await settle(tester, frames: 10);
      await tester.pumpAndSettle();

      expect(
        container.read(ruleSetsOfServerProvider('a')),
        isA<Success<List<TrafficRule>>>().having(
          (rules) => rules.value.single.value,
          'rule',
          'example.ru',
        ),
      );
    });

    testWidgets('a pasted https address is taken as a subscription', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.importTextKey);

      await tester.enterText(
        find.byType(TextField),
        'https://panel.example/sub/token',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await settle(tester, frames: 10);
      await tester.pumpAndSettle();

      final groups = container
          .read(serversControllerProvider)
          .requireValue
          .catalog
          .groups;
      expect(
        groups.single.subscription?.url,
        'https://panel.example/sub/token',
      );
    });

    /// Leaves the toast up: settling would outlive it.
    Future<void> paste(WidgetTester tester, String text) async {
      await go(tester, AppRoutes.importTextKey);
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await settle(tester, frames: 10);
    }

    List<ServerGroup> groups() =>
        container.read(serversControllerProvider).requireValue.catalog.groups;

    testWidgets('a pasted incy crypt1 link is taken as a subscription', (
      tester,
    ) async {
      await pumpApp(tester);

      await paste(
        tester,
        'incy://crypt1/AAECAwQFBgcICQoLNyILfyzDtk0iuywc98LBArSYpIMdfyifH2qNdsHE'
        'TTdwtftXVw0e3scdKLWvAm7OTqeS-yPFbeMHLrr7TT7dsFCYlGoZD2Rll2_T0a4dqA',
      );

      await tester.pumpAndSettle();

      expect(
        groups().single.subscription?.url,
        'https://sub.example.com/named',
      );
      expect(find.text('A'), findsOneWidget);
    });

    testWidgets('pasted links make a group of their own', (tester) async {
      await pumpApp(tester);

      await paste(tester, subscriptionBody);

      expect(groups().single.source, isNull);
      expect(groups().single.serverIds, hasLength(2));
      expect(find.text('2 servers added'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a provider that counts devices is retried with the id', (
      tester,
    ) async {
      countsDevices = true;
      await pumpApp(tester);

      await paste(tester, 'https://panel.example/sub/token');
      expect(groups(), isEmpty);

      await tester.tap(find.text('Retry with ID'));
      await settle(tester, frames: 10);
      await tester.pumpAndSettle();

      expect(groups().single.subscription?.sendsDeviceId, isTrue);
      expect(find.text('A'), findsOneWidget);
    });

    testWidgets('a link another client opens is read for its address', (
      tester,
    ) async {
      await pumpApp(tester);

      await addFromSetup(
        tester,
        link: 'happ://add/https://panel.example/sub/token',
      );

      expect(
        groups().single.subscription?.url,
        'https://panel.example/sub/token',
      );
    });

    testWidgets('the link is replaced from the card', (tester) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      await openDetails(tester);

      await tester.ensureVisible(find.text('Link'));
      await tester.tap(find.text('Link'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'happ://add/https://mirror.example/sub/token',
      );
      await tester.tap(find.text('Apply'));
      await settle(tester, frames: 10);
      await tester.pumpAndSettle();

      expect(
        groups().single.subscription?.url,
        'https://mirror.example/sub/token',
      );
      expect(find.text('A'), findsOneWidget);
    });

    testWidgets('the device id is turned on from the card', (tester) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      await openDetails(tester);

      await tester.ensureVisible(find.text('Send device ID'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Send device ID'));
      await settle(tester, frames: 10);
      await tester.pumpAndSettle();

      expect(groups().single.subscription?.sendsDeviceId, isTrue);
    });

    testWidgets('a name says whose it is and goes back to the provider', (
      tester,
    ) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      await openDetails(tester);
      expect(find.text('Provider · from the provider'), findsOneWidget);
      expect(find.text('Every 12 hours · default'), findsOneWidget);
      expect(find.text('Verqis · default'), findsOneWidget);

      await container
          .read(serversControllerProvider.notifier)
          .renameGroup(groups().single.id, 'Mine');
      await tester.pumpAndSettle();
      expect(find.text('Mine · chosen here'), findsOneWidget);

      await tester.ensureVisible(find.text('Mine · chosen here'));
      await tester.tap(find.text('Mine · chosen here'));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Use the provider's name"));
      await settle(tester, frames: 10);
      await tester.pumpAndSettle();

      expect(groups().single.name, 'Provider');
      expect(find.text('Provider · from the provider'), findsOneWidget);
    });

    testWidgets('a flag leaves the shown name by default', (tester) async {
      subscriptionBody = 'trojan://a@nl.example.org:443?security=tls#%F0%9F%87%B3%F0%9F%87%B1%20Amsterdam';
      await pumpApp(tester);
      await addFromSetup(tester);

      expect(find.text('Amsterdam'), findsOneWidget);
      expect(find.text('🇳🇱 Amsterdam'), findsNothing);
    });

    testWidgets('a region chip keeps its servers and a star adds the '
        'favourites chip', (tester) async {
      subscriptionBody =
          'trojan://a@nl.example.org:443?security=tls#%F0%9F%87%B3%F0%9F%87%B1%20Amsterdam\n'
          'trojan://b@de.example.org:443?security=tls#%F0%9F%87%A9%F0%9F%87%AA%20Berlin\n'
          'trojan://c@jp.example.org:443?security=tls#%F0%9F%87%AF%F0%9F%87%B5%20Tokyo';
      await pumpApp(tester);
      await addFromSetup(tester);

      expect(find.text('All • 3'), findsOneWidget);
      expect(find.text('Europe • 2'), findsOneWidget);
      await tester.tap(find.text('Asia • 1'));
      await tester.pumpAndSettle();

      expect(find.text('Amsterdam'), findsNothing);
      expect(find.text('Tokyo'), findsOneWidget);

      await tester.tap(find.byTooltip('Add to favorites'));
      await tester.pumpAndSettle();

      expect(find.text('Favorites • 1'), findsOneWidget);
      expect(find.byTooltip('Remove from favorites'), findsOneWidget);
    });

    testWidgets('a region chip measures only the servers it keeps', (
      tester,
    ) async {
      subscriptionBody =
          'trojan://a@nl.example.org:443?security=tls#%F0%9F%87%B3%F0%9F%87%B1%20Amsterdam\n'
          'trojan://b@de.example.org:443?security=tls#%F0%9F%87%A9%F0%9F%87%AA%20Berlin\n'
          'trojan://c@jp.example.org:443?security=tls#%F0%9F%87%AF%F0%9F%87%B5%20Tokyo';
      await pumpApp(tester);
      await addFromSetup(tester);
      await tester.tap(find.text('Asia • 1'));
      await tester.pumpAndSettle();
      channel.xrayProbes.clear();

      await tester.tap(find.byTooltip('Measure the servers'));
      await tester.pumpAndSettle();

      expect(channel.xrayProbes, hasLength(1));
      expect(channel.xrayProbes.single, contains('jp.example.org'));
    });

    testWidgets('a search finds a country by its name, on either layout', (
      tester,
    ) async {
      subscriptionBody = [
        for (final (host, flag, city) in [
          ('a', '%F0%9F%87%B3%F0%9F%87%B1', 'Amsterdam'),
          ('b', '%F0%9F%87%A9%F0%9F%87%AA', 'Berlin'),
          ('c', '%F0%9F%87%AF%F0%9F%87%B5', 'Tokyo'),
          ('d', '%F0%9F%87%AB%F0%9F%87%AE', 'Helsinki'),
          ('e', '%F0%9F%87%AB%F0%9F%87%B7', 'Paris'),
        ])
          'trojan://$host@$host.example.org:443?security=tls#$flag%20$city',
      ].join('\n');
      await pumpApp(tester);
      await addFromSetup(tester);

      await tester.enterText(find.byType(AppTextField), 'germ');
      await tester.pumpAndSettle();
      expect(find.text('Berlin'), findsOneWidget);
      expect(find.text('Tokyo'), findsNothing);

      await tester.enterText(find.byType(AppTextField), 'пукь');
      await tester.pumpAndSettle();
      expect(find.text('Berlin'), findsOneWidget);

      await tester.enterText(find.byType(AppTextField), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('Nothing found'), findsOneWidget);
    });

    testWidgets('a choice in the sheet is kept and orders the list', (
      tester,
    ) async {
      subscriptionBody =
          'trojan://b@nl.example.org:443?security=tls#Zeta\n'
          'trojan://a@nl.example.org:443?security=tls#Alpha';
      await pumpApp(tester);
      await addFromSetup(tester);
      expect(
        tester.getTopLeft(find.text('Zeta')).dy,
        lessThan(tester.getTopLeft(find.text('Alpha')).dy),
      );

      await tester.tap(find.byTooltip('Sorting and filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('By name'));
      await settle(tester, frames: 10);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(groups().single.subscription?.view.sort, SubscriptionSort.name);
      expect(
        tester.getTopLeft(find.text('Alpha')).dy,
        lessThan(tester.getTopLeft(find.text('Zeta')).dy),
      );
    });

    testWidgets('the details are folded until asked for', (tester) async {
      await pumpApp(tester);
      await addFromSetup(tester);

      expect(update, findsOneWidget);
      expect(find.text('Send device ID'), findsNothing);

      await openDetails(tester);

      expect(find.text('Send device ID'), findsOneWidget);
    });

    testWidgets('an update by hand says what it changed', (tester) async {
      subscriptionBody =
          'trojan://a@nl.example.org:443?security=tls#A\n'
          'trojan://b@nl.example.org:443?security=tls#B';
      await pumpApp(tester);
      await addFromSetup(tester);
      subscriptionBody =
          'trojan://rotated@nl.example.org:443?security=tls#A\n'
          'trojan://c@nl.example.org:443?security=tls#C';

      await tester.tap(update);
      await settle(tester, frames: 10);

      expect(find.text('Added 1, changed 1, removed 1'), findsOneWidget);

      await openDetails(tester);
      await tester.pumpAndSettle();

      expect(
        find.text('Last update: Added 1, changed 1, removed 1'),
        findsOneWidget,
      );
    });

    testWidgets('its server offers no move and no delete', (tester) async {
      await pumpApp(tester);
      await addFromSetup(tester);

      await tester.longPress(find.text('A'));
      await tester.pumpAndSettle();

      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Move to a group...'), findsNothing);
      expect(find.text('Delete server'), findsNothing);
    });

    testWidgets('the provider\'s support opens outside the app', (
      tester,
    ) async {
      await pumpApp(tester);
      await addFromSetup(tester);
      await openDetails(tester);

      await tester.ensureVisible(find.text('Support'));
      await tester.tap(find.text('Support'));
      await tester.pumpAndSettle();

      expect(opened, [Uri.parse('https://t.me/provider')]);
    });

    testWidgets('the provider\'s announce link opens outside the app', (
      tester,
    ) async {
      announced = const {
        'announce': 'Maintenance at midnight',
        'announce-url': 'https://t.me/provider/7',
      };
      await pumpApp(tester);
      await addFromSetup(tester);
      await openDetails(tester);

      await tester.ensureVisible(find.text('Learn more'));
      await tester.tap(find.text('Learn more'));
      await tester.pumpAndSettle();

      expect(opened, [Uri.parse('https://t.me/provider/7')]);
    });
  });
}

/// A plain [width]×[height] PNG, made the way a camera would not.
const ui.Color _blue = ui.Color(0xFF0000FF);

/// One colour, with [right] over the right half.
Future<Uint8List> _picture(int width, int height, {ui.Color? right}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawRect(
      ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      ui.Paint()..color = const ui.Color(0xFF3366CC),
    );
  if (right != null) {
    canvas.drawRect(
      ui.Rect.fromLTWH(width / 2, 0, width / 2, height.toDouble()),
      ui.Paint()..color = right,
    );
  }
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

const String _accessKey = 'ssh-ed25519 AAAAkeyblob verqis@Test';

const Server _bareServer = Server(
  id: 'a',
  name: 'Bare',
  hostName: '203.0.113.10',
  containers: [],
  credentials: ServerCredentials(userName: 'root', secretData: 'secret'),
);
