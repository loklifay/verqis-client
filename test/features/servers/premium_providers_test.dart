import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/vpn_link.dart';

import 'package:verqis_client/data/premium/gateway_transport.dart';
import 'package:verqis_client/data/premium/premium_gateway.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/premium_account.dart';
import 'package:verqis_client/domain/server/premium_servers.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/premium_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/premium/fake_gateway_transport.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String _otherDevice = '6e1d4c2b-0000-4000-8000-000000000001';

/// [premiumKey] of another subscription.
final String _secondKey = encodeVpnLink(
  utf8.encode(
    jsonEncode({
      'config_version': 2,
      'auth_data': {'api_key': 'another subscription'},
      'api_config': {
        'service_type': 'amnezia-premium',
        'service_protocol': 'awg',
        'user_country_code': 'RU',
      },
    }),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late FakeGatewayTransport gateway;
  late InMemorySecureStore keys;
  late InMemorySecureStore catalog;

  /// Turned off by [keyless] once a group is in: a build without the gateway's
  /// key could not have added one.
  late bool offered;

  /// The installation id the disk gives, which a test can make refuse.
  late Future<String> Function() installation;
  late SharedPreferencesWithCache preferences;

  /// A run of the app over what [keys] and [catalog] hold.
  void start() {
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        ...TestStores(servers: catalog, premium: keys).overrides,
        premiumGatewayProvider.overrideWithValue(
          PremiumGateway(gateway, os: 'windows', language: () => 'en'),
        ),
        premiumInstallationProvider.overrideWith((ref) => installation()),
        premiumOfferedProvider.overrideWith((ref) => offered),
      ],
    );
    container.read(connectionStateControllerProvider);
  }

  setUp(() async {
    offered = true;
    installation = () async => installationId;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    gateway = FakeGatewayTransport();
    keys = InMemorySecureStore();
    catalog = InMemorySecureStore();
    start();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<Map<String, Object?>> storedKeys() async =>
      switch (await keys.load()) {
        Success(:final value) => value,
        Failure(:final failure) => fail('unreadable: $failure'),
      };

  void keyless() {
    offered = false;
    container.invalidate(premiumOfferedProvider);
  }

  PremiumController premium() =>
      container.read(premiumControllerProvider.notifier);

  ServersState state() =>
      container.read(serversControllerProvider).requireValue;

  ServerGroup? groupOf(String id) => state().catalog.groupWithId(id);

  PremiumSource? sourceOf(String id) => switch (groupOf(id)?.source) {
    final PremiumSource source => source,
    _ => null,
  };

  Server? serverOf(String id, String country) =>
      state().servers.withId(premiumServerId(id, country));

  List<String> configured(String id) => [
    for (final serverId in groupOf(id)?.serverIds ?? const <String>[])
      if (state().servers.withId(serverId)?.containers.isNotEmpty ?? false)
        serverId,
  ];

  int issues() =>
      gateway.pathsSent().where((path) => path == 'v1/config').length;

  Future<String> connected() async {
    gateway.answerAccount();
    return switch (await premium().connect(
      premiumKey,
      name: 'Amnezia Premium',
    )) {
      Success(:final value) => value,
      Failure(:final failure) => fail('not connected: $failure'),
    };
  }

  Future<void> issued(
    String id, {
    String country = 'nl',
    PremiumProtocol protocol = PremiumProtocol.awg,
    String host = '203.0.113.10',
    String expires = '2099-01-01T00:00:00Z',
  }) async {
    await premium().setProtocol(id, protocol);
    gateway.answerJson(
      'v1/config',
      protocol == PremiumProtocol.awg
          ? awgIssueAnswer(host: host, expires: expires)
          : vlessIssueAnswer(),
    );
    expect(
      await premium().prepare(premiumServerId(id, country)),
      isA<Success<void>>(),
    );
  }

  Future<void> activate(String serverId) =>
      container.read(serversControllerProvider.notifier).activate(serverId);

  test('a key the gateway took becomes a server per country, none issued, '
      'the key kept apart', () async {
    final id = await connected();

    expect(groupOf(id)?.name, 'Premium');
    expect(groupOf(id)?.serverIds, [
      premiumServerId(id, 'nl'),
      premiumServerId(id, 'de-fra'),
    ]);
    expect(serverOf(id, 'de-fra')?.name, 'Frankfurt');
    expect(serverOf(id, 'de-fra')?.icon, const FlagIcon('de'));
    expect(configured(id), isEmpty);
    expect(issues(), 0);
    expect((await storedKeys()).values, [premiumKey]);
  });

  test('a key the gateway refused leaves nothing behind', () async {
    final result = await premium().connect(premiumKey, name: 'Premium');

    expect(result, isA<Failure<String>>());
    final servers = await container.read(serversControllerProvider.future);
    expect(servers.catalog.groups, isEmpty);
    expect(await storedKeys(), isEmpty);
  });

  test('an installation id the disk refused fails the request, and the next '
      'one reads the disk again', () async {
    installation = () async =>
        throw const StorageFailure(StorageFailureReason.unreadable);

    final refused = await premium().connect(premiumKey, name: 'Premium');

    expect(
      refused,
      isA<Failure<String>>().having(
        (result) => result.failure,
        'failure',
        isA<StorageFailure>(),
      ),
    );
    expect(gateway.pathsSent(), isEmpty);
    installation = () async => installationId;
    await connected();
  });

  test('a country readied gets its config in its own server', () async {
    final id = await connected();

    await issued(id, country: 'de-fra');

    expect(configured(id), [premiumServerId(id, 'de-fra')]);
    expect(serverOf(id, 'de-fra')?.hostName, '203.0.113.10');
    expect(sourceOf(id)?.country, 'de-fra');
    expect(sourceOf(id)?.accessExpiresAt, DateTime.utc(2099));
  });

  test(
    'another country takes the one place, the first is left without',
    () async {
      final id = await connected();
      await issued(id);

      await issued(id, country: 'de-fra');

      expect(configured(id), [premiumServerId(id, 'de-fra')]);
      expect(serverOf(id, 'nl')?.hostName, isEmpty);
    },
  );

  test('another protocol is issued anew in the same server', () async {
    final id = await connected();
    await issued(id);

    await issued(id, protocol: PremiumProtocol.vless);

    expect(serverOf(id, 'nl')?.containers.single.containerName, 'amnezia-xray');
    expect(issues(), 2);
  });

  test('a protocol the country lacks gives way to one it offers', () async {
    final id = await connected();
    await premium().setProtocol(id, PremiumProtocol.vless);
    gateway.answerJson('v1/config', awgIssueAnswer());

    await premium().prepare(premiumServerId(id, 'de-fra'));

    final asked = gateway.sent.lastWhere(
      (request) => request.path == 'v1/config',
    );
    expect(asked.request['service_protocol'], 'awg');
  });

  test('a fresh config is not issued again', () async {
    final id = await connected();
    await issued(id);

    expect(
      await premium().prepare(premiumServerId(id, 'nl')),
      isA<Success<void>>(),
    );

    expect(issues(), 1);
  });

  test('an expired access waits for a connection, not a read', () async {
    final id = await connected();
    await issued(id, expires: '2020-01-01T00:00:00Z');
    gateway.answerAccount();

    await premium().refresh(id);
    expect(issues(), 1);

    await issued(id, host: '203.0.113.99');
    expect(issues(), 2);
    expect(serverOf(id, 'nl')?.hostName, '203.0.113.99');
  });

  test('a server outside Premium is readied untouched', () async {
    await container
        .read(serversControllerProvider.notifier)
        .add(
          const Server(
            id: 'plain',
            name: 'Plain',
            hostName: '198.51.100.1',
            containers: [],
          ),
        );

    expect(await premium().prepare('plain'), isA<Success<void>>());
    expect(gateway.sent, isEmpty);
  });

  test('connecting a country issues it, then raises the tunnel', () async {
    final id = await connected();
    await activate(premiumServerId(id, 'nl'));
    gateway
      ..answerJson('v1/config', awgIssueAnswer())
      ..answerAccount();

    await container.read(connectionStateControllerProvider.notifier).connect();

    expect(issues(), 1);
    expect(channel.startedWith, hasLength(1));
  });

  test('a country that could not be issued fails the connection', () async {
    final id = await connected();
    await activate(premiumServerId(id, 'nl'));
    gateway.answer('v1/config', const GatewayUnreached(sent: true));

    await container.read(connectionStateControllerProvider.notifier).connect();

    expect(channel.startedWith, isEmpty);
    expect(
      container.read(connectionStateControllerProvider),
      ConnectionStatus.failed,
    );
  });

  test('a country out of reach with no network under it is issued once a '
      'network comes', () async {
    final id = await connected();
    await activate(premiumServerId(id, 'nl'));
    channel.emitStatus(
      ConnectionStatus.disconnected,
      network: NetworkReachability.unvalidated,
    );
    gateway
      ..answer('v1/config', const GatewayUnreached(sent: false))
      ..answerJson('v1/config', awgIssueAnswer())
      ..answerAccount();

    final connecting = container
        .read(connectionStateControllerProvider.notifier)
        .connect();
    await pumpEventQueue();

    expect(
      container.read(connectionStateControllerProvider),
      ConnectionStatus.connecting,
    );
    expect(
      container.read(connectingStageControllerProvider),
      ConnectingStage.waitingForNetwork,
    );
    expect(issues(), 1);

    channel.emitStatus(
      ConnectionStatus.disconnected,
      network: NetworkReachability.validated,
    );
    await connecting;

    expect(issues(), 2);
    expect(channel.startedWith, hasLength(1));
  });

  test('a stop while the network is waited for issues nothing more', () async {
    final id = await connected();
    await activate(premiumServerId(id, 'nl'));
    channel.emitStatus(
      ConnectionStatus.disconnected,
      network: NetworkReachability.unvalidated,
    );
    gateway.answer('v1/config', const GatewayUnreached(sent: false));
    final controller = container.read(
      connectionStateControllerProvider.notifier,
    );

    final connecting = controller.connect();
    await pumpEventQueue();
    await controller.disconnect();
    await connecting;

    expect(issues(), 1);
    expect(channel.startedWith, isEmpty);
    expect(
      container.read(connectionStateControllerProvider),
      ConnectionStatus.disconnected,
    );
    expect(
      container.read(connectingStageControllerProvider),
      ConnectingStage.initial,
    );
  });

  test('with the network not waited for, a country out of reach fails at '
      'once', () async {
    final id = await connected();
    await activate(premiumServerId(id, 'nl'));
    await container
        .read(waitForNetworkControllerProvider.notifier)
        .set(enabled: false);
    channel.emitStatus(
      ConnectionStatus.disconnected,
      network: NetworkReachability.unvalidated,
    );
    gateway.answer('v1/config', const GatewayUnreached(sent: false));

    await container.read(connectionStateControllerProvider.notifier).connect();

    expect(
      container.read(connectionStateControllerProvider),
      ConnectionStatus.failed,
    );
    expect(
      container.read(tunnelFailureControllerProvider),
      const PremiumFailure(PremiumFailureReason.unreached),
    );
  });

  test('switching to another country under a session issues it', () async {
    // Watched as the home screen does: an unwatched provider is paused.
    container.listen(connectionStateControllerProvider, (_, _) {});
    final id = await connected();
    await issued(id);
    await activate(premiumServerId(id, 'nl'));
    await container.read(connectionStateControllerProvider.notifier).connect();
    channel.emitStatus(ConnectionStatus.connected);
    await pumpEventQueue();
    gateway
      ..answerJson('v1/config', awgIssueAnswer(host: '203.0.113.30'))
      ..answerAccount();

    await activate(premiumServerId(id, 'de-fra'));
    await pumpEventQueue();
    channel.emitStatus(ConnectionStatus.disconnected);
    await pumpEventQueue(times: 50);

    expect(issues(), 2);
    expect(configured(id), [premiumServerId(id, 'de-fra')]);
    expect(channel.startedWith, hasLength(2));
  });

  test(
    'servers the web portal left leave the group on the first read',
    () async {
      final id = await connected();
      final left = switch (importConfigFromText(
        '[Interface]\nPrivateKey = $clientPrivateKey\nAddress = 10.8.1.2/32\n'
        '[Peer]\nPublicKey = $serverPublicKey\nEndpoint = 198.51.100.7:51820\n',
      )) {
        Success(:final value) => value.server,
        Failure(:final failure) => fail('unreadable: $failure'),
      };
      await container
          .read(serversControllerProvider.notifier)
          .settleSubscription(groupOf(id)!, [left]);
      gateway.answerAccount();

      await premium().refresh(id);

      expect(groupOf(id)?.serverIds, isNot(contains(left.id)));
      expect(state().servers.withId(left.id), isNotNull);
      expect(state().catalog.groupOf(left.id), isNull);
    },
  );

  test('a group laid out as one server keeps its config in its country, '
      'and the choice of it', () async {
    final id = await connected();
    await issued(id);
    final issuedServer = serverOf(id, 'nl')!;
    final legacy = Server(
      id: 'legacy',
      name: 'Netherlands',
      hostName: issuedServer.hostName,
      containers: issuedServer.containers,
      defaultContainerName: issuedServer.defaultContainerName,
    );
    await container.read(serversControllerProvider.notifier).settleSubscription(
      groupOf(id)!,
      [legacy],
    );
    await activate('legacy');
    gateway.answerAccount();

    await premium().refresh(id);

    expect(configured(id), [premiumServerId(id, 'nl')]);
    expect(state().activeServer?.id, premiumServerId(id, 'nl'));
  });

  test('an issue lost on the way is reported and adds nothing', () async {
    final id = await connected();
    gateway.answer('v1/config', const GatewayUnreached(sent: true));

    final result = await premium().prepare(premiumServerId(id, 'nl'));

    expect(
      result,
      isA<Failure<void>>().having(
        (failure) => failure.failure,
        'failure',
        const PremiumFailure(PremiumFailureReason.outcomeUnknown),
      ),
    );
    expect(configured(id), isEmpty);
  });

  test(
    'a refresh that failed is kept on the group, the servers stay',
    () async {
      final id = await connected();
      await issued(id);
      gateway
        ..answer(
          'v1/account_info',
          const GatewayAnswered(status: 500, body: {}),
        )
        ..answer(
          'v1/account_info',
          const GatewayAnswered(status: 500, body: {}),
        );

      await premium().refresh(id);

      expect(sourceOf(id)?.failure, PremiumFailureReason.unavailable);
      expect(groupOf(id)?.serverIds, hasLength(2));
      expect(configured(id), [premiumServerId(id, 'nl')]);
    },
  );

  test('unlinking another device keeps this one\'s config', () async {
    final id = await connected();
    await issued(id);
    gateway.answerAccount();
    final device = sourceOf(id)!.account!.devices.single;

    expect(await premium().revokeDevice(id, device), isA<Success<void>>());

    final revoke = gateway.sent.lastWhere(
      (request) => request.path == 'v1/revoke_config',
    );
    expect(revoke.request['installation_uuid'], _otherDevice);
    expect(revoke.request['server_country_code'], 'fi');
    expect(configured(id), [premiumServerId(id, 'nl')]);
  });

  test('unlinking this device leaves its countries without a config', () async {
    final id = await connected();
    await issued(id);
    gateway.answerAccount();

    final result = await premium().revokeDevice(
      id,
      const PremiumIssue(
        code: 'nl',
        kind: 'gateway_account',
        installation: installationId,
      ),
    );

    expect(result, isA<Success<void>>());
    expect(configured(id), isEmpty);
    expect(groupOf(id)?.serverIds, hasLength(2));
    expect(sourceOf(id)?.country, isNull);
  });

  test(
    'a revoke that failed keeps the config, so the slot stays in sight',
    () async {
      final id = await connected();
      await issued(id);
      gateway
        ..answer(
          'v1/revoke_config',
          const GatewayAnswered(status: 500, body: {}),
        )
        ..answer(
          'v1/revoke_config',
          const GatewayAnswered(status: 500, body: {}),
        );

      final result = await premium().removeServer(id, revoke: true);

      expect(result, isA<Failure<void>>());
      expect(configured(id), [premiumServerId(id, 'nl')]);
    },
  );

  test('removing the group gives the slot back and forgets the key', () async {
    final id = await connected();
    await issued(id);
    gateway.answerJson('v1/revoke_config', {'http_status': 200});

    expect(await premium().removeGroup(id, revoke: true), isA<Success<void>>());

    expect(gateway.pathsSent().last, 'v1/revoke_config');
    expect(groupOf(id), isNull);
    expect(await storedKeys(), isEmpty);
  });

  test('a router file is handed back, not kept, then the count read', () async {
    final id = await connected();
    gateway
      ..answerJson('v1/native_config', routerFileAnswer())
      ..answerAccount();

    final file = await premium().routerFile(id, 'nl');

    expect(
      file,
      isA<Success<String?>>().having(
        (result) => result.value,
        'file',
        contains('[Interface]'),
      ),
    );
    expect(gateway.pathsSent().last, 'v1/native_config');
    await pumpEventQueue();
    expect(gateway.pathsSent().last, 'v1/account_info');
    expect(configured(id), isEmpty);
  });

  test(
    'a router file keeps the label it was handed out with until revoked',
    () async {
      final id = await connected();
      const label = PremiumFileLabel(name: 'Masha');
      gateway
        ..answerJson('v1/native_config', routerFileAnswer())
        ..answerAccount()
        ..answerJson('v1/revoke_native_config', {'http_status': 200})
        ..answerAccount();
      Future<Map<String, PremiumFileLabel>> labels() =>
          container.read(premiumFileLabelsProvider(id).future);

      await premium().routerFile(id, 'nl', label: label);
      expect(await labels(), {'nl': label});

      await premium().revokeRouterFile(id, 'nl');
      expect(await labels(), isEmpty);
    },
  );

  test('a group is read when due and at launch, never when manual', () async {
    final id = await connected();
    int reads() =>
        gateway.pathsSent().where((path) => path == 'v1/account_info').length;
    final before = reads();

    gateway.answerAccount();
    await premium().refreshDue(launch: true);
    expect(reads(), before + 1, reason: 'read at every start');

    await premium().setInterval(id, SubscriptionInterval.manual);
    await premium().setRefreshesOnLaunch(id, refreshes: false);
    await premium().refreshDue(
      now: DateTime.now().add(const Duration(days: 30)),
      launch: true,
    );
    expect(reads(), before + 1, reason: 'manual is never due');
  });

  test('with auto-connect the launch read waits for the tunnel', () async {
    final id = await connected();
    int reads() =>
        gateway.pathsSent().where((path) => path == 'v1/account_info').length;
    final before = reads();
    await container
        .read(autoConnectControllerProvider.notifier)
        .set(enabled: true);

    await premium().refreshDue(launch: true);
    expect(reads(), before);

    gateway.answerAccount();
    await premium().retryFailed();
    expect(reads(), before + 1);
    expect(groupOf(id), isNotNull);
  });

  test('an account read by hand while others are read is not read '
      'again', () async {
    final first = await connected();
    gateway.answerAccount();
    final second = switch (await premium().connect(_secondKey, name: 'Two')) {
      Success(:final value) => value,
      Failure(:final failure) => fail('not connected: $failure'),
    };
    int reads() =>
        gateway.pathsSent().where((path) => path == 'v1/account_info').length;

    Future<void> readByHandDuring(Future<void> Function() reading) async {
      final held = gateway.hold('v1/account_info');
      final queue = reading();
      await pumpEventQueue();
      gateway.answerAccount();
      await premium().refresh(second);
      final before = reads();
      gateway.answerAccount();
      held.complete();
      await queue;

      expect(reads(), before);
      expect(sourceOf(first)?.failure, isNull);
      expect(sourceOf(second)?.failure, isNull);
    }

    await readByHandDuring(() => premium().refreshDue(launch: true));

    for (final id in [first, second]) {
      await premium().refresh(id);
      expect(sourceOf(id)?.failure, isNotNull, reason: 'nothing is answered');
    }
    await readByHandDuring(premium().retryFailed);
  });

  test('a connection does not wait for a read already running', () async {
    final id = await connected();
    final held = gateway.hold('v1/account_info');
    gateway
      ..answerAccount()
      ..answerJson('v1/config', awgIssueAnswer());
    final read = premium().refresh(id);
    await pumpEventQueue();

    expect(
      await premium().prepare(premiumServerId(id, 'nl')),
      isA<Success<void>>(),
    );
    expect(configured(id), [premiumServerId(id, 'nl')]);

    held.complete();
    await read;
    expect(configured(id), [premiumServerId(id, 'nl')]);
    expect(sourceOf(id)?.country, 'nl');
  });

  test(
    'an issue reads no account before the tunnel; the tunnel reads it',
    () async {
      final id = await connected();
      final before = gateway.pathsSent().length;
      await issued(id);
      expect(gateway.pathsSent().skip(before), ['v1/config']);

      gateway.answerAccount();
      await premium().retryFailed();
      expect(gateway.pathsSent().last, 'v1/account_info');
    },
  );

  test('a connection asked twice at once issues once', () async {
    final id = await connected();
    final serverId = premiumServerId(id, 'nl');
    final held = gateway.hold('v1/config');
    gateway.answerJson('v1/config', awgIssueAnswer());

    final first = premium().prepare(serverId);
    final second = premium().prepare(serverId);
    await pumpEventQueue();
    held.complete();

    expect(await first, isA<Success<void>>());
    expect(await second, isA<Success<void>>());
    expect(issues(), 1);
    expect(configured(id), [serverId]);
  });

  test(
    'an access about to run out is issued anew before a connection',
    () async {
      final id = await connected();
      final soon = DateTime.now().toUtc().add(const Duration(minutes: 5));
      await issued(id, expires: soon.toIso8601String());

      await issued(id, host: '203.0.113.99');

      expect(issues(), 2);
      expect(serverOf(id, 'nl')?.hostName, '203.0.113.99');
    },
  );

  test(
    'an issue that names no end of access is given the usual two hours',
    () async {
      final id = await connected();

      await issued(id, expires: '');

      final ends = sourceOf(id)?.accessExpiresAt;
      expect(ends, isNotNull);
      expect(
        ends!.isAfter(DateTime.now().add(const Duration(minutes: 90))),
        isTrue,
      );
    },
  );

  test('a re-issue out of reach connects on the config held', () async {
    final id = await connected();
    await issued(id);
    await premium().setProtocol(id, PremiumProtocol.vless);
    gateway.answer('v1/config', const GatewayUnreached(sent: false));

    final result = await premium().prepare(premiumServerId(id, 'nl'));

    expect(result, isA<Success<void>>());
    expect(serverOf(id, 'nl')?.containers.single.containerName, 'amnezia-awg');
    final reissue = gateway.sent.last;
    expect(reissue.again, isTrue);
    expect(reissue.request['is_connect_event'], isTrue);
  });

  test('a renewal asked twice at once asks the gateway once', () async {
    final id = await connected();
    final held = gateway.hold('v1/renewal_link');
    gateway.answerJson('v1/renewal_link', {
      'http_status': 200,
      'renewal_url': 'https://example.org/renew',
    });

    final first = premium().renewalLink(id);
    final second = await premium().renewalLink(id);
    held.complete();

    expect(second, isA<Success<Uri?>>().having((r) => r.value, 'link', null));
    expect(
      await first,
      isA<Success<Uri?>>().having(
        (r) => r.value,
        'link',
        Uri.parse('https://example.org/renew'),
      ),
    );
  });

  test('the same failure again leaves the servers as they were', () async {
    final id = await connected();
    // Two reads, each asked twice.
    for (var answer = 0; answer < 4; answer++) {
      gateway.answer(
        'v1/account_info',
        const GatewayAnswered(status: 500, body: {}),
      );
    }
    await premium().refresh(id);
    final failed = state();

    await premium().refresh(id);

    expect(sourceOf(id)?.failure, PremiumFailureReason.unavailable);
    expect(state(), same(failed));
  });

  test('a build without the gateway\'s key reads no group by itself', () async {
    final id = await connected();
    gateway.answer(
      'v1/account_info',
      const GatewayAnswered(status: 500, body: {}),
    );
    await premium().refresh(id);
    keyless();
    final sent = gateway.pathsSent().length;

    await premium().refreshDue(launch: true);
    await premium().retryFailed();

    expect(gateway.pathsSent(), hasLength(sent));
  });

  test(
    'a build without the gateway\'s key refuses a country unasked',
    () async {
      final id = await connected();
      keyless();
      final sent = gateway.pathsSent().length;

      final result = await premium().prepare(premiumServerId(id, 'nl'));

      expect(
        result,
        isA<Failure<void>>().having(
          (failure) => failure.failure,
          'failure',
          const PremiumFailure(PremiumFailureReason.notOffered),
        ),
      );
      expect(gateway.pathsSent(), hasLength(sent));
    },
  );

  test('an account read that was not written down fails the read', () async {
    final id = await connected();
    final renamed = premiumAccountJson.replaceFirst(
      '"display_name": "Premium"',
      '"display_name": "Premium Plus"',
    );
    gateway.answerAccount(renamed);
    catalog.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );

    expect(
      await premium().refresh(id),
      isA<Failure<void>>().having(
        (failure) => failure.failure,
        'failure',
        const StorageFailure(StorageFailureReason.writeFailed),
      ),
    );
    expect(sourceOf(id)?.account?.plan, 'Premium');

    catalog.saveFailure = null;
    gateway.answerAccount(renamed);
    expect(await premium().refresh(id), isA<Success<void>>());
    expect(sourceOf(id)?.account?.plan, 'Premium Plus');
  });

  test('an issue not written down is written before the next connection, '
      'never asked for again', () async {
    final id = await connected();
    await issued(id);
    gateway.answerJson('v1/config', awgIssueAnswer(host: '203.0.113.99'));
    catalog.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );

    expect(
      await premium().prepare(premiumServerId(id, 'de-fra')),
      isA<Failure<void>>(),
    );
    expect(
      await premium().prepare(premiumServerId(id, 'nl')),
      isA<Failure<void>>(),
      reason: 'the gateway revoked the config the catalog still holds',
    );
    expect(premium().needsIssue(premiumServerId(id, 'nl')), isTrue);

    catalog.saveFailure = null;
    expect(
      await premium().prepare(premiumServerId(id, 'de-fra')),
      isA<Success<void>>(),
    );
    expect(issues(), 2);
    expect(configured(id), [premiumServerId(id, 'de-fra')]);
    expect(serverOf(id, 'de-fra')?.hostName, '203.0.113.99');
  });

  test('an issue not written down outlives a restart and is written without '
      'the gateway, then dropped', () async {
    final id = await connected();
    gateway.answerJson(
      'v1/config',
      awgIssueAnswer(host: '203.0.113.99', expires: '2099-01-01T00:00:00Z'),
    );
    catalog.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );
    expect(
      await premium().prepare(premiumServerId(id, 'nl')),
      isA<Failure<void>>(),
    );

    container.dispose();
    catalog.saveFailure = null;
    start();
    await container.read(serversControllerProvider.future);

    expect(premium().needsIssue(premiumServerId(id, 'nl')), isTrue);
    expect(
      await premium().prepare(premiumServerId(id, 'nl')),
      isA<Success<void>>(),
    );
    expect(premium().needsIssue(premiumServerId(id, 'nl')), isFalse);
    expect(issues(), 1);
    expect(configured(id), [premiumServerId(id, 'nl')]);
    expect(serverOf(id, 'nl')?.hostName, '203.0.113.99');
    expect((await storedKeys()).values, [premiumKey]);
  });

  test('an issue written down is not kept beside the key', () async {
    final id = await connected();
    await issued(id);

    expect((await storedKeys()).values, [premiumKey]);
  });

  test('a key of another subscription drops the issue not written down, '
      'across a restart too', () async {
    final id = await connected();
    gateway.answerJson('v1/config', awgIssueAnswer());
    catalog.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );
    await premium().prepare(premiumServerId(id, 'nl'));
    catalog.saveFailure = null;
    gateway.answerAccount();

    expect(await premium().replaceKey(id, _secondKey), isA<Success<void>>());
    expect((await storedKeys()).values, [_secondKey]);

    container.dispose();
    start();
    await container.read(serversControllerProvider.future);
    gateway.answerJson('v1/config', awgIssueAnswer());
    expect(
      await premium().prepare(premiumServerId(id, 'nl')),
      isA<Success<void>>(),
    );
    expect(issues(), 2, reason: 'the old issue is not written for the key');
  });

  test('an account read for a key since replaced changes nothing', () async {
    final id = await connected();
    final held = gateway.hold('v1/account_info');
    gateway
      ..answerAccount(
        premiumAccountJson.replaceFirst(
          '"display_name": "Premium"',
          '"display_name": "Second"',
        ),
      )
      ..answerAccount(
        premiumAccountJson.replaceFirst(
          '"display_name": "Premium"',
          '"display_name": "First"',
        ),
      );
    final read = premium().refresh(id);
    await pumpEventQueue();

    expect(await premium().replaceKey(id, _secondKey), isA<Success<void>>());
    held.complete();

    expect(await read, isA<Success<void>>());
    expect(sourceOf(id)?.account?.plan, 'Second');
    expect((await storedKeys()).values, [_secondKey]);
  });

  test(
    'a key of another subscription takes nothing of the issue held',
    () async {
      final id = await connected();
      await issued(id);
      gateway.answerAccount();

      expect(await premium().replaceKey(id, _secondKey), isA<Success<void>>());

      expect(sourceOf(id)?.country, isNull);
      expect(configured(id), isEmpty);
      gateway.answerJson('v1/config', awgIssueAnswer());
      expect(
        await premium().prepare(premiumServerId(id, 'nl')),
        isA<Success<void>>(),
      );
      final issue = gateway.sent.last;
      expect(issue.path, 'v1/config');
      expect(issue.again, isFalse, reason: 'a first issue for the new key');
    },
  );

  test('a key whose account lists this device keeps its config', () async {
    final id = await connected();
    await issued(id);
    gateway.answerAccount(
      premiumAccountJson.replaceFirst(
        '"issued_configs": [',
        '"issued_configs": [{"server_country_code": "nl", '
            '"source_type": "gateway_account", '
            '"installation_uuid": "$installationId"},',
      ),
    );

    expect(await premium().replaceKey(id, _secondKey), isA<Success<void>>());

    expect(sourceOf(id)?.country, 'nl');
    expect(configured(id), [premiumServerId(id, 'nl')]);
  });

  test('without a kept key the group asks for one', () async {
    final id = await connected();
    await keys.save(const {});

    final result = await premium().refresh(id);

    expect(sourceOf(id)?.failure, PremiumFailureReason.noKey);
    expect(result, isA<Failure<void>>());
  });
}
