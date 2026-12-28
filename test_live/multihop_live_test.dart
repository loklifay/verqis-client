// Builds a chain between two AmneziaWG servers (entry, exit) from two providers.
// Not in `integration_test/`, which runs on a device without these variables:
//   VPS_HOST=... VPS_USER=root VPS_SECRET=... VPS2_HOST=... VPS2_USER=root VPS2_SECRET=... flutter test test_live/multihop_live_test.dart

import 'package:verqis_client/data/config/multihop_codec.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_scan.dart';
import 'package:verqis_client/data/install/multihop_chain.dart';
import 'package:verqis_client/data/install/multihop_link.dart';
import 'package:verqis_client/data/install/patches/multihop_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

const MultihopPatch _patch = MultihopPatch();

/// Need not be a live access. Point LIVE_MARKED at one to watch traffic leave
/// through the exit.
final String _marked = liveSetting('LIVE_MARKED', '10.8.1.2');

void main() {
  // The exit's client config reads a server script out of `rootBundle`.
  TestWidgetsFlutterBinding.ensureInitialized();

  final containerName = liveSetting('LIVE_CONTAINER', 'amnezia-awg2');

  late SshSession entrySession;
  late SshSession exitSession;

  /// Read off the machine, not stubbed: a hop issued without the obfuscation
  /// set speaks plain WireGuard to a server that does not, and never answers.
  late ProtocolConfig entryConfig;
  late ProtocolConfig exitConfig;

  Future<SshSession> connect(String host, String user, String secret) =>
      DartSshSession.connect(
        hostName: liveSetting(host),
        credentials: ServerCredentials(
          userName: liveSetting(user),
          secretData: liveSetting(secret),
        ),
        checkHostKey: const AnyHostKey(),
      );

  ContainerConfig container(ProtocolConfig config) =>
      ContainerConfig(containerName: containerName, protocolConfig: config);

  Server server(String id, String name, String host, ProtocolConfig config) =>
      Server(
        id: id,
        name: name,
        hostName: liveSetting(host),
        containers: [container(config)],
        defaultContainerName: containerName,
      );

  ChainEnd entry({Map<String, Object?> patch = const {}}) => (
    session: entrySession,
    server: server('entry', 'Live entry', 'VPS_HOST', entryConfig),
    container: patch.isEmpty
        ? container(entryConfig)
        : container(entryConfig).withPatch(ServerPatchId.multihop, patch),
  );

  ChainEnd exit() => (
    session: exitSession,
    server: server('exit', 'Live exit', 'VPS2_HOST', exitConfig),
    container: container(exitConfig),
  );

  Future<ProtocolConfig> installedOn(SshSession session) async {
    final found = (await scanServer(session)).containers
        .where((entry) => entry.container.wireName == containerName)
        .firstOrNull;
    if (found == null) fail('$containerName is not on the machine');
    final config = await readInstalledConfig(session, found);
    if (config == null) fail('$containerName would not give up its config');
    return config;
  }

  Future<String> onEntry(String command) async =>
      (await entrySession.run(command)).output;

  Future<String> inEntry(String command) =>
      onEntry('sudo docker exec -i $containerName $command');

  setUp(() async {
    entrySession = await connect('VPS_HOST', 'VPS_USER', 'VPS_SECRET');
    exitSession = await connect('VPS2_HOST', 'VPS2_USER', 'VPS2_SECRET');
    entryConfig = await installedOn(entrySession);
    exitConfig = await installedOn(exitSession);
  });

  tearDown(() async {
    await entrySession.close();
    await exitSession.close();
  });

  group('a chain between two machines', () {
    late MultihopLink link;

    test('comes up and both ends hold their half of it', () async {
      link = await enableChain(
        entry(),
        exit(),
        addresses: [_marked],
        now: DateTime.now(),
      );

      expect(link.address, isNotEmpty);
      expect(link.config, contains('Table = off'));
      expect(link.config, isNot(contains('Address =')));

      final interfaces = await inEntry('ip link show $hopInterface');
      expect(interfaces, contains(hopInterface));

      final peers = (await exitSession.run(
        'sudo docker exec -i $containerName wg show',
      )).output;
      expect(peers, contains(link.address));

      final health = await _patch.linkHealth(
        ServerPatchContext(
          session: entrySession,
          container: container(entryConfig),
          docker: DockerContainer.awg2,
          settings: encodeMultihop(link),
        ),
      );
      expect(health.interfaceUp, isTrue);
      expect(
        health.handshakeAge,
        isNotNull,
        reason: 'the exit never answered the entry',
      );
    });

    /// Not an address on the interface, which would collide with a client of
    /// the entry sooner or later.
    test('the marked access is steered and its source rewritten', () async {
      final mangle = await inEntry('iptables -t mangle -S PREROUTING');
      expect(mangle, contains('-s $_marked'));
      // `iptables -S` prints the rule as the kernel holds it.
      expect(mangle, contains('--set-xmark ${MultihopPatch.mark}/'));

      final nat = await inEntry('iptables -t nat -S POSTROUTING');
      expect(nat, contains('SNAT --to-source ${link.address}'));

      final addresses = await inEntry('ip addr show $hopInterface');
      expect(addresses, isNot(contains(link.address)));
    });

    /// A revoked exit leaves the entry looking applied while handshaking with
    /// nobody.
    test('the probe tells a revoked exit half from a healthy chain', () async {
      final before = await probeChain(
        entry(patch: encodeMultihop(link)),
        exit(),
        now: DateTime.now(),
      );
      expect(before.state, ServerPatchState.applied);
      expect(before.exitHalf, MultihopExitHalf.present);

      await revokeClient(
        session: exitSession,
        container: DockerContainer.awg2,
        clientId: link.exitClientId,
      );

      final after = await probeChain(
        entry(patch: encodeMultihop(link)),
        exit(),
        now: DateTime.now(),
      );
      expect(after.state, ServerPatchState.applied);
      expect(after.exitHalf, MultihopExitHalf.gone);
    });

    test('taking it down leaves the entry the way it was', () async {
      final removal = await disableChain(
        entry(patch: encodeMultihop(link)),
        exit(),
      );
      expect(removal, MultihopRemoval.done);

      expect(
        await inEntry('ip rule list'),
        isNot(contains(MultihopPatch.mark)),
      );
      expect(
        await inEntry('ip route show table ${MultihopPatch.table}'),
        isEmpty,
      );
      expect(
        await inEntry('iptables -t mangle -S PREROUTING'),
        isNot(contains('${MultihopPatch.tag}:$containerName:')),
      );
      expect(
        await inEntry('iptables -t nat -S POSTROUTING'),
        isNot(contains('${MultihopPatch.tag}:$containerName:')),
      );
      expect(await inEntry('ip link show'), isNot(contains(hopInterface)));
    });
  });
}
