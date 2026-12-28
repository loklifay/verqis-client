import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/iptables_rules.dart';
import 'package:verqis_client/data/install/patches/outbound_address_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const OutboundAddressPatch _patch = OutboundAddressPatch();
const String _address = '203.0.113.11';

const String _ipOutput = '''
1: lo    inet 127.0.0.1/8 scope host lo\\       valid_lft forever
2: eth0    inet 203.0.113.10/24 brd 203.0.113.255 scope global eth0
2: eth0    inet 203.0.113.11/24 brd 203.0.113.255 scope global secondary eth0
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;

  ServerPatchContext contextOf([Map<String, Object?> settings = const {}]) =>
      ServerPatchContext(
        session: session,
        container: const ContainerConfig(
          containerName: 'verqis-awg-alt',
          protocolConfig: OpaqueProtocolConfig(
            server: {},
            client: {},
            protocolName: 'awg',
          ),
        ),
        docker: DockerContainer.awgAlt,
        settings: settings,
      );

  setUp(() {
    session = FakeSshSession()
      ..answer('command -v systemctl', stdout: '/usr/bin/systemctl\n')
      ..answer('ip -4', stdout: _ipOutput);
  });

  group('reading the addresses of a machine', () {
    test('the global ones are listed in the order ip prints them', () {
      expect(hostAddressesIn(_ipOutput), ['203.0.113.10', '203.0.113.11']);
    });

    test('loopback and link-local are not addresses to leave through', () {
      expect(
        hostAddressesIn(
          'inet 127.0.0.1/8 scope host lo\ninet 169.254.3.4/16 scope link\n',
        ),
        isEmpty,
      );
    });

    test('an address listed twice is listed once', () {
      expect(hostAddressesIn('inet 203.0.113.10/24\ninet 203.0.113.10/24\n'), [
        '203.0.113.10',
      ]);
    });
  });

  group('asking whether the machine can take it', () {
    test('an address the machine holds is ready', () async {
      final precheck = await _patch.precheck(
        contextOf({OutboundAddressPatch.addressKey: _address}),
      );

      expect(precheck.canApply, isTrue);
      expect(precheck.notices, contains(PatchNotice.reissueConfigs));
    });

    test('an address the machine does not hold is refused', () async {
      final precheck = await _patch.precheck(
        contextOf({OutboundAddressPatch.addressKey: '198.51.100.7'}),
      );

      expect(precheck.blocked, PatchFailureReason.addressNotOnHost);
      expect(precheck.detail, '198.51.100.7');
    });

    // The agent container runs the host half, and Docker keeps it running.
    test('a machine without systemd is not refused', () async {
      session = FakeSshSession()..answer('ip -4', stdout: _ipOutput);

      expect(
        (await _patch.precheck(
          contextOf({OutboundAddressPatch.addressKey: _address}),
        )).canApply,
        isTrue,
      );
    });

    // netavark masquerades in its own table at the priority of `nat`.
    test('a machine whose ports podman publishes is refused', () async {
      session = FakeSshSession()
        ..answer('ip -4', stdout: _ipOutput)
        ..publisher = PortPublisher.netavark;

      expect(
        (await _patch.precheck(
          contextOf({OutboundAddressPatch.addressKey: _address}),
        )).blocked,
        PatchFailureReason.runtimeNotDocker,
      );
    });

    test('nothing is changed while asking', () async {
      await _patch.precheck(
        contextOf({OutboundAddressPatch.addressKey: _address}),
      );

      expect(
        session.commands.any((command) => command.contains('-j SNAT')),
        isFalse,
      );
    });
  });

  group('applying', () {
    test('the rule is the machine half and carries the address', () async {
      final applied = await _patch.apply(
        contextOf({OutboundAddressPatch.addressKey: _address}),
      );

      expect(applied.hostHook, contains('-j SNAT --to-source $_address'));
      expect(applied.hostHook, contains('-t nat -I POSTROUTING'));
      expect(applied.settings[OutboundAddressPatch.addressKey], _address);
      expect(applied.containerHook, isEmpty);
    });

    // Docker's MASQUERADE is already in POSTROUTING, and the first match wins.
    test('the rule is inserted rather than appended', () async {
      final applied = await _patch.apply(
        contextOf({OutboundAddressPatch.addressKey: _address}),
      );

      expect(applied.hostHook, isNot(contains('-t nat -A POSTROUTING')));
    });

    test('every address of the container is read at every run', () async {
      final applied = await _patch.apply(
        contextOf({OutboundAddressPatch.addressKey: _address}),
      );

      expect(applied.hostHook, contains('docker inspect'));
      expect(applied.hostHook, contains(r'-s "$source"'));
    });

    test('the tag is terminated so one name cannot match another', () async {
      final applied = await _patch.apply(
        contextOf({OutboundAddressPatch.addressKey: _address}),
      );

      expect(
        applied.hostHook,
        contains('${OutboundAddressPatch.tag}:verqis-awg-alt:'),
      );
    });

    test('an empty address is the patch taken away', () async {
      final applied = await _patch.apply(contextOf());

      expect(applied.hostHook, isEmpty);
      expect(applied.settings, isEmpty);
      expect(
        session.commands.join('\n'),
        contains('drop_tagged nat POSTROUTING'),
      );
    });
  });

  group('asking the server what it holds', () {
    test('a tagged rule on the machine is the patch applied', () async {
      session.answer(
        'iptables -t nat -S POSTROUTING',
        stdout:
            '-A POSTROUTING -s 172.29.0.3/32 -o eth0 -m comment --comment '
            '"${OutboundAddressPatch.tag}:verqis-awg-alt:$_address" '
            '-j SNAT --to-source $_address\n',
      );

      expect(
        await _patch.probe(
          contextOf({OutboundAddressPatch.addressKey: _address}),
        ),
        ServerPatchState.applied,
      );
    });

    test('the rule of another container is not this one', () async {
      session.answer(
        'iptables -t nat -S POSTROUTING',
        stdout:
            '-A POSTROUTING -m comment --comment '
            '"${OutboundAddressPatch.tag}:amnezia-awg:$_address" -j SNAT\n',
      );

      expect(
        await _patch.probe(
          contextOf({OutboundAddressPatch.addressKey: _address}),
        ),
        ServerPatchState.absent,
      );
    });

    test('a chain that cannot be read is unknown', () async {
      expect(
        await _patch.probe(
          contextOf({OutboundAddressPatch.addressKey: _address}),
        ),
        ServerPatchState.unknown,
      );
    });

    test('a container with no address pinned holds no patch', () async {
      expect(await _patch.probe(contextOf()), ServerPatchState.absent);
    });
  });

  test('removing takes away every rule of this container', () async {
    await _patch.remove(contextOf({OutboundAddressPatch.addressKey: _address}));

    final command = session.commands.join('\n');
    expect(command, contains('drop_tagged nat POSTROUTING'));
    expect(command, contains('${OutboundAddressPatch.tag}:verqis-awg-alt:'));
  });

  group('the endpoint a key is issued with', () {
    const Server server = Server(
      id: 'a',
      name: 'Two addresses',
      hostName: '203.0.113.10',
      containers: [],
    );

    const ContainerConfig pinned = ContainerConfig(
      containerName: 'verqis-awg-alt',
      protocolConfig: OpaqueProtocolConfig(
        server: {},
        client: {},
        protocolName: 'awg',
      ),
      patches: {
        ServerPatchId.outboundAddress: {
          OutboundAddressPatch.addressKey: _address,
        },
      },
    );

    test('is the pinned address where there is one', () {
      expect(endpointAddressOf(server, pinned), _address);
    });

    test('is the address of the machine where there is not', () {
      expect(
        endpointAddressOf(
          server,
          const ContainerConfig(
            containerName: 'amnezia-awg',
            protocolConfig: OpaqueProtocolConfig(
              server: {},
              client: {},
              protocolName: 'awg',
            ),
          ),
        ),
        '203.0.113.10',
      );
    });
  });
}
