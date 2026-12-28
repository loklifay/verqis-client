import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/multihop_codec.dart';
import 'package:verqis_client/data/config/protocol_codec.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/multihop_link.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/features/servers/multihop_providers.dart';
import 'package:verqis_client/features/servers/obfuscation_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String _containerName = 'amnezia-awg2';
const String _serverKey = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';
const String _linkKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';

/// A 2.0 set, so `S4` is what the rotation carries over.
const String _exitConf =
    '''
[Interface]
PrivateKey = $_serverKey
Address = 10.9.0.1/24
ListenPort = 55424
Jc = 4
Jmin = 40
Jmax = 70
S1 = 30
S2 = 47
S3 = 20
S4 = 12
H1 = 1
H2 = 2
H3 = 3
H4 = 4

[Peer]
PublicKey = $_linkKey
AllowedIPs = 10.9.0.7/32
''';

/// What the entry keeps about the exit, built off the set above.
const String _linkConf =
    '''
[Interface]
Table = off
PrivateKey = $_serverKey
Jc = 4
S4 = 12

[Peer]
PublicKey = $_serverKey
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = 198.51.100.7:55424
''';

const MultihopLink _link = MultihopLink(
  exitServerId: 'exit-1',
  exitContainer: _containerName,
  exitClientId: _linkKey,
  address: '10.9.0.7',
  config: _linkConf,
  packetCost: 92,
  addresses: ['10.8.1.2'],
);

Map<String, Object?> _client(String address) => <String, Object?>{
  ConfigKeys.config: '[Interface]\nAddress = $address/32\n',
  ConfigKeys.hostName: '198.51.100.7',
  ConfigKeys.port: 55424,
  ConfigKeys.clientIp: address,
  ConfigKeys.clientPrivKey: _serverKey,
  ConfigKeys.clientPubKey: _linkKey,
  ConfigKeys.serverPubKey: _serverKey,
  ConfigKeys.allowedIps: const ['0.0.0.0/0', '::/0'],
};

ContainerConfig _container({Map<String, Object?> patch = const {}}) {
  final client = _client('10.9.0.7');
  return ContainerConfig(
    containerName: _containerName,
    protocolConfig: AwgProtocolConfig(
      server: const <String, Object?>{
        ConfigKeys.port: '55424',
        ConfigKeys.transportProto: 'udp',
        ConfigKeys.subnetAddress: '10.9.0.0',
        ConfigKeys.subnetCidr: '24',
      },
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
    patches: patch.isEmpty ? const {} : {ServerPatchId.multihop: patch},
  );
}

Server _server(
  String id,
  String name, {
  Map<String, Object?> patch = const {},
}) => Server(
  id: id,
  name: name,
  hostName: id == 'exit-1' ? '198.51.100.7' : '203.0.113.10',
  containers: [_container(patch: patch)],
  defaultContainerName: _containerName,
  credentials: const ServerCredentials(userName: 'root', secretData: 'secret'),
);

void main() {
  late FakeSshSession session;
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    session = FakeSshSession()
      ..containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          _exitConf
      ..containerFiles['/opt/amnezia/start.sh'] =
          '#!/bin/bash\nawg-quick up awg0\ntail -f /dev/null\n'
      ..answer('command -v awg-quick', stdout: 'ready\n');

    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        secureStoreProvider.overrideWith((ref) async => InMemorySecureStore()),
        trustedNetworksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        staleAccessesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        issuedConfigsStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        settingsProfilesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        listChecksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trafficPolicyStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        knownHostsStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(
          ({
            required String hostName,
            required credentials,
            checkHostKey,
          }) async => session,
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> addServers() async {
    await container.read(serversControllerProvider.future);
    final servers = container.read(serversControllerProvider.notifier);
    await servers.add(_server('exit-1', 'Oslo'));
    await servers.add(
      _server('entry-1', 'Berlin', patch: encodeMultihop(_link)),
    );
  }

  MultihopLink? chainOf(String serverId) => decodeMultihop(
    container
            .read(serversControllerProvider)
            .value
            ?.servers
            .withId(serverId)
            ?.tunnelContainerNamed(_containerName)
            ?.settingsOfPatch(ServerPatchId.multihop) ??
        const {},
  );

  test('rolling the set of an exit over carries the chain with it', () async {
    await addServers();
    final rotated = await container
        .read(obfuscationControllerProvider('exit-1', _containerName).notifier)
        .apply(const <String, Object?>{
          ConfigKeys.junkPacketCount: '7',
          ConfigKeys.transportPacketJunkSize: '31',
          ConfigKeys.initPacketMagicHeader: '1',
        });

    expect(rotated, isA<Success<void>>());
    final carried = chainOf('entry-1');
    expect(carried?.config, contains('S4 = 31'));
    expect(carried?.config, contains('Jc = 7'));
    expect(carried?.config, contains('Table = off'));
    expect(carried?.packetCost, wireGuardPacketReserve + 31);
    expect(container.read(chainsLeftBehindProvider), isEmpty);
  });

  test('what the chain is made of otherwise stays as it was', () async {
    await addServers();
    await container
        .read(obfuscationControllerProvider('exit-1', _containerName).notifier)
        .apply(const <String, Object?>{
          ConfigKeys.junkPacketCount: '7',
          ConfigKeys.transportPacketJunkSize: '31',
        });

    final carried = chainOf('entry-1');
    expect(carried?.exitClientId, _linkKey);
    expect(carried?.address, '10.9.0.7');
    expect(carried?.addresses, const ['10.8.1.2']);
    expect(carried?.config, contains('Endpoint = 198.51.100.7:55424'));
    expect(carried?.config, isNot(contains('Address =')));
  });

  test(
    'an entry that cannot be reached is named rather than retried',
    () async {
      await addServers();
      session.containerFiles.remove('/opt/amnezia/start.sh');

      await container
          .read(
            obfuscationControllerProvider('exit-1', _containerName).notifier,
          )
          .apply(const <String, Object?>{
            ConfigKeys.junkPacketCount: '7',
            ConfigKeys.transportPacketJunkSize: '31',
          });

      expect(container.read(chainsLeftBehindProvider), ['Berlin']);
    },
  );

  test('a server that is nobody\'s exit carries nothing over', () async {
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(_server('exit-1', 'Oslo'));

    await container
        .read(obfuscationControllerProvider('exit-1', _containerName).notifier)
        .apply(const <String, Object?>{ConfigKeys.junkPacketCount: '7'});

    expect(container.read(chainsLeftBehindProvider), isEmpty);
  });
}
