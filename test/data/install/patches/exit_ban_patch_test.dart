import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/exit_ban.dart';
import 'package:verqis_client/data/install/patches/exit_ban_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/install/xray_server_apply.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/exit_ban.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const ExitBanPatch _patch = ExitBanPatch();

const String _serverConfig =
    '{"inbounds":[{"protocol":"vless","settings":{"clients":'
    '[{"id":"a","email":"one"}]}}],"outbounds":[{"protocol":"freedom"}]}\n';

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf(
    Set<ExitBan> bans, {
    DockerContainer docker = DockerContainer.awg2,
  }) => ServerPatchContext(
    session: session,
    container: ContainerConfig(
      containerName: docker.wireName,
      protocolConfig: OpaqueProtocolConfig(
        server: const {},
        client: const {},
        protocolName: docker.protocol.wireName,
      ),
    ),
    docker: docker,
    settings: encodeExitBans(bans),
  );

  setUp(() {
    session = FakeSshSession();
  });

  test('nobody gets it without asking', () {
    expect(defaultPatches, isNot(contains(ServerPatchId.exitBan)));
  });

  test('a ban of a newer client is left out', () {
    expect(
      decodeExitBans(const {
        exitBansKey: ['vk', 'later'],
      }),
      {ExitBan.vk},
    );
  });

  group('asking whether the container can take it', () {
    test('a firewall that matches names is ready', () async {
      session.answer('ban_tools=', stdout: 'ban_tools=1\n');

      expect((await _patch.precheck(contextOf(const {}))).canApply, isTrue);
    });

    test('a firewall that does not is refused', () async {
      session.answer('ban_tools=', stdout: 'ban_tools=0\n');

      expect(
        (await _patch.precheck(contextOf(const {}))).blocked,
        PatchFailureReason.exitBanUnavailable,
      );
    });

    test('a container that answers nothing is unreachable', () async {
      expect(
        (await _patch.precheck(contextOf(const {}))).blocked,
        PatchFailureReason.containerUnreachable,
      );
    });

    test('XRay restarts for a new choice and not for the same one', () async {
      session.containerFiles[xrayContainerPaths.config] = _serverConfig;
      final context = contextOf(const {
        ExitBan.vk,
      }, docker: DockerContainer.xray);

      expect((await _patch.precheck(context)).notices, {
        PatchNotice.containerRestart,
      });
      await _patch.apply(context);
      expect((await _patch.precheck(context)).notices, isEmpty);
    });
  });

  group('on a tunnel container', () {
    Future<String> hookOf(Set<ExitBan> bans) async =>
        (await _patch.apply(contextOf(bans))).containerHook;

    test('the mail port alone costs no QUIC and reads no names', () async {
      final hook = await hookOf(const {ExitBan.mail});

      expect(hook, contains('--dport 25 -j REJECT'));
      expect(hook, isNot(contains('--dport 443')));
      expect(hook, isNot(contains('hex-string')));
    });

    test('names close QUIC, which hides them', () async {
      final hook = await hookOf(const {ExitBan.vk});

      expect(hook, contains('-p udp --dport 443 -j REJECT'));
      expect(hook, isNot(contains('--dport 25 ')));
    });

    test('lookups are left alone', () async {
      final hook = await hookOf(ExitBan.values.toSet());

      expect(hook, isNot(contains('--dport 53')));
    });

    test('a zone is matched only where the name ends', () {
      final patterns = ExitBanPatch.namePatterns(
        zones: const ['ru'],
        names: const [],
      );

      expect(patterns, isNot(contains('2e7275')));
      expect(patterns, containsAll(['2e727500', '2e7275fe', '2e72750a0a']));
    });

    test('a whole name is matched with its length or after a dot', () {
      expect(
        ExitBanPatch.namePatterns(zones: const [], names: const ['vk.com']),
        ['2e766b2e636f6d', '000006766b2e636f6d', '3a20766b2e636f6d'],
      );
    });
  });

  group('on XRay', () {
    test('the choice outlives any later write of the config', () async {
      session.containerFiles[xrayContainerPaths.config] = _serverConfig;

      await _patch.apply(
        contextOf(const {ExitBan.russia}, docker: DockerContainer.xray),
      );
      await applyXrayServerConfig(session, DockerContainer.xray, _serverConfig);

      expect(
        hasExitBans(session.containerFiles[xrayContainerPaths.config]!),
        isTrue,
      );
    });
  });

  group('probing', () {
    test('our rule is applied, its absence is absent', () async {
      session.answer(
        'iptables -S FORWARD',
        stdout:
            '-P FORWARD ACCEPT\n'
            '-A FORWARD -i awg0 -m comment '
            '--comment "verqis-ban:amnezia-awg2:" -j verqis-ban\n',
      );
      expect(await _patch.probe(contextOf(const {})), ServerPatchState.applied);

      session = FakeSshSession()
        ..answer('iptables -S FORWARD', stdout: '-P FORWARD ACCEPT\n');
      expect(await _patch.probe(contextOf(const {})), ServerPatchState.absent);
    });

    test('a container that answers nothing is unknown', () async {
      expect(await _patch.probe(contextOf(const {})), ServerPatchState.unknown);
    });
  });
}
