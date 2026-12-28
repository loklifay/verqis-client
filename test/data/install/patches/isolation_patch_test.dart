import 'package:verqis_client/data/install/patches/isolation_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';
const IsolationPatch _patch = IsolationPatch();

/// The stock `start.sh` puts this in the chain at every start.
const String _stockAccept = '-A FORWARD -i awg0 -j ACCEPT';

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf(List<String> addresses) => ServerPatchContext(
    session: session,
    container: const ContainerConfig(
      containerName: _container,
      protocolConfig: OpaqueProtocolConfig(
        server: {},
        client: {},
        protocolName: 'awg',
      ),
    ),
    docker: DockerContainer.awg2,
    settings: encodeIsolatedAddresses(addresses),
  );

  String tagOf(String address) => '${IsolationPatch.tag}:$_container:$address:';

  setUp(() {
    session = FakeSshSession();
  });

  test('it is offered where there is a shared subnet to be cut off from', () {
    // XRay clients meet inside a core rather than on a network.
    expect(_patch.containers, isNot(contains(DockerContainer.xray)));
    expect(_patch.containers, contains(DockerContainer.awg2));
  });

  group('reading the settings', () {
    test('anything that is not an address is dropped', () {
      final settings = <String, Object?>{
        IsolationPatch.addressesKey: ['10.8.1.5', '; rm -rf /', 'ноутбук'],
      };

      expect(decodeIsolatedAddresses(settings), ['10.8.1.5']);
    });

    test('a round trip keeps the addresses', () {
      const addresses = ['10.8.1.5', 'fd42::5'];

      expect(
        decodeIsolatedAddresses(encodeIsolatedAddresses(addresses)),
        addresses,
      );
    });
  });

  group('applying', () {
    test('both directions between tunnel peers are cut', () async {
      final applied = await _patch.apply(contextOf(const ['10.8.1.5']));

      expect(applied.containerHook, contains('-i awg0 -o awg0 -s 10.8.1.5'));
      expect(applied.containerHook, contains('-i awg0 -o awg0 -d 10.8.1.5'));
    });

    test('the rules are inserted, not appended', () async {
      final applied = await _patch.apply(contextOf(const ['10.8.1.5']));

      expect(applied.containerHook, contains('iptables -I FORWARD 1'));
      expect(applied.containerHook, isNot(contains('iptables -A FORWARD')));
    });

    test('the way out to the internet is left alone', () async {
      final applied = await _patch.apply(contextOf(const ['10.8.1.5']));

      for (final line in applied.containerHook.split('\n')) {
        if (!line.contains('-j DROP')) continue;
        expect(line, contains('-o awg0'));
      }
    });

    test('the old rules are dropped before the new ones go in', () async {
      final applied = await _patch.apply(
        contextOf(const ['10.8.1.5', '10.8.1.6']),
      );

      final drop = applied.containerHook.indexOf('drop_tagged filter FORWARD');
      final add = applied.containerHook.indexOf('iptables -I FORWARD 1');
      expect(drop, greaterThan(-1));
      expect(add, greaterThan(drop));
    });

    test('applying twice writes the same hook', () async {
      final first = await _patch.apply(contextOf(const ['10.8.1.5']));
      final second = await _patch.apply(contextOf(const ['10.8.1.5']));

      expect(second.containerHook, first.containerHook);
    });

    test('the last access let back in leaves nothing to run', () async {
      final applied = await _patch.apply(contextOf(const []));

      expect(applied.containerHook, isEmpty);
      expect(applied.settings, isEmpty);
      expect(session.scripts.join(), contains('drop_tagged'));
    });
  });

  group('removing', () {
    test('the rules of this container go and nothing else', () async {
      await _patch.remove(contextOf(const ['10.8.1.5']));

      final removal = session.scripts.single;
      expect(removal, contains('${IsolationPatch.tag}:$_container:'));
      expect(removal, contains('drop_tagged filter FORWARD'));
    });

    test('removing twice is the same as removing once', () async {
      await _patch.remove(contextOf(const ['10.8.1.5']));
      final first = session.scripts.single;
      await _patch.remove(contextOf(const ['10.8.1.5']));

      expect(session.scripts, [first, first]);
    });
  });

  group('probing', () {
    test('an address is not the one it is a prefix of', () async {
      session.answer(
        'iptables -S FORWARD',
        stdout:
            '$_stockAccept\n'
            '-A FORWARD -m comment --comment "${tagOf('10.8.1.55')}" -j DROP\n',
      );

      expect(
        await _patch.probe(contextOf(const ['10.8.1.5'])),
        ServerPatchState.absent,
      );
    });

    test('every isolated address has to be there', () async {
      session.answer(
        'iptables -S FORWARD',
        stdout:
            '$_stockAccept\n'
            '-A FORWARD -m comment --comment "${tagOf('10.8.1.5')}" -j DROP\n',
      );

      expect(
        await _patch.probe(contextOf(const ['10.8.1.5'])),
        ServerPatchState.applied,
      );
      expect(
        await _patch.probe(contextOf(const ['10.8.1.5', '10.8.1.6'])),
        ServerPatchState.absent,
      );
    });

    test('an IPv6 address counts only where its own family holds it', () async {
      final isolated = contextOf(const ['10.8.1.5', 'fd42::5']);
      session.answer(
        ' iptables -S FORWARD',
        stdout:
            '$_stockAccept\n'
            '-A FORWARD -m comment --comment "${tagOf('10.8.1.5')}" -j DROP\n',
      );

      expect(await _patch.probe(isolated), ServerPatchState.absent);

      session.answer(
        'ip6tables -S FORWARD',
        stdout:
            '-P FORWARD ACCEPT\n'
            '-A FORWARD -m comment --comment "${tagOf('[fd42::5]')}" -j DROP\n',
      );

      expect(await _patch.probe(isolated), ServerPatchState.applied);
    });

    test('a chain that cannot be listed is not an answer', () async {
      expect(
        await _patch.probe(contextOf(const ['10.8.1.5'])),
        ServerPatchState.unknown,
      );
    });

    test(
      'a record with nothing isolated is a patch that is not there',
      () async {
        session.answer('iptables -S FORWARD', stdout: '$_stockAccept\n');

        expect(
          await _patch.probe(contextOf(const [])),
          ServerPatchState.absent,
        );
      },
    );
  });
}
