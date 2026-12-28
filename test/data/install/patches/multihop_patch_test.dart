import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/multihop_codec.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/multihop_link.dart';
import 'package:verqis_client/data/install/patches/multihop_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';
const MultihopPatch _patch = MultihopPatch();

MultihopLink _link({List<String> addresses = const ['10.8.1.2']}) =>
    MultihopLink(
      exitServerId: 'exit-server',
      exitContainer: 'amnezia-awg2',
      exitClientId: 'c2VydmVyLXB1YmxpYy1rZXk=',
      address: '10.9.0.7',
      config: '[Interface]\nTable = off\nPrivateKey = key\n',
      signatures: const {'i1': '<b 0xf1e2d3>'},
      packetCost: 150,
      addresses: addresses,
    );

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf(
    MultihopLink? link, {
    DockerContainer docker = DockerContainer.awg2,
  }) => ServerPatchContext(
    session: session,
    container: ContainerConfig(
      containerName: docker.wireName,
      protocolConfig: const OpaqueProtocolConfig(
        server: {},
        client: {},
        protocolName: 'awg',
      ),
    ),
    docker: docker,
    settings: link == null ? const {} : encodeMultihop(link),
  );

  String tagOf(String address) => '${MultihopPatch.tag}:$_container:$address:';

  setUp(() {
    session = FakeSshSession();
    session.answer('command -v awg-quick', stdout: 'ready\n');
  });

  test('it is offered on the image that carries awg-quick', () {
    expect(_patch.containers, contains(DockerContainer.awg2));
    expect(_patch.containers, contains(DockerContainer.awgAlt));
    expect(_patch.containers, isNot(contains(DockerContainer.xray)));
    expect(_patch.containers, isNot(contains(DockerContainer.awg)));
  });

  group('the precheck', () {
    test('a container with no exit chosen is refused by name', () async {
      final check = await _patch.precheck(contextOf(null));

      expect(check.blocked, PatchFailureReason.chainExitNotChosen);
    });

    test('an image without the tools is refused before anything is done', () {
      final bare = FakeSshSession();

      expect(
        const MultihopPatch()
            .precheck(
              ServerPatchContext(
                session: bare,
                container: const ContainerConfig(
                  containerName: _container,
                  protocolConfig: OpaqueProtocolConfig(
                    server: {},
                    client: {},
                    protocolName: 'awg',
                  ),
                ),
                docker: DockerContainer.awg2,
                settings: encodeMultihop(_link()),
              ),
            )
            .then((check) => check.blocked),
        completion(PatchFailureReason.containerLacksChainTools),
      );
    });

    test('an image that answers is ready', () async {
      final check = await _patch.precheck(contextOf(_link()));

      expect(check.canApply, isTrue);
    });

    test('a container sending services through WARP is refused', () async {
      final base = contextOf(_link());
      final check = await _patch.precheck(
        ServerPatchContext(
          session: session,
          container: base.container.withPatch(ServerPatchId.warpExit),
          docker: base.docker,
          settings: base.settings,
        ),
      );

      expect(check.blocked, PatchFailureReason.chainBesideWarp);
    });
  });

  group('applying', () {
    test('the config and the signatures go into the container', () async {
      await _patch.apply(contextOf(_link()));

      final paths = {
        for (final upload in session.containerUploads) upload.path,
      };
      expect(paths, contains('/opt/amnezia/awg/multihop/hop0.conf'));
      expect(paths, contains('/opt/amnezia/awg/multihop/junk'));
      expect(
        session.containerUploads
            .firstWhere((upload) => upload.path.endsWith('junk'))
            .text,
        contains("awg set hop0 i1 '<b 0xf1e2d3>'"),
      );
    });

    test('the config is left readable by root alone', () async {
      await _patch.apply(contextOf(_link()));

      expect(session.commands.join('\n'), contains('chmod 600'));
    });

    test('one rule per address and nothing else marks anybody', () async {
      final applied = await _patch.apply(
        contextOf(_link(addresses: const ['10.8.1.2', '10.8.1.5'])),
      );

      final marks = [
        for (final line in applied.containerHook.split('\n'))
          if (line.contains('-j MARK')) line,
      ];
      expect(marks, hasLength(2));
      expect(marks.first, contains('-s 10.8.1.2'));
      expect(marks.last, contains('-s 10.8.1.5'));
    });

    test(
      'a connection that came in from the uplink is kept out of it',
      () async {
        final applied = await _patch.apply(contextOf(_link()));
        final hook = applied.containerHook;

        expect(
          hook,
          contains('CONNMARK --set-mark ${MultihopPatch.uplinkMark}'),
        );
        expect(hook, contains('CONNMARK --restore-mark'));
        expect(
          hook.indexOf('--mark ${MultihopPatch.uplinkMark}'),
          lessThan(hook.indexOf('-j MARK')),
        );
      },
    );

    test('the source is rewritten rather than put on the interface', () async {
      final applied = await _patch.apply(contextOf(_link()));

      expect(
        applied.containerHook,
        contains(
          '-o hop0 -m comment --comment '
          '"${MultihopPatch.tag}:$_container:snat:" '
          '-j SNAT --to-source 10.9.0.7',
        ),
      );
      expect(applied.containerHook, isNot(contains('MASQUERADE')));
    });

    /// An interface with no address fails even the loose reverse-path check, and
    /// the value in force is the larger of `all` and its own.
    test('the hop is taken out of the reverse-path check', () async {
      final applied = await _patch.apply(contextOf(_link()));

      expect(
        applied.containerHook,
        contains('sysctl -w net.ipv4.conf.hop0.rp_filter=0'),
      );
      expect(
        applied.containerHook,
        contains('sysctl -w net.ipv4.conf.all.rp_filter=0'),
      );
      expect(applied.containerHook, contains('rp_filter.all'));
      expect(applied.containerHook, isNot(contains('rp_filter=2')));
    });

    test('the second family is refused rather than let out here', () async {
      final applied = await _patch.apply(contextOf(_link()));

      expect(
        applied.containerHook,
        contains('ip -6 route replace unreachable default table 51821'),
      );
    });

    test('the interface of the entry is the one the context names', () async {
      final applied = await _patch.apply(
        contextOf(_link(), docker: DockerContainer.awgAlt),
      );

      expect(applied.containerHook, contains('-i awg1 '));
      expect(applied.containerHook, isNot(contains('-i awg0 ')));
    });

    test('applying twice writes the same hook', () async {
      final first = await _patch.apply(contextOf(_link()));
      final second = await _patch.apply(contextOf(_link()));

      expect(second.containerHook, first.containerHook);
      expect(second.settings, first.settings);
    });

    test('settings emptied of their exit take the chain off', () async {
      final applied = await _patch.apply(contextOf(null));

      expect(applied.containerHook, isEmpty);
      expect(applied.settings, isEmpty);
      expect(session.scripts.join(), contains('awg-quick down'));
    });
  });

  group('removing', () {
    test('the interface, the rules and the files all go', () async {
      await _patch.remove(contextOf(_link()));

      final removal = session.scripts.single;
      expect(removal, contains('awg-quick down'));
      expect(removal, contains('drop_rules'));
      expect(removal, contains('ip route flush table 51821'));
      expect(removal, contains('drop_tagged mangle PREROUTING'));
      expect(removal, contains('drop_tagged nat POSTROUTING'));
      expect(removal, contains('rm -rf /opt/amnezia/awg/multihop'));
    });

    test('removing twice is the same as removing once', () async {
      await _patch.remove(contextOf(_link()));
      final first = session.scripts.single;
      await _patch.remove(contextOf(_link()));

      expect(session.scripts, [first, first]);
    });

    /// `amnezia-awg` is a prefix of `verqis-awg-alt`.
    test('the tag it drops by is terminated', () async {
      await _patch.remove(contextOf(_link(), docker: DockerContainer.awg2));

      expect(
        session.scripts.single,
        contains("'${MultihopPatch.tag}:amnezia-awg2:'"),
      );
    });
  });

  group('probing', () {
    test('an interface and a rule per address is applied', () async {
      session.answer(
        'ip link show $hopInterface',
        stdout:
            'up\n'
            '-A PREROUTING -i awg0 -s 10.8.1.2 -m comment '
            '--comment "${tagOf('10.8.1.2')}" -j MARK --set-mark 0x51821\n',
      );

      expect(await _patch.probe(contextOf(_link())), ServerPatchState.applied);
    });

    test('an address that is a prefix of another does not stand in', () async {
      session.answer(
        'ip link show $hopInterface',
        stdout:
            'up\n'
            '-A PREROUTING -m comment --comment "${tagOf('10.8.1.22')}" '
            '-j MARK --set-mark 0x51821\n',
      );

      expect(await _patch.probe(contextOf(_link())), ServerPatchState.absent);
    });

    test('an interface that is not there is a patch that is not on', () async {
      session.answer('ip link show $hopInterface', stdout: '-A PREROUTING\n');

      expect(await _patch.probe(contextOf(_link())), ServerPatchState.absent);
    });

    test('rules left without their interface are no chain', () async {
      session.answer(
        'ip link show $hopInterface',
        stdout:
            '-A PREROUTING -m comment --comment "${tagOf('uplink')}" -j RETURN\n'
            '-A PREROUTING -m comment --comment "${tagOf('10.8.1.2')}" '
            '-j MARK --set-mark 0x51821\n',
      );

      expect(await _patch.probe(contextOf(_link())), ServerPatchState.absent);
    });

    test('a chain that marks one address of two is not in place', () async {
      const ipv6 = 'fd42:1:2::a08:102';
      session.containerFiles[containerPathsOf(DockerContainer.awg2).config] =
          '[Peer]\nPublicKey = one\nAllowedIPs = 10.8.1.2/32, $ipv6/128\n';
      String marked(String address) =>
          '-A PREROUTING -m comment --comment "${tagOf(address)}" '
          '-j MARK --set-mark 0x51821\n';
      session.answerEach('ip link show $hopInterface', [
        'up\n${marked('10.8.1.2')}',
        'up\n${marked('10.8.1.2')}${marked('[$ipv6]')}',
      ]);

      expect(await _patch.probe(contextOf(_link())), ServerPatchState.absent);
      expect(await _patch.probe(contextOf(_link())), ServerPatchState.applied);
    });

    test('a container that says nothing is not an answer', () async {
      expect(await _patch.probe(contextOf(_link())), ServerPatchState.unknown);
    });

    test('a record with no chain is a patch that is not there', () async {
      expect(await _patch.probe(contextOf(null)), ServerPatchState.absent);
    });
  });

  group('the health of the link', () {
    final DateTime now = DateTime.utc(2026, 9, 6, 12);

    test('the age of the handshake and both counters come back', () {
      final stamp = now.subtract(const Duration(seconds: 42));
      final health = MultihopPatch.linkHealthIn(
        'peerkey\t${stamp.millisecondsSinceEpoch ~/ 1000}\n'
        '---\n'
        'peerkey\t2048\t4096\n',
        now: now,
      );

      expect(health.interfaceUp, isTrue);
      expect(health.handshakeAge, const Duration(seconds: 42));
      expect(health.received, 2048);
      expect(health.sent, 4096);
    });

    /// `0` is «never handshaked».
    test('a peer that never handshaked has no age at all', () {
      final health = MultihopPatch.linkHealthIn(
        'peerkey\t0\n---\npeerkey\t0\t128\n',
        now: now,
      );

      expect(health.interfaceUp, isTrue);
      expect(health.handshakeAge, isNull);
      expect(health.sent, 128);
    });

    test('an interface that is not there says so', () {
      expect(MultihopPatch.linkHealthIn('', now: now), MultihopLinkHealth.down);
    });
  });
}
