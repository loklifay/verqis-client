import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/patches/tor_onion_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/install/xray_server_apply.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

ServerPatchContext _context(
  FakeSshSession session, {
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
);

FakeSshSession _redirectable({List<String> tor = const ['tor=1']}) =>
    FakeSshSession()
      ..answer('verqis-tor-test', stdout: 'redirectable\n')
      ..answerEach('command -v tor', tor);

void main() {
  const patch = TorOnionPatch();

  group('refusing where it cannot work', () {
    test('a firewall that cannot match or redirect is refused', () async {
      final session = FakeSshSession()
        ..answer('command -v tor', stdout: 'tor=1');
      final check = await patch.precheck(_context(session));
      expect(check.blocked, PatchFailureReason.torUnavailable);
    });

    test('a container that does not answer is not read as ready', () async {
      final session = FakeSshSession()
        ..answer('verqis-tor-test', stdout: 'redirectable\n');
      final check = await patch.precheck(_context(session));
      expect(check.blocked, PatchFailureReason.containerUnreachable);
    });

    test('a missing tor is no reason to refuse before applying', () async {
      final check = await patch.precheck(
        _context(_redirectable(tor: const ['tor=0'])),
      );
      expect(check.canApply, isTrue);
    });

    test('applying installs tor and goes ahead once it is there', () async {
      final session = _redirectable(tor: const ['tor=0', 'tor=1']);
      final check = await patch.precheck(_context(session).whileApplying);
      expect(check.canApply, isTrue);
      expect(session.commands, contains(contains('apk add --no-cache tor')));
    });

    test('a tor that would not install is refused', () async {
      final check = await patch.precheck(
        _context(_redirectable(tor: const ['tor=0'])).whileApplying,
      );
      expect(check.blocked, PatchFailureReason.torMissing);
    });
  });

  group('the hook it lays down', () {
    test(
      'catches .onion lookups and their connections on the tunnel',
      () async {
        final applied = await patch.apply(_context(_redirectable()));
        final hook = applied.containerHook;

        expect(
          hook,
          contains(
            "-i awg0 -p udp --dport 53 \\\n"
            "  -m string --algo bm --icase --hex-string '|056f6e696f6e00|'",
          ),
        );
        expect(hook, contains('-j REDIRECT --to-ports 9053'));
        expect(hook, contains('-i awg0 -p tcp -d 100.127.0.0/16'));
        expect(hook, contains('-j REDIRECT --to-ports 9040'));
        expect(hook, contains('verqis-tor:amnezia-awg2:'));
      },
    );

    test('tells Tor to map .onion alone, on the tunnel address', () async {
      final hook = (await patch.apply(_context(_redirectable()))).containerHook;

      expect(hook, contains('AutomapHostsSuffixes .onion'));
      expect(hook, contains('VirtualAddrNetworkIPv4 100.127.0.0/16'));
      expect(hook, contains(r'DNSPort $gateway:9053'));
      expect(hook, contains(r'TransPort $gateway:9040'));
      expect(hook, contains('SocksPort 0'));
    });

    test('a WireGuard container is caught on its own interface', () async {
      final hook = (await patch.apply(
        _context(_redirectable(), docker: DockerContainer.wireGuard),
      )).containerHook;
      expect(hook, contains('show dev wg0'));
      expect(hook, contains('-i wg0 -p tcp'));
    });

    test('removal stops Tor and drops the rules', () async {
      final session = _redirectable();
      await patch.remove(_context(session));
      final script = session.scripts.single;
      expect(script, contains("drop_tagged nat PREROUTING 'verqis-tor:"));
      expect(script, contains(r'kill "$(cat "$dir/tor.pid")"'));
      expect(script, contains(r'rm -rf "$dir"'));
    });
  });

  group('what it reads back', () {
    FakeSshSession probed(String stdout) =>
        FakeSshSession()
          ..answer('iptables -t nat -S PREROUTING', stdout: stdout);

    const rules =
        '-A PREROUTING -i awg0 -p tcp -d 100.127.0.0/16 '
        '-m comment --comment "verqis-tor:amnezia-awg2:" '
        '-j REDIRECT --to-ports 9040\n';

    test('the rules and a running Tor are applied', () async {
      final state = await patch.probe(_context(probed('${rules}tor=running')));
      expect(state, ServerPatchState.applied);
    });

    test('the rules without Tor lead nowhere, so they are absent', () async {
      final state = await patch.probe(_context(probed('${rules}tor=stopped')));
      expect(state, ServerPatchState.absent);
    });

    test('another container\'s rules are not ours', () async {
      final state = await patch.probe(
        _context(probed('${rules}tor=running'), docker: DockerContainer.awg),
      );
      expect(state, ServerPatchState.absent);
    });

    test('a container that does not answer is unknown', () async {
      final state = await patch.probe(_context(FakeSshSession()));
      expect(state, ServerPatchState.unknown);
    });
  });

  group('XRay, which gets the name itself', () {
    const unrouted = '{"outbounds":[{"protocol":"freedom"}]}\n';

    FakeSshSession xray({String config = unrouted}) => FakeSshSession()
      ..answer('command -v tor', stdout: 'tor=1')
      ..containerFiles[xrayContainerPaths.config] = config;

    test('needs no firewall, and says the core will restart', () async {
      final check = await patch.precheck(
        _context(xray(), docker: DockerContainer.xray),
      );
      expect(check.canApply, isTrue);
      expect(check.notices, {PatchNotice.containerRestart});
    });

    test('a server already routing .onion is not restarted', () async {
      final session = xray(config: withOnionRouted(unrouted));
      final check = await patch.precheck(
        _context(session, docker: DockerContainer.xray),
      );
      await patch.apply(_context(session, docker: DockerContainer.xray));

      expect(check.notices, isEmpty);
      expect(
        session.commands.where((line) => line.contains('restart')),
        isEmpty,
      );
    });

    test('applying routes .onion to Tor and runs it on loopback', () async {
      final session = xray();
      final hook = (await patch.apply(
        _context(session, docker: DockerContainer.xray),
      )).containerHook;

      expect(
        session.containerFiles[xrayContainerPaths.config],
        contains(xrayOnionOutboundTag),
      );
      expect(hook, contains('SocksPort 127.0.0.1:9050'));
      expect(hook, isNot(contains('TransPort')));
      expect(hook, isNot(contains('iptables')));
    });

    test('a running Tor behind the route is applied', () async {
      final session = xray(config: withOnionRouted(unrouted))
        ..answer('iptables -t nat -S PREROUTING', stdout: 'tor=running\n');
      final state = await patch.probe(
        _context(session, docker: DockerContainer.xray),
      );
      expect(state, ServerPatchState.applied);
    });

    test('a route the server lost is absent', () async {
      final session = xray()
        ..answer('iptables -t nat -S PREROUTING', stdout: 'tor=running\n');
      final state = await patch.probe(
        _context(session, docker: DockerContainer.xray),
      );
      expect(state, ServerPatchState.absent);
    });
  });

  group('how far Tor got', () {
    test('the last bootstrap line is the answer', () {
      expect(
        torBootstrapOf(
          'Oct 23 10:00:00.000 [notice] Bootstrapped 10% (conn_done): Connected\n'
          'Oct 23 10:00:02.000 [notice] Bootstrapped 45% (requesting_descriptors)\n',
        ),
        const TorBootstrap(percent: 45),
      );
    });

    test('a complaint after it is a Tor that is stuck', () {
      final bootstrap = torBootstrapOf(
        '[notice] Bootstrapped 5% (conn): Connecting to a relay\n'
        '[warn] Problem bootstrapping. Stuck at 5% (conn): Connecting to a '
        'relay. (Connection timed out; TIMEOUT; count 10)\n',
      );
      expect(bootstrap, const TorBootstrap(percent: 5, stuck: true));
    });

    test('progress after a complaint is progress again', () {
      final bootstrap = torBootstrapOf(
        '[warn] Problem bootstrapping. Stuck at 5% (conn): Connecting\n'
        '[notice] Bootstrapped 100% (done): Done\n',
      );
      expect(bootstrap.done, isTrue);
    });

    test('a log with nothing yet is the start', () {
      expect(torBootstrapOf(''), const TorBootstrap(percent: 0));
    });

    test('is read from the log of the container', () async {
      final session = FakeSshSession()
        ..answer(
          TorOnionPatch.logPath,
          stdout: '[notice] Bootstrapped 100% (done): Done\ntor_log=read\n',
        );
      expect(
        await patch.liveStatus(_context(session)),
        const TorBootstrap(percent: 100),
      );
    });

    test('a container that does not answer reports nothing', () async {
      expect(await patch.liveStatus(_context(FakeSshSession())), isNull);
    });
  });
}
