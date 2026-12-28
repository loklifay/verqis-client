import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/provider_retry.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/share/issued_configs.dart';
import 'package:verqis_client/features/servers/server_labels.dart';
import 'package:verqis_client/data/config/multihop_codec.dart';
import 'package:verqis_client/data/config/port_forwarding_codec.dart';
import 'package:verqis_client/domain/server/access_limit.dart';
import 'package:verqis_client/domain/server/device_names.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/features/share/clients_list.dart';
import 'package:verqis_client/features/share/clients_providers.dart';
import 'package:verqis_client/features/share/share_providers.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/patches/access_limits_patch.dart';
import 'package:verqis_client/data/install/patches/ipv6_patch.dart';
import 'package:verqis_client/data/install/patches/isolation_patch.dart';
import 'package:verqis_client/data/install/patches/key_expiry_patch.dart';
import 'package:verqis_client/data/ssh/server_clock.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_progress.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

const String _laptop = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _phone = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';

Map<String, Object?> _selfHosted({
  required bool ownDns,
  String? ownAccess,
  bool xray = false,
}) {
  final json = amneziaServerJson(name: 'Мой сервер');
  if (xray) {
    (json['containers']! as List<Object?>).add(
      (xrayIssuedServerJson()['containers']! as List).first,
    );
  }
  json['userName'] = 'root';
  json['password'] = 'secret';
  if (ownDns) json['dns1'] = AmneziaDns.address;
  if (ownAccess != null) {
    final container =
        (json['containers']! as List<Object?>).first! as Map<String, Object?>;
    (container['awg']! as Map<String, Object?>)['last_config'] = jsonEncode({
      ...awgClientConfig(),
      'clientId': ownAccess,
    });
  }
  return json;
}

String _table(List<(String, String)> clients) => jsonEncode([
  for (final (clientId, name) in clients)
    {
      'clientId': clientId,
      'userData': {'clientName': name},
    },
]);

const String _runningAwg =
    'amnezia-awg\tUp 3 hours\t0.0.0.0:55424->55424/udp\n';
const String _runningDns = 'amnezia-dns\tUp 3 hours\t53/udp\n';

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late InMemorySecureStore issued;
  late FakeSshSession session;
  late ProviderContainer container;
  late List<String> copied;

  setUp(() async {
    rootBundle.clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    issued = InMemorySecureStore();
    session = FakeSshSession();
    copied = <String>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });

    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      retry: appProviderRetry,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store, issuedConfigs: issued).overrides,
        sshConnectProvider.overrideWithValue(
          ({
            required String hostName,
            required credentials,
            checkHostKey,
          }) async => session,
        ),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
      ],
    );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    container.dispose();
    await channel.dispose();
  });

  /// The real event loop needs its turns: the list opens an SSH session.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    await tester.pump();
  }

  Future<void> seed(
    List<(String, String)> clients, {
    String handshake = '',
    bool resolver = true,
    bool ownDns = true,
    String awg = _runningAwg,
    String? ownAccess,
    bool xray = false,
    String pool = '',
    List<ForwardingRule> forwarded = const [],
    Map<String, int> grants = const {},
    bool laptopUp = true,
    Map<ServerPatchId, Map<String, Object?>> patches = const {},
  }) async {
    final read = decodeServer(
      id: 'server-1',
      json: _selfHosted(ownDns: ownDns, ownAccess: ownAccess, xray: xray),
    );
    var server = pool.isEmpty && forwarded.isEmpty
        ? read
        : read.withContainer(
            read
                .tunnelContainerNamed('amnezia-awg')!
                .withPatch(
                  ServerPatchId.portForwarding,
                  encodePortForwarding(
                    PortForwarding(
                      rules: forwarded,
                      pool: parsePortList(pool).ranges,
                      grants: grants,
                    ),
                  ),
                ),
          );
    for (final MapEntry(:key, :value) in patches.entries) {
      server = server.withContainer(
        server.tunnelContainerNamed('amnezia-awg')!.withPatch(key, value),
      );
    }
    await store.save(<String, Object?>{
      StorageKeys.serversList: <Object?>[
        encodeServer(server, includeCredentials: true, includeLocalState: true),
      ],
      StorageKeys.defaultServerId: server.id,
    });
    session.containerFiles['/opt/amnezia/awg/clientsTable'] = _table(clients);
    // Without the stock entrypoint beside it, applying a patch is refused.
    session.containerFiles[PatchEntrypoint.script] =
        '#!/bin/bash\ntail -f /dev/null\n';
    session.answer('docker ps -a', stdout: resolver ? '$awg$_runningDns' : awg);
    session.answer(
      'show all',
      stdout:
          '${laptopUp ? 'peer: $_laptop\n  allowed ips: 10.8.1.2/32\n' : ''}'
          '${handshake.isEmpty ? '' : '  latest handshake: $handshake\n'}'
          'peer: $_phone\n'
          '  allowed ips: 10.8.1.3/32\n',
    );
  }

  Future<void> openUsers(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await settle(tester);
    container.read(routerProvider).go(AppRoutes.share);
    await settle(tester);
    await tester.tap(find.text('Users'));
    await settle(tester);
  }

  /// The trash unfolds the hold under the buttons, and the hold revokes.
  Future<void> revoke(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel('Revoke').first);
    await settle(tester);
    final hold = find.widgetWithText(AppHoldButton, 'Revoke');
    await tester.ensureVisible(hold);
    await tester.holdToConfirm(hold);
  }

  Future<void> openStatistics(WidgetTester tester) async {
    // Brought into view first: with a large font the strip sits below the fold.
    final strip = find.bySemanticsLabel('Details and statistics').first;
    await tester.ensureVisible(strip);
    await settle(tester);
    await tester.tap(strip);
    await settle(tester);
  }

  testWidgets('the address of an access is shown without its prefix', (
    tester,
  ) async {
    await seed([(_laptop, 'Laptop')]);

    await openUsers(tester);

    expect(find.text('Address'), findsWidgets);
    expect(find.text('10.8.1.2'), findsOneWidget);
    expect(find.text('10.8.1.2/32'), findsNothing);
  });

  testWidgets('the copy button puts the address on the clipboard', (
    tester,
  ) async {
    await seed([(_laptop, 'Laptop')]);

    await openUsers(tester);
    await tester.tap(find.byIcon(AppIcons.copy).first);
    await settle(tester);

    expect(copied.first, '10.8.1.2');
  });

  group('a container the list cannot read', () {
    testWidgets('one that is not running is said, not taken for no accesses', (
      tester,
    ) async {
      await seed([
        (_laptop, 'Laptop'),
      ], awg: 'amnezia-awg\tExited (0) 2 hours ago\t\n');

      await openUsers(tester);

      expect(
        find.text(
          'The container is not running on the server, '
          'so its accesses cannot be read.',
        ),
        findsOneWidget,
      );
      expect(find.text('Laptop'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('a sibling of the protocol in its place asks for a check', (
      tester,
    ) async {
      await seed([
        (_laptop, 'Laptop'),
      ], awg: 'amnezia-awg2\tUp 3 hours\t0.0.0.0:55424->55424/udp\n');

      await openUsers(tester);

      expect(
        find.textContaining('Another container of this protocol'),
        findsOneWidget,
      );
      expect(find.text('Check the server'), findsOneWidget);
    });

    testWidgets('the second entrance is no stand-in for a stopped one', (
      tester,
    ) async {
      await seed(
        [(_laptop, 'Laptop')],
        awg:
            'amnezia-awg\tExited (0) 2 hours ago\t\n'
            'verqis-awg-alt\tUp 3 hours\t0.0.0.0:55425->55425/udp\n',
      );

      await openUsers(tester);

      expect(find.textContaining('is not running'), findsOneWidget);
      expect(find.text('Check the server'), findsNothing);
    });
  });

  group('presence', () {
    testWidgets('the reference rows are folded until the strip is tapped', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')], handshake: '40 seconds ago');

      await openUsers(tester);

      expect(find.text('Online'), findsNothing);

      await openStatistics(tester);

      expect(find.text('Online'), findsOneWidget);
    });

    testWidgets('an old handshake reads as a time ago', (tester) async {
      await seed([(_laptop, 'Laptop')], handshake: '2 hours, 3 minutes ago');

      await openUsers(tester);
      await openStatistics(tester);

      expect(find.text('2 hours ago'), findsOneWidget);
    });

    testWidgets('an access that never connected says so', (tester) async {
      await seed([(_laptop, 'Laptop')]);

      await openUsers(tester);
      await openStatistics(tester);

      expect(
        find.text('Not connected since the server started'),
        findsOneWidget,
      );
    });

    testWidgets('above the list, how many are online now', (tester) async {
      await seed([
        (_laptop, 'Laptop'),
        (_phone, 'Phone'),
      ], handshake: '1 minute, 5 seconds ago');

      await openUsers(tester);

      expect(find.text('Online: 1 of 2'), findsOneWidget);
    });
  });

  group('reading again', () {
    testWidgets('pulling the list down reads it again', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      await openUsers(tester);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = _table([
        (_laptop, 'Laptop'),
        (_phone, 'Phone'),
      ]);

      await tester.fling(
        find.byType(Scrollable).first,
        const Offset(0, 400),
        1000,
      );
      await settle(tester);

      expect(find.text('Phone'), findsOneWidget);
    });

    testWidgets('the header button reads it again too', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      await openUsers(tester);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = _table([
        (_laptop, 'Laptop'),
        (_phone, 'Phone'),
      ]);

      await tester.tap(find.byTooltip('Read the list again'));
      await settle(tester);

      expect(find.text('Phone'), findsOneWidget);
    });
  });

  group('a server with several protocols', () {
    testWidgets('the list says whose it is and shows another on a tap', (
      tester,
    ) async {
      await seed(
        [(_laptop, 'Laptop')],
        xray: true,
        awg: '${_runningAwg}amnezia-xray\tUp 3 hours\t0.0.0.0:443->443/tcp\n',
      );
      session.containerFiles[clientsTablePath(DockerContainer.xray)] = _table([
        ('xray-client-uuid', 'Tablet'),
      ]);
      session.containerFiles[xrayContainerPaths.config] = jsonEncode({
        'inbounds': [
          {
            'settings': {
              'clients': [
                {'id': 'xray-client-uuid'},
              ],
            },
          },
        ],
      });

      final server = decodeServer(
        id: 'server-1',
        json: _selfHosted(ownDns: true, xray: true),
      );
      final xrayLabel = entranceLabel(
        server,
        server.tunnelContainers.last,
        lookupAppLocalizations(const Locale('en')),
      );

      await openUsers(tester);

      expect(find.text('Laptop'), findsOneWidget);
      expect(find.text(xrayLabel), findsOneWidget);

      await tester.tap(find.text(xrayLabel));
      await settle(tester);

      expect(find.text('Tablet'), findsOneWidget);
      expect(find.text('Laptop'), findsNothing);
    });
  });

  group('names', () {
    testWidgets('an access answers to its name under the zone', (tester) async {
      await seed([(_laptop, 'Laptop')]);

      await openUsers(tester);

      expect(find.text('laptop.internal'), findsOneWidget);
    });

    testWidgets('a name outside latin is shown with its latin one', (
      tester,
    ) async {
      await seed([(_laptop, 'Ноутбук')]);

      await openUsers(tester);

      expect(find.text('ноутбук.internal'), findsOneWidget);
      expect(find.textContaining('noutbuk.internal'), findsOneWidget);
    });

    testWidgets('two accesses of one name are told it is taken', (
      tester,
    ) async {
      await seed([(_laptop, 'Home NAS'), (_phone, 'home  nas')]);

      await openUsers(tester);

      expect(find.text('Taken by another access'), findsNWidgets(2));
    });

    testWidgets('a config pointed at another resolver is warned about', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')], ownDns: false);

      await openUsers(tester);

      expect(find.text('Configs do not ask AmneziaDNS'), findsOneWidget);
      expect(find.text('laptop.internal'), findsOneWidget);
    });

    testWidgets('the warning puts the resolver the scan found to use', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')], ownDns: false);

      await openUsers(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Use AmneziaDNS'));
      await settle(tester);

      final servers = container.read(serversControllerProvider).value!.servers;
      expect(hasAmneziaDns(servers.single), isTrue);
      expect(find.text('Configs do not ask AmneziaDNS'), findsNothing);
    });

    testWidgets('a name typed for the tunnel is what the server keeps', (
      tester,
    ) async {
      await seed([(_laptop, 'Ноутбук (Win11)')]);

      await openUsers(tester);
      await tester.tap(find.bySemanticsLabel('Rename').first);
      await settle(tester);

      expect(find.text('Name in the tunnel'), findsWidgets);
      await tester.enterText(find.byType(TextField).last, 'notebook');
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await settle(tester);

      expect(
        session.containerFiles['/opt/amnezia/awg/clientsTable'],
        contains('notebook'),
      );
      expect(
        session.containerFiles[AmneziaDns.devicesFile],
        contains('notebook.internal. A 10.8.1.2'),
      );
    });

    testWidgets('a name another access holds is refused before it is saved', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop'), (_phone, 'NAS')]);

      await openUsers(tester);
      await tester.tap(find.bySemanticsLabel('Rename').first);
      await settle(tester);
      await tester.enterText(find.byType(TextField).first, 'NAS');
      await tester.tap(find.widgetWithText(AppButton, 'Apply'));
      await settle(tester);

      expect(
        find.text('Another access already answers to this name'),
        findsOneWidget,
      );
    });

    testWidgets('a server without the resolver explains why names are absent', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')], resolver: false);

      await openUsers(tester);

      expect(find.text('Names do not resolve'), findsOneWidget);
      expect(find.text('laptop.internal'), findsNothing);
      expect(find.text('10.8.1.2'), findsOneWidget);
    });
  });

  group('the mark of an access', () {
    testWidgets('it is picked from the card and kept on the server', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      await openUsers(tester);

      await tester.tap(find.bySemanticsLabel('Mark of the access').first);
      await settle(tester);
      await tester.tap(find.byIcon(AppIcons.iconWork));
      await settle(tester);

      expect(
        session.containerFiles['/opt/amnezia/awg/clientsTable'],
        contains('"icon":"work"'),
      );
    });

    testWidgets('no flags are offered for an access', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      await openUsers(tester);

      await tester.tap(find.bySemanticsLabel('Mark of the access').first);
      await settle(tester);

      expect(find.text('Flags'), findsNothing);
    });
  });

  group('handing an access over again', () {
    testWidgets('a peer whose key was never kept offers no link', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);

      await openUsers(tester);

      expect(find.bySemanticsLabel('Copy link'), findsNothing);
    });

    testWidgets('the config kept from the issue brings the two buttons back', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      await openUsers(tester);

      final servers = container.read(serversControllerProvider).value!.servers;
      await container
          .read(issuedConfigsControllerProvider.notifier)
          .remember(
            IssuedAccess(
              serverId: servers.single.id,
              containerName: 'amnezia-awg',
              clientId: _laptop,
            ),
            decodeContainerConfig(<String, Object?>{
              'container': 'amnezia-awg',
              'awg': <String, Object?>{
                'last_config': jsonEncode(awgClientConfig()),
              },
            }),
          );
      await settle(tester);

      expect(find.bySemanticsLabel('Copy link'), findsOneWidget);
    });
  });

  group('the preshared key of the container', () {
    const String containerKey = 'Y29udGFpbmVyIHByZXNoYXJlZCBrZXkgMDAwMDAwMDA=';
    const String phoneKey = 'cGhvbmUgcHJlc2hhcmVkIGtleSBvZiBpdHMgb3duMDA=';
    const String config =
        '[Interface]\nPrivateKey = server\n\n'
        '[Peer]\nPublicKey = $_laptop\nPresharedKey = $containerKey\n'
        'AllowedIPs = 10.8.1.2/32\n\n'
        '[Peer]\nPublicKey = $_phone\nPresharedKey = $phoneKey\n'
        'AllowedIPs = 10.8.1.3/32\n';
    final paths = containerPathsOf(DockerContainer.awg);
    IssuedAccess access([String clientId = _laptop]) => IssuedAccess(
      serverId: container
          .read(serversControllerProvider)
          .value!
          .servers
          .single
          .id,
      containerName: 'amnezia-awg',
      clientId: clientId,
    );

    Future<void> seedKeyed({String? ownAccess, bool bothShare = false}) async {
      await seed([
        (_laptop, 'Laptop'),
        (_phone, 'Phone'),
      ], ownAccess: ownAccess);
      session.containerFiles[paths.config] = bothShare
          ? config.replaceAll(phoneKey, containerKey)
          : config;
      session.containerFiles[paths.sharedPresharedKey] = '$containerKey\n';
    }

    Future<void> keepFile([String clientId = _laptop]) => container
        .read(issuedConfigsControllerProvider.notifier)
        .remember(
          access(clientId),
          decodeContainerConfig(<String, Object?>{
            'container': 'amnezia-awg',
            'awg': <String, Object?>{
              'last_config': jsonEncode({
                ...awgClientConfig(),
                'psk_key': containerKey,
              }),
            },
          }),
        );

    String? keyOf(String peer) =>
        RegExp('PublicKey = ${RegExp.escape(peer)}\nPresharedKey = (\\S+)')
            .firstMatch(session.containerFiles[paths.config] ?? '')?[1];

    String? laptopKey() => keyOf(_laptop);

    Future<void> renew(WidgetTester tester) async {
      final button = find.widgetWithText(AppHoldButton, 'Give it its own key');
      await tester.ensureVisible(button);
      await tester.holdToConfirm(button);
      await settle(tester);
    }

    testWidgets('an access whose file is not kept here is told what to do', (
      tester,
    ) async {
      await seedKeyed();

      await openUsers(tester);

      expect(
        find.text('Preshared key shared with other devices'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Its file is not kept here: issue a new access and revoke this one.',
        ),
        findsOneWidget,
      );
      expect(find.text('Give it its own key'), findsNothing);
    });

    testWidgets('the peer and the kept file get one key of their own', (
      tester,
    ) async {
      await seedKeyed();
      await openUsers(tester);
      await keepFile();
      await settle(tester);

      // One access has the button on its card, not above the list.
      expect(find.text('Give each its own key'), findsNothing);
      await renew(tester);

      final key = laptopKey();
      final kept = container
          .read(issuedConfigsControllerProvider)
          .value![access()];
      expect(key, isNot(containerKey));
      expect(kept!.protocolConfig.client['psk_key'], key);
      expect(
        session.containerFiles[paths.config],
        contains('PresharedKey = $phoneKey'),
      );
      expect(
        find.text('Preshared key shared with other devices'),
        findsNothing,
      );
      expect(find.text('Needs the updated file'), findsOneWidget);
    });

    testWidgets('a kept file that cannot be written gives the server its key '
        'back', (tester) async {
      await seedKeyed();
      await openUsers(tester);
      await keepFile();
      await settle(tester);
      issued.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      await renew(tester);

      expect(laptopKey(), containerKey);
      expect(
        find.text('Preshared key shared with other devices'),
        findsOneWidget,
      );
      expect(find.text('Needs the updated file'), findsNothing);
    });

    testWidgets('this device takes the new key into its own config', (
      tester,
    ) async {
      await seedKeyed(ownAccess: _laptop);
      await openUsers(tester);

      await renew(tester);

      final own = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single
          .containers
          .single;
      expect(laptopKey(), isNot(containerKey));
      expect(own.protocolConfig.client['psk_key'], laptopKey());
      expect(find.text('Needs the updated file'), findsNothing);
    });

    testWidgets('one press above the list gives every access its own key', (
      tester,
    ) async {
      await seedKeyed(ownAccess: _laptop, bothShare: true);
      await openUsers(tester);
      await keepFile(_phone);
      await settle(tester);

      expect(find.text('Accesses on the shared key: 2'), findsOneWidget);
      await tester.holdToConfirm(
        find.widgetWithText(AppHoldButton, 'Give each its own key'),
      );
      await settle(tester);

      final keys = {keyOf(_laptop), keyOf(_phone)};
      expect(keys, hasLength(2));
      expect(keys, isNot(contains(containerKey)));
      expect(
        container
            .read(issuedConfigsControllerProvider)
            .value![access(_phone)]!
            .protocolConfig
            .client['psk_key'],
        keyOf(_phone),
      );
      expect(find.text('Accesses on the shared key: 2'), findsNothing);
      expect(find.text('Needs the updated file'), findsOneWidget);
    });
  });

  group('adding IPv6', () {
    final strings = lookupAppLocalizations(const Locale('en'));
    final paths = containerPathsOf(DockerContainer.awg);
    const ipv6 = 'fd12:3456:789a::a08:102';
    const config =
        '[Interface]\nPrivateKey = server\n\n'
        '[Peer]\nPublicKey = $_laptop\nPresharedKey = own\n'
        'AllowedIPs = 10.8.1.2/32\n';
    const Map<ServerPatchId, Map<String, Object?>> patched = {
      ServerPatchId.ipv6: {Ipv6Patch.prefixKey: 'fd12:3456:789a'},
    };
    IssuedAccess access() => IssuedAccess(
      serverId: container
          .read(serversControllerProvider)
          .value!
          .servers
          .single
          .id,
      containerName: 'amnezia-awg',
      clientId: _laptop,
    );

    Future<void> openWith(
      WidgetTester tester, {
      Map<ServerPatchId, Map<String, Object?>> patches = patched,
      String? ownAccess,
      bool kept = true,
    }) async {
      await seed([(_laptop, 'Laptop')], ownAccess: ownAccess, patches: patches);
      session.containerFiles[paths.config] = config;
      session.answer(
        'ip -6 addr show dev',
        stdout: '    inet6 fd12:3456:789a::1/64 scope global\n',
      );
      await openUsers(tester);
      if (!kept) return;
      await container
          .read(issuedConfigsControllerProvider.notifier)
          .remember(
            access(),
            decodeContainerConfig(<String, Object?>{
              'container': 'amnezia-awg',
              'awg': <String, Object?>{
                'last_config': jsonEncode({
                  ...awgClientConfig(),
                  'config': '[Interface]\nAddress = 10.8.1.2/32\n',
                }),
              },
            }),
          );
      await settle(tester);
    }

    Future<void> press(WidgetTester tester) async {
      final button = find.text(strings.clientsAddIpv6);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await settle(tester);
      await settle(tester);
    }

    testWidgets('the peer and the kept file get the same address', (
      tester,
    ) async {
      await openWith(tester);

      await press(tester);

      final client = container
          .read(issuedConfigsControllerProvider)
          .value![access()]!
          .protocolConfig
          .client;
      expect(
        session.containerFiles[paths.config],
        contains('AllowedIPs = 10.8.1.2/32, $ipv6/128\n'),
      );
      expect(client['client_ip'], '10.8.1.2, $ipv6');
      expect(client['config'], contains('Address = 10.8.1.2/32, $ipv6/128'));
      expect(find.text('Needs the updated file'), findsOneWidget);
      expect(find.text(strings.clientsAddIpv6), findsNothing);
    });

    testWidgets('a kept file that cannot be written gives the server its peer '
        'back', (tester) async {
      await openWith(tester);
      issued.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      await press(tester);

      expect(session.containerFiles[paths.config], config);
      expect(find.text('Needs the updated file'), findsNothing);
      expect(find.text(strings.clientsAddIpv6), findsOneWidget);
    });

    testWidgets('this device takes the address into its own config', (
      tester,
    ) async {
      await openWith(tester, ownAccess: _laptop, kept: false);

      await press(tester);

      final own = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single
          .containers
          .single;
      expect(own.protocolConfig.client['client_ip'], '10.8.1.2, $ipv6');
      expect(find.text('Needs the updated file'), findsNothing);
    });

    testWidgets('an isolated access is cut off over IPv6 as well', (
      tester,
    ) async {
      await openWith(
        tester,
        patches: {
          ...patched,
          ServerPatchId.isolation: encodeIsolatedAddresses([
            '10.8.1.2',
            '10.8.1.9',
          ]),
        },
      );

      await press(tester);

      final hook = session
          .containerFiles[PatchEntrypoint.hookPath(ServerPatchId.isolation)];
      expect(hook, contains('ip6tables -I FORWARD 1 -i wg0 -o wg0 -s $ipv6'));
      expect(hook, contains('-s 10.8.1.9'));
    });

    testWidgets('a speed limit names the address too', (tester) async {
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');
      await openWith(tester, kept: false, ownAccess: _laptop);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode([
        {
          'clientId': _laptop,
          'userData': {'clientName': 'Laptop', 'rateKbits': 20000},
        },
      ]);

      await press(tester);

      expect(
        session.containerFiles[AccessLimitsPatch.limitsPath],
        '$_laptop 0 month 20000 10.8.1.2 $ipv6\n',
      );
    });

    testWidgets('it is not offered where it would change nothing, or leak', (
      tester,
    ) async {
      await openWith(tester, kept: false);
      expect(find.text(strings.clientsAddIpv6), findsNothing);

      final client = container
          .read(clientsControllerProvider(access().serverId, 'amnezia-awg'))
          .value!
          .clients
          .single;
      final entrance = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single
          .containers
          .single;
      bool offered(ContainerConfig container) =>
          canAddIpv6(client, container: container, isOwn: true, stored: false);
      expect(offered(entrance), isTrue);
      expect(offered(entrance.withoutPatch(ServerPatchId.ipv6)), isFalse);
      expect(
        offered(
          entrance.withPatch(
            ServerPatchId.multihop,
            encodeMultihop(
              const MultihopLink(
                exitServerId: 'exit',
                exitContainer: 'amnezia-awg2',
                exitClientId: _phone,
                address: '10.9.0.7',
                config: '[Interface]\n',
                packetCost: 80,
                addresses: ['10.8.1.2'],
              ),
            ),
          ),
        ),
        isFalse,
      );
    });
  });

  group('isolation', () {
    String isolationHook() =>
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.isolation,
        )] ??
        '';

    testWidgets('the switch cuts this access off from the others', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop'), (_phone, 'Phone')]);

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.byType(AppSwitch).first);
      await settle(tester);

      expect(isolationHook(), contains(IsolationPatch.tag));
      expect(isolationHook(), contains('10.8.1.2'));
      expect(isolationHook(), isNot(contains('10.8.1.3')));
    });

    testWidgets('one the server holds only in part is laid again whole', (
      tester,
    ) async {
      await seed(
        [(_laptop, 'Laptop')],
        patches: {
          ServerPatchId.isolation: encodeIsolatedAddresses([
            '10.8.1.2',
            'fd42::2',
          ]),
        },
      );
      // As an older client left it: a rule for IPv4 alone.
      session.answer(
        ' iptables -S FORWARD',
        stdout:
            '-A FORWARD -m comment '
            '--comment "${IsolationPatch.tag}:amnezia-awg:10.8.1.2:" -j DROP\n',
      );
      await openUsers(tester);
      await openStatistics(tester);
      await settle(tester);

      expect(
        find.text('Isolation is not fully in effect on the server'),
        findsOneWidget,
      );
      final apply = find.text('Apply on the server');
      await tester.ensureVisible(apply);
      await tester.tap(apply);
      await settle(tester);

      expect(isolationHook(), contains('ip6tables -I FORWARD 1'));
      expect(isolationHook(), contains('fd42::2'));
    });

    testWidgets('turning it off lets the access back in', (tester) async {
      await seed([(_laptop, 'Laptop')]);

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.byType(AppSwitch).first);
      await settle(tester);
      await tester.tap(find.byType(AppSwitch).first);
      await settle(tester);

      expect(
        session.commands.any(
          (command) =>
              command.contains('rm -f') &&
              command.contains(
                PatchEntrypoint.hookPath(ServerPatchId.isolation),
              ),
        ),
        isTrue,
      );
    });

    testWidgets('the list stays on screen while the server is told', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop'), (_phone, 'Phone')]);
      await openUsers(tester);

      await revoke(tester);
      await tester.pump();

      expect(find.byType(AppProgress), findsNothing);
      expect(find.text('Phone'), findsOneWidget);
    });

    testWidgets('revoking an access takes its rule with it', (tester) async {
      await seed([(_laptop, 'Laptop')]);

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.byType(AppSwitch).first);
      await settle(tester);
      session.commands.clear();

      await revoke(tester);
      await settle(tester);

      expect(
        session.commands.any(
          (command) =>
              command.contains('rm -f') &&
              command.contains(
                PatchEntrypoint.hookPath(ServerPatchId.isolation),
              ),
        ),
        isTrue,
      );
    });
  });

  /// A machine that publishes with Docker, so the patch can be applied.
  void answerDocker() => session
    ..answer('command -v systemctl', stdout: '/usr/bin/systemctl\n')
    ..answer('-C dockerd', stdout: '/usr/bin/dockerd -H fd://\n')
    ..answer('go build', stdout: 'portmap-built')
    // The probe finds the pool where the record says it is.
    ..answer(
      'iptables -t nat -S PREROUTING',
      stdout:
          '-A PREROUTING -m comment '
          '--comment "verqis-forward:amnezia-awg:pool"\n',
    )
    ..answer('pgrep -f', stdout: 'running\n');

  group('a list left while the server is told', () {
    final strings = lookupAppLocalizations(const Locale('en'));

    Map<String, Object?> settingsOf(
      ServerPatchId id, {
      String entrance = 'amnezia-awg',
    }) =>
        container
            .read(serversControllerProvider)
            .value
            ?.servers
            .single
            .tunnelContainerNamed(entrance)
            ?.settingsOfPatch(id) ??
        const {};

    Future<void> leaveDuring(
      WidgetTester tester,
      Future<void> Function() press,
    ) async {
      final answered = Completer<void>();
      session.hold(RegExp('.'), answered.future);
      await press();
      await settle(tester);
      await tester.tap(find.text(strings.shareTabConnection));
      await settle(tester);
      expect(find.byType(ClientsList), findsNothing);
      answered.complete();
      await settle(tester);
      await settle(tester);
    }

    /// The switch [title] stands by, once it has read the patches.
    Future<Finder> switchOf(WidgetTester tester, String title) async {
      final tile = find.widgetWithText(AppSwitchTile, title);
      for (var round = 0; round < 10; round++) {
        if (tester.widget<AppSwitchTile>(tile).onChanged != null) break;
        await settle(tester);
      }
      await tester.ensureVisible(tile);
      await settle(tester);
      return find.descendant(of: tile, matching: find.byType(AppSwitch));
    }

    testWidgets('an isolation is recorded', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      await openUsers(tester);
      await openStatistics(tester);

      final pressed = await switchOf(tester, strings.clientsIsolate);
      await leaveDuring(tester, () => tester.tap(pressed));

      expect(decodeIsolatedAddresses(settingsOf(ServerPatchId.isolation)), [
        '10.8.1.2',
      ]);
      expect(find.text(strings.clientsIsolationSaved), findsOneWidget);
    });

    testWidgets('a grant of ports is recorded', (tester) async {
      answerDocker();
      await seed([(_laptop, 'Laptop')], pool: '20000-20010');
      await openUsers(tester);
      await openStatistics(tester);

      final pressed = await switchOf(tester, strings.screenPortForwarding);
      await leaveDuring(tester, () => tester.tap(pressed));

      expect(
        decodePortForwarding(settingsOf(ServerPatchId.portForwarding))
            .grants
            .keys,
        ['10.8.1.2'],
      );
      expect(find.text(strings.portForwardingSaved), findsOneWidget);
    });

    testWidgets('a deadline is recorded', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Deadline'));
      await settle(tester);

      await leaveDuring(tester, () => tester.tap(find.text('In a week')));

      expect(
        decodeKeyExpiryDeadlines(settingsOf(ServerPatchId.keyExpiry)).keys,
        [_laptop],
      );
      expect(find.text(strings.clientsExpirySaved), findsOneWidget);
    });

    testWidgets('a quota is recorded', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Quota'));
      await settle(tester);

      await leaveDuring(tester, () => tester.tap(find.text('5 GB')));

      expect(decodeAccessLimits(settingsOf(ServerPatchId.accessLimits)).keys, [
        _laptop,
      ]);
    });

    testWidgets('a shared ceiling is recorded', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');
      await openUsers(tester);
      await tester.tap(find.text('Shared ceiling'));
      await settle(tester);

      await leaveDuring(tester, () => tester.tap(find.text('100 Mbit/s')));

      expect(
        decodeContainerCeiling(settingsOf(ServerPatchId.accessLimits)),
        100000,
      );
    });

    testWidgets('a limit told again is recorded', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode([
        {
          'clientId': _laptop,
          'userData': {
            'clientName': 'Laptop',
            'quotaBytes': 1 << 30,
            'quotaPeriod': 'month',
          },
        },
      ]);
      await openUsers(tester);

      await leaveDuring(
        tester,
        () => tester.tap(find.text('Apply on the server')),
      );

      expect(decodeAccessLimits(settingsOf(ServerPatchId.accessLimits)).keys, [
        _laptop,
      ]);
      expect(find.text(strings.clientsConditionsApplied), findsOneWidget);
    });

    testWidgets('a deadline told again is recorded', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode([
        {
          'clientId': _laptop,
          'userData': {
            'clientName': 'Laptop',
            'expiresAt': DateTime.now()
                .toUtc()
                .add(const Duration(days: 7))
                .toIso8601String(),
          },
        },
      ]);
      await openUsers(tester);

      await leaveDuring(
        tester,
        () => tester.tap(find.text('Apply on the server')),
      );

      expect(
        decodeKeyExpiryDeadlines(settingsOf(ServerPatchId.keyExpiry)).keys,
        [_laptop],
      );
      expect(find.text(strings.clientsConditionsApplied), findsOneWidget);
    });

    testWidgets('a name is kept by the server', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      await openUsers(tester);
      await tester.tap(find.bySemanticsLabel('Rename').first);
      await settle(tester);
      await tester.enterText(find.byType(TextField).first, 'Desk');

      await leaveDuring(
        tester,
        () => tester.tap(find.widgetWithText(AppButton, 'Apply')),
      );

      expect(
        session.containerFiles['/opt/amnezia/awg/clientsTable'],
        contains('Desk'),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('an hour of the sweep is recorded', (tester) async {
      await seed(
        [(_laptop, 'Laptop')],
        xray: true,
        awg: '${_runningAwg}amnezia-xray\tUp 3 hours\t0.0.0.0:443->443/tcp\n',
      );
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.containerFiles[clientsTablePath(
        DockerContainer.xray,
      )] = jsonEncode([
        {
          'clientId': 'xray-client-uuid',
          'userData': {
            'clientName': 'Tablet',
            'expiresAt': DateTime.now()
                .toUtc()
                .add(const Duration(days: 7))
                .toIso8601String(),
          },
        },
      ]);
      final servers = decodeServer(
        id: 'server-1',
        json: _selfHosted(ownDns: true, xray: true),
      );
      final entrance = servers.tunnelContainers.last;
      await openUsers(tester);
      await tester.tap(find.text(entranceLabel(servers, entrance, strings)));
      await settle(tester);
      await openStatistics(tester);
      final row = find.text(strings.clientsSweepHour);
      await tester.ensureVisible(row);
      await settle(tester);
      await tester.tap(row);
      await settle(tester);
      final hour = find.text('09:00');
      await tester.ensureVisible(hour);
      await settle(tester);

      await leaveDuring(tester, () => tester.tap(hour));

      expect(
        decodeKeyExpiryHour(
          settingsOf(ServerPatchId.keyExpiry, entrance: entrance.containerName),
        ),
        9,
      );
      expect(find.text(strings.clientsExpirySaved), findsOneWidget);
    });
  });

  String forwardingHook() =>
      session.containerFiles[PatchEntrypoint.hookPath(
        ServerPatchId.portForwarding,
      )] ??
      '';

  group('port forwarding of an access', () {
    final strings = lookupAppLocalizations(const Locale('en'));

    Finder portSwitch() => find.descendant(
      of: find.widgetWithText(AppSwitchTile, strings.screenPortForwarding),
      matching: find.byType(AppSwitch),
    );

    /// After the patches are read: the switch waits for them.
    Future<void> turnOn(WidgetTester tester) async {
      for (var round = 0; round < 10; round++) {
        final tile = tester.widget<AppSwitchTile>(
          find.widgetWithText(AppSwitchTile, strings.screenPortForwarding),
        );
        if (tile.onChanged != null) break;
        await settle(tester);
      }
      await tester.ensureVisible(portSwitch());
      await tester.tap(portSwitch());
    }

    testWidgets('without a pool, it says where to set one', (tester) async {
      await seed([(_laptop, 'Laptop')]);

      await openUsers(tester);
      await openStatistics(tester);

      expect(find.text(strings.clientsPortForwardingNoPool), findsOneWidget);
    });

    testWidgets('the switch grants three ports, and another number is typed '
        'in rather than offered', (tester) async {
      answerDocker();
      await seed([(_laptop, 'Laptop')], pool: '20000-20010');

      await openUsers(tester);
      await openStatistics(tester);
      await turnOn(tester);
      await settle(tester);

      expect(forwardingHook(), contains('10.8.1.2 3'));

      // The segments come with the grant the server took.
      for (var round = 0; round < 10; round++) {
        if (find
            .text(strings.clientsPortForwardingOther)
            .evaluate()
            .isNotEmpty) {
          break;
        }
        await settle(tester);
      }
      await tester.ensureVisible(find.text(strings.clientsPortForwardingOther));
      await tester.tap(find.text(strings.clientsPortForwardingOther));
      await settle(tester);
      await tester.enterText(find.byType(EditableText).last, '12');
      await tester.tap(find.widgetWithText(AppButton, strings.commonApply));
      await settle(tester);

      expect(forwardingHook(), contains('10.8.1.2 12'));
    });
  });

  group('revoking', () {
    const String tablet = 'AsDfGhJkLqWeRtYuIoPzXcVbNm1234567890AsDfG=';
    final revoking = find.text('Revoking the access...');

    String configPath() => containerPathsOf(DockerContainer.awg).config;

    Future<void> seedThree() async {
      await seed([(_laptop, 'Laptop'), (_phone, 'Phone'), (tablet, 'Tablet')]);
      session.containerFiles[configPath()] = [
        '[Interface]\nPrivateKey = server\n',
        for (final (index, key) in [_laptop, _phone, tablet].indexed)
          '[Peer]\nPublicKey = $key\nAllowedIPs = 10.8.1.${index + 2}/32\n',
      ].join('\n');
    }

    Future<void> revokeCard(WidgetTester tester, String name) async {
      final card = find.ancestor(
        of: find.text(name),
        matching: find.byType(AppCard),
      );
      await tester.tap(
        find.descendant(of: card, matching: find.bySemanticsLabel('Revoke')),
      );
      await settle(tester);
      final hold = find.widgetWithText(AppHoldButton, 'Revoke');
      await tester.ensureVisible(hold);
      await tester.holdToConfirm(hold);
    }

    testWidgets('what is revoked during a write goes after it in one write', (
      tester,
    ) async {
      await seedThree();
      await openUsers(tester);
      final syncing = Completer<void>();
      session.hold('syncconf', syncing.future);

      await revokeCard(tester, 'Laptop');
      await revokeCard(tester, 'Phone');
      await revokeCard(tester, 'Tablet');
      expect(revoking, findsNWidgets(3));

      syncing.complete();
      await settle(tester);

      final writes = [
        for (final upload in session.containerUploads)
          if (upload.path == configPath()) upload.text,
      ];
      expect(writes, hasLength(2));
      expect(writes.first, isNot(contains(_laptop)));
      expect(writes.last, isNot(contains(_phone)));
      expect(writes.last, isNot(contains(tablet)));
      expect(find.text('Laptop'), findsNothing);
      expect(find.text('Tablet'), findsNothing);
    });

    testWidgets('a refused revoke keeps the list and says why', (tester) async {
      await seedThree();
      await openUsers(tester);
      session.failWith(
        'syncconf',
        const SshFailure(SshFailureReason.sudoRequired),
      );

      await revokeCard(tester, 'Laptop');
      await settle(tester);

      expect(find.text('The account needs sudo rights.'), findsOneWidget);
      expect(find.text('The list could not be read'), findsNothing);
      expect(find.text('Laptop'), findsOneWidget);
      expect(revoking, findsNothing);
    });

    group('ports forwarded to the access', () {
      ForwardingRule ruleTo(String address, int port) => ForwardingRule(
        id: 'to-$address',
        name: 'Rule',
        ports: [PortRange(port, port)],
        protocol: ForwardedProtocol.tcp,
        targetAddress: address,
        createdAt: DateTime.utc(2026, 12, 7),
      );

      PortForwarding recorded() => decodePortForwarding(
        container
                .read(serversControllerProvider)
                .value
                ?.servers
                .single
                .tunnelContainerNamed('amnezia-awg')
                ?.settingsOfPatch(ServerPatchId.portForwarding) ??
            const {},
      );

      Future<void> seedForwarded({bool laptopUp = true}) async {
        answerDocker();
        await seed(
          [(_laptop, 'Laptop'), (_phone, 'Phone')],
          pool: '20000-20010',
          forwarded: [ruleTo('10.8.1.2', 51413), ruleTo('10.8.1.3', 51414)],
          grants: {'10.8.1.2': 3, '10.8.1.3': 1},
          laptopUp: laptopUp,
        );
        session.containerFiles[configPath()] = [
          '[Interface]\nPrivateKey = server\n',
          for (final (index, key) in [_laptop, _phone].indexed)
            '[Peer]\nPublicKey = $key\nAllowedIPs = 10.8.1.${index + 2}/32\n',
        ].join('\n');
      }

      testWidgets('are closed before the peer goes, its grant with them', (
        tester,
      ) async {
        await seedForwarded();
        await openUsers(tester);

        await revokeCard(tester, 'Laptop');
        await settle(tester);

        expect(recorded().rules.map((rule) => rule.targetAddress), [
          '10.8.1.3',
        ]);
        expect(recorded().grants, {'10.8.1.3': 1});
        expect(forwardingHook(), isNot(contains('10.8.1.2')));
        expect(forwardingHook(), contains('10.8.1.3'));
        final written = [
          for (final upload in session.containerUploads) upload.path,
        ];
        expect(
          written.indexOf(
            PatchEntrypoint.hookPath(ServerPatchId.portForwarding),
          ),
          lessThan(written.indexOf(configPath())),
        );
        expect(session.containerFiles[configPath()], isNot(contains(_laptop)));
      });

      testWidgets(
        'of a paused one are found by the config, not the interface',
        (tester) async {
          await seedForwarded(laptopUp: false);
          session.containerFiles[configPath()] = commentPeerSection(
            session.containerFiles[configPath()]!,
            _laptop,
          );
          session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode([
            {
              'clientId': _laptop,
              'userData': {'clientName': 'Laptop', 'paused': true},
            },
            {
              'clientId': _phone,
              'userData': {'clientName': 'Phone'},
            },
          ]);
          await openUsers(tester);

          await revokeCard(tester, 'Laptop');
          await settle(tester);

          expect(recorded().grants, {'10.8.1.3': 1});
          expect(recorded().rules, hasLength(1));
        },
      );

      testWidgets('that would not close keep the access, and say why', (
        tester,
      ) async {
        await seedForwarded();
        await openUsers(tester);
        session.failWith(
          PatchEntrypoint.hookPath(ServerPatchId.portForwarding),
          const SshFailure(SshFailureReason.sudoRequired),
        );

        await revokeCard(tester, 'Laptop');
        await settle(tester);

        expect(find.text('The account needs sudo rights.'), findsOneWidget);
        expect(find.text('Laptop'), findsOneWidget);
        expect(session.containerFiles[configPath()], contains(_laptop));
        expect(recorded().rules, hasLength(2));
      });

      testWidgets('are named above the button that revokes', (tester) async {
        await seedForwarded();
        await openUsers(tester);

        await tester.tap(find.bySemanticsLabel('Revoke').first);
        await settle(tester);

        expect(
          find.text('The ports forwarded to it close too: 51413'),
          findsOneWidget,
        );
        expect(find.textContaining('51414'), findsNothing);
      });
    });

    testWidgets('a list opened again shows the last read while it is read', (
      tester,
    ) async {
      await seedThree();
      await openUsers(tester);
      await tester.tap(find.text('Connection'));
      await settle(tester);
      final scanning = Completer<void>();
      session.hold('docker ps', scanning.future);

      await tester.tap(find.text('Users'));
      await settle(tester);

      expect(find.byType(AppProgress), findsOneWidget);
      expect(find.text('Phone'), findsOneWidget);

      scanning.complete();
      await settle(tester);

      expect(find.byType(AppProgress), findsNothing);
      expect(find.text('Phone'), findsOneWidget);
    });
  });

  group('holding an access', () {
    final paused = find.widgetWithText(AppStatusLine, 'Access is paused');

    const String config =
        '[Interface]\nPrivateKey = server\n\n'
        '[Peer]\nPublicKey = $_laptop\nAllowedIPs = 10.8.1.2/32\n';

    String peerConfig() =>
        session.containerFiles[containerPathsOf(DockerContainer.awg).config] ??
        '';

    testWidgets('the button takes the peer out and the card says so', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles[containerPathsOf(DockerContainer.awg).config] =
          config;

      await openUsers(tester);
      await tester.tap(find.bySemanticsLabel('Pause'));
      await settle(tester);

      // The peer is commented out and keeps its address and key.
      expect(peerConfig(), contains('#PublicKey = $_laptop'));
      expect(paused, findsOneWidget);
      expect(find.bySemanticsLabel('Let back in'), findsOneWidget);
    });

    testWidgets('the same button puts it back', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles[containerPathsOf(DockerContainer.awg).config] =
          config;

      await openUsers(tester);
      await tester.tap(find.bySemanticsLabel('Pause'));
      await settle(tester);
      await tester.tap(find.bySemanticsLabel('Let back in'));
      await settle(tester);

      expect(peerConfig(), config);
      expect(paused, findsNothing);
    });

    testWidgets('extending a deadline does not let a held access back in', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.containerFiles[containerPathsOf(DockerContainer.awg).config] =
          config;

      await openUsers(tester);
      await tester.tap(find.bySemanticsLabel('Pause'));
      await settle(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Deadline'));
      await settle(tester);
      await tester.tap(find.text('In a week'));
      await settle(tester);

      expect(peerConfig(), contains('#PublicKey = $_laptop'));
      expect(paused, findsOneWidget);
    });

    testWidgets('the toast of a pause lets the access back in', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles[containerPathsOf(DockerContainer.awg).config] =
          config;

      await openUsers(tester);
      await tester.tap(find.bySemanticsLabel('Pause'));
      await settle(tester);
      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester);

      expect(peerConfig(), config);
      expect(paused, findsNothing);
    });

    testWidgets("this device's own access is paused only by a hold", (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')], ownAccess: _laptop);
      session.containerFiles[containerPathsOf(DockerContainer.awg).config] =
          config;

      await openUsers(tester);
      await tester.tap(find.bySemanticsLabel('Pause'));
      await settle(tester);

      expect(peerConfig(), config);
      expect(find.textContaining('goes offline too'), findsOneWidget);
      final hold = find.widgetWithText(AppHoldButton, 'Pause');
      await tester.ensureVisible(hold);
      await tester.holdToConfirm(
        hold,
        duration: AppHoldButton.holdDuration ~/ 3,
      );
      await settle(tester);
      expect(peerConfig(), config);

      await tester.holdToConfirm(hold);
      await settle(tester);
      expect(peerConfig(), contains('#PublicKey = $_laptop'));
    });
  });

  group('deadlines', () {
    /// The table as the server holds it, with a deadline on the first access.
    String datedTable(DateTime deadline) => jsonEncode([
      {
        'clientId': _laptop,
        'userData': {
          'clientName': 'Laptop',
          'expiresAt': deadline.toUtc().toIso8601String(),
        },
      },
    ]);

    String scheduleOnServer() {
      for (final upload in session.containerUploads) {
        if (upload.path == KeyExpiryPatch.schedulePath) return upload.text;
      }
      return '';
    }

    /// What `date -u +%s` prints on a server whose clock is [ahead] of this one.
    String serverClockAhead(Duration ahead) =>
        '${DateTime.now().add(ahead).millisecondsSinceEpoch ~/ 1000}\n';

    testWidgets('accesses the server does not hold are one press away', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop'), (_phone, 'Phone')]);
      final table = [
        ...jsonDecode(
          datedTable(DateTime.now().toUtc().add(const Duration(days: 7))),
        ) as List<Object?>,
        ...jsonDecode(_table([(_phone, 'Phone')])) as List<Object?>,
      ];
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode(
        table,
      );
      await openUsers(tester);
      expect(find.text('Phone'), findsOneWidget);

      await tester.tap(find.text('Need attention: 1'));
      await tester.pump();
      expect(find.text('Laptop'), findsOneWidget);
      expect(find.text('Phone'), findsNothing);

      await tester.tap(find.text('Need attention: 1'));
      await tester.pump();
      expect(find.text('Phone'), findsOneWidget);
    });

    test('an access counts once, and not while it is on its way', () {
      final late = ServerClient(
        clientId: _laptop,
        name: 'Laptop',
        expiresAt: DateTime.utc(2027),
        limit: const AccessLimit(quotaBytes: 1 << 30),
      );
      const fine = ServerClient(clientId: _phone, name: 'Phone');
      ClientsView view({
        Set<String> settling = const {},
        Set<String> revoking = const {},
      }) => ClientsView(
        clients: [late, fine],
        names: DeviceNames.empty,
        hasResolver: false,
        settling: settling,
        revoking: revoking,
      );

      expect(view().needingAttention, [late]);
      expect(view(settling: {_laptop}).needingAttention, isEmpty);
      expect(view(revoking: {_laptop}).needingAttention, isEmpty);
    });

    testWidgets('a day that is coming is counted down on the card', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = datedTable(
        DateTime.now().toUtc().add(const Duration(days: 7)),
      );
      session.containerFiles[KeyExpiryPatch.schedulePath] =
          '${DateTime.now().toUtc().add(const Duration(days: 7)).millisecondsSinceEpoch ~/ 1000} $_laptop';

      await openUsers(tester);

      expect(find.textContaining('Expires in'), findsOneWidget);
      expect(
        find.textContaining('The server does not know about this deadline'),
        findsNothing,
      );
    });

    testWidgets('a deadline the server never heard of is named', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = datedTable(
        DateTime.now().toUtc().add(const Duration(days: 7)),
      );

      await openUsers(tester);

      expect(
        find.textContaining('The server does not know about this deadline'),
        findsOneWidget,
      );
      // No systemd is no reason to refuse: the agent container times the sweep.
      expect(find.textContaining('systemd'), findsNothing);
      expect(find.text('Apply on the server'), findsOneWidget);
    });

    testWidgets('a server clock hours off is shown beside the deadline', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = datedTable(
        DateTime.now().toUtc().add(const Duration(days: 7)),
      );
      session.answer(
        serverClockCommand,
        stdout: serverClockAhead(const Duration(hours: 3)),
      );

      await openUsers(tester);

      expect(find.textContaining('goes by its clock'), findsOneWidget);
    });

    testWidgets('a server clock within the hour is not mentioned', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = datedTable(
        DateTime.now().toUtc().add(const Duration(days: 7)),
      );
      session.answer(
        serverClockCommand,
        stdout: serverClockAhead(const Duration(minutes: 40)),
      );

      await openUsers(tester);

      expect(find.textContaining('Expires in'), findsOneWidget);
      expect(find.textContaining('goes by its clock'), findsNothing);
    });

    testWidgets('an access the server put out reads as expired', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = datedTable(
        DateTime.now().toUtc().subtract(const Duration(days: 1)),
      );
      session.containerFiles[containerPathsOf(DockerContainer.awg)
          .config] = commentPeerSection(
        '[Interface]\nPrivateKey = server\n\n'
        '[Peer]\nPublicKey = $_laptop\nAllowedIPs = 10.8.1.2/32\n',
        _laptop,
      );

      await openUsers(tester);

      expect(find.textContaining('Expired'), findsOneWidget);
    });

    testWidgets('extending an expired access puts the same peer back', (
      tester,
    ) async {
      const config =
          '[Interface]\nPrivateKey = server\n\n'
          '[Peer]\nPublicKey = $_laptop\nAllowedIPs = 10.8.1.2/32\n';
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = datedTable(
        DateTime.now().toUtc().subtract(const Duration(days: 1)),
      );
      session.containerFiles[containerPathsOf(DockerContainer.awg)
          .config] = commentPeerSection(
        config,
        _laptop,
      );

      await openUsers(tester);
      await tester.tap(find.textContaining('Expired'));
      await settle(tester);
      await tester.tap(find.text('In a week'));
      await settle(tester);

      // The same peer, with the address and key the other end's config names.
      expect(
        session.containerFiles[containerPathsOf(DockerContainer.awg).config],
        config,
      );
      expect(
        session.commands.any((command) => command.contains('syncconf')),
        isTrue,
      );
    });

    testWidgets('giving one writes it down and tells the server', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Deadline'));
      await settle(tester);
      await tester.tap(find.text('In a week'));
      await settle(tester);

      expect(
        session.containerUploads
            .where((upload) => upload.path.endsWith('clientsTable'))
            .last
            .text,
        contains('expiresAt'),
      );
      expect(scheduleOnServer(), contains(_laptop));
      expect(
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.keyExpiry,
        )],
        isNotNull,
      );
      expect(
        session.commands.join(),
        contains(
          PatchHostHooks.schedulePath('amnezia-awg', ServerPatchId.keyExpiry),
        ),
      );
      expect(
        find.textContaining('The server does not know about this deadline'),
        findsNothing,
      );
    });

    testWidgets('taking the last one away takes the sweeping with it', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = datedTable(
        DateTime.now().toUtc().add(const Duration(days: 7)),
      );

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Deadline'));
      await settle(tester);
      await tester.tap(find.text('No deadline'));
      await settle(tester);

      expect(
        session.commands.any(
          (command) =>
              command.contains('rm -f') &&
              command.contains(
                PatchHostHooks.schedulePath(
                  'amnezia-awg',
                  ServerPatchId.keyExpiry,
                ),
              ),
        ),
        isTrue,
      );
    });
  });

  group('limits', () {
    const int gigabyte = 1024 * 1024 * 1024;

    /// The table as the server holds it, with a quota on the first access.
    String limitedTable({int quota = 50 * gigabyte, int? rate}) => jsonEncode([
      {
        'clientId': _laptop,
        'userData': {
          'clientName': 'Laptop',
          'quotaBytes': quota,
          'quotaPeriod': 'month',
          'rateKbits': ?rate,
        },
      },
    ]);

    /// The same limit as the counting on the server holds it.
    String limitsOnServer({int quota = 50 * gigabyte, int rate = 0}) =>
        '$_laptop $quota month $rate 10.8.1.2\n';

    String uploadedTo(String path) {
      for (final upload in session.containerUploads.reversed) {
        if (upload.path == path) return upload.text;
      }
      return '';
    }

    testWidgets('giving a quota writes it down and tells the server', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Quota'));
      await settle(tester);
      await tester.tap(find.text('5 GB'));
      await settle(tester);

      expect(
        session.containerUploads
            .where((upload) => upload.path.endsWith('clientsTable'))
            .last
            .text,
        contains('quotaBytes'),
      );
      expect(uploadedTo(AccessLimitsPatch.limitsPath), contains(_laptop));
      expect(uploadedTo(AccessLimitsPatch.sweepPath), isNotEmpty);
      expect(
        session.containerFiles[PatchEntrypoint.hookPath(
          ServerPatchId.accessLimits,
        )],
        isNotNull,
      );
      expect(
        session.commands.join(),
        contains(
          PatchHostHooks.schedulePath(
            'amnezia-awg',
            ServerPatchId.accessLimits,
          ),
        ),
      );
      // What the counting holds was read before the write, so nothing is flagged.
      expect(
        find.textContaining('The server does not know about this limit'),
        findsNothing,
      );
    });

    testWidgets('a limit on its way to the server is not called unknown', (
      tester,
    ) async {
      final telling = Completer<void>();
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable();
      session.containerFiles[AccessLimitsPatch.limitsPath] = limitsOnServer();
      await openUsers(tester);
      await openStatistics(tester);
      session.hold(
        RegExp(r'sh /opt/verqis/patches/accessLimits\.sh$'),
        telling.future,
      );

      await tester.tap(find.text('Quota'));
      await settle(tester);
      await tester.tap(find.text('5 GB'));
      await settle(tester);
      expect(find.text('5 GB'), findsWidgets);
      expect(
        find.textContaining('The server does not know about this limit'),
        findsNothing,
      );

      telling.complete();
      await settle(tester);
    });

    testWidgets('a limit set while another is on its way keeps both', (
      tester,
    ) async {
      final telling = Completer<void>();
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');
      await openUsers(tester);
      await openStatistics(tester);
      session.hold(
        RegExp(r'sh /opt/verqis/patches/accessLimits\.sh$'),
        telling.future,
      );

      await tester.tap(find.text('Speed'));
      await settle(tester);
      await tester.tap(find.text('20 Mbit/s'));
      await settle(tester);
      await tester.tap(find.text('Quota'));
      await settle(tester);
      await tester.tap(find.text('5 GB'));
      await settle(tester);
      telling.complete();
      await settle(tester);

      expect(
        uploadedTo(AccessLimitsPatch.limitsPath),
        contains('$_laptop ${5 * gigabyte} month 20000 10.8.1.2'),
      );
    });

    testWidgets('a limit set before the list caught up keeps the one before', (
      tester,
    ) async {
      final reading = Completer<void>();
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');
      await openUsers(tester);
      await openStatistics(tester);
      session.hold(RegExp('show all'), reading.future);

      await tester.tap(find.text('Speed'));
      await settle(tester);
      await tester.tap(find.text('20 Mbit/s'));
      await settle(tester);
      await tester.tap(find.text('Quota'));
      await settle(tester);
      await tester.tap(find.text('5 GB'));
      await settle(tester);
      reading.complete();
      await settle(tester);

      expect(
        uploadedTo(AccessLimitsPatch.limitsPath),
        contains('$_laptop ${5 * gigabyte} month 20000 10.8.1.2'),
      );
    });

    testWidgets('a speed for everybody outlives a limit set right after it', (
      tester,
    ) async {
      final telling = Completer<void>();
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');
      await openUsers(tester);
      await openStatistics(tester);
      session.hold(
        RegExp(r'sh /opt/verqis/patches/accessLimits\.sh$'),
        telling.future,
      );

      await tester.tap(find.text('Shared ceiling'));
      await settle(tester);
      await tester.tap(find.text('50 Mbit/s'));
      await settle(tester);
      await tester.tap(find.text('Quota'));
      await settle(tester);
      await tester.tap(find.text('5 GB'));
      await settle(tester);
      telling.complete();
      await settle(tester);

      final stored = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single
          .tunnelContainerNamed('amnezia-awg')!
          .settingsOfPatch(ServerPatchId.accessLimits);
      expect(decodeContainerCeiling(stored), 50000);
      expect(decodeAccessLimits(stored), contains(_laptop));
    });

    testWidgets('a speed is laid down as a class on the address', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Speed'));
      await settle(tester);
      await tester.tap(find.text('20 Mbit/s'));
      await settle(tester);

      expect(
        uploadedTo(AccessLimitsPatch.limitsPath),
        contains('$_laptop 0 month 20000 10.8.1.2'),
      );
      expect(uploadedTo(AccessLimitsPatch.ratePath), contains('police rate'));
    });

    testWidgets('a typed amount is stored in the unit of the limit', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Quota'));
      await settle(tester);
      await tester.tap(find.text('Another amount...'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), '7');
      await tester.tap(find.text('Apply'));
      await settle(tester);
      await tester.tap(find.text('Speed'));
      await settle(tester);
      await tester.tap(find.text('Another speed...'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), '3');
      await tester.tap(find.text('Apply'));
      await settle(tester);

      expect(
        uploadedTo(AccessLimitsPatch.limitsPath),
        contains('$_laptop ${7 * gigabyte} month 3000 10.8.1.2'),
      );
    });

    testWidgets('a typed amount given up on keeps the limit there was', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable();
      session.containerFiles[AccessLimitsPatch.limitsPath] = limitsOnServer();
      final table = session.containerFiles['/opt/amnezia/awg/clientsTable'];

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Quota'));
      await settle(tester);
      await tester.tap(find.text('Another amount...'));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      expect(session.containerFiles['/opt/amnezia/awg/clientsTable'], table);
      expect(
        session.containerFiles[AccessLimitsPatch.limitsPath],
        limitsOnServer(),
      );
    });

    testWidgets('a container without tc gets no classes and says so', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=0\n');

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Speed'));
      await settle(tester);
      await tester.tap(find.text('20 Mbit/s'));
      await settle(tester);

      expect(uploadedTo(AccessLimitsPatch.ratePath), isEmpty);
      expect(
        find.textContaining('The server does not know about this limit'),
        findsOneWidget,
      );
    });

    testWidgets('a limit the server never heard of is named', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable();

      await openUsers(tester);

      expect(
        find.textContaining('The server does not know about this limit'),
        findsOneWidget,
      );
      expect(find.text('Apply on the server'), findsOneWidget);
    });

    testWidgets('the server says why it is holding nothing', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=0\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable(
        rate: 20000,
      );

      await openUsers(tester);

      expect(find.textContaining('The container has no tc'), findsOneWidget);
    });

    testWidgets('asking why does not change the container', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=0\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable(
        rate: 20000,
      );

      await openUsers(tester);

      expect(session.commands.join(), isNot(contains('apk add')));
    });

    testWidgets('the button tells the server again, and it takes', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable();

      await openUsers(tester);
      await tester.tap(find.text('Apply on the server'));
      await settle(tester);

      expect(uploadedTo(AccessLimitsPatch.limitsPath), contains(_laptop));
      expect(
        find.textContaining('The server does not know about this limit'),
        findsNothing,
      );
      expect(find.text('Apply on the server'), findsNothing);
    });

    testWidgets('a container without tc is given it by that press', (
      tester,
    ) async {
      // The images of this family are Alpine, so the package is one `apk` away.
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      // Only the third ask comes after the fetch.
      session.answerEach('command -v tc', ['tc=0\n', 'tc=0\n', 'tc=1\n']);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable(
        rate: 20000,
      );

      await openUsers(tester);
      await tester.tap(find.text('Apply on the server'));
      await settle(tester);

      expect(session.commands.join(), contains('apk add --no-cache iproute2'));
      expect(uploadedTo(AccessLimitsPatch.ratePath), contains('police rate'));
    });

    testWidgets('what has been carried is shown against the ceiling', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable();
      session.containerFiles[AccessLimitsPatch.limitsPath] = limitsOnServer();
      session.containerFiles[AccessLimitsPatch.statePath] =
          '$_laptop ${5 * gigabyte} ${5 * gigabyte} 202609 1757462000 0\n';
      session.containerFiles[AccessLimitsPatch.stampPath] =
          '${DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000}\n';

      await openUsers(tester);
      await openStatistics(tester);

      expect(find.text('5 GB of 50 GB'), findsOneWidget);
      expect(find.text('Last counted'), findsOneWidget);
      expect(
        find.textContaining('The server does not know about this limit'),
        findsNothing,
      );
    });

    testWidgets('an access the counting put out reads as exhausted', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable();
      session.containerFiles[AccessLimitsPatch.limitsPath] = limitsOnServer();
      session.containerFiles[AccessLimitsPatch.statePath] =
          '$_laptop ${60 * gigabyte} ${60 * gigabyte} 202609 1757462000 '
          '1757462100\n';
      session.containerFiles[containerPathsOf(DockerContainer.awg)
          .config] = commentPeerSection(
        '[Interface]\nPrivateKey = server\n\n'
        '[Peer]\nPublicKey = $_laptop\nAllowedIPs = 10.8.1.2/32\n',
        _laptop,
      );

      await openUsers(tester);

      expect(find.textContaining('Quota exhausted'), findsOneWidget);
    });

    testWidgets('a limit that is only a speed leads to the speed', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode([
        {
          'clientId': _laptop,
          'userData': {'clientName': 'Laptop', 'rateKbits': 20000},
        },
      ]);

      await openUsers(tester);
      await tester.tap(
        find.textContaining('The server does not know about this limit'),
      );
      await settle(tester);

      expect(find.text('Another speed...'), findsOneWidget);
      expect(find.text('Another amount...'), findsNothing);
    });

    testWidgets('raising the limit puts the same peer back', (tester) async {
      const config =
          '[Interface]\nPrivateKey = server\n\n'
          '[Peer]\nPublicKey = $_laptop\nAllowedIPs = 10.8.1.2/32\n';
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable();
      session.containerFiles[AccessLimitsPatch.limitsPath] = limitsOnServer();
      session.containerFiles[AccessLimitsPatch.statePath] =
          '$_laptop ${60 * gigabyte} ${60 * gigabyte} 202609 1757462000 '
          '1757462100\n';
      session.containerFiles[containerPathsOf(DockerContainer.awg)
          .config] = commentPeerSection(
        config,
        _laptop,
      );

      await openUsers(tester);
      await tester.tap(find.textContaining('Quota exhausted'));
      await settle(tester);
      await tester.tap(find.text('100 GB'));
      await settle(tester);

      // The same peer, with the address and key the other end's config names.
      expect(
        session.containerFiles[containerPathsOf(DockerContainer.awg).config],
        config,
      );
      expect(
        session.commands.any((command) => command.contains('syncconf')),
        isTrue,
      );
    });

    testWidgets('a config handed over again says what bounds it', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable(
        rate: 20000,
      );

      await openUsers(tester);
      final servers = container.read(serversControllerProvider).value!.servers;
      await container
          .read(issuedConfigsControllerProvider.notifier)
          .remember(
            IssuedAccess(
              serverId: servers.single.id,
              containerName: 'amnezia-awg',
              clientId: _laptop,
            ),
            decodeContainerConfig(<String, Object?>{
              'container': 'amnezia-awg',
              'awg': <String, Object?>{
                'last_config': jsonEncode(awgClientConfig()),
              },
            }),
          );
      await settle(tester);

      await tester.tap(find.bySemanticsLabel('Copy link').first);
      await settle(tester);

      // Decoded as the far end reads it, the compressed link would match anything.
      expect(copied, isNotEmpty);
      final carried = utf8.decode(decodeVpnLink(copied.last)!);
      expect(carried, contains('keyLimit'));
      expect(carried, contains('20000'));
    });

    testWidgets('the ceiling of the container is chosen above the list', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=1\n');

      await openUsers(tester);
      await tester.tap(find.text('Shared ceiling'));
      await settle(tester);
      await tester.tap(find.text('100 Mbit/s'));
      await settle(tester);

      expect(uploadedTo(AccessLimitsPatch.ceilingPath).trim(), '100000');
      expect(
        uploadedTo(AccessLimitsPatch.ratePath),
        contains('parent 1:1 classid'),
      );
      expect(
        session.commands.join(),
        contains(
          PatchHostHooks.schedulePath(
            'amnezia-awg',
            ServerPatchId.accessLimits,
          ),
        ),
      );
      expect(
        find.textContaining('The server does not know about this limit'),
        findsNothing,
      );
    });

    testWidgets('a ceiling the server never heard of is named', (tester) async {
      await seed([(_laptop, 'Laptop')]);
      await store.save(<String, Object?>{
        StorageKeys.serversList: <Object?>[_serverWithCeiling()],
        StorageKeys.defaultServerId: 'server-1',
      });

      await openUsers(tester);

      expect(find.text('100 Mbit/s'), findsOneWidget);
      expect(
        find.textContaining('The server does not know about this limit'),
        findsOneWidget,
      );
    });

    testWidgets('the rows hold a narrow screen at twice the font', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.answer('command -v tc', stdout: 'tc=0\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable(
        rate: 20000,
      );

      await openUsers(tester);
      tester.view.physicalSize = const Size(360, 1400);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settle(tester);
      await openStatistics(tester);

      expect(find.text('Calendar month'), findsOneWidget);
      expect(find.textContaining('The container has no tc'), findsOneWidget);
      expect(find.text('Apply on the server'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('taking the last one away takes the counting with it', (
      tester,
    ) async {
      await seed([(_laptop, 'Laptop')]);
      session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      session.containerFiles['/opt/amnezia/awg/clientsTable'] = limitedTable();
      session.containerFiles[AccessLimitsPatch.limitsPath] = limitsOnServer();

      await openUsers(tester);
      await openStatistics(tester);
      await tester.tap(find.text('Quota'));
      await settle(tester);
      await tester.tap(find.text('No quota'));
      await settle(tester);

      expect(
        session.commands.any(
          (command) =>
              command.contains('systemctl disable --now') &&
              command.contains('amnezia-access-limits-amnezia-awg'),
        ),
        isTrue,
      );
      expect(
        session.commands.any(
          (command) => command.contains('tc qdisc del dev wg0 root'),
        ),
        isTrue,
      );
    });
  });
}

/// A ceiling written into the record only, so the server disagrees with it.
Map<String, Object?> _serverWithCeiling() {
  final json = _selfHosted(ownDns: true);
  final containers = json['containers']! as List<Object?>;
  final container = containers.first! as Map<String, Object?>;
  container['serverPatches'] = <String, Object?>{
    'accessLimits': <String, Object?>{
      'ceiling': 100000,
      'limits': <String, Object?>{},
    },
  };
  json['serverId'] = 'server-1';
  return json;
}
