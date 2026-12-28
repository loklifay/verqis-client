// Applies the patches to a throwaway VPS with AmneziaWG, changing its firewall.
// LIVE_REBOOT=1 and LIVE_RECREATE=1 add slow destructive cases, LIVE_KEEP=1
// leaves the inner network closed:
//   VPS_HOST=... VPS_PORT=... VPS_USER=root VPS_SECRET=... flutter test test_live/server_patch_live_test.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/awg_mimicry.dart';
import 'package:verqis_client/data/config/port_range_codec.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/install/patches/inner_network_patch.dart';
import 'package:verqis_client/data/install/patches/isolation_patch.dart';
import 'package:verqis_client/data/install/patches/port_range_patch.dart';
import 'package:verqis_client/data/install/patches/probe_responder_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

const ServerPatchRunner _runner = ServerPatchRunner();
const PortRangePatch _range = PortRangePatch();
const IsolationPatch _isolation = IsolationPatch();
const InnerNetworkPatch _innerNetwork = InnerNetworkPatch();
const ProbeResponderPatch _responder = ProbeResponderPatch();

/// Well clear of anything a server runs by habit.
const ServerPortRange _band = ServerPortRange(ports: PortRange(20000, 20100));

/// Need not be a live access. Point LIVE_ISOLATED at one to watch the drop
/// counter move.
final String _isolated = liveSetting('LIVE_ISOLATED', '10.8.1.9');

void main() {
  final container = liveSetting('LIVE_CONTAINER', 'amnezia-awg2');
  final port = liveSetting('LIVE_PORT', '55424');

  late SshSession session;

  Future<SshSession> connect() => DartSshSession.connect(
    hostName: liveSetting('VPS_HOST'),
    credentials: vpsCredentials(),
    checkHostKey: const AnyHostKey(),
  );

  ServerPatchContext contextOf(
    Map<String, Object?> settings, {
    Map<String, Object?> server = const {},
  }) => ServerPatchContext(
    session: session,
    container: ContainerConfig(
      containerName: container,
      protocolConfig: OpaqueProtocolConfig(
        server: {'port': port, ...server},
        client: const {},
        protocolName: 'awg',
      ),
    ),
    docker: DockerContainer.awg2,
    settings: settings,
  );

  Future<String> ask(String command) async =>
      (await session.run(command)).output;

  Future<String> natRules() =>
      readRemote(session, 'sudo iptables -t nat -S PREROUTING');

  Future<String> forwardRules() =>
      readRemote(session, 'sudo docker exec -i $container iptables -S FORWARD');

  /// The rule has to point at this one, not merely at one of the container's.
  Future<String> publishedAddress() async {
    final rules = await ask('sudo iptables -t nat -S DOCKER');
    return RegExp(r'--dport ' + port + r' -j DNAT --to-destination ([0-9.]+)')
            .firstMatch(rules)
            ?.group(1) ??
        '';
  }

  setUp(() async => session = await connect());
  tearDown(() async => session.close());

  group('the entrance range', () {
    test(
      'applying puts one rule at the address the port is published on',
      () async {
        await _runner.apply(_range, contextOf(encodePortRange(_band)));

        final rules = await natRules();
        final ours = [
          for (final line in rules.split('\n'))
            if (line.contains('${PortRangePatch.tag}:$container:')) line,
        ];

        expect(ours, hasLength(1), reason: rules);
        expect(ours.single, contains('--dport 20000:20100'));
        expect(ours.single, contains('-p udp'));
        expect(
          ours.single,
          contains('--to-destination ${await publishedAddress()}:$port'),
        );
      },
    );

    test('the probe agrees with the machine', () async {
      expect(
        await _range.probe(contextOf(encodePortRange(_band))),
        ServerPatchState.applied,
      );
    });

    /// A second rule beside the first would be a band nobody can find.
    test('applying twice leaves one rule, not two', () async {
      await _runner.apply(_range, contextOf(encodePortRange(_band)));

      final ours = [
        for (final line in (await natRules()).split('\n'))
          if (line.contains('${PortRangePatch.tag}:$container:')) line,
      ];
      expect(ours, hasLength(1));
    });

    test('the container is left alone entirely', () async {
      expect(
        await ask('sudo docker exec -i $container ls /opt/amnezia/'),
        isNot(contains('start.sh.orig')),
      );
    });

    test(
      'the rule comes back after a reboot',
      () async {
        final before = await publishedAddress();
        await session.run('sudo systemctl reboot');
        await session.close();

        session = await _reconnect(connect);

        // The band's hook waits for the container to be published first.
        final back = DateTime.now();
        var rules = await natRules();
        while (!rules.contains('--to-destination $before:$port') &&
            DateTime.now().difference(back) < const Duration(minutes: 3)) {
          await Future<void>.delayed(const Duration(seconds: 5));
          rules = await natRules();
        }
        stdout.writeln(
          'the rule was back ${DateTime.now().difference(back).inSeconds}s '
          'after SSH answered',
        );
        expect(rules, contains('${PortRangePatch.tag}:$container:'));
        expect(rules, contains('--to-destination $before:$port'));
      },
      skip: liveAsked('LIVE_REBOOT') ? null : 'set LIVE_REBOOT=1',
      timeout: const Timeout(Duration(minutes: 10)),
    );

    /// A bridge address is handed out, not owned: a rule that remembered the
    /// old one would survive every restart and answer for nothing.
    test(
      'the rule follows the container to its new address',
      () async {
        final before = await publishedAddress();

        // Docker hands a container its old address back when it is still free.
        await session.run(
          'sudo docker stop $container && '
          'sudo docker run -d --name squatter --network amnezia-dns-net '
          '--ip $before --entrypoint sh amneziavpn/amneziawg-go -c "sleep 600"',
        );
        await session.run('sudo docker start $container');
        final patience = Patience();
        await waitForInterface(session, container, patience);

        final after = await patience.until(
          'the published address',
          publishedAddress,
          (address) => address.isNotEmpty,
        );
        expect(after, isNot(before), reason: 'the address did not change');

        // Nothing by hand: the agent's watcher has to notice.
        var ours = <String>[];
        final started = DateTime.now();
        while (DateTime.now().difference(started) <
            const Duration(minutes: 2)) {
          ours = [
            for (final line in (await natRules()).split('\n'))
              if (line.contains('${PortRangePatch.tag}:$container:')) line,
          ];
          if (ours.length == 1 && ours.single.contains('$after:$port')) break;
          await Future<void>.delayed(const Duration(seconds: 3));
        }
        stdout.writeln(
          'the watcher moved the rule in '
          '${DateTime.now().difference(started).inSeconds}s',
        );
        expect(ours, hasLength(1), reason: 'the old rule was left beside it');
        expect(ours.single, contains('--to-destination $after:$port'));

        await session.run('sudo docker rm -f squatter');
      },
      skip: liveAsked('LIVE_RECREATE') ? null : 'set LIVE_RECREATE=1',
      timeout: const Timeout(Duration(minutes: 10)),
    );

    /// `amnezia-awg` is a prefix of `amnezia-awg2`, so the tag's terminator
    /// keeps one container's removal from taking the other's band.
    test('taking one container\'s band off leaves the other\'s alone', () async {
      const neighbour = 'amnezia-awg';
      await session.run(
        'sudo iptables -t nat -A PREROUTING -i eth0 -p udp --dport 30000:30100 '
        '-m comment --comment "${PortRangePatch.tag}:$neighbour:" '
        '-j DNAT --to-destination 172.29.172.9:51820',
      );

      await _runner.remove(
        _range,
        ServerPatchContext(
          session: session,
          container: const ContainerConfig(
            containerName: neighbour,
            protocolConfig: OpaqueProtocolConfig(
              server: {'port': '51820'},
              client: {},
              protocolName: 'awg',
            ),
          ),
          docker: DockerContainer.awg,
          settings: encodePortRange(_band),
        ),
      );

      final rules = await natRules();
      expect(rules, isNot(contains('${PortRangePatch.tag}:$neighbour:')));
      expect(rules, contains('${PortRangePatch.tag}:$container:'));
    });

    /// A rule already in the chain cannot be rolled back to what it displaced.
    test('a band holding a port that is taken is refused by name', () async {
      await session.run(
        'nohup timeout 30 nc -u -l 20050 >/dev/null 2>&1 & sleep 2',
      );

      final check = await _range.precheck(contextOf(encodePortRange(_band)));

      await session.run('sudo pkill -f "nc -u -l 20050" || true');

      expect(check.blocked, PatchFailureReason.portInUse);
      expect(check.detail, contains('20050'));
    }, timeout: const Timeout(Duration(minutes: 2)));

    /// Half a band is a rule nobody can find: finished or rolled back, never
    /// half.
    test(
      'a connection lost in the middle leaves nothing that a repeat cannot fix',
      () async {
        final flaky = _DropsOut(session, 5);

        await expectLater(
          _runner.apply(
            _range,
            ServerPatchContext(
              session: flaky,
              container: contextOf(const {}).container,
              docker: DockerContainer.awg2,
              settings: encodePortRange(_band),
            ),
          ),
          throwsA(isA<SshFailure>()),
        );

        await _runner.apply(_range, contextOf(encodePortRange(_band)));

        final ours = [
          for (final line in (await natRules()).split('\n'))
            if (line.contains('${PortRangePatch.tag}:$container:')) line,
        ];
        expect(ours, hasLength(1));
        expect(
          await ask('ls ${PatchHostHooks.directory}'),
          contains('portRange'),
        );
      },
    );

    test('removing takes the rule and the hook, and nothing else', () async {
      final left = withoutOwnRule(
        rulesIn(await natRules()),
        '${PortRangePatch.tag}:$container:',
      );

      await _runner.remove(_range, contextOf(encodePortRange(_band)));

      expect(left, contains(endsWith('-j DOCKER')));
      expect(rulesIn(await natRules()), orderedEquals(left));
      expect(
        await ask('ls ${PatchHostHooks.directory} 2>/dev/null'),
        isNot(contains('portRange')),
      );
    });

    test('removing twice is the same as removing once', () async {
      final once = rulesIn(await natRules());

      await _runner.remove(_range, contextOf(encodePortRange(_band)));

      expect(
        once,
        isNot(contains(contains('${PortRangePatch.tag}:$container:'))),
      );
      expect(rulesIn(await natRules()), orderedEquals(once));
    });
  });

  group('access isolation', () {
    test('applying cuts the address off in both directions', () async {
      await _runner.apply(
        _isolation,
        contextOf(encodeIsolatedAddresses([_isolated])),
      );

      final rules = await forwardRules();
      expect(rules, contains('-s $_isolated/32'));
      expect(rules, contains('-d $_isolated/32'));
      expect(rules, contains('${IsolationPatch.tag}:$container:$_isolated:'));
    });

    /// The container lays its rules down from scratch at every start.
    test('the rules come back after the container restarts', () async {
      expect(
        await ask(
          'sudo docker exec -i $container cat ${PatchEntrypoint.script}',
        ),
        contains(PatchEntrypoint.marker),
      );

      await session.run('sudo docker restart $container');
      final patience = Patience();
      await waitForInterface(session, container, patience);

      final rule = '${IsolationPatch.tag}:$container:$_isolated:';
      await patience.until(
        'the isolation rule',
        () => ask('sudo docker exec -i $container iptables -S FORWARD'),
        (rules) => rules.contains(rule),
      );
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('the drop stands before the accept the stock script adds', () async {
      // A rule behind `-A FORWARD -i awg0 -j ACCEPT` never matches.
      final rules = (await forwardRules()).split('\n');
      final ours = rules.indexWhere(
        (line) => line.contains(IsolationPatch.tag),
      );
      final stock = rules.indexWhere(
        (line) => line.contains('-i awg0 -j ACCEPT'),
      );
      expect(ours, greaterThan(-1));
      expect(stock, greaterThan(-1));
      expect(ours, lessThan(stock));
    });

    /// The installer's own patches keep the wrapper for their hooks.
    test(
      'removing leaves the container as the other patches need it',
      () async {
        final files = entrypointWithout(
          await entrypointFiles(session, container),
          ServerPatchId.isolation,
        );
        final rules = withoutOwnRule(
          rulesIn(await forwardRules()),
          '${IsolationPatch.tag}:$container:',
          count: 2,
        );
        final copy = PatchHostHooks.containerHookPath(
          container,
          ServerPatchId.isolation,
        );
        expect(await ask('ls $copy'), contains(copy));

        await _runner.remove(
          _isolation,
          contextOf(encodeIsolatedAddresses([_isolated])),
        );

        expect(await entrypointFiles(session, container), files);
        expect(rulesIn(await forwardRules()), orderedEquals(rules));
        expect((await session.run('ls $copy')).exitCode, isNot(0));
      },
    );
  });

  group('the inner network', () {
    Future<String> chainRules() => readRemote(
      session,
      'sudo docker exec -i $container iptables -S ${InnerNetworkPatch.chain}',
    );

    test('every network of the container is refused past AmneziaDNS', () async {
      await _runner.apply(_innerNetwork, contextOf(const {}));

      final rules = await chainRules();
      final networks = (await ask(
        "sudo docker exec -i $container ip -4 route show | awk '/ dev eth/ && "
        "\$1 != \"default\" { print \$1 }'",
      )).trim().split('\n');
      expect(networks, hasLength(greaterThan(1)));
      for (final network in [
        ...networks,
        ...InnerNetworkPatch.cloudAddresses,
      ]) {
        expect(rules, contains('-d $network'));
      }
      expect(
        rules.indexOf('-d 172.29.172.254/32 -j RETURN'),
        inInclusiveRange(0, rules.indexOf('-j REJECT')),
      );
      expect(
        await _innerNetwork.probe(contextOf(const {})),
        ServerPatchState.applied,
      );
    });

    test('the refusal comes back after the container restarts', () async {
      await session.run('sudo docker restart $container');
      final patience = Patience();
      await waitForInterface(session, container, patience);
      await patience.until(
        'the inner network rule',
        () => ask('sudo docker exec -i $container iptables -S FORWARD'),
        (rules) => rules.contains('${InnerNetworkPatch.tag}:$container:'),
      );
    }, timeout: const Timeout(Duration(minutes: 5)));

    test(
      'removing leaves neither the rule nor the chain',
      skip: liveAsked('LIVE_KEEP') ? 'LIVE_KEEP=1' : null,
      () async {
        await _runner.remove(_innerNetwork, contextOf(const {}));

        expect(await forwardRules(), isNot(contains(InnerNetworkPatch.tag)));
        expect(
          await ask(
            'sudo docker exec -i $container iptables -S ${InnerNetworkPatch.chain}',
          ),
          isNot(contains('REJECT')),
        );
      },
    );
  });

  /// Probes leave this machine for the published port, the way a censor's
  /// would. The tunnel profile is a DNS query whatever the live server holds.
  group('the probe responder', () {
    final mimicking = buildSignaturePackets(
      AwgMimicry.dnsQuery,
      random: Random(5),
    );
    ServerPatchContext responding() => contextOf(const {}, server: mimicking);
    final serverAddress = liveSetting('VPS_HOST');

    Future<String> probeRule() async {
      final rules = await ask(
        'sudo docker exec -i $container iptables -t nat -S PREROUTING',
      );
      return rules
          .split('\n')
          .firstWhere(
            (line) => line.contains('${ProbeResponderPatch.tag}:$container:'),
            orElse: () => '',
          );
    }

    Future<int> probeHits() async {
      final counted = await ask(
        'sudo docker exec -i $container iptables -t nat -L PREROUTING -v -n -x',
      );
      final line = counted
          .split('\n')
          .firstWhere(
            (line) => line.contains(ProbeResponderPatch.tag),
            orElse: () => '',
          );
      return int.tryParse(line.trim().split(RegExp(r'\s+')).first) ?? -1;
    }

    test(
      'applying redirects the probe shape and starts the responder',
      () async {
        expect((await _responder.precheck(responding())).blocked, isNull);
        await _runner.apply(_responder, responding());

        expect(await probeRule(), contains('--dport $port'));
        expect(
          await probeRule(),
          contains('--to-ports ${ProbeResponderPatch.redirectPort}'),
        );
        expect(await _responder.probe(responding()), ServerPatchState.applied);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

    test('a probe of that protocol is answered from the tunnel port', () async {
      final before = await probeHits();
      final reply = await _exchange(serverAddress, int.parse(port), _dnsProbe);

      expect(reply, isNotNull, reason: 'no answer to a DNS query in 5 s');
      expect(reply!.port, int.parse(port));
      expect(reply.data.sublist(0, 2), _dnsProbe.sublist(0, 2));
      expect(reply.data[3] & 0x0f, 5, reason: 'REFUSED');
      expect(await probeHits(), greaterThan(before));
    });

    test('nothing else reaches the responder', () async {
      final before = await probeHits();
      final noise = List<int>.generate(148, (i) => (i * 37 + 11) & 0xff);
      expect(await _exchange(serverAddress, int.parse(port), noise), isNull);
      expect(
        await _exchange(serverAddress, int.parse(port), _stunProbe),
        isNull,
      );
      expect(await probeHits(), before);
    });

    test('the container hook brings it back after a restart', () async {
      await session.run('sudo docker restart $container');
      final patience = Patience();
      await waitForInterface(session, container, patience);

      await patience.until('the probe rule', probeRule, (r) => r.isNotEmpty);
      await patience.until(
        'the responder',
        () => ask('sudo docker exec -i $container netstat -lun 2>/dev/null'),
        (ports) => ports.contains(':${ProbeResponderPatch.redirectPort}'),
      );
      final reply = await _exchange(serverAddress, int.parse(port), _dnsProbe);
      expect(reply?.port, int.parse(port));
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('the responder port is open inside the container alone', () async {
      expect(
        (await ask(
          'sudo ss -lun | grep -c :${ProbeResponderPatch.redirectPort} || true',
        )).trim(),
        '0',
      );
      expect(
        await ask('sudo docker exec -i $container netstat -lun 2>/dev/null'),
        contains(':${ProbeResponderPatch.redirectPort}'),
      );
    });

    test('removing takes the rule and the process away', () async {
      await _runner.remove(_responder, responding());

      expect(await probeRule(), isEmpty);
      expect(await _responder.probe(responding()), ServerPatchState.absent);
      expect(
        (await ask(
          'sudo docker exec -i $container sh -c '
          '"ps | grep -c [p]robe-responder || true"',
        )).trim(),
        '0',
      );
      expect(
        await _exchange(serverAddress, int.parse(port), _dnsProbe),
        isNull,
      );
    });
  });
}

final List<int> _dnsProbe =
    [0x12, 0x34, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0] +
    utf8.encode('\u0003www\u0007example\u0003com') +
    [0x00, 0, 1, 0, 1];

final List<int> _stunProbe =
    [0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xa4, 0x42] + List<int>.filled(12, 7);

/// The first datagram back within five seconds, or null.
Future<Datagram?> _exchange(String host, int port, List<int> probe) async {
  final address = (await InternetAddress.lookup(host)).first;
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final reply = Completer<Datagram?>();
  socket.listen((event) {
    if (event != RawSocketEvent.read || reply.isCompleted) return;
    final datagram = socket.receive();
    if (datagram != null) reply.complete(datagram);
  });
  for (var attempt = 0; attempt < 3 && !reply.isCompleted; attempt++) {
    socket.send(probe, address, port);
    await Future.any([
      reply.future,
      Future<void>.delayed(const Duration(milliseconds: 1500)),
    ]);
  }
  final answer = reply.isCompleted ? await reply.future : null;
  socket.close();
  return answer;
}

Future<SshSession> _reconnect(Future<SshSession> Function() connect) async {
  for (var attempt = 0; attempt < 60; attempt++) {
    await Future<void>.delayed(const Duration(seconds: 5));
    try {
      return await connect();
    } on Object {
      continue;
    }
  }
  throw StateError('the server did not come back');
}

/// Everything before the cut really happened on the machine.
final class _DropsOut implements SshSession {
  _DropsOut(this._session, this._after);

  final SshSession _session;
  int _after;

  int steps = 0;

  Future<T> _step<T>(Future<T> Function() action) {
    steps++;
    if (_after-- <= 0) {
      throw const SshFailure(SshFailureReason.unreachable);
    }
    return action();
  }

  @override
  Future<SshCommandResult> run(
    String command, {
    void Function(String chunk)? onOutput,
  }) => _step(() => _session.run(command, onOutput: onOutput));

  @override
  Future<SshCommandResult> runScript(
    String script, {
    void Function(String chunk)? onOutput,
  }) => _step(() => _session.runScript(script, onOutput: onOutput));

  @override
  Future<SshCommandResult> runScriptInContainer(
    String container,
    String script, {
    String shell = 'bash',
  }) => _step(
    () => _session.runScriptInContainer(container, script, shell: shell),
  );

  @override
  Future<void> uploadFile(String remotePath, List<int> data) =>
      _step(() => _session.uploadFile(remotePath, data));

  @override
  Future<void> uploadTextToContainer(
    String container,
    String text,
    String remotePath, {
    bool append = false,
  }) => _step(
    () => _session.uploadTextToContainer(
      container,
      text,
      remotePath,
      append: append,
    ),
  );

  @override
  Future<String> readTextFromContainer(String container, String remotePath) =>
      _step(() => _session.readTextFromContainer(container, remotePath));

  @override
  Future<List<String>> readTextsFromContainer(
    String container,
    List<String> remotePaths,
  ) => _step(() => _session.readTextsFromContainer(container, remotePaths));

  @override
  Future<bool> answers({required Duration within}) =>
      _session.answers(within: within);

  @override
  Future<HostSystem> hostSystem() => _session.hostSystem();

  @override
  Future<void> reconnect() => _step(_session.reconnect);

  @override
  Future<void> close() async {}
}
