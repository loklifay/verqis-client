import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/iptables_rules.dart';
import 'package:verqis_client/data/install/patches/warp_exit_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/install/warp_route.dart';
import 'package:verqis_client/data/install/xray_server_apply.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/traffic/checked_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

ServerPatchContext _context(
  FakeSshSession session, {
  Set<CheckedService> services = const {CheckedService.chatGpt},
}) => ServerPatchContext(
  session: session,
  container: ContainerConfig(
    containerName: DockerContainer.xray.wireName,
    protocolConfig: OpaqueProtocolConfig(
      server: const {},
      client: const {},
      protocolName: DockerContainer.xray.protocol.wireName,
    ),
  ),
  docker: DockerContainer.xray,
  settings: WarpExitPatch.encodeServices(services),
);

const String _account =
    '{"config":{"client_id":"YWJj","peers":[{"public_key":"peer",'
    '"endpoint":{"v4":"162.159.192.7:0","ports":[2408]}}],'
    '"interface":{"addresses":{"v4":"172.16.0.2","v6":"2606:4700::1"}}}}';

const String _serverConfig =
    '{"inbounds":[{"protocol":"vless","settings":{"clients":'
    '[{"id":"a","email":"one"}]}}],"outbounds":[{"protocol":"freedom"}]}\n';

/// A container that registers with WARP the way [registration] says.
FakeSshSession _xray({String registration = 'warp_reg=done'}) {
  final session = FakeSshSession()
    ..answer('warp_tools=', stdout: 'warp_tools=1\n')
    ..answer('xray wg', stdout: '$registration\n')
    ..containerFiles[xrayContainerPaths.config] = _serverConfig;
  if (registration == 'warp_reg=done') {
    session.containerFiles[warpPathsOf(DockerContainer.xray).account] =
        _account;
    session.containerFiles[warpPathsOf(DockerContainer.xray).privateKey] =
        'secret\n';
  }
  return session;
}

void main() {
  const patch = WarpExitPatch();

  group('before applying', () {
    test('a container that does not answer is not read as ready', () async {
      final check = await patch.precheck(_context(FakeSshSession()));
      expect(check.blocked, PatchFailureReason.containerUnreachable);
    });

    test('says the core will restart for a new choice', () async {
      final check = await patch.precheck(_context(_xray()));
      expect(check.notices, {PatchNotice.containerRestart});
    });

    test('the choice already routed restarts nothing', () async {
      final session = _xray();
      await patch.apply(_context(session));
      final check = await patch.precheck(_context(session));
      expect(check.notices, isEmpty);
    });
  });

  group('applying', () {
    test('registers on the server and routes the services', () async {
      final session = _xray();
      final applied = await patch.apply(_context(session));

      expect(
        session.scripts.first,
        WarpExitPatch.registrationScriptFor(DockerContainer.xray),
      );
      final route = WarpRoute.decode(
        session.containerFiles[warpPathsOf(DockerContainer.xray).route] ?? '',
      );
      expect(route?.services, {CheckedService.chatGpt});
      expect(route?.secretKey, 'secret');
      expect(
        isWarpRouted(session.containerFiles[xrayContainerPaths.config] ?? ''),
        isTrue,
      );
      expect(applied.settings, {
        'services': ['chatGpt'],
      });
      expect(applied.containerHook, isEmpty);
    });

    test('an account already there is kept', () async {
      final session = _xray(registration: 'warp_reg=kept')
        ..containerFiles[warpPathsOf(DockerContainer.xray).account] = _account
        ..containerFiles[warpPathsOf(DockerContainer.xray).privateKey] =
            'secret\n';
      await patch.apply(_context(session));
      expect(
        WarpRoute.decode(
          session.containerFiles[warpPathsOf(DockerContainer.xray).route] ?? '',
        ),
        isNotNull,
      );
    });

    test('a refused registration fails with its status', () async {
      final session = _xray(registration: 'warp_reg=refused:429');
      await expectLater(
        patch.apply(_context(session)),
        throwsA(
          const PatchFailure(
            PatchFailureReason.warpUnregistered,
            detail: '429',
          ),
        ),
      );
      expect(session.containerFiles[xrayContainerPaths.config], _serverConfig);
    });

    test('an answer it cannot read is forgotten, not kept', () async {
      final session = _xray()
        ..containerFiles[warpPathsOf(DockerContainer.xray).account] = '<html>';
      await expectLater(
        patch.apply(_context(session)),
        throwsA(isA<PatchFailure>()),
      );
      expect(
        session.containerFiles,
        isNot(contains(warpPathsOf(DockerContainer.xray).account)),
      );
    });

    test('a server.json not yet written is left to its first write', () async {
      final session = _xray()..containerFiles.remove(xrayContainerPaths.config);
      await patch.apply(_context(session));
      expect(
        session.commands.where((line) => line.contains('restart')),
        isEmpty,
      );
    });
  });

  group('removing', () {
    test('forgets the account and takes the route out', () async {
      final session = _xray();
      await patch.apply(_context(session));
      await patch.remove(_context(session));

      expect(
        session.containerFiles,
        isNot(contains(warpPathsOf(DockerContainer.xray).route)),
      );
      expect(
        session.containerFiles,
        isNot(contains(warpPathsOf(DockerContainer.xray).privateKey)),
      );
      expect(
        isWarpRouted(session.containerFiles[xrayContainerPaths.config] ?? ''),
        isFalse,
      );
    });

    test('a server it never touched is not restarted', () async {
      final session = _xray();
      await patch.remove(_context(session));
      expect(
        session.commands.where((line) => line.contains('restart')),
        isEmpty,
      );
    });
  });

  group('what it reads back', () {
    test('the route file and the routed core are applied', () async {
      final session = _xray();
      await patch.apply(_context(session));
      session.answer('warp_route=', stdout: 'warp_route=1\n');
      expect(await patch.probe(_context(session)), ServerPatchState.applied);
    });

    test('a route the core lost is absent', () async {
      final session = _xray()..answer('warp_route=', stdout: 'warp_route=1\n');
      expect(await patch.probe(_context(session)), ServerPatchState.absent);
    });

    test('a container that does not answer is unknown', () async {
      expect(
        await patch.probe(_context(FakeSshSession())),
        ServerPatchState.unknown,
      );
    });
  });

  group('whether WARP answers', () {
    test('Cloudflare says the request came through it, and where', () {
      expect(
        warpTraceOf('fl=1\nip=104.28.1.1\nloc=NL\nwarp=on\n'),
        const WarpTrace(answered: true, region: 'NL'),
      );
    });

    test('a request past WARP is not an answer of it', () {
      expect(
        warpTraceOf('loc=RU\nwarp=off\n'),
        const WarpTrace(answered: false, region: 'RU'),
      );
    });

    test('is asked through the inbound that leads to WARP alone', () async {
      final session = FakeSshSession()
        ..answer(
          '--socks5-hostname 127.0.0.1:9060',
          stdout: 'loc=DE\nwarp=on\nwarp_trace=read\n',
        );
      expect(
        await patch.liveStatus(_context(session)),
        const WarpTrace(answered: true, region: 'DE'),
      );
    });

    test('a container that does not answer reports nothing', () async {
      expect(await patch.liveStatus(_context(FakeSshSession())), isNull);
    });
  });

  group('on an AmneziaWG container', () {
    final paths = warpPathsOf(DockerContainer.awg2);

    ServerPatchContext awgContext(
      FakeSshSession session, {
      DockerContainer docker = DockerContainer.awg2,
      Set<ServerPatchId> applied = const {},
      bool applying = false,
    }) => ServerPatchContext(
      session: session,
      container: ContainerConfig(
        containerName: docker.wireName,
        protocolConfig: OpaqueProtocolConfig(
          server: const {},
          client: const {},
          protocolName: docker.protocol.wireName,
        ),
        patches: {for (final id in applied) id: const {}},
      ),
      docker: docker,
      settings: WarpExitPatch.encodeServices(const {CheckedService.chatGpt}),
      applying: applying,
    );

    FakeSshSession awg({String tools = 'ready'}) => FakeSshSession()
      ..answer('warp_tools=', stdout: 'warp_tools=$tools\n')
      ..answer('awg genkey', stdout: 'warp_reg=done\n')
      ..containerFiles[paths.account] = _account
      ..containerFiles[paths.privateKey] = 'secret\n';

    test('is offered where the chain is, not on the older images', () {
      expect(patch.containers, contains(DockerContainer.awg2));
      expect(patch.containers, contains(DockerContainer.awgAlt));
      expect(patch.containers, isNot(contains(DockerContainer.awg)));
      expect(patch.containers, isNot(contains(DockerContainer.wireGuard)));
    });

    test('is refused beside a chain, which marks the same traffic', () async {
      final check = await patch.precheck(
        awgContext(awg(), applied: {ServerPatchId.multihop}),
      );
      expect(check.blocked, PatchFailureReason.warpBesideChain);
    });

    test('restarts nothing', () async {
      final check = await patch.precheck(awgContext(awg()));
      expect(check.canApply, isTrue);
      expect(check.notices, isEmpty);
    });

    test('a resolver it lacks is fetched only while applying', () async {
      final session = awg(tools: 'missing');
      expect((await patch.precheck(awgContext(session))).canApply, isTrue);
      expect(
        session.commands.where((line) => line.contains('apk add')),
        isEmpty,
      );

      final applying = await patch.precheck(
        awgContext(session, applying: true),
      );
      expect(
        session.commands.where((line) => line.contains('apk add')),
        hasLength(1),
      );
      expect(applying.blocked, PatchFailureReason.warpUnavailable);
    });

    test('a firewall that cannot catch a name is refused', () async {
      final check = await patch.precheck(awgContext(awg(tools: 'refused')));
      expect(check.blocked, PatchFailureReason.warpUnavailable);
    });

    test('a container that does not answer is not read as ready', () async {
      final check = await patch.precheck(awgContext(FakeSshSession()));
      expect(check.blocked, PatchFailureReason.containerUnreachable);
    });

    test('registers with a key of awg and raises plain WireGuard', () async {
      final session = awg();
      final applied = await patch.apply(awgContext(session));

      expect(session.scripts.first, contains('awg genkey'));
      expect(session.scripts.first, contains('dir=${paths.directory}'));
      final config = session.containerFiles['${paths.directory}/warp0.conf'];
      expect(config, contains('Address = 172.16.0.2/32\n'));
      expect(config, isNot(contains('2606:4700::1')));
      expect(config, contains('MTU = 1280'));
      expect(config, contains('Table = off'));
      expect(config, contains('Endpoint = 162.159.192.7:2408'));
      expect(config, isNot(contains('Jc =')));
      expect(applied.settings, {
        'services': ['chatGpt'],
      });
      expect(
        session.containerFiles,
        isNot(contains(xrayContainerPaths.config)),
      );
    });

    test('catches the chosen names alone and fills both sets', () async {
      final session = awg();
      final applied = await patch.apply(awgContext(session));

      final resolver =
          session.containerFiles['${paths.directory}/dnsmasq.conf'];
      expect(
        resolver,
        contains(
          'ipset=/openai.com/chatgpt.com/chat.com/oaistatic.com/'
          'oaiusercontent.com/sora.com/verqis-warp4,verqis-warp6\n',
        ),
      );
      expect(resolver, contains('cache-size=0'));
      final hook = applied.containerHook;
      expect(hook, contains("--hex-string '|076368617467707403636f6d00|'"));
      expect(hook, isNot(contains(dnsNameHex('youtube.com'))));
      expect(hook, contains('-i awg0 '));
      expect(hook, contains('ip -6 addr replace 2606:4700::1/128 dev warp0'));
    });

    test('the second entrance catches on its own interface', () async {
      final alt = warpPathsOf(DockerContainer.awgAlt);
      final session = awg()
        ..containerFiles[alt.account] = _account
        ..containerFiles[alt.privateKey] = 'secret\n';
      final applied = await patch.apply(
        awgContext(session, docker: DockerContainer.awgAlt),
      );
      expect(applied.containerHook, contains('-i awg1 '));
      expect(applied.containerHook, isNot(contains('-i awg0 ')));
    });

    test('is applied with the interface, the route and the rules', () async {
      final tag = 'verqis-warp:${DockerContainer.awg2.wireName}:';
      final session = FakeSshSession()
        ..answer(
          'warp_route=',
          stdout:
              'warp_route=1\nwarp_link=up\n'
              '-A PREROUTING -i awg0 -m comment --comment "$tag" -j MARK\n',
        );
      expect(await patch.probe(awgContext(session)), ServerPatchState.applied);
    });

    test('an interface that is down is absent', () async {
      final session = FakeSshSession()
        ..answer('warp_route=', stdout: 'warp_route=1\n');
      expect(await patch.probe(awgContext(session)), ServerPatchState.absent);
    });

    test('WARP is asked through its interface', () async {
      final session = FakeSshSession()
        ..answer(
          '--interface warp0',
          stdout: 'loc=NL\nwarp=on\nwarp_trace=read\n',
        );
      expect(
        await patch.liveStatus(awgContext(session)),
        const WarpTrace(answered: true, region: 'NL'),
      );
    });

    test('counts the addresses of both sets in the same request', () async {
      final session = FakeSshSession()
        ..answer(
          '--interface warp0',
          stdout: 'loc=FI\nwarp=on\nwarp_trace=read\nwarp_addresses=37\n',
        );
      expect(
        await patch.liveStatus(awgContext(session)),
        const WarpTrace(answered: true, region: 'FI', addresses: 37),
      );
      expect(session.commands.single, contains('ipset list -t verqis-warp6'));
    });

    test('the names a device must ask in plain DNS are those caught', () {
      expect(
        WarpExitPatch.namesOf(
          WarpExitPatch.encodeServices(const {CheckedService.claude}),
        ),
        warpServiceDomains[CheckedService.claude],
      );
    });
  });
}
